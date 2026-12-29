import Foundation
import XCTest
@testable import iumrahBusiness

final class Master02DepartureTests: XCTestCase {
    private typealias W = AgencyDepartureWork

    private func departure(_ day: Int) -> W.Detail {
        let info = W.Summary(id: UUID().uuidString, name: "Comfort", productName: "Comfort",
            startDay: day, endDay: day + 13, capacity: 50, planRevision: 1, revision: 0, mode: .manual,
            archived: false, stale: false, totalTasks: 0, doneTasks: 0, makkahNights: 9,
            madinahNights: 4, hasMeals: true, hasZiyarat: true)
        let manager = W.Member(id: "owner", label: "Owner", role: "owner", token: "primary",
            version: 0, cashier: false, guide: false)
        return W.Detail(ok: true, canManage: true, actor: manager.id, departure: info,
                        budgetMinor: 0, currency: "USD", groups: [], members: [manager], contracts: [], tasks: [])
    }

    func testDatesDoNotShareGroupsBudgetOrTasks() throws {
        let first = departure(20850)
        let second = departure(20880)
        let feb = try XCTUnwrap(W.Plan(first))
        var mar = try XCTUnwrap(W.Plan(second))
        mar.budgetMinor = 900_000
        mar.split(capacity: 50)
        XCTAssertEqual(mar.groups.map(\.seats), [25,25])
        XCTAssertNil(mar.issue(for: second))
        let id = mar.groups[1].id
        mar.tasks[0].groupID = id
        mar.removeGroup(id: id, capacity: 50)
        XCTAssertEqual(mar.groups.count, 2)
        mar.tasks[0].groupID = nil
        mar.removeGroup(id: id, capacity: 50)
        XCTAssertEqual(mar.groups.first?.seats, 50)
        mar.groups[0].seats -= 1
        XCTAssertNotNil(mar.issue(for: second))
        XCTAssertNil(feb.issue(for: first))
        XCTAssertEqual(feb.budgetMinor, 0)
        XCTAssertEqual(feb.groups.map(\.seats), [50])
        XCTAssertNotEqual(feb.groups[0].id, mar.groups[0].id)
        XCTAssertTrue(Set(feb.tasks.map(\.id)).isDisjoint(with: mar.tasks.map(\.id)))
        XCTAssertEqual(feb.tasks.filter { $0.component == .hotel }.map(\.serviceDay), [20850,20859])
        XCTAssertTrue(feb.tasks.contains { $0.component == .meal })
        XCTAssertTrue(feb.tasks.contains { $0.component == .ziyarat })
    }

    func testHybridPreservesStatusOnlyWhenRouteIsUnchanged() throws {
        let data = departure(20850)
        var plan = try XCTUnwrap(W.Plan(data))
        plan.switchMode(.iumrah)
        for i in plan.tasks.indices { plan.tasks[i].status = .done }
        plan.switchMode(.hybrid)
        XCTAssertNil(plan.issue(for: data))
        for task in plan.tasks {
            XCTAssertEqual(task.route, task.component == .hotel ? .iumrah : .manual)
            XCTAssertEqual(task.status, task.component == .hotel ? .done : .todo)
        }
        plan.tasks.removeAll { $0.route == .iumrah }
        XCTAssertNotNil(plan.issue(for: data))
    }

    func testOnlyContractIdentityLeavesDevice() throws {
        let data = departure(20850)
        var plan = try XCTUnwrap(W.Plan(data))
        let rate = W.Contract(id: UUID().uuidString.lowercased(), revision: 2, partnerRevision: 1,
            number: "Private", partnerID: UUID().uuidString, partnerName: "Hotel", component: .other,
            kind: "price", unit: "room_night", startDay: 20850, endDay: 20860,
            currency: "SAR", tariffMinor: 23_400, releaseDays: 0, paymentDays: 7, quota: 0)
        let index = try XCTUnwrap(plan.tasks.firstIndex { $0.component == .hotel })
        plan.tasks[index].bind(rate)
        let encoded = String(decoding: try JSONEncoder().encode(plan.command), as: UTF8.self)
        XCTAssertTrue(encoded.contains(rate.id))
        XCTAssertFalse(encoded.contains("tariff"))
        XCTAssertFalse(encoded.contains("Private"))
        plan.tasks[index].component = .cash
        XCTAssertFalse(rate.applies(plan.tasks[index]))
        plan.tasks[index].component = .hotel
        plan.switchMode(.iumrah)
        XCTAssertNil(plan.tasks[index].tariff)
        XCTAssertNil(plan.tasks[index].contractID)
    }

