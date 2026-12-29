import Foundation
import XCTest
@testable import iumrahBusiness

@MainActor private final class MasterSessionPersistence: AgencySessionPersisting {
    var stored: AgencyStoredSession? = .init(bearer: String(repeating: "x", count: 43),
        installationID: "installation-01234567890", iumrahID: "personal-001",
        email: "user@example.invalid", expiry: Date().addingTimeInterval(600))
    var failClear = false
    var failLoad = false
    func load() throws -> AgencyStoredSession? {
        if failLoad { throw AgencyIdentityTransport.Failure.unavailable }
        return stored
    }
    func save(_ value: AgencyStoredSession) throws { stored = value }
    func clear() throws {
        if failClear { throw AgencyIdentityTransport.Failure.unavailable }
        stored = nil
    }
}

private actor MasterSessionServer: AgencyIdentityServing {
    enum State { case available, locked, revoked, wrongAccount, expired, shortened, offline, denied, delayed }
    private var state: State = .available
    private var sessionRequests = 0
    private var logouts = 0
    private var pending: CheckedContinuation<Void, Never>?
    func set(_ state: State) { self.state = state }
    func counts() -> (Int, Int) { (sessionRequests, logouts) }
    func waiting() -> Bool { pending != nil }
    func complete() { pending?.resume(); pending = nil }

    func send<T: Decodable & Sendable, Payload: Encodable & Sendable>(
        _ route: AgencyIdentityTransport.Route, payload: Payload,
        credentials: AgencyIdentityTransport.Credentials?
    ) async throws -> T {
        guard credentials != nil else { throw AgencyIdentityTransport.Failure.invalid }
        let reply: [String: Any]
        switch route {
        case .access:
            if state == .denied { throw AgencyIdentityTransport.Failure.denied }
            if state == .delayed { await withCheckedContinuation { pending = $0 } }
            reply = ["ok": true, "account": ["uid": "biz-user", "until_s": Int(Date().timeIntervalSince1970) + 450]]
        case .currentSession:
            sessionRequests += 1
            switch state {
            case .revoked: throw AgencyIdentityTransport.Failure.login
            case .locked: throw AgencyIdentityTransport.Failure.locked
            case .offline: throw AgencyIdentityTransport.Failure.unavailable
            case .delayed:
                await withCheckedContinuation { pending = $0 }
                if state == .revoked { throw AgencyIdentityTransport.Failure.login }
            default: break
            }
            let delay: TimeInterval = state == .expired ? -30 : (state == .shortened ? 120 : 900)
            reply = ["ok": true, "account": ["iumrahID": state == .wrongAccount ? "other-002" : "personal-001",
                      "email": "user@example.invalid", "displayName": "Sample"],
                     "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(delay))]
        default: throw AgencyIdentityTransport.Failure.invalid
        }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: reply))
    }
    func logout(_ credentials: AgencyIdentityTransport.Credentials) async -> Bool {
        logouts += 1
        return true
    }
}

final class Master01SessionsTests: XCTestCase {
    @MainActor private func make(_ disk: MasterSessionPersistence, _ server: MasterSessionServer,
                                 installation: String = "installation-01234567890") -> AgencyIdentityStore {
        AgencyIdentityStore(testTransport: server, deviceProvider: {
            .init(installationID: installation, secret: String(repeating: "d", count: 43),
                  name: "Phone", model: "Phone", platform: "ios", osVersion: "17", appVersion: "1", locale: "ru")
        }, persistence: disk)
    }

    @MainActor private func waitFor(_ predicate: @MainActor () async -> Bool,
                                    file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if await predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for session transition", file: file, line: line)
    }

    @MainActor private func signedIn(_ disk: MasterSessionPersistence, _ server: MasterSessionServer) async -> AgencyIdentityStore {
        let store = make(disk, server)
        store.restore()
        await waitFor { store.personalSession != nil }
        store.authorizeCompany()
        await waitFor { store.session != nil && !store.busy }
        return store
    }

    @MainActor func testTemporaryLockClosesLeasesButKeepsProofForRetry() async throws {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = await signedIn(disk, server)
        let old = try XCTUnwrap(store.session)
        await server.set(.locked)
        store.validateForegroundSession()
        await waitFor { store.restoreState == .retry }
        XCTAssertNil(store.personalSession)
        XCTAssertNil(store.session)
        XCTAssertFalse(old.lease.isCurrent())
        XCTAssertNotNil(disk.stored)
        let (_, logouts) = await server.counts()
        XCTAssertEqual(logouts, 0)
        await server.set(.available)
        store.restore()
        await waitFor { store.personalSession != nil }
        store.authorizeCompany()
        await waitFor { store.session != nil && !store.busy }
        let next = try XCTUnwrap(store.session)
        store.handleAccessRejection(sessionID: old.client.sessionID, status: 401)
        store.handleAccessRejection(sessionID: old.client.sessionID, status: 423)
        XCTAssertEqual(store.session?.client.sessionID, next.client.sessionID)
        store.handleAccessRejection(sessionID: next.client.sessionID, status: 423)
        XCTAssertNil(store.session)
        XCTAssertNil(store.personalSession)
        XCTAssertEqual(store.restoreState, .retry)
        XCTAssertNotNil(disk.stored)
    }

