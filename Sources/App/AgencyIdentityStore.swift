import Foundation
import SwiftUI
import OSLog

/// A personal identity is not a SessionUser; never pass its token to APIClient.
/// The lease exposes credentials only for this exact server-established uid.
@MainActor final class AgencyCredentialLease {
    private var credential: AgencyIdentityTransport.Credentials?
    private let uid: String
    private let expiry: Date
    private let monotonicDeadline: ContinuousClock.Instant
    init(credential: AgencyIdentityTransport.Credentials, uid: String, expiry: Date) {
        self.credential = credential
        self.uid = uid
        self.expiry = expiry
        self.monotonicDeadline = ContinuousClock.now.advanced(by: .seconds(max(0, expiry.timeIntervalSinceNow)))
    }
    func identity() throws -> KeplerOrganizations.Identity {
        guard let credential, expiry > Date(), ContinuousClock.now < monotonicDeadline else { throw KeplerOrganizations.Fault.login }
        return .init(uid: uid, bearer: credential.bearer, deviceID: credential.device.installationID,
                     deviceSecret: credential.device.secret)
    }
    func isCurrent(now: Date = Date()) -> Bool {
        credential != nil && now < expiry && ContinuousClock.now < monotonicDeadline
    }
    func close() -> AgencyIdentityTransport.Credentials? {
        defer { credential = nil }
        return credential
    }
}

@MainActor final class AgencyIdentityStore: ObservableObject {
    struct PersonalSession {
        let id = UUID()
        let iumrahID, email, displayName: String
        let expiry: Date
        let monotonicDeadline: ContinuousClock.Instant

        func isCurrent(now: Date = Date()) -> Bool {
            now < expiry && ContinuousClock.now < monotonicDeadline
        }
    }
    struct Session {
        let client: KeplerOrganizations
        let lease: AgencyCredentialLease
        let email, displayName: String
        let expiry: Date
    }
    @Published private(set) var personalSession: PersonalSession?
    @Published private(set) var session: Session?
    @Published private(set) var challenge: AgencyIdentityTransport.Challenge?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var registrationCompleted = false
    @Published private(set) var recoveryCompleted = false
    private let transport: any AgencyIdentityServing
    private let enabled: Bool
    let companyAccessAvailable: Bool
    private var personalCredential: AgencyIdentityTransport.Credentials?
    private var companyExpiryJob: Task<Void, Never>?
    private let deviceProvider: @MainActor () throws -> AgencyIdentityTransport.Device
    private let diagnostics = Logger(subsystem: "com.iumrah.root", category: "public-auth")

    init() {
        transport = AgencyIdentityTransport()
        enabled = AgencyIdentityPolicy.isPersonalIdentityEnabled
        companyAccessAvailable = AgencyIdentityPolicy.isEnabled
        deviceProvider = { try AgencyInstallationVault.device() }
    }

    #if DEBUG
    // Test-only injection, absent from the distribution build. No UI launch
    // argument, environment variable or runtime switch opens this path.
    init(testTransport: any AgencyIdentityServing, deviceProvider: @escaping @MainActor () throws -> AgencyIdentityTransport.Device, companyEnabled: Bool = true) {
        transport = testTransport
        enabled = true
        companyAccessAvailable = companyEnabled
        self.deviceProvider = deviceProvider
    }
    #endif
    private var generation = UUID()
    private var job: Task<Void, Never>?
    private var expiryJob: Task<Void, Never>?
    private var challengeEmail: String?
    private enum Operation: Equatable { case login, registerStart, registerConfirm, recoveryStart, recoveryConfirm, companyAccess }
    private var activeOperation: Operation?

    func login(email: String, password: String) {
        guard !busy, personalSession == nil, AgencyIdentityPolicy.validEmail(email), AgencyIdentityPolicy.validPassword(password) else { return }
        registrationCompleted = false
        run(.login) { key in
            let device = try self.deviceProvider()
            let result: AgencyIdentityTransport.LoginReply = try await self.transport.send(.login,
                payload: AgencyIdentityTransport.LoginPayload(identifier: email, password: password, device: device))
            try await self.establish(result, device: device, expectedEmail: email, key: key)
        }
    }

