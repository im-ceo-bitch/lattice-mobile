import Foundation
import SwiftUI
import OSLog

/// A personal identity is not a SessionUser; never pass its token to APIClient.
/// The lease exposes credentials only for this exact server-established uid.
@MainActor final class AgencyCredentialLease {
    private var credential: AgencyIdentityTransport.Credentials?
    private let uid: String
    private var expiry: Date
    private var monotonicDeadline: ContinuousClock.Instant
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
    func restrict(to expiry: Date, deadline: ContinuousClock.Instant) {
        self.expiry = min(self.expiry, expiry)
        monotonicDeadline = min(monotonicDeadline, deadline)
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
        var expiry: Date
        var monotonicDeadline: ContinuousClock.Instant

        func isCurrent(now: Date = Date()) -> Bool {
            now < expiry && ContinuousClock.now < monotonicDeadline
        }
    }
    struct Session {
        let client: KeplerOrganizations
        let lease: AgencyCredentialLease
        let email, displayName: String
        var expiry: Date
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
    // Deferred logout must not retain a bearer or delete a newer window's login.
    private struct LocalRecord {
        let id: UUID?
        init(_ value: AgencyStoredSession) { id = value.recordID }
    }
    private var activeRecord: LocalRecord?
    private var pendingLocalClear: LocalRecord?
    private var restoreJob: Task<Void, Never>?
    private var verificationJob: Task<Void, Never>?
    private let transport: any AgencyIdentityServing
    private let enabled: Bool
    let companyAccessAvailable: Bool
    private var personalCredential: AgencyIdentityTransport.Credentials?
    private var companyExpiryJob: Task<Void, Never>?
    let accessProof = AgencyWorkspaceProof()
    private var proofJob: Task<Void, Never>?
    private var proofJobID: UUID?
    private var checksSuspended = false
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
            let record = AgencyStoredSession(bearer: credentials.bearer, installationID: device.installationID,
                                             iumrahID: result.account.iumrahID, email: result.account.email, expiry: sessionExpiry)
            try persistence?.save(record)
            activeRecord = LocalRecord(record)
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
        schedulePersonalExpiry(account)
    }

    private func schedulePersonalExpiry(_ account: PersonalSession) {
        expiryJob?.cancel()
        expiryJob = Task { [weak self] in
            do {
                try await Task.sleep(until: account.monotonicDeadline, clock: .continuous)
                guard let self, self.personalSession?.id == account.id else { return }
                self.close(notice: "Время сеанса истекло. Войдите снова.")
            } catch {}
        }
    }

    // Cold start and foreground checks must enforce exactly the same identity.
    // Only a confirmed account mismatch or expiry is terminal. An unreadable
    // response cannot authenticate anyone, but is not evidence of revocation.
    private func checkedExpiry(_ reply: AgencyIdentityTransport.CurrentSession,
                               uid: String, email: String) throws -> Date {
        guard reply.ok, AgencyIdentityPolicy.validIdentityID(reply.account.iumrahID),
              AgencyIdentityPolicy.validEmail(reply.account.email),
              reply.account.displayName.utf16.count <= 240,
              !reply.account.displayName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let expiry = AgencyIdentityPolicy.serverDate(reply.expiresAt)
        else { throw AgencyIdentityTransport.Failure.unconfirmed }
        guard reply.account.iumrahID == uid,
              AgencyIdentityPolicy.matchesEmail(reply.account.email, expected: email), expiry > Date()
        else { throw AgencyIdentityTransport.Failure.login }
        return expiry
    }

