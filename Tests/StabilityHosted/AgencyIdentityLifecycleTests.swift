import Foundation
import XCTest
@testable import iumrahBusiness

/// Only the Debug test host can inject this server; no network or real accounts.
private actor IdentityFixture: AgencyIdentityServing {
    enum Mode: Sendable, Equatable { case success, denied, wrongAccount, expired, slowLogin, restoreOffline, restoreRevoked }
    private let mode: Mode
    private var routes = [AgencyIdentityTransport.Route]()
    private var revocations = 0
    init(_ mode: Mode = .success) { self.mode = mode }

    func send<T: Decodable & Sendable, Payload: Encodable & Sendable>(_ route: AgencyIdentityTransport.Route, payload: Payload,
                                               credentials: AgencyIdentityTransport.Credentials?) async throws -> T {
        routes.append(route)
        let encoded = try JSONEncoder().encode(payload)
        let values = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
        let date = ISO8601DateFormatter()
        let deadline = date.string(from: Date().addingTimeInterval(600))
        let bearer = String(repeating: "s", count: 43)
        let json: [String: Any]
        switch route {
        case .login, .registerConfirm:
            guard credentials == nil, values["password"] as? String == "TestPassword123" else {
                throw AgencyIdentityTransport.Failure.invalid
            }
            if route == .registerConfirm {
                guard values["challengeID"] as? String == "challenge-1", values["code"] as? String == "123456" else {
                    throw AgencyIdentityTransport.Failure.invalid
                }
            }
            if mode == .slowLogin { try? await Task.sleep(for: .seconds(2)) }
            json = ["ok": true, "account": ["iumrahID": "personal-001", "displayName": "Test User",
                     "email": mode == .wrongAccount ? "other@example.com" : "test@example.com"],
                    "session": ["token": bearer, "expiresAt": mode == .expired
                                ? date.string(from: Date().addingTimeInterval(-1)) : deadline]]
        case .registerStart, .recoveryStart:
            guard credentials == nil, values["email"] as? String == "test@example.com" else {
                throw AgencyIdentityTransport.Failure.invalid
            }
            json = ["ok": true, "challengeID": "challenge-1", "expiresAt": deadline]
        case .recoveryConfirm:
            guard credentials == nil, values["challengeID"] as? String == "challenge-1",
                  values["code"] as? String == "123456", values["newPassword"] as? String == "TestPassword123" else {
                throw AgencyIdentityTransport.Failure.invalid
            }
            json = ["ok": true]
        case .access:
            guard credentials?.bearer == bearer, values.isEmpty else {
                throw AgencyIdentityTransport.Failure.invalid
            }
            if mode == .denied { throw AgencyIdentityTransport.Failure.denied }
            json = ["ok": true, "account": ["uid": "server-uid-001", "until_s": Int(Date().timeIntervalSince1970) + 500]]
        case .currentSession:
            guard credentials?.bearer == bearer else { throw AgencyIdentityTransport.Failure.login }
            if mode == .restoreOffline { throw AgencyIdentityTransport.Failure.unavailable }
            if mode == .restoreRevoked { throw AgencyIdentityTransport.Failure.login }
            json = ["ok": true, "account": ["iumrahID": "personal-001", "displayName": "Test User", "email": "test@example.com"], "expiresAt": deadline]
        case .sessions, .revokeSession, .revokeOthers:
            throw AgencyIdentityTransport.Failure.unavailable
        case .logout: json = ["ok": true]
        }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: json))
    }
    func logout(_ credentials: AgencyIdentityTransport.Credentials) async -> Bool {
        revocations += 1
        return true
    }
    func calls() -> [AgencyIdentityTransport.Route] { routes }
    func logoutCount() -> Int { revocations }
}

@MainActor private final class MemoryPersonalSession: AgencySessionPersisting {
    var value: AgencyStoredSession?
    func load() throws -> AgencyStoredSession? { value }
    func save(_ value: AgencyStoredSession) throws { self.value = value }
    func clear() throws { value = nil }
}