    func startRegistration(email: String) {
        guard AgencyIdentityPolicy.validEmail(email), challenge == nil else { return }
        run(.registerStart) { key in
            let result: AgencyIdentityTransport.Challenge = try await self.transport.send(.registerStart,
                payload: AgencyIdentityTransport.RegistrationStart(email: email, locale: Locale.current.identifier))
            guard self.generation == key, !Task.isCancelled else { return }
            guard result.ok, AgencyIdentityPolicy.validIdentityID(result.challengeID),
                  let expiry = AgencyIdentityPolicy.serverDate(result.expiresAt), expiry > Date(),
                  expiry <= Date().addingTimeInterval(615) else { throw AgencyIdentityTransport.Failure.unconfirmed }
            self.challengeEmail = email
            self.challenge = result
        }
    }

    func confirmRegistration(email: String, code: String, first: String, last: String, password: String) {
        guard !busy, personalSession == nil, let challenge, challengeEmail == email else { return }
        guard let expiry = AgencyIdentityPolicy.serverDate(challenge.expiresAt), expiry > Date() else {
            self.challenge = nil; challengeEmail = nil
            error = "Код истёк. Запросите новый."
            return
        }
        guard AgencyIdentityPolicy.validCode(code), AgencyIdentityPolicy.validName(first),
              AgencyIdentityPolicy.validName(last), AgencyIdentityPolicy.validPassword(password) else { return }
        run(.registerConfirm) { key in
            let device = try self.deviceProvider()
            let result: AgencyIdentityTransport.LoginReply = try await self.transport.send(.registerConfirm,
                payload: AgencyIdentityTransport.RegistrationConfirm(challengeID: challenge.challengeID, code: code,
                    firstName: first, lastName: last, password: password, device: device))
            if self.generation == key, !Task.isCancelled, result.ok,
               AgencyIdentityPolicy.matchesEmail(result.account.email, expected: email) {
                self.challenge = nil; self.challengeEmail = nil; self.registrationCompleted = true
            }
            try await self.establish(result, device: device, expectedEmail: email, key: key)
        }
    }

    func startRecovery(email: String) {
        guard AgencyIdentityPolicy.validEmail(email), challenge == nil else { return }
        run(.recoveryStart) { key in
            let result: AgencyIdentityTransport.Challenge = try await self.transport.send(.recoveryStart,
                payload: AgencyIdentityTransport.RegistrationStart(email: email, locale: Locale.current.identifier))
            guard self.generation == key, !Task.isCancelled else { return }
            guard result.ok, AgencyIdentityPolicy.validIdentityID(result.challengeID),
                  let expiry = AgencyIdentityPolicy.serverDate(result.expiresAt), expiry > Date(),
                  expiry <= Date().addingTimeInterval(615) else { throw AgencyIdentityTransport.Failure.unconfirmed }
            self.challengeEmail = email
            self.challenge = result
        }
    }

    func confirmRecovery(email: String, code: String, password: String) {
        guard !busy, personalSession == nil, let challenge, challengeEmail == email,
              AgencyIdentityPolicy.validCode(code), AgencyIdentityPolicy.validPassword(password) else { return }
        guard let expiry = AgencyIdentityPolicy.serverDate(challenge.expiresAt), expiry > Date() else {
            self.challenge = nil; challengeEmail = nil
            error = "Код истёк. Запросите новый."
            return
        }
        run(.recoveryConfirm) { key in
            let device = try self.deviceProvider()
            let receipt: AgencyIdentityTransport.Receipt = try await self.transport.send(.recoveryConfirm,
                payload: AgencyIdentityTransport.RecoveryConfirm(challengeID: challenge.challengeID, code: code, newPassword: password))
            guard self.generation == key, !Task.isCancelled else { return }
            guard receipt.ok else { throw AgencyIdentityTransport.Failure.unconfirmed }
            self.challenge = nil; self.challengeEmail = nil; self.recoveryCompleted = true
            let result: AgencyIdentityTransport.LoginReply = try await self.transport.send(.login,
                payload: AgencyIdentityTransport.LoginPayload(identifier: email, password: password, device: device))
            try await self.establish(result, device: device, expectedEmail: email, key: key)
        }
    }