    func restore() {
        guard let persistence, personalSession == nil, !busy, restoreJob == nil, restoreState != .ready else { return }
        if let pendingLocalClear {
            removeRecord(pendingLocalClear)
            return
        }
        restoreState = .checking
        generation = UUID()
        let key = generation
        restoreJob = Task { @MainActor in
            defer { if generation == key { restoreJob = nil } }
            var candidate: AgencyStoredSession?
            do {
                try Task.checkCancellation()
                guard generation == key else { return }
                guard let stored = try persistence.load() else { activeRecord = nil; restoreState = .ready; return }
                activeRecord = LocalRecord(stored)
                candidate = stored
                guard stored.expiry > Date() else { throw AgencyIdentityTransport.Failure.login }
                let device = try deviceProvider()
                guard device.installationID == stored.installationID else {
                    throw AgencyIdentityTransport.Failure.login
                }
                let credentials = AgencyIdentityTransport.Credentials(bearer: stored.bearer, device: device)
                let reply: AgencyIdentityTransport.CurrentSession = try await transport.send(.currentSession,
                    payload: [String: String](), credentials: credentials)
                try Task.checkCancellation()
                guard generation == key else { return }
                // A second window may have logged out or switched accounts while
                // the server was checking this proof. Never restore its old value.
                guard try persistence.load() == stored else { restoreState = .retry; return }
                let expiry = try checkedExpiry(reply, uid: stored.iumrahID, email: stored.email)
                guard stored.expiry > Date() else { throw AgencyIdentityTransport.Failure.login }
                let end = min(stored.expiry, expiry)
                if end < stored.expiry {
                    try persistence.save(.init(bearer: stored.bearer, installationID: stored.installationID,
                                               iumrahID: stored.iumrahID, email: stored.email, expiry: end, recordID: stored.recordID))
                }
                activate(reply.account, credentials: credentials, expiry: end)
            } catch AgencyIdentityTransport.Failure.login {
                guard generation == key, !Task.isCancelled else { return }
                guard let candidate, (try? persistence.load()) == candidate else { restoreState = .retry; return }
                removeRecord(LocalRecord(candidate))
                if restoreState == .ready { error = "Сеанс завершён. Войдите снова." }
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
            guard let current = personalSession, current.id == account.id, current.isCurrent() else { throw CancellationError() }
            return result
        } catch AgencyIdentityTransport.Failure.login {
            if personalSession?.id == account.id { rejectPersonalSession() }
            throw AgencyIdentityTransport.Failure.login
        } catch AgencyIdentityTransport.Failure.locked {
            if personalSession?.id == account.id { pauseForTemporaryLock() }
            throw AgencyIdentityTransport.Failure.locked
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
            try self.requireCurrentRecord()
            let reply: AgencyIdentityTransport.Elevation = try await self.transport.send(.access,
                payload: [String: String](), credentials: credentials)
            try Task.checkCancellation()
            guard self.generation == key, let current = self.personalSession, current.id == account.id,
                  current.isCurrent(), reply.ok,
                  AgencyIdentityPolicy.validIdentityID(reply.account.uid),
                  let end = AgencyIdentityPolicy.companySessionExpiry(until: reply.account.until_s, sessionExpiry: current.expiry)
            else { throw AgencyIdentityTransport.Failure.denied }
            try self.requireCurrentRecord()
            // uid is minted by /access, NOT the personal pilgrim ID or staff login.
            let lease = AgencyCredentialLease(credential: credentials, uid: reply.account.uid, expiry: end)
            lease.restrict(to: current.expiry, deadline: current.monotonicDeadline)
            let client = KeplerOrganizations(origin: KeplerEndpointPolicy.productionOrigin, uid: reply.account.uid,
                                             sessionID: UUID(), workspaceLogin: account.iumrahID,
                                             onAccessRejected: { [weak self] id, status in
                                                 self?.handleAccessRejection(sessionID: id, status: status)
                                             },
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

    // A scene's company lease owns its checks, even during full-screen scans.
    // The timer never depends on the selected tab, a pushed view or a sheet.
    func watchWorkspace(_ organization: KeplerOrganizations.Organization?, sessionID: UUID) {
        guard session?.client.sessionID == sessionID else { return }
        accessProof.select(organization, session: sessionID)
        scheduleWorkspaceCheck()
    }

    func challengeWorkspace(_ signal: AgencyMembershipAlert) {
        guard session?.client.sessionID == signal.sessionID else { return }
        accessProof.challenge(signal)
        scheduleWorkspaceCheck()
    }

    func suspendWorkspaceChecks() {
        guard !checksSuspended else { return }
        checksSuspended = true
        accessProof.suspend()
        scheduleWorkspaceCheck()
    }

    func resumeWorkspaceChecks() {
        checksSuspended = false
        scheduleWorkspaceCheck()
    }

    private func scheduleWorkspaceCheck() {
        let key = checksSuspended ? nil : accessProof.ticket
        guard key != proofJobID else { return }
        proofJob?.cancel()
        proofJob = nil
        proofJobID = key
        guard let ticket = key, let client = session?.client,
              client.sessionID == accessProof.sessionID else { return }
        proofJob = Task { @MainActor [weak self, accessProof] in
            while !Task.isCancelled, accessProof.ticket == ticket, self != nil {
                let delay = accessProof.delay()
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                guard !Task.isCancelled, accessProof.ticket == ticket,
                      self?.session?.client.sessionID == client.sessionID else { return }
                var directory: [KeplerOrganizations.Organization]?
                do {
                    try self?.requireCurrentRecord()
                    let fresh = try await client.organizations(policy: .accessProof)
                    guard !Task.isCancelled, accessProof.ticket == ticket else { return }
                    try self?.requireCurrentRecord()
                    directory = fresh
                } catch KeplerOrganizations.Fault.denied {
                    directory = []
                } catch is CancellationError {
                    guard !Task.isCancelled, accessProof.ticket == ticket else { return }
                    if accessProof.deferForMutation(ticket) { continue }
                } catch {}
                guard !Task.isCancelled, accessProof.ticket == ticket,
                      self?.session?.client.sessionID == client.sessionID else { return }
                let reason: String
                switch accessProof.finish(ticket, directory: directory) {
                case .superseded: return
                case .confirmed, .retry: continue
                case .removed: reason = "Доступ к компании закрыт. Ваш личный аккаунт остаётся активным."
                case .changed: reason = "Ваши полномочия изменились. Откройте Business заново."
                case .unavailable: reason = "Не удалось проверить доступ. Проверьте подключение и откройте Business снова."
                }
                // End only this company's lease. Existing personal credentials
                // and sessions on other devices are unaffected.
                accessProof.suspend()
                self?.closeCompany(notice: reason)
                return
            }
        }
    }

    func handleAccessRejection(sessionID: UUID, status: Int) {
        guard session?.client.sessionID == sessionID else { return }
        switch status {
        case 423: pauseForTemporaryLock()
        case 401:
            // Some deployments report a temporary lock as a company 401.
            // Only the account endpoint can establish personal revocation.
            closeCompany(notice: "Доступ к компании не подтверждён. Откройте её снова.")
            recheckPersonalSession()
        default: break
        }
    }

    func clearCompanyError() {
        guard !busy, personalSession != nil else { return }
        error = nil
    }

    func closeCompany(notice: String? = nil, needsRenewal: Bool = false) {
        if activeOperation == .companyAccess {
            generation = UUID()
            job?.cancel(); job = nil
            activeOperation = nil
            busy = false
        }
        companyNeedsRenewal = needsRenewal
        companyExpiryJob?.cancel(); companyExpiryJob = nil
        proofJob?.cancel()
        proofJob = nil
        proofJobID = nil
        let previous = session
        _ = previous?.lease.close()
        previous?.client.closeTransport()
        session = nil
        accessProof.clear()
        error = notice
    }

    private func run(_ kind: Operation, _ operation: @escaping @MainActor (UUID) async throws -> Void) {
        guard enabled, !busy, session == nil, restoreState == .ready, restoreJob == nil else { return }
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
            do {
                try Task.checkCancellation()
                guard generation == key else { return }
                try await operation(key)
            }
            catch {
                guard generation == key, !Task.isCancelled else { return }
                let message = (error as? AgencyIdentityTransport.Failure)?.localizedDescription
                    ?? "Не удалось подтвердить результат. Проверьте соединение."
                diagnostics.notice("Personal identity request failed")
                if kind == .companyAccess, let failure = error as? AgencyIdentityTransport.Failure {
                    switch failure {
                    case .locked: self.pauseForTemporaryLock(); return
                    case .login: self.recheckPersonalSession()
                    default: break
                    }
                }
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

    // All scenes share one Keychain item. Recheck ownership either side of a
    // suspended authority read, including when the network is offline. A failed
    // read throws without deleting a temporarily inaccessible credential.
    @discardableResult
    private func requireCurrentRecord() throws -> AgencyStoredSession? {
        guard let persistence else { return nil }
        guard let credentials = personalCredential, let activeRecord,
              let stored = try persistence.load(), stored.recordID == activeRecord.id,
              stored.bearer == credentials.bearer, stored.installationID == credentials.device.installationID else {
            endLocalSession(notice: nil, preserveCredential: true)
            throw CancellationError()
        }
        return stored
    }

    func recheckPersonalSession() {
        guard let persistence, let account = personalSession, verificationJob == nil else { return }
        verificationJob = Task { @MainActor in
            defer { if personalSession?.id == account.id { verificationJob = nil } }
            do {
                guard personalSession?.id == account.id, !Task.isCancelled else { return }
                try requireCurrentRecord()
                let reply: AgencyIdentityTransport.CurrentSession = try await sessionRequest(.currentSession, payload: [String: String]())
                guard var current = personalSession, current.id == account.id, let credentials = personalCredential,
                      let stored = try requireCurrentRecord() else { return }
                let verified = try checkedExpiry(reply, uid: current.iumrahID, email: current.email)
                let expiry = min(verified, stored.expiry)
                guard expiry > Date() else { throw AgencyIdentityTransport.Failure.login }
                guard expiry < current.expiry else { return }

                // A shorter server deadline must not reopen the company,
                // replace the navigation stack, or grant more monotonic time.
                current.expiry = expiry
                current.monotonicDeadline = min(current.monotonicDeadline,
                    ContinuousClock.now.advanced(by: .seconds(max(0, expiry.timeIntervalSinceNow))))
                session?.lease.restrict(to: expiry, deadline: current.monotonicDeadline)
                if let company = session, expiry < company.expiry { session?.expiry = expiry }
                personalSession = current
                schedulePersonalExpiry(current)
                if expiry < stored.expiry {
                    try persistence.save(.init(bearer: credentials.bearer, installationID: credentials.device.installationID,
                                               iumrahID: current.iumrahID, email: current.email, expiry: expiry, recordID: stored.recordID))
                }
            } catch AgencyIdentityTransport.Failure.login {
                if personalSession?.id == account.id { rejectPersonalSession() }
            } catch AgencyIdentityTransport.Failure.unconfirmed {
                if personalSession?.id == account.id {
                    endLocalSession(notice: AgencyIdentityTransport.Failure.unconfirmed.localizedDescription, preserveCredential: true)
                }
            } catch { /* a temporary network or service error does not sign out */ }
        }
    }

    // This is a local privacy boundary. No server logout is sent for a
    // temporary lock, a remote revocation or an unexpected account identity.
    private func endLocalSession(notice: String?, preserveCredential: Bool = false) {
        generation = UUID()
        restoreJob?.cancel(); restoreJob = nil
        verificationJob?.cancel(); verificationJob = nil
        job?.cancel(); job = nil
        activeOperation = nil
        expiryJob?.cancel(); expiryJob = nil
        closeCompany()
        let record = activeRecord
        personalCredential = nil
        if personalSession != nil { diagnostics.notice("Personal session closed") }
        personalSession = nil; challenge = nil; challengeEmail = nil; busy = false; error = notice; registrationCompleted = false; recoveryCompleted = false
        guard persistence != nil else { restoreState = .ready; return }
        guard !preserveCredential, let record else { restoreState = .retry; return }
        removeRecord(record)
    }

    private func removeRecord(_ record: LocalRecord) {
        guard let persistence else { return }
        do {
            let latest = try persistence.load()
            pendingLocalClear = nil
            if let latest {
                guard latest.recordID == record.id else { restoreState = .retry; return }
                try persistence.clear()
            }
            activeRecord = nil
            restoreState = .ready
        } catch {
            pendingLocalClear = record
            restoreState = .retry
        }
    }

    private func pauseForTemporaryLock() {
        endLocalSession(notice: AgencyIdentityTransport.Failure.locked.localizedDescription, preserveCredential: true)
    }

    private func rejectPersonalSession() {
        endLocalSession(notice: "Сеанс завершён. Войдите снова.")
    }

    func close(notice: String? = nil) {
        if let pendingLocalClear {
            removeRecord(pendingLocalClear)
            return
        }
        var credentials = personalCredential
        if credentials == nil, let persistence {
            // A second tap on a stale window must not sign out the account that
            // replaced it. Only a fresh restore can select a different record.
            do {
                if let stored = try persistence.load() {
                    if let activeRecord, activeRecord.id != stored.recordID {
                        restoreState = .retry
                        return
                    }
                    activeRecord = LocalRecord(stored)
                    if let device = try? deviceProvider(), stored.installationID == device.installationID {
                        credentials = .init(bearer: stored.bearer, device: device)
                    }
                } else {
                    endLocalSession(notice: notice, preserveCredential: true)
                    activeRecord = nil
                    restoreState = .ready
                    return
                }
            } catch {
                endLocalSession(notice: notice)
                return
            }
        }
        endLocalSession(notice: notice)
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