final class AgencyIdentityLifecycleTests: XCTestCase {
    @MainActor private func store(_ fixture: IdentityFixture, companyEnabled: Bool = true, persistence: (any AgencySessionPersisting)? = nil) -> AgencyIdentityStore {
        AgencyIdentityStore(testTransport: fixture, deviceProvider: {
            .init(installationID: "installation-01234567890", secret: String(repeating: "d", count: 43),
                  name: "Fixture", model: "Fixture", platform: "ios", osVersion: "27.3",
                  appVersion: "1.0", locale: "ru")
        }, companyEnabled: companyEnabled, persistence: persistence)
    }
    @MainActor private func until(_ predicate: @escaping @MainActor () -> Bool,
                                  file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<150 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out awaiting state transition", file: file, line: line)
    }
    @MainActor private func waitRevocation(_ fixture: IdentityFixture) async {
        for _ in 0..<150 {
            if await fixture.logoutCount() > 0 { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Token was not revoked")
    }

    @MainActor func testRecoveryVerifiesCodeThenSignsIn() async {
        let fixture = IdentityFixture()
        let identity = store(fixture)
        identity.startRecovery(email: "test@example.com")
        await until { !identity.busy }
        XCTAssertNotNil(identity.challenge)
        identity.confirmRecovery(email: "test@example.com", code: "123456", password: "TestPassword123")
        await until { !identity.busy }
        XCTAssertNotNil(identity.personalSession)
        XCTAssertNil(identity.challenge)
        let calls = await fixture.calls()
        XCTAssertEqual(calls, [.recoveryStart, .recoveryConfirm, .login])
    }

    @MainActor func testLoginUsesServerIdentityThenRevokesLease() async throws {
        let fixture = IdentityFixture()
        let identity = store(fixture)
        identity.login(email: "test@example.com", password: "TestPassword123")
        await until { !identity.busy }
        XCTAssertNotNil(identity.personalSession)
        XCTAssertNil(identity.session)
        let personalCalls = await fixture.calls()
        XCTAssertEqual(personalCalls, [.login])
        identity.authorizeCompany()
        await until { !identity.busy }
        let session = try XCTUnwrap(identity.session)
        let credential = try await session.client.identity()
        XCTAssertEqual(credential.uid, "server-uid-001")
        XCTAssertEqual(session.client.workspaceLogin, "personal-001")
        let calls = await fixture.calls()
        XCTAssertEqual(calls, [.login, .access])
        identity.close()
        XCTAssertNil(identity.session)
        do { _ = try await session.client.identity(); XCTFail("Closed lease still exposed credentials") } catch {}
        await waitRevocation(fixture)
    }

    @MainActor func testAccountMismatchDeniedAndExpiredFailClosed() async {
        for mode in [IdentityFixture.Mode.wrongAccount, .expired] {
            let fixture = IdentityFixture(mode)
            let identity = store(fixture)
            identity.login(email: "test@example.com", password: "TestPassword123")
            await until { !identity.busy }
            XCTAssertNil(identity.session)
            XCTAssertNil(identity.personalSession)
            XCTAssertNotNil(identity.error)
            await waitRevocation(fixture)
        }
    }

    @MainActor func testDoubleLoginAndBackgroundCancellationCannotOpenWorkspace() async {
        let fixture = IdentityFixture(.slowLogin)
        let identity = store(fixture)
        identity.login(email: "test@example.com", password: "TestPassword123")
        identity.login(email: "test@example.com", password: "TestPassword123")
        for _ in 0..<150 {
            if !(await fixture.calls()).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        identity.suspendInteractiveAuthentication()
        XCTAssertFalse(identity.busy)
        await waitRevocation(fixture)
        XCTAssertNil(identity.session)
        XCTAssertNil(identity.personalSession)
        let calls = await fixture.calls()
        XCTAssertEqual(calls, [.login])
    }

    @MainActor func testRegistrationOTPAndForegroundExpiry() async throws {
        let fixture = IdentityFixture()
        let identity = store(fixture)
        identity.startRegistration(email: "test@example.com")
        await until { !identity.busy }
        XCTAssertEqual(identity.challenge?.challengeID, "challenge-1")
        identity.confirmRegistration(email: "test@example.com", code: "000", first: "Test", last: "User", password: "TestPassword123")
        XCTAssertFalse(identity.busy)
        identity.confirmRegistration(email: "test@example.com", code: "123456", first: "Test", last: "User", password: "TestPassword123")
        await until { !identity.busy }
        XCTAssertTrue(identity.registrationCompleted)
        XCTAssertNil(identity.challenge)
        let account = try XCTUnwrap(identity.personalSession)
        XCTAssertNil(identity.session)
        let calls = await fixture.calls()
        XCTAssertEqual(calls, [.registerStart, .registerConfirm])
        identity.validateForegroundSession(now: account.expiry.addingTimeInterval(1))
        XCTAssertNil(identity.personalSession)
        XCTAssertNil(identity.session)
        await waitRevocation(fixture)
    }

    @MainActor func testCompanyUnavailableDoesNotBlockRegistrationOrRevokePersonalLogin() async throws {
        let fixture = IdentityFixture()
        let identity = store(fixture, companyEnabled: false)
        identity.startRegistration(email: "test@example.com")
        await until { !identity.busy }
        identity.confirmRegistration(email: "test@example.com", code: "123456", first: "Test", last: "User", password: "TestPassword123")
        await until { !identity.busy }
        let account = try XCTUnwrap(identity.personalSession)
        identity.authorizeCompany()
        XCTAssertEqual(identity.personalSession?.id, account.id)
        XCTAssertNil(identity.session)
        let calls = await fixture.calls()
        XCTAssertEqual(calls, [.registerStart, .registerConfirm])
        let revocations = await fixture.logoutCount()
        XCTAssertEqual(revocations, 0)
        identity.close()
        await waitRevocation(fixture)
    }

    @MainActor func testDeniedCompanyAccessKeepsPersonalSession() async throws {
        let fixture = IdentityFixture(.denied)
        let identity = store(fixture)
        identity.login(email: "test@example.com", password: "TestPassword123")
        await until { !identity.busy }
        let account = try XCTUnwrap(identity.personalSession)
        identity.authorizeCompany()
        await until { !identity.busy }
        XCTAssertNotNil(identity.error)
        XCTAssertEqual(identity.personalSession?.id, account.id)
        XCTAssertNil(identity.session)
        let revocations = await fixture.logoutCount()
        XCTAssertEqual(revocations, 0)
        identity.close()
        await waitRevocation(fixture)
    }

    @MainActor func testCompanyExpiryLeavesPersonalSession() async throws {
        let fixture = IdentityFixture()
        let identity = store(fixture)
        identity.login(email: "test@example.com", password: "TestPassword123")
        await until { !identity.busy }
        let account = try XCTUnwrap(identity.personalSession)
        identity.authorizeCompany()
        await until { !identity.busy }
        let company = try XCTUnwrap(identity.session)
        identity.validateForegroundSession(now: company.expiry.addingTimeInterval(1))
        XCTAssertNil(identity.session)
        XCTAssertTrue(identity.companyNeedsRenewal)
        XCTAssertEqual(identity.personalSession?.id, account.id)
        do { _ = try await company.client.identity(); XCTFail("Expired lease remained active") } catch {}
        identity.authorizeCompany()
        await until { !identity.busy }
        let renewed = try XCTUnwrap(identity.session)
        XCTAssertNotEqual(renewed.client.sessionID, company.client.sessionID)
        XCTAssertFalse(identity.companyNeedsRenewal)
        XCTAssertEqual(identity.personalSession?.id, account.id)
        identity.closeCompany()
        XCTAssertFalse(identity.companyNeedsRenewal)
        XCTAssertEqual(identity.personalSession?.id, account.id)
        identity.close()
        await waitRevocation(fixture)
    }

    @MainActor func testCompanyCommandIsAccountScopedAndCannotBeReplaced() throws {
        let uid = "test-" + UUID().uuidString
        let other = "test-" + UUID().uuidString
        let value = KeplerOrganizations.Creation(name: "Test agency", slug: "test-agency", requestID: UUID())
        let replacement = KeplerOrganizations.Creation(name: value.name, slug: value.slug, requestID: UUID())
        defer { try? AgencyCreationJournal.resolve(value, uid: uid) }
        XCTAssertNotEqual(try AgencyCreationJournal.accountKey(uid: uid), try AgencyCreationJournal.accountKey(uid: other))
        XCTAssertNil(try AgencyCreationJournal.load(uid: uid))
        try AgencyCreationJournal.save(value, uid: uid)
        try AgencyCreationJournal.save(value, uid: uid)
        XCTAssertEqual(try AgencyCreationJournal.load(uid: uid), value)
        XCTAssertNil(try AgencyCreationJournal.load(uid: other))
        XCTAssertThrowsError(try AgencyCreationJournal.save(replacement, uid: uid))
        XCTAssertThrowsError(try AgencyCreationJournal.resolve(replacement, uid: uid))
        try AgencyCreationJournal.resolve(value, uid: uid)
        XCTAssertNil(try AgencyCreationJournal.load(uid: uid))
    }

    @MainActor func testRestartRestoresWithoutPasswordAndLogoutClears() async {
        let disk = MemoryPersonalSession()
        let server = IdentityFixture()
        let first = store(server, persistence: disk)
        first.restore()
        await until { first.restoreState == .ready }
        first.login(email: "test@example.com", password: "TestPassword123")
        await until { first.personalSession != nil && !first.busy }
        XCTAssertNotNil(disk.value)
        let restarted = store(server, persistence: disk)
        restarted.restore()
        await until { restarted.personalSession != nil }
        let calls = await server.calls()
        XCTAssertEqual(calls.filter { $0 == .login }.count, 1)
        XCTAssertTrue(calls.contains(.currentSession))
        restarted.close()
        XCTAssertNil(disk.value)
        XCTAssertNil(restarted.personalSession)
    }

    @MainActor func testOfflinePreservesCredentialAndRevocationClears() async {
        let disk = MemoryPersonalSession()
        disk.value = .init(bearer: String(repeating: "s", count: 43),
                           installationID: "installation-01234567890", iumrahID: "personal-001",
                           email: "test@example.com", expiry: Date().addingTimeInterval(600))
        let offline = store(IdentityFixture(.restoreOffline), persistence: disk)
        offline.restore()
        await until { offline.restoreState == .retry }
        XCTAssertNotNil(disk.value)
        XCTAssertNil(offline.personalSession)
        let revoked = store(IdentityFixture(.restoreRevoked), persistence: disk)
        revoked.restore()
        await until { revoked.restoreState == .ready }
        XCTAssertNil(disk.value)
        XCTAssertNil(revoked.personalSession)
    }
}