    func testRejoinedMemberAndPrivateDataFailClosed() throws {
        let data = departure(20850)
        var plan = try XCTUnwrap(W.Plan(data))
        let guide = W.Member(id: "guide", label: "Guide", role: "viewer", token: "new",
                             version: 3, cashier: false, guide: true)
        XCTAssertFalse(guide.canTake(.cash))
        XCTAssertTrue(guide.canTake(.guide))
        let i = try XCTUnwrap(plan.tasks.firstIndex { $0.component == .guide })
        plan.tasks[i].assign(guide)
        plan.tasks[i].memberToken = "old"
        XCTAssertNil(plan.tasks[i].assignedMember(in: [guide]))
        XCTAssertFalse(data.valid(id: data.departure.id, uid: guide.id))
        let leaked = W.Detail(ok: true, canManage: false, actor: guide.id, departure: data.departure,
            budgetMinor: nil, currency: nil, groups: [], members: [], contracts: [], tasks: [plan.tasks[i]])
        XCTAssertFalse(leaked.valid(id: data.departure.id, uid: guide.id))
    }

    func testBudgetAndSaudiCalendar() {
        for text in ["", "1.", "1.000", "-1", "1e7", "10000000000000", "0,1,2"] {
            XCTAssertNil(W.parseBudget(text))
        }
        XCTAssertEqual(W.parseBudget("99,1"), 9910)
        XCTAssertEqual(W.parseBudget("0.01"), 1)
        XCTAssertEqual(W.parseBudget(W.amountText(W.maximumMinor)), W.maximumMinor)
        let start = W.date(20850)
        XCTAssertEqual(W.day(start.addingTimeInterval(-1)), 20849)
        XCTAssertEqual(W.day(start), 20850)
        XCTAssertEqual(W.day(start.addingTimeInterval(86399)), 20850)
    }

    @MainActor func testLostReceiptRequiresReadAndInvalidationStopsLateResult() async {
        let state = AgencyWorkSession<Int>()
        let ok = await state.run(valid: { true }) { 3 }
        XCTAssertTrue(ok)
        let lost = await state.run(writing: true, valid: { true }) { throw URLError(.timedOut) }
        XCTAssertFalse(lost)
        XCTAssertEqual(state.value, 3)
        XCTAssertTrue(state.needsReload)
        var attempts = 0
        let repeated = await state.run(writing: true, valid: { true }) { attempts += 1; return 4 }
        XCTAssertFalse(repeated)
        XCTAssertEqual(attempts, 0)
        _ = await state.run(valid: { true }) { 4 }
        XCTAssertFalse(state.needsReload)
        let late = await state.run(valid: { true }) { state.clear(); return 5 }
        XCTAssertFalse(late)
        XCTAssertNil(state.value)
    }

    @MainActor func testDenialAndConflict() async {
        let state = AgencyWorkSession<Int>()
        _ = await state.run(valid: { true }) { 2 }
        _ = await state.run(writing: true, valid: { true }) {
            throw AgencySalesContract.Rejected(status: 409, code: "PLAN_CHANGED")
        }
        XCTAssertTrue(state.needsReload)
        _ = await state.run(valid: { true }) { throw KeplerOrganizations.Fault.denied }
        XCTAssertTrue(state.denied)
        XCTAssertNil(state.value)
    }
}
