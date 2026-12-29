import Foundation
import XCTest
@testable import iumrahBusiness

final class Master11WorkspaceTests: XCTestCase {
    private func membership(_ id: String = "org", role: KeplerOrganizations.Role = .operatorRole,
                            witness: String = "first", version: Int = 1) -> KeplerOrganizations.Organization {
        .init(id: id, name: "Company", slug: "company", legal: "verified", role: role,
              version: version, domainRoot: .uz, workspaceReady: 1, membershipWitness: witness)
    }

    @MainActor func testOldAnswerCannotExposeResumedWindowOrReopenedCompany() async throws {
        let check = AgencyWorkspaceProof()
        let session = UUID()
        check.select(membership(), session: session, now: 0)
        let initial = try XCTUnwrap(check.ticket)
        check.suspend()
        XCTAssertTrue(check.mustConfirm)
        XCTAssertEqual(check.delay(now: 1), 0)
        let resumed = try XCTUnwrap(check.ticket)
        XCTAssertEqual(check.finish(initial, directory: [membership()], now: 1), .superseded)
        check.select(membership(version: 2), session: session, now: 2)
        XCTAssertTrue(check.mustConfirm)
        XCTAssertEqual(check.ticket, resumed)
        XCTAssertEqual(check.finish(resumed, directory: [membership()], now: 3), .confirmed)
        XCTAssertFalse(check.mustConfirm)
        check.select(nil, session: session)
        check.select(membership(), session: session, now: 4)
        XCTAssertEqual(check.finish(resumed, directory: [], now: 5), .superseded)
        XCTAssertEqual(check.delay(now: 5), 59)
    }

    @MainActor func testDirectoryWriteRetriesStayCoveredAndHaveAnAbsoluteDeadline() async throws {
        let proof = AgencyWorkspaceProof()
        proof.select(membership(), session: UUID(), now: 0)
        let old = try XCTUnwrap(proof.ticket)
        XCTAssertTrue(proof.deferForMutation(old, now: 119))
        XCTAssertTrue(proof.deferForMutation(old, now: 119.5))
        XCTAssertEqual(proof.delay(now: 119.5), 0.5)
        XCTAssertFalse(proof.deferForMutation(old, now: 120))
        XCTAssertEqual(proof.finish(old, directory: nil, now: 120), .unavailable)
        proof.suspend()
        let resumed = try XCTUnwrap(proof.ticket)
        XCTAssertFalse(proof.deferForMutation(old, now: 400))
        XCTAssertTrue(proof.deferForMutation(resumed, now: 400))
        XCTAssertEqual(proof.delay(now: 400), 0.5)
        XCTAssertTrue(proof.deferForMutation(resumed, now: 400.5))
        XCTAssertEqual(proof.delay(now: 400.5), 1)
        XCTAssertTrue(proof.mustConfirm)
        XCTAssertFalse(proof.deferForMutation(resumed, now: 408))
        XCTAssertEqual(proof.finish(resumed, directory: nil, now: 408), .unavailable)
        XCTAssertTrue(proof.mustConfirm)
        proof.suspend()
        let fresh = try XCTUnwrap(proof.ticket)
        XCTAssertTrue(proof.deferForMutation(fresh, now: 500))
        XCTAssertEqual(proof.finish(fresh, directory: [membership()], now: 502), .confirmed)
        XCTAssertFalse(proof.mustConfirm)
        XCTAssertEqual(proof.delay(now: 502), 60)
    }

    @MainActor func testPermissionChangesAndRehireInvalidateAnOpenEditor() async throws {
        let check = AgencyWorkspaceProof()
        check.select(membership(), session: UUID())
        let key = try XCTUnwrap(check.ticket)
        XCTAssertEqual(check.finish(key, directory: [membership(version: 2)]), .confirmed)
        XCTAssertEqual(check.finish(key, directory: [membership("other")]), .removed)
        XCTAssertEqual(check.finish(key, directory: [membership(role: .viewer)]), .changed)
        XCTAssertEqual(check.finish(key, directory: [membership(witness: "second")]), .changed)
        var cashier = membership()
        cashier.cashierAssigned = 1
        XCTAssertEqual(check.finish(key, directory: [cashier]), .changed)
    }

    @MainActor func testDeniedNestedRequestsOnlyChallengeTheirLeaseAndCoalesce() async throws {
        let check = AgencyWorkspaceProof()
        let session = UUID()
        check.select(membership(), session: session)
        let original = try XCTUnwrap(check.ticket)
        check.challenge(.init(sessionID: UUID(), organizationID: "org"))
        check.challenge(.init(sessionID: session, organizationID: "other"))
        XCTAssertEqual(check.ticket, original)
        check.challenge(.init(sessionID: session, organizationID: "org"))
        let challenged = try XCTUnwrap(check.ticket)
        XCTAssertNotEqual(original, challenged)
        check.challenge(.init(sessionID: session, organizationID: "org"))
        XCTAssertEqual(check.ticket, challenged)
        XCTAssertEqual(check.finish(challenged, directory: nil), .unavailable)
        XCTAssertTrue(check.mustConfirm)
        check.clear()
        XCTAssertEqual(check.finish(challenged, directory: [membership()]), .superseded)
    }

    @MainActor func testPassiveFailuresHaveBoundedRetryAndMetadataDoesNotExtendAccess() async throws {
        let check = AgencyWorkspaceProof()
        let session = UUID()
        check.select(membership(), session: session, now: 0)
        let key = try XCTUnwrap(check.ticket)
        check.select(membership(version: 4), session: session, now: 52)
        XCTAssertEqual(check.delay(now: 52), 8)
        XCTAssertEqual(check.finish(key, directory: nil, now: 63), .retry)
        XCTAssertEqual(check.delay(now: 63), 30)
        XCTAssertEqual(check.finish(key, directory: nil, now: 93), .retry)
        XCTAssertEqual(check.delay(now: 93), 27)
        XCTAssertEqual(check.finish(key, directory: nil, now: 120), .unavailable)
    }

    func testProofBypassesWarmDirectoryAndRejectsLeaseClosedDuringRequest() async throws {
        let repo = AgencyReadRepository()
        let path = ["organizations"]
        _ = try await repo.read(path, policy: .cached) { Data([1]) }
        let fresh = try await repo.read(path, policy: .accessProof) { Data([2]) }
        XCTAssertEqual(fresh, Data([2]))
        do {
            _ = try await repo.read(path, policy: .accessProof) {
                await repo.close()
                return Data([3])
            }
            XCTFail("An old company lease cannot be accepted")
        } catch is CancellationError {}
    }

    func testProofDoesNotJoinAnOlderInFlightPresentationRead() async throws {
        let repo = AgencyReadRepository()
        let path = ["organizations"]
        let old = try await repo.read(path, policy: .reload) {
            let fresh = try await repo.read(path, policy: .accessProof) { Data([2]) }
            XCTAssertEqual(fresh, Data([2]))
            return Data([1])
        }
        XCTAssertEqual(old, Data([1]))
    }
}
