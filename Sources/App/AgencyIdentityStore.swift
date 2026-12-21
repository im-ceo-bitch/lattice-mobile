import Foundation
import SwiftUI

/// A personal identity is not a SessionUser; never pass its token to APIClient.
/// The lease exposes credentials only for this exact server-established uid.
@MainActor final class AgencyCredentialLease {
    private var credential: AgencyIdentityTransport.Credentials?
    private let uid: String
    private let expiry: Date
    init(credential: AgencyIdentityTransport.Credentials, uid: String, expiry: Date) {
        self.credential = credential
        self.uid = uid
        self.expiry = expiry
    }
    func identity() throws -> KeplerOrganizations.Identity {
        guard let credential, expiry > Date() else { throw KeplerOrganizations.Fault.login }
        return .init(uid: uid, bearer: credential.bearer, deviceID: credential.device.installationID,
                     deviceSecret: credential.device.secret)
    }
    func close() -> AgencyIdentityTransport.Credentials? {
        defer { credential = nil }
        return credential
    }
}

@MainActor final class AgencyIdentityStore: ObservableObject {
    struct Session {
        let client: KeplerOrganizations
        let lease: AgencyCredentialLease
        let email, displayName: String
        let expiry: Date
    }
    @Published private(set) var session: Session?
    @Published private(set) var challenge: AgencyIdentityTransport.Challenge?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var registrationCompleted = false
    private let transport = AgencyIdentityTransport()
    private var generation = UUID()
    private var job: Task<Void, Never>?
    private var expiryJob: Task<Void, Never>?
    private var challengeEmail: String?

    func login(email: String, password: String) {
        guard StaffRecoveryInput.isValidEmail(email), AgencyIdentityPolicy.validPassword(password) else { return }
        registrationCompleted = false
        run { key in
            let device = try AgencyInstallationVault.device()
            let result: AgencyIdentityTransport.LoginReply = try await self.transport.send(.login,
                payload: AgencyIdentityTransport.LoginPayload(identifier: email, password: password, device: device))
            try await self.establish(result, device: device, password: password, key: key)
        }
    }

    func startRegistration(email: String) {
        guard StaffRecoveryInput.isValidEmail(email), challenge == nil else { return }
        run { key in
            let result: AgencyIdentityTransport.Challenge = try await self.transport.send(.registerStart,
                payload: AgencyIdentityTransport.RegistrationStart(email: email, locale: Locale.current.identifier))
            guard self.generation == key, !Task.isCancelled else { return }
            guard result.ok, !result.challengeID.isEmpty, result.challengeID.utf8.count <= 100,
                  let expiry = AgencyIdentityPolicy.serverDate(result.expiresAt), expiry > Date(),
                  expiry <= Date().addingTimeInterval(615) else { throw AgencyIdentityTransport.Failure.unconfirmed }
            self.challengeEmail = email
            self.challenge = result
        }
    }

    func confirmRegistration(email: String, code: String, first: String, last: String, password: String) {
        guard let challenge, challengeEmail == email,
              let expiry = AgencyIdentityPolicy.serverDate(challenge.expiresAt), expiry > Date(),
              AgencyIdentityPolicy.validCode(code), AgencyIdentityPolicy.validName(first),
              AgencyIdentityPolicy.validName(last), AgencyIdentityPolicy.validPassword(password) else { return }
        run { key in
            let device = try AgencyInstallationVault.device()
            let result: AgencyIdentityTransport.LoginReply = try await self.transport.send(.registerConfirm,
                payload: AgencyIdentityTransport.RegistrationConfirm(challengeID: challenge.challengeID, code: code,
                    firstName: first, lastName: last, password: password, device: device))
            if self.generation == key, result.ok { self.challenge = nil; self.challengeEmail = nil; self.registrationCompleted = true }
            try await self.establish(result, device: device, password: password, key: key)
        }
    }

    private func establish(_ result: AgencyIdentityTransport.LoginReply, device: AgencyIdentityTransport.Device,
                           password: String, key: UUID) async throws {
        guard result.ok, AgencyIdentityPolicy.validSecret(result.session.token) else { throw AgencyIdentityTransport.Failure.unconfirmed }
        let credentials = AgencyIdentityTransport.Credentials(bearer: result.session.token, device: device)
        do {
            guard !result.account.iumrahID.isEmpty,
                  let sessionExpiry = AgencyIdentityPolicy.serverDate(result.session.expiresAt), sessionExpiry > Date() else {
                throw AgencyIdentityTransport.Failure.unconfirmed
            }
            try Task.checkCancellation()
            guard generation == key else { throw CancellationError() }
            let reply: AgencyIdentityTransport.Elevation = try await transport.send(.access,
                payload: ["password": password], credentials: credentials)
            try Task.checkCancellation()
            guard generation == key, reply.ok,
                  !reply.account.uid.isEmpty, reply.account.uid.utf8.count <= 100,
                  let end = AgencyIdentityPolicy.accessExpiry(until: reply.account.until_s, sessionExpiry: sessionExpiry)
            else { throw AgencyIdentityTransport.Failure.denied }
            // uid is minted by /access, NOT the personal pilgrim ID or staff login.
            let lease = AgencyCredentialLease(credential: credentials, uid: reply.account.uid, expiry: end)
            let client = KeplerOrganizations(origin: KeplerEndpointPolicy.productionOrigin, uid: reply.account.uid,
                                             sessionID: UUID(), workspaceLogin: result.account.iumrahID,
                                             identity: { try await lease.identity() })
            session = Session(client: client, lease: lease, email: result.account.email,
                              displayName: result.account.displayName, expiry: end)
            challenge = nil; challengeEmail = nil
            expiryJob?.cancel()
            expiryJob = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                    guard let self, self.session?.client.sessionID == client.sessionID else { return }
                    self.close(notice: "Время доступа истекло. Войдите снова.")
                } catch {}
            }
        } catch {
            // If the login produced a token but elevation failed, revoke it
            // best-effort independently of the canceled UI task.
            let transport = transport
            Task.detached { _ = await transport.logout(credentials) }
            throw error
        }
    }

    private func run(_ operation: @escaping @MainActor (UUID) async throws -> Void) {
        guard AgencyIdentityPolicy.isEnabled, !busy, session == nil else { return }
        let key = generation
        error = nil; busy = true
        job = Task { @MainActor in
            defer { if generation == key { busy = false; job = nil } }
            do { try await operation(key) }
            catch {
                guard generation == key, !Task.isCancelled else { return }
                let message = (error as? AgencyIdentityTransport.Failure)?.localizedDescription
                    ?? "Не удалось подтвердить результат. Проверьте соединение."
                self.error = self.registrationCompleted ? "Аккаунт создан. " + message : message
            }
        }
    }

    func resetRegistration() {
        guard !busy else { return }
        challenge = nil; challengeEmail = nil; error = nil; registrationCompleted = false
    }

    func close(notice: String? = nil) {
        generation = UUID()
        job?.cancel(); job = nil
        expiryJob?.cancel(); expiryJob = nil
        let previous = session
        session = nil; challenge = nil; challengeEmail = nil; busy = false; error = notice; registrationCompleted = false
        if let credentials = previous?.lease.close() {
            let key = generation
            let transport = transport
            Task {
                let revoked = await transport.logout(credentials)
                if !revoked, generation == key, session == nil, error == notice {
                    error = "Доступ на устройстве закрыт. Сервер не подтвердил завершение сеанса."
                }
            }
        }
    }
}
