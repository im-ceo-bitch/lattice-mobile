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
    enum RestoreState: Equatable { case checking, retry, ready }
    @Published private(set) var restoreState: RestoreState = .ready
    private let persistence: (any AgencySessionPersisting)?
    private var pendingLocalClear = false
    private var restoreJob: Task<Void, Never>?
    private var verificationJob: Task<Void, Never>?
    private let transport: any AgencyIdentityServing
    private let enabled: Bool
    let companyAccessAvailable: Bool
    private var personalCredential: AgencyIdentityTransport.Credentials?
    private var companyExpiryJob: Task<Void, Never>?
    private let deviceProvider: @MainActor () throws -> AgencyIdentityTransport.Device
    private let diagnostics = Logger(subsystem: "com.iumrah.root", category: "public-auth")

    init(persistSession: Bool = false) {
        persistence = persistSession ? AgencyPersonalSessionVault() : nil
        restoreState = persistSession ? .checking : .ready
        transport = AgencyIdentityTransport()
        enabled = AgencyIdentityPolicy.isPersonalIdentityEnabled
        companyAccessAvailable = AgencyIdentityPolicy.isEnabled
        deviceProvider = { try AgencyInstallationVault.device() }
    }

    #if DEBUG
    // Test-only injection, absent from the distribution build. No UI launch
    // argument, environment variable or runtime switch opens this path.
    init(testTransport: any AgencyIdentityServing, deviceProvider: @escaping @MainActor () throws -> AgencyIdentityTransport.Device, companyEnabled: Bool = true, persistence: (any AgencySessionPersisting)? = nil) {
        self.persistence = persistence
        restoreState = persistence == nil ? .ready : .checking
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
            // Persist only a confirmed personal credential; never a company lease.
            try persistence?.save(.init(bearer: credentials.bearer, installationID: device.installationID,
                                        iumrahID: result.account.iumrahID, email: result.account.email, expiry: sessionExpiry))
            activate(result.account, credentials: credentials, expiry: sessionExpiry)

        } catch {
            // Reject and revoke an unconfirmed or canceled personal login.
            let transport = transport
            Task.detached { _ = await transport.logout(credentials) }
            throw error
        }
    }

    private func activate(_ profile: AgencyIdentityTransport.Account,
                          credentials: AgencyIdentityTransport.Credentials, expiry: Date) {
        let account = PersonalSession(iumrahID: profile.iumrahID, email: profile.email,
                                      displayName: profile.displayName, expiry: expiry,
                                      monotonicDeadline: ContinuousClock.now.advanced(by: .seconds(max(0, expiry.timeIntervalSinceNow))))
        personalCredential = credentials
        personalSession = account
        restoreState = .ready
        diagnostics.notice("Personal session established")
        challenge = nil; challengeEmail = nil
        expiryJob?.cancel()
        expiryJob = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow)))
                guard let self, self.personalSession?.id == account.id else { return }
                self.close(notice: "Время сеанса истекло. Войдите снова.")
            } catch {}
        }
    }

    func restore() {
        guard let persistence, personalSession == nil, !busy, restoreJob == nil, restoreState != .ready else { return }
        if pendingLocalClear {
            do { try persistence.clear(); pendingLocalClear = false; restoreState = .ready }
            catch { restoreState = .retry }
            return
        }
        restoreState = .checking
        generation = UUID()
        let key = generation
        restoreJob = Task { @MainActor in
            defer { if generation == key { restoreJob = nil } }
            do {
                guard let stored = try persistence.load() else { restoreState = .ready; return }
                guard stored.expiry > Date() else { try persistence.clear(); restoreState = .ready; return }
                let device = try deviceProvider()
                guard device.installationID == stored.installationID else {
                    try persistence.clear(); restoreState = .ready; return
                }
                let credentials = AgencyIdentityTransport.Credentials(bearer: stored.bearer, device: device)
                let reply: AgencyIdentityTransport.CurrentSession = try await transport.send(.currentSession,
                    payload: [String: String](), credentials: credentials)
                try Task.checkCancellation()
                guard generation == key else { return }
                guard reply.ok, reply.account.iumrahID == stored.iumrahID,
                      AgencyIdentityPolicy.matchesEmail(reply.account.email, expected: stored.email),
                      reply.account.displayName.utf16.count <= 240,
                      !reply.account.displayName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                      let expiry = AgencyIdentityPolicy.serverDate(reply.expiresAt), expiry > Date(), stored.expiry > Date()
                else { throw AgencyIdentityTransport.Failure.unconfirmed }
                activate(reply.account, credentials: credentials, expiry: min(stored.expiry, expiry))
            } catch AgencyIdentityTransport.Failure.login {
                guard generation == key, !Task.isCancelled else { return }
                do { try persistence.clear(); restoreState = .ready; error = "Сеанс завершён. Войдите снова." }
                catch { pendingLocalClear = true; restoreState = .retry }
            } catch {
                guard generation == key, !Task.isCancelled else { return }
                restoreState = .retry
            }
        }
    }

    /// Account-scoped calls only, never the legacy staff session endpoints.
    func personalSessions() async throws -> BusinessSessionsResponse {
        try await sessionRequest(.sessions, payload: [String: String]())
    }
    func revokePersonalSession(_ id: String) async throws {
        let result: AgencyIdentityTransport.Receipt = try await sessionRequest(.revokeSession,
            payload: AgencyIdentityTransport.RevokeSession(sessionID: id))
        guard result.ok else { throw AgencyIdentityTransport.Failure.unconfirmed }
    }
    func revokeOtherPersonalSessions() async throws {
        let result: AgencyIdentityTransport.Receipt = try await sessionRequest(.revokeOthers, payload: [String: String]())
        guard result.ok else { throw AgencyIdentityTransport.Failure.unconfirmed }
    }
    private func sessionRequest<T: Decodable & Sendable, P: Encodable & Sendable>(
        _ route: AgencyIdentityTransport.Route, payload: P) async throws -> T {
        guard let account = personalSession, account.isCurrent(), let credentials = personalCredential
        else { throw AgencyIdentityTransport.Failure.login }
        do {
            let result: T = try await transport.send(route, payload: payload, credentials: credentials)
            try Task.checkCancellation()
            guard personalSession?.id == account.id, account.isCurrent() else { throw CancellationError() }
            return result
        } catch AgencyIdentityTransport.Failure.login {
            if personalSession?.id == account.id { close(notice: "Сеанс завершён. Войдите снова.") }
            throw AgencyIdentityTransport.Failure.login
        }
    }

    // Explicit company entry; never called by personal registration.
    @Published private(set) var companyNeedsRenewal = false

    func authorizeCompany() {
        guard !busy, session == nil, let account = personalSession,
              account.isCurrent(), let credentials = personalCredential else { return }
        companyNeedsRenewal = false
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
                    self.closeCompany(needsRenewal: true)
                } catch {}
            }
        }
    }

    func clearCompanyError() {
        guard !busy, personalSession != nil else { return }
        error = nil
    }

    func closeCompany(notice: String? = nil, needsRenewal: Bool = false) {
        companyNeedsRenewal = needsRenewal
        companyExpiryJob?.cancel(); companyExpiryJob = nil
        let previous = session
        _ = previous?.lease.close()
        previous?.client.closeTransport()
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
                if kind == .companyAccess { self.recheckPersonalSession() }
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
        } else if activeOperation == .companyAccess {
            companyNeedsRenewal = true
            error = nil
        } else {
            error = "Вход прерван. Повторите попытку."
        }
    }

    /// ContinuousClock sleeps can resume late after suspension. Always re-check
    /// the server deadline when foreground returns, without extending privileges.
    func validateForegroundSession(now: Date = Date(), recheckRemote: Bool = true) {
        if personalSession == nil, restoreState != .ready { restore(); return }
        if let personalSession, !personalSession.isCurrent(now: now) {
            close(notice: "Время сеанса истекло. Войдите снова.")
        } else if let session, session.expiry <= now || !session.lease.isCurrent(now: now) {
            closeCompany(needsRenewal: true)
        }
        if recheckRemote { recheckPersonalSession() }
    }

    func recheckPersonalSession() {
        guard persistence != nil, let account = personalSession, verificationJob == nil else { return }
        verificationJob = Task { @MainActor in
            defer { if personalSession?.id == account.id { verificationJob = nil } }
            do {
                let reply: AgencyIdentityTransport.CurrentSession = try await sessionRequest(.currentSession, payload: [String: String]())
                guard personalSession?.id == account.id else { return }
                guard reply.ok, reply.account.iumrahID == account.iumrahID,
                      AgencyIdentityPolicy.matchesEmail(reply.account.email, expected: account.email),
                      let expiry = AgencyIdentityPolicy.serverDate(reply.expiresAt), expiry > Date()
                else { return }
                // Never extend the already established server deadline.
                if expiry < account.expiry, let credentials = personalCredential {
                    closeCompany()
                    activate(reply.account, credentials: credentials, expiry: expiry)
                    verificationJob = nil
                }
            } catch { /* a temporary network or service error does not sign out */ }
        }
    }

    func close(notice: String? = nil) {
        generation = UUID()
        restoreJob?.cancel(); restoreJob = nil
        verificationJob?.cancel(); verificationJob = nil
        var logoutCredential = personalCredential
        if logoutCredential == nil, let persistence,
           let stored = try? persistence.load(), let device = try? deviceProvider(),
           stored.installationID == device.installationID {
            logoutCredential = .init(bearer: stored.bearer, device: device)
        }
        do { try persistence?.clear(); pendingLocalClear = false; restoreState = .ready }
        catch { pendingLocalClear = true; restoreState = .retry }
        job?.cancel(); job = nil
        activeOperation = nil
        expiryJob?.cancel(); expiryJob = nil
        closeCompany()
        let credentials = logoutCredential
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