    private func establish(_ result: AgencyIdentityTransport.LoginReply, device: AgencyIdentityTransport.Device,
                           expectedEmail: String, key: UUID) async throws {
        guard result.ok, AgencyIdentityPolicy.validSecret(result.session.token) else { throw AgencyIdentityTransport.Failure.unconfirmed }
        let credentials = AgencyIdentityTransport.Credentials(bearer: result.session.token, device: device)
        do {
            guard AgencyIdentityPolicy.validIdentityID(result.account.iumrahID),
                  AgencyIdentityPolicy.matchesEmail(result.account.email, expected: expectedEmail),
                  result.account.displayName.utf16.count <= 240,
                  !result.account.displayName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  let sessionExpiry = AgencyIdentityPolicy.serverDate(result.session.expiresAt), sessionExpiry > Date() else {
                throw AgencyIdentityTransport.Failure.unconfirmed
            }
            try Task.checkCancellation()
            guard generation == key else { throw CancellationError() }
            // Complete personal authentication BEFORE asking for a company.
            // The session is memory-only and never grants staff or tenant privileges.
            let account = PersonalSession(iumrahID: result.account.iumrahID,
                                          email: result.account.email, displayName: result.account.displayName,
                                          expiry: sessionExpiry,
                                          monotonicDeadline: ContinuousClock.now.advanced(by: .seconds(max(0, sessionExpiry.timeIntervalSinceNow))))
            personalCredential = credentials
            personalSession = account
            diagnostics.notice("Personal session established")
            challenge = nil; challengeEmail = nil
            expiryJob?.cancel()
            expiryJob = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(max(0, sessionExpiry.timeIntervalSinceNow)))
                    guard let self, self.personalSession?.id == account.id else { return }
                    self.close(notice: "Время сеанса истекло. Войдите снова.")
                } catch {}
            }
        } catch {
            // Reject and revoke an unconfirmed or canceled personal login.
            let transport = transport
            Task.detached { _ = await transport.logout(credentials) }
            throw error
        }
    }

    // Explicit company entry; never called by personal registration.
    func authorizeCompany() {
        guard !busy, session == nil, let account = personalSession,
              account.isCurrent(), let credentials = personalCredential else { return }
        guard companyAccessAvailable else {
            error = "Сервис компаний пока недоступен. Ваш личный аккаунт остаётся активным."
            return
        }
        run(.companyAccess) { key in
            let reply: AgencyIdentityTransport.Elevation = try await self.transport.send(.access,
                payload: [String: String](), credentials: credentials)
            try Task.checkCancellation()
            guard self.generation == key, self.personalSession?.id == account.id, account.isCurrent(), reply.ok,
                  AgencyIdentityPolicy.validIdentityID(reply.account.uid),
                  let end = AgencyIdentityPolicy.companySessionExpiry(until: reply.account.until_s, sessionExpiry: account.expiry)
            else { throw AgencyIdentityTransport.Failure.denied }
            // uid is minted by /access, NOT the personal pilgrim ID or staff login.
            let lease = AgencyCredentialLease(credential: credentials, uid: reply.account.uid, expiry: end)
            let client = KeplerOrganizations(origin: KeplerEndpointPolicy.productionOrigin, uid: reply.account.uid,
                                             sessionID: UUID(), workspaceLogin: account.iumrahID,
                                             identity: { try await lease.identity() })
            self.session = Session(client: client, lease: lease, email: account.email,
                                   displayName: account.displayName, expiry: end)
            self.companyExpiryJob?.cancel()
            self.companyExpiryJob = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                    guard let self, self.session?.client.sessionID == client.sessionID else { return }
                    self.closeCompany(notice: "Время доступа к компании истекло. Откройте компанию снова.")
                } catch {}
            }
        }
    }

    func clearCompanyError() {
        guard !busy, personalSession != nil else { return }
        error = nil
    }

    func closeCompany(notice: String? = nil) {
        companyExpiryJob?.cancel(); companyExpiryJob = nil
        let previous = session
        _ = previous?.lease.close()
        session = nil
        error = notice
    }

    private func run(_ kind: Operation, _ operation: @escaping @MainActor (UUID) async throws -> Void) {
        guard enabled, !busy, session == nil else { return }
        if kind == .companyAccess {
            guard companyAccessAvailable, personalSession?.isCurrent() == true else { return }
        } else {
            guard personalSession == nil else { return }
        }
        // Each request has its own generation; an earlier completion (including
        // a best-effort logout acknowledgement) cannot modify a new attempt.
        generation = UUID()
        let key = generation
        activeOperation = kind
        diagnostics.notice("Personal identity request started")
        error = nil; busy = true
        job = Task { @MainActor in
            defer { if generation == key { busy = false; job = nil; activeOperation = nil } }
            do { try await operation(key) }
            catch {
                guard generation == key, !Task.isCancelled else { return }
                let message = (error as? AgencyIdentityTransport.Failure)?.localizedDescription
                    ?? "Не удалось подтвердить результат. Проверьте соединение."
                diagnostics.notice("Personal identity request failed")
                self.error = self.recoveryCompleted && self.personalSession == nil ? "Пароль изменён. Войдите с новым паролем. " + message : (self.registrationCompleted && self.personalSession == nil ? "Аккаунт создан. " + message : message)
            }
        }
    }

    func resetRegistration() {
        guard !busy else { return }
        challenge = nil; challengeEmail = nil; error = nil; registrationCompleted = false; recoveryCompleted = false
    }

    /// Don't let a password-bearing task open a workspace while the app is in the
    /// background. Keeping a registration-start challenge permits checking Mail.
    func suspendInteractiveAuthentication() {
        guard session == nil, let activeOperation, activeOperation != .registerStart, activeOperation != .recoveryStart else { return }
        generation = UUID()
        job?.cancel(); job = nil
        self.activeOperation = nil
        busy = false
        // A confirm may have reached the server: never automatically resend.
        if activeOperation == .registerConfirm {
            challenge = nil; challengeEmail = nil
            error = "Результат регистрации не подтверждён. Попробуйте войти с созданным паролем или запросите новый код."
        } else if activeOperation == .recoveryConfirm {
            challenge = nil; challengeEmail = nil
            error = "Восстановление прервано. Попробуйте новый пароль или запросите новый код."
        } else {
            error = "Вход прерван. Повторите попытку."
        }
    }

    /// ContinuousClock sleeps can resume late after suspension. Always re-check
    /// the server deadline when foreground returns, without extending privileges.
    func validateForegroundSession(now: Date = Date()) {
        if let personalSession, !personalSession.isCurrent(now: now) {
            close(notice: "Время сеанса истекло. Войдите снова.")
        } else if let session, session.expiry <= now || !session.lease.isCurrent(now: now) {
            closeCompany(notice: "Время доступа к компании истекло. Откройте компанию снова.")
        }
    }

    func close(notice: String? = nil) {
        generation = UUID()
        job?.cancel(); job = nil
        activeOperation = nil
        expiryJob?.cancel(); expiryJob = nil
        closeCompany()
        let credentials = personalCredential
        personalCredential = nil
        if personalSession != nil { diagnostics.notice("Personal session closed") }
        personalSession = nil; challenge = nil; challengeEmail = nil; busy = false; error = notice; registrationCompleted = false; recoveryCompleted = false
        if let credentials {
            let key = generation
            let transport = transport
            Task {
                let revoked = await transport.logout(credentials)
                if !revoked, generation == key, personalSession == nil, error == notice {
                    error = "Доступ на устройстве закрыт. Сервер не подтвердил завершение сеанса."
                }
            }
        }
    }
}
