import Foundation
import XCTest
@testable import iumrahBusiness

final class Master01WorkspaceTests: XCTestCase {
    @MainActor func testLateReadCannotReleaseOrCommitOverItsReplacement() async throws {
        let window = AgencyWorkspaceReads()
        let first = try XCTUnwrap(window.begin())
        XCTAssertNil(window.begin(), "A poll and pull-to-refresh should not overlap")
        window.invalidate()
        let second = try XCTUnwrap(window.begin())
        XCTAssertNotEqual(first, second)
        window.finish(first)
        XCTAssertEqual(window.generation, second)
        XCTAssertNil(window.begin(), "The newer read is still running")
        window.finish(second)
        XCTAssertFalse(window.inFlight)
    }

    @MainActor func testIndependentSurfacesNeverShareAnEpoch() async throws {
        let list = AgencyWorkspaceReads()
        let detail = AgencyWorkspaceReads()
        let listKey = try XCTUnwrap(list.begin())
        let detailKey = try XCTUnwrap(detail.begin())
        XCTAssertNotEqual(listKey, detailKey)
        list.invalidate()
        detail.finish(listKey)
        XCTAssertTrue(detail.inFlight)
        XCTAssertEqual(detail.generation, detailKey)
    }

    private func org(_ id: String = "company", role: KeplerOrganizations.Role = .owner,
                     legal: String = "verified", pending: Int = 0, version: Int = 1) -> KeplerOrganizations.Organization {
        .init(id: id, name: "Name \(version)", slug: "company", legal: legal, role: role, version: version,
              domainRoot: .uz, workspaceReady: 1, ownerPending: pending)
    }

    func testMetadataChangesKeepEditorsWhileAuthorityChangesResetThem() {
        let current = org()
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: current, incoming: org(version: 2)), .unchanged)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: current, incoming: org(role: .viewer)), .changed)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: current, incoming: org(legal: "rejected")), .changed)
        let pending = org(role: .admin, pending: 1)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: pending, incoming: org(role: .admin)), .changed)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: current, incoming: org("other")), .removed)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: current, incoming: nil), .removed)
    }

    @MainActor func testUnchangedDirectoryDoesNotPollOnEachVisitAndErrorsBackOff() async {
        let cadence = AgencyPollingCadence(interval: 60, maximum: 300)
        XCTAssertTrue(cadence.begin(force: false, now: 0))
        cadence.succeed(now: 1)
        for instant in 2...60 { XCTAssertFalse(cadence.begin(force: false, now: Double(instant))) }
        XCTAssertTrue(cadence.begin(force: false, now: 61))
        cadence.fail(accessLost: false, now: 62)
        XCTAssertFalse(cadence.begin(force: false, now: 181))
        XCTAssertTrue(cadence.begin(force: false, now: 182))
        cadence.fail(accessLost: true, now: 183)
        XCTAssertFalse(cadence.begin(force: false, now: 1000))
        XCTAssertTrue(cadence.begin(force: true, now: 1001))
    }
}
