import Foundation
import XCTest
@testable import iumrahBusiness

final class Master06BridgeTests: XCTestCase {
    private typealias Work = AgencyDepartureWork
    private let thread = "00000000-0000-4000-8000-000000000005"

    private func rate(_ version: Int) -> Work.Contract {
        Work.Contract(id: thread, revision: version, partnerRevision: 1, number: "Hotel 012",
                      partnerID: thread, partnerName: "Hotel", component: .hotel, kind: "quota",
                      unit: "room_night", startDay: 20900, endDay: 21100, currency: "USD",
                      tariffMinor: version == 2 ? 15000 : 17000, releaseDays: 2, paymentDays: 4, quota: 20,
                      editionDigest: String(repeating: version == 2 ? "a3" : "d4", count: 32),
                      supplierOrg: "supplier-org", importID: nil)
    }

    private func booking() -> Work.Detail {
        let departure = Work.Summary(id: UUID().uuidString, name: "Comfort", productName: "Comfort",
            startDay: 21000, endDay: 21014, capacity: 50, planRevision: 1, revision: 1, mode: .manual,
            archived: false, stale: false, totalTasks: 1, doneTasks: 1, makkahNights: 9,
            madinahNights: 4, hasMeals: false, hasZiyarat: false)
        let owner = Work.Member(id: "owner", label: "Owner", role: "owner", token: "primary",
            version: 0, cashier: false, guide: false)
        let group = Work.Group(name: "First", seats: 50)
        var item = Work.Item(title: "Rooms", component: .hotel, route: .manual, dueDay: 20990,
                             serviceDay: 21000, assigneeID: owner.id, memberToken: owner.token, groupID: group.id)
        item.bind(rate(2))
        item.status = .done
        return Work.Detail(ok: true, canManage: true, actor: owner.id, departure: departure,
                           budgetMinor: 500, currency: "USD", groups: [group], members: [owner],
                           contracts: [rate(3)], tasks: [item])
    }

    func testSignedIdentitySurvivesEncodingWithoutPriceOrSupplier() throws {
        let detail = booking()
        XCTAssertTrue(detail.valid(id: detail.departure.id, uid: detail.actor))
        let item = try XCTUnwrap(detail.tasks.first)
        let wire = try JSONEncoder().encode(item.command)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        XCTAssertEqual(object["editionDigest"] as? String, rate(2).editionDigest)
        XCTAssertEqual(object["contractRevision"] as? Int, 2)
        XCTAssertEqual(object["contractID"] as? String, thread)
        for key in ["tariff", "tariffMinor", "supplierOrg", "importID"] { XCTAssertNil(object[key]) }
        XCTAssertEqual(try JSONDecoder().decode(Work.Item.self, from: JSONEncoder().encode(item)), item)
    }

    func testOnlyOriginalTaskMayRetainAnEarlierPrice() throws {
        let detail = booking()
        var plan = try XCTUnwrap(Work.Plan(detail))
        XCTAssertNil(plan.issue(for: detail))
        XCTAssertEqual(plan.tasks[0].tariff?.tariffMinor, 15000)
        plan.tasks[0].serviceDay += 1
        XCTAssertNotNil(plan.issue(for: detail))
        plan.tasks[0].serviceDay -= 1
        plan.tasks[0].groupID = nil
        XCTAssertNotNil(plan.issue(for: detail))
        plan.tasks[0] = detail.tasks[0]
        plan.tasks[0].id = UUID().uuidString.lowercased()
        XCTAssertNotNil(plan.issue(for: detail))
        plan.tasks[0].bind(rate(3))
        XCTAssertNil(plan.issue(for: detail))
        XCTAssertEqual(plan.tasks[0].status, .todo)
        XCTAssertEqual(plan.tasks[0].tariff?.tariffMinor, 17000)
        plan.tasks[0].editionDigest = rate(2).editionDigest
        XCTAssertNotNil(plan.issue(for: detail))
        plan.tasks[0].setRoute(.iumrah)
        XCTAssertNil(plan.tasks[0].editionDigest)
        XCTAssertNil(plan.tasks[0].tariff)
    }

    func testMissingOrMalformedProofCannotLookLikeAPrivateDocument() {
        var contract = rate(3)
        contract.editionDigest = nil
        XCTAssertFalse(contract.validProvenance)
        contract.editionDigest = String(repeating: "Z", count: 64)
        XCTAssertFalse(contract.validProvenance)
        contract.editionDigest = rate(3).editionDigest
        contract.supplierOrg = nil
        XCTAssertFalse(contract.validProvenance)
        contract.editionDigest = nil
        XCTAssertTrue(contract.validProvenance)
        var item = booking().tasks[0]
        item.bind(contract)
        XCTAssertNil(item.editionDigest)
        XCTAssertTrue(item.validBinding)
        item.editionDigest = rate(3).editionDigest
        XCTAssertFalse(item.validBinding)
    }
}
