import Foundation
import XCTest
@testable import iumrahBusiness

final class Master01ReadTests: XCTestCase {
    private let a = ["organizations", "a", "planning"]
    private let b = ["organizations", "b", "planning"]

    private func expectCancelled(_ block: () async throws -> Void, line: UInt = #line) async {
        do {
            try await block()
            XCTFail("Stale read was accepted", line: line)
        } catch {
            XCTAssertTrue(error is CancellationError, line: line)
        }
    }

    func testRoleSwitchRejectsHitEvenAfterIdentityAwaits() async throws {
        let repo = AgencyReadRepository()
        _ = try await repo.read(a, policy: .cached) { Data([1]) }
        let first = try await repo.checkpoint(for: a)
        let second = try await repo.checkpoint(for: b)
        let data = try await repo.read(a, policy: .cached) { XCTFail("Cache miss"); return Data() }
        XCTAssertEqual(data, Data([1]))
        await repo.invalidateOrganization("a")
        await expectCancelled { try await repo.validate(first, for: self.a) }
        try await repo.validate(second, for: b)
        let fresh = try await repo.read(a, policy: .cached) { Data([2]) }
        XCTAssertEqual(fresh, Data([2]))
    }

    func testOverlappingWritesAndLateChecks() async throws {
        let repo = AgencyReadRepository()
        let before = try await repo.checkpoint(for: a)
        await repo.beginMutation([a])
        await repo.beginMutation([a])
        await repo.endMutation([a])
        await expectCancelled { _ = try await repo.checkpoint(for: self.a) }
        await repo.endMutation([a])
        await expectCancelled { try await repo.validate(before, for: self.a) }
        let after = try await repo.checkpoint(for: a)
        try await repo.validate(after, for: a)
        await repo.close()
        await expectCancelled { try await repo.validate(after, for: self.a) }
        await expectCancelled { try await repo.validate(nil, for: self.b) }
    }

    func testPrivateEndpointsCannotBeCheckpointed() async {
        let repo = AgencyReadRepository()
        for tail in [["active-sales"], ["active-sales", "id", "payment"],
                     ["active-sales", "id", "connect"], ["finance"], ["invites"]] {
            await expectCancelled { _ = try await repo.checkpoint(for: ["organizations", "a"] + tail) }
        }
    }
}
