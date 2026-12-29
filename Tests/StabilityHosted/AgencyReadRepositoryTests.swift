import Foundation
import XCTest
@testable import iumrahBusiness

private actor ReadFixture {
    private var calls: [String: Int] = [:]
    func load(_ key: String, delay: Duration = .zero) async throws -> Data {
        calls[key, default: 0] += 1
        let revision = calls[key, default: 0]
        // Intentionally ignore cancellation here so the repository must reject
        // a late response invalidated by a mutation even if transport misbehaves.
        if delay > .zero { try? await Task.sleep(for: delay) }
        return Data("\(key):\(revision)".utf8)
    }
    func count(_ key: String) -> Int { calls[key, default: 0] }
}

private final class ReadClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 100
    func now() -> TimeInterval { lock.lock(); defer { lock.unlock() }; return time }
    func advance(_ seconds: TimeInterval) { lock.lock(); time += seconds; lock.unlock() }
}

final class AgencyReadRepositoryTests: XCTestCase {
    private let plan = ["organizations", "tenant", "planning"]
    private let brand = ["organizations", "tenant", "branding"]

    func testTwentyReadersCoalesceAndFreshReadsUseMemory() async throws {
        let repo = AgencyReadRepository()
        let fixture = ReadFixture()
        let path = plan
        let outputs = try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    try await repo.read(path, policy: .cached) { try await fixture.load("plan", delay: .milliseconds(30)) }
                }
            }
            var values: [Data] = []
            for try await value in group { values.append(value) }
            return values
        }
        XCTAssertEqual(outputs.count, 20)
        XCTAssertEqual(Set(outputs).count, 1)
        let firstCount = await fixture.count("plan")
        XCTAssertEqual(firstCount, 1)
        let cached = try await repo.read(path, policy: .cached) { try await fixture.load("plan") }
        XCTAssertEqual(cached, outputs.first)
        let refreshed = try await repo.read(path, policy: .reload) { try await fixture.load("plan") }
        XCTAssertNotEqual(cached, refreshed)
        let finalCount = await fixture.count("plan")
        XCTAssertEqual(finalCount, 2)
    }

    func testTTLAndTenantIsolation() async throws {
        let clock = ReadClock()
        let repo = AgencyReadRepository(clock: { clock.now() })
        let fixture = ReadFixture()
        let first = try await repo.read(brand, policy: .cached) { try await fixture.load("brand") }
        clock.advance(119)
        let same = try await repo.read(brand, policy: .cached) { try await fixture.load("brand") }
        XCTAssertEqual(first, same)
        clock.advance(2)
        let expired = try await repo.read(brand, policy: .cached) { try await fixture.load("brand") }
        XCTAssertNotEqual(first, expired)
        let other = try await repo.read(["organizations", "other", "branding"], policy: .cached) { try await fixture.load("other") }
        XCTAssertNotEqual(expired, other)
        let secondLease = AgencyReadRepository(clock: { clock.now() })
        let isolated = try await secondLease.read(brand, policy: .cached) { try await fixture.load("brand") }
        XCTAssertNotEqual(expired, isolated)
    }

    func testMutationInvalidatesOnlyAffectedPathAndRejectsLateRead() async throws {
        let repo = AgencyReadRepository()
        let fixture = ReadFixture()
        let path = plan
        let before = try await repo.read(brand, policy: .cached) { try await fixture.load("brand") }
        let late = Task {
            try await repo.read(path, policy: .cached) { try await fixture.load("plan", delay: .seconds(2)) }
        }
        for _ in 0..<100 {
            if await fixture.count("plan") > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let affected = AgencyReadRepository.affected(by: path + ["product", "id"])
        XCTAssertEqual(affected, [path])
        await repo.beginMutation(affected)
        do {
            _ = try await late.value
            XCTFail("Invalidated request returned data")
        } catch { XCTAssertTrue(error is CancellationError) }
        do {
            _ = try await repo.read(path, policy: .cached) { try await fixture.load("plan") }
            XCTFail("Read during mutation was accepted")
        } catch { XCTAssertTrue(error is CancellationError) }
        await repo.endMutation(affected)
        let unchanged = try await repo.read(brand, policy: .cached) { try await fixture.load("brand") }
        XCTAssertEqual(before, unchanged)
        let newPlan = try await repo.read(path, policy: .cached) { try await fixture.load("plan") }
        XCTAssertEqual(newPlan, Data("plan:2".utf8))
    }

    func testFailedForcedReadDoesNotResurrectCacheAndClosedLeaseRejectsReads() async throws {
        let repo = AgencyReadRepository()
        let fixture = ReadFixture()
        _ = try await repo.read(plan, policy: .cached) { try await fixture.load("plan") }
        do {
            _ = try await repo.read(plan, policy: .reload) { throw URLError(.notConnectedToInternet) }
            XCTFail("Failed read should throw")
        } catch {}
        let reread = try await repo.read(plan, policy: .cached) { try await fixture.load("plan") }
        XCTAssertEqual(reread, Data("plan:2".utf8))
        await repo.close()
        do {
            _ = try await repo.read(plan, policy: .cached) { try await fixture.load("plan") }
            XCTFail("Closed lease returned cached data")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    @MainActor func testPollingCadenceBacksOffAndManualRetryResumes() async {
        let poll = AgencyPollingCadence(interval: 3)
        XCTAssertTrue(poll.begin(force: false, now: 100))
        XCTAssertFalse(poll.begin(force: false, now: 101))
        poll.fail(accessLost: false, now: 101)
        XCTAssertFalse(poll.begin(force: false, now: 106))
        XCTAssertTrue(poll.begin(force: false, now: 107))
        poll.fail(accessLost: true, now: 108)
        XCTAssertFalse(poll.begin(force: false, now: 1000))
        XCTAssertTrue(poll.begin(force: true, now: 1000))
        poll.succeed(now: 1001)
        XCTAssertFalse(poll.begin(force: false, now: 1003))
        XCTAssertTrue(poll.begin(force: false, now: 1004))
    }
}