    @MainActor func testCompany401CanMeanTemporaryLock() async throws {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = await signedIn(disk, server)
        let sid = try XCTUnwrap(store.session?.client.sessionID)
        await server.set(.locked)
        store.handleAccessRejection(sessionID: sid, status: 401)
        await waitFor { store.restoreState == .retry }
        XCTAssertNotNil(disk.stored)
        XCTAssertNil(store.session)
        XCTAssertNil(store.personalSession)
    }

    @MainActor func testShorterDeadlinePersistsWithoutResettingWorkspace() async throws {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = await signedIn(disk, server)
        let oldID = store.personalSession?.id
        let clientID = store.session?.client.sessionID
        await server.set(.shortened)
        store.recheckPersonalSession()
        await waitFor { (store.personalSession?.expiry.timeIntervalSinceNow ?? 500) <= 120 }
        let account = try XCTUnwrap(store.personalSession)
        XCTAssertEqual(account.id, oldID)
        XCTAssertEqual(store.session?.client.sessionID, clientID)
        XCTAssertEqual(store.session?.expiry, account.expiry)
        XCTAssertEqual(disk.stored?.expiry, account.expiry)
        XCTAssertFalse(try XCTUnwrap(store.session).lease.isCurrent(now: account.expiry))
        await server.set(.available)
        let restarted = make(disk, server)
        restarted.restore()
        await waitFor { restarted.personalSession != nil }
        XCTAssertEqual(restarted.personalSession?.expiry, account.expiry)
    }

    @MainActor func testInvalidPersonalProofOnRestoreOrResumeNeverAuthorizesAnotherAccount() async {
        for state in [MasterSessionServer.State.revoked, .wrongAccount, .expired] {
            for resumed in [true, false] {
                let server = MasterSessionServer()
                let disk = MasterSessionPersistence()
                let store = resumed ? await signedIn(disk, server) : make(disk, server)
                await server.set(state)
                if resumed { store.validateForegroundSession() } else { store.restore() }
                await waitFor { disk.stored == nil }
                XCTAssertNil(store.personalSession)
                XCTAssertNil(store.session)
                XCTAssertEqual(store.restoreState, .ready)
                let (_, logouts) = await server.counts()
                XCTAssertEqual(logouts, 0)
            }
        }
    }

    @MainActor func testCloseDuringCompanyAuthorizationDiscardsLateAccess() async {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = make(disk, server)
        store.restore()
        await waitFor { store.personalSession != nil }
        await server.set(.delayed)
        store.authorizeCompany()
        await waitFor { await server.waiting() }
        store.closeCompany()
        XCTAssertFalse(store.busy)
        await server.complete()
        await server.set(.denied)
        store.authorizeCompany()
        await waitFor { !store.busy }
        XCTAssertNil(store.session)
        XCTAssertNotNil(store.personalSession)
        let (calls, _) = await server.counts()
        XCTAssertEqual(calls, 1)
    }

    @MainActor func testSingleFlightAndFailedLocalClearCannotRestoreAfterLogout() async {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = await signedIn(disk, server)
        await server.set(.delayed)
        for _ in 0..<10 { store.recheckPersonalSession() }
        await waitFor { await server.waiting() }
        let (calls, _) = await server.counts()
        XCTAssertEqual(calls, 2)
        disk.failClear = true
        store.close()
        await server.complete()
        store.restore()
        XCTAssertEqual(store.restoreState, .retry)
        XCTAssertNil(store.personalSession)
        disk.failClear = false
        store.restore()
        XCTAssertEqual(store.restoreState, .ready)
        XCTAssertNil(disk.stored)
        let (finalCalls, _) = await server.counts()
        XCTAssertEqual(finalCalls, 2)
    }

    @MainActor func testSwitchedLoginDuringElevationCannotOpenPreviousCompany() async throws {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = make(disk, server)
        store.restore()
        await waitFor { store.personalSession != nil }
        await server.set(.delayed)
        store.authorizeCompany()
        await waitFor { await server.waiting() }
        let replacement = try XCTUnwrap(MasterSessionPersistence().stored)
        disk.stored = replacement
        await server.complete()
        await waitFor { !store.busy }
        XCTAssertNil(store.session)
        XCTAssertNil(store.personalSession)
        XCTAssertEqual(store.restoreState, .retry)
        store.close()
        XCTAssertEqual(store.restoreState, .retry)
        XCTAssertEqual(disk.stored, replacement)
    }

