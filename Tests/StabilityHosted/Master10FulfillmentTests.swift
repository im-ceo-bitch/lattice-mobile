import Foundation
import XCTest
@testable import iumrahBusiness

final class Master10FulfillmentTests: XCTestCase {
    private typealias S = GroupFulfillment
    private let order = UUID().uuidString.lowercased()
    private let trip = UUID().uuidString
    private let group = UUID().uuidString.lowercased()

    private func desk(_ issue: S.Issue = .eligible, phase: String = "planned",
                      revision: String = "a", actor: String = "owner", duplicate: Bool = false,
                      ready: Bool = false) throws -> S {
        let item: [String:Any] = [
            "id":order,"status":"quoted","supplierName":"Air 01","title":"TAS → JED","currency":"USD",
            "totalMinor":42000,"initialMinor":40000,"depositMinor":5000,"paidMinor":0,
            "feeMinor":420,"paymentAt":1700000020,"cancelAt":1700000010,"expires":1700000300,
            "approved":false,"issue":issue.rawValue
        ]
        let service: [String:Any] = [
            "groupID":group,"groupName":"A","component":"flight","assignee":"M","dueDay":22000,
            "people":1,"covered":0,"documents":0,"required":true,"confirmed":false,
            "orders":duplicate ? [item,item] : [item]
        ]
        let data: [String:Any] = [
            "ok":true,"org":"agency","uid":actor,"departure":trip,"name":"A","phase":phase,"currency":"USD",
            "witness":String(repeating: revision, count:64),"now":1700000000,"budgetMinor":100000,
            "limitMinor":50000,"bankMinor":60000,"committedMinor":0,"neededMinor":42420,
            "ready":ready,"people":1,"assigned":1,"services":[service]
        ]
        return try JSONDecoder().decode(S.self, from: JSONSerialization.data(withJSONObject:data))
    }

    func testScopeAndNoFalseConfirmation() throws {
        let snapshot = try desk()
        XCTAssertTrue(snapshot.valid(org:"agency",uid:"owner",departure:trip.lowercased()))
        XCTAssertFalse(snapshot.valid(org:"other",uid:"owner",departure:trip))
        XCTAssertFalse(snapshot.valid(org:"agency",uid:"other",departure:trip))
        XCTAssertFalse(snapshot.valid(org:"agency",uid:"owner",departure:UUID().uuidString))
        XCTAssertFalse(try desk(duplicate:true).valid(org:"agency",uid:"owner",departure:trip))
        XCTAssertFalse(try desk(ready:true).valid(org:"agency",uid:"owner",departure:trip))
        XCTAssertFalse(snapshot.services[0].complete)
        XCTAssertEqual(snapshot.services[0].proof, .ticket)
    }

    func testQuoteBoundApprovalAndExpiry() throws {
        let changed = try desk(.price)
        let cmd = try XCTUnwrap(S.Command(changed, action:.approve, orderID:order))
        XCTAssertTrue(cmd.valid(for:changed,now:changed.now))
        XCTAssertTrue(cmd.valid(for:changed,now:changed.now+9))
        XCTAssertFalse(cmd.valid(for:changed,now:changed.now+10))
        XCTAssertFalse(cmd.valid(for:changed,now:changed.now+300))
        XCTAssertFalse(try cmd.valid(for:desk(.price, revision:"b"),now:changed.now))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(cmd)) as? [String:Any]).keys
        XCTAssertEqual(Set(keys), ["witness","orderID","id","action"])
        XCTAssertNotNil(S.Command(try desk(.cancellation),action:.approve,orderID:order))
        for issue in [S.Issue.funds,.quote,.limit,.supplier,.channel,.deposit,.documents,.manual] {
            let blocked = try desk(issue)
            XCTAssertNil(S.Command(blocked,action:.approve,orderID:order))
            XCTAssertNil(S.Command(blocked,action:.run))
        }
        XCTAssertNil(S.Command(try desk(.price),action:.run))
        XCTAssertNil(S.Command(try desk(phase:"gathering"),action:.run))
        XCTAssertNotNil(S.Command(try desk(),action:.run))
    }

    func testLimitUsesMinorUnitsAndCannotExceedBudget() throws {
        let snapshot = try desk()
        XCTAssertEqual(S.Command(snapshot,action:.limit,limit:"650,01")?.limitMinor,65001)
        XCTAssertEqual(S.Command(snapshot,action:.limit,limit:"0")?.limitMinor,0)
        XCTAssertNil(S.Command(snapshot,action:.limit,limit:"1000.01"))
        XCTAssertNil(S.Command(snapshot,action:.limit,limit:"1.013"))
        XCTAssertNil(S.Command(snapshot,action:.limit,limit:"500"))
        XCTAssertNil(S.Command(snapshot,action:.run,limit:"42"))
    }

    @MainActor
    func testNoImplicitResendAndSameBytesOnRetry() async throws {
        let initial = try desk()
        let accepted = try desk(.confirmation, revision:"b")
        var reads = 0, writes: [Data] = []
        let session = GroupFulfillmentSession(org:"agency",uid:"owner",departure:trip,valid:{ true }) { body in
            guard let body else { reads += 1; return initial }
            writes.append(body)
            if writes.count == 1 { throw URLError(.timedOut) }
            return accepted
        }
        await session.load()
        await session.load()
        let change = try XCTUnwrap(S.Command(initial, action:.run))
        await session.submit(change)
        await session.load()
        XCTAssertEqual(reads,1)
        XCTAssertEqual(writes.count,1)
        XCTAssertFalse(session.ready)
        XCTAssertEqual(session.retryID,change.id)
        await session.retry()
        XCTAssertEqual(writes.count,2)
        XCTAssertEqual(writes.first,writes.last)
        XCTAssertEqual(session.snapshot,accepted)
        XCTAssertNil(session.retryID)
        await session.submit(change)
        XCTAssertEqual(writes.count,2)
    }

    @MainActor
    func testInvalidatedLeaseDropsReturnedPrices() async throws {
        let initial = try desk()
        var live = true
        let session = GroupFulfillmentSession(org:"agency",uid:"owner",departure:trip,valid:{ live }) { _ in
            live = false
            return initial
        }
        await session.load()
        XCTAssertNil(session.snapshot)
        XCTAssertFalse(session.ready)
    }

    func testActualWorkerSnapshots() throws {
        guard let root = ProcessInfo.processInfo.environment["MASTER10_WIRE_DIR"] else {
            throw XCTSkip("Set MASTER10_WIRE_DIR to local fulfillment responses")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath:root), includingPropertiesForKeys:nil)
        var count = 0
        for file in files where file.pathExtension == "json" {
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:file)) as? [String:Any])
            let data = row["data"] as? [String:Any] ?? row
            guard data["ok"] as? Bool == true, data["services"] != nil else { continue }
            let value = try JSONDecoder().decode(S.self,from:JSONSerialization.data(withJSONObject:data))
            XCTAssertTrue(value.valid(org:value.org,uid:value.uid,departure:value.departure),file.lastPathComponent)
            XCTAssertFalse(value.valid(org:"unrelated",uid:value.uid,departure:value.departure))
            count += 1
        }
        XCTAssertGreaterThan(count,0)
        print("Master10 WASM to Swift",count)
    }
}