    @MainActor func testDelayedClearCannotDeleteAnotherWindowsFreshLogin() async throws {
        for blockedRead in [false, true] {
            let server = MasterSessionServer()
            let disk = MasterSessionPersistence()
            let store = await signedIn(disk, server)
            disk.failLoad = blockedRead
            disk.failClear = !blockedRead
            store.close()
            XCTAssertNil(store.personalSession)
            XCTAssertNil(store.session)
            XCTAssertEqual(store.restoreState, .retry)
            let replacement = try XCTUnwrap(MasterSessionPersistence().stored)
            disk.stored = replacement
            disk.failLoad = false
            disk.failClear = false
            store.restore()
            XCTAssertEqual(disk.stored, replacement)
            XCTAssertEqual(store.restoreState, .retry)
            store.restore()
            await waitFor { store.personalSession != nil }
            XCTAssertEqual(disk.stored, replacement)
        }
    }

    @MainActor func testLocalLogoutWinsBeforeOfflineForegroundCheck() async throws {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = await signedIn(disk, server)
        let company = try XCTUnwrap(store.session)
        await server.set(.offline)
        disk.stored = nil
        store.validateForegroundSession()
        await waitFor { store.restoreState == .retry }
        XCTAssertFalse(company.lease.isCurrent())
        XCTAssertNil(store.personalSession)
        let (calls, logouts) = await server.counts()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(logouts, 0)
    }

    @MainActor func testLegacyVaultRecordSurvivesShortenedExpiryThenSignsOut() async throws {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        disk.stored?.recordID = nil
        let encoded = try JSONEncoder().encode(XCTUnwrap(disk.stored))
        disk.stored = try JSONDecoder().decode(AgencyStoredSession.self, from: encoded)
        XCTAssertNil(disk.stored?.recordID)
        let store = await signedIn(disk, server)
        await server.set(.shortened)
        store.recheckPersonalSession()
        await waitFor { (disk.stored?.expiry.timeIntervalSinceNow ?? 500) <= 120 }
        XCTAssertNil(disk.stored?.recordID)
        store.close()
        XCTAssertNil(disk.stored)
    }

    func testServerFailureDoesNotSignalRevocationOrLock() throws {
        for status in [500, 502, 503, 504] {
            do {
                _ = try AgencyIdentityTransport.decode(AgencyIdentityTransport.CurrentSession.self,
                                                       data: Data(), status: status)
                XCTFail("Server failure unexpectedly authenticated a user")
            } catch AgencyIdentityTransport.Failure.unavailable {}
        }
    }

    @MainActor func testOfflineRecheckKeepsCurrentSessionAndRecovers() async {
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = await signedIn(disk, server)
        let account = store.personalSession?.id
        let workspace = store.session?.client.sessionID
        let proof = disk.stored
        await server.set(.offline)
        store.validateForegroundSession()
        await waitFor { await server.counts().0 == 2 }
        await server.set(.shortened)
        await waitFor {
            if disk.stored != proof { return true }
            store.recheckPersonalSession()
            return false
        }
        XCTAssertEqual(store.personalSession?.id, account)
        XCTAssertEqual(store.session?.client.sessionID, workspace)
        XCTAssertEqual(disk.stored?.bearer, proof?.bearer)
        XCTAssertEqual(store.restoreState, .ready)
    }

    @MainActor func testOtherWindowLogoutOrSwitchDuringVerificationWins() async {
        for resumed in [false, true] {
            for response in [MasterSessionServer.State.shortened, .revoked] {
                let server = MasterSessionServer()
                let disk = MasterSessionPersistence()
                let store = resumed ? await signedIn(disk, server) : make(disk, server)
                await server.set(.delayed)
                if resumed { store.recheckPersonalSession() } else { store.restore() }
                await waitFor { await server.waiting() }
                let replacement = AgencyStoredSession(bearer: String(repeating: "y", count: 43),
                    installationID: "installation-01234567890", iumrahID: "other-002",
                    email: "other@example.invalid", expiry: Date().addingTimeInterval(900))
                disk.stored = response == .shortened ? nil : replacement
                let latest = disk.stored
                await server.set(response)
                await server.complete()
                await waitFor { store.restoreState == .retry }
                XCTAssertNil(store.personalSession)
                XCTAssertNil(store.session)
                XCTAssertEqual(disk.stored, latest)
            }
        }
    }

    @MainActor func testReinstallationAndInaccessibleMarkerAreDifferent() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(try AgencyPersonalSessionVault.hasCurrentInstallation(at: file))
        try Data([1]).write(to: file)
        XCTAssertTrue(try AgencyPersonalSessionVault.hasCurrentInstallation(at: file))
        try Data([0]).write(to: file)
        XCTAssertFalse(try AgencyPersonalSessionVault.hasCurrentInstallation(at: file))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertThrowsError(try AgencyPersonalSessionVault.hasCurrentInstallation(at: file))
        let server = MasterSessionServer()
        let disk = MasterSessionPersistence()
        let store = make(disk, server, installation: "new-installation-01234567890")
        store.restore()
        await waitFor { store.restoreState == .ready }
        XCTAssertNil(store.personalSession)
        XCTAssertNil(disk.stored)
        let (calls, _) = await server.counts()
        XCTAssertEqual(calls, 0)
    }
}
