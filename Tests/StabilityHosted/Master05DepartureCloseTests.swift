import XCTest
@testable import iumrahBusiness

final class Master05DepartureCloseTests: XCTestCase {
    typealias Snapshot = DepartureClose
    typealias Object = [String: Any]
    private let departure = UUID().uuidString
    private let sale = UUID().uuidString.lowercased()
    private let issueID = UUID().uuidString.lowercased()

    private func fixture(_ phase: String = "returned", owner: Bool = true, blockers: [String] = [],
                         finance: Object = [:], fields: Object = [:]) throws -> Snapshot {
        var report: Object = [
            "currency": "USD", "sales": 2, "paidSales": 2, "totalMinor": 7_500_000,
            "paidMinor": 7_500_000, "dueMinor": 0, "refundedMinor": 50_000, "expenseMinor": 5_919_000,
            "payableMinor": 0, "profitMinor": 1_581_000, "openInvoices": 0, "pendingCash": 0, "uncounted": 0,
            "review": false, "reconcile": false, "saleIDs": [sale, UUID().uuidString.lowercased()], "issues": [], "invoices": [], "debts": []
        ]
        report.merge(finance) { _, v in v }
        var object: Object = [
            "ok": true, "org": "agency", "uid": "actor", "id": departure, "name": "Комфорт",
            "mode": "manual", "isOwner": owner, "revision": 4, "stamp": String(repeating: "a", count: 64),
            "phase": phase, "startDay": 20_000, "endDay": 20_009, "people": 3, "verified": 3,
            "assigned": 3, "present": 3, "issues": 0, "tickets": 3, "vouchers": 3, "visas": 3,
            "openTasks": 0, "unassigned": 0, "groups": 1, "scheduled": 1, "blockers": blockers, "history": []
        ]
        if owner { object["financial"] = report }
        object.merge(fields) { _, v in v }
        return try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func valid(_ snapshot: Snapshot, owner: Bool = true) -> Bool {
        snapshot.valid(organization: "agency", actor: "actor", departure: departure.lowercased(), owner: owner)
    }

    func testAllSupportedModesRemainActorAndOwnerBound() throws {
        XCTAssertTrue(valid(try fixture(fields: ["mode": "hybrid"])))
        for owner in [true, false] {
            let managed = try fixture("planned", owner: owner, blockers: ["SUPPLY"], fields: ["mode": "iumrah"])
            XCTAssertTrue(valid(managed, owner: owner))
            XCTAssertFalse(managed.allows(.gather))
            XCTAssertFalse(managed.allows(.regroup))
            let regroup = try fixture("gathering", owner: owner, blockers: ["TEAM"], fields: ["mode": "iumrah"])
            XCTAssertEqual(regroup.allows(.regroup), owner)
            XCTAssertFalse(regroup.allows(.depart))
            XCTAssertNil(Snapshot.Change(snapshot: regroup, action: .regroup, note: " "))
            XCTAssertEqual(Snapshot.Change(snapshot: regroup, action: .regroup, note: "Замена гида") != nil, owner)
        }
        XCTAssertFalse(try fixture("gathering").allows(.regroup))
        XCTAssertTrue(valid(try fixture()))
        for data in [["org": "elsewhere"], ["uid": "other"], ["id": UUID().uuidString],
                     ["mode": "unrecognized"], ["stamp": "broken"]] {
            XCTAssertFalse(valid(try fixture(fields: data)))
        }
        XCTAssertFalse(valid(try fixture(), owner: false))
        let admin = try fixture(owner: false)
        XCTAssertTrue(valid(admin, owner: false))
        XCTAssertFalse(admin.allows(.close))
        XCTAssertFalse(admin.allows(.dispute))
        let event: Object = ["id": issueID, "actorID": "actor", "action": "refundDue",
                             "amountMinor": 100, "created": 1, "note": "Возврат"]
        XCTAssertFalse(valid(try fixture(owner: false, fields: ["history": [event]]), owner: false))
        XCTAssertFalse(valid(try fixture(owner: false, fields: ["isOwner": true])))
    }

    func testReturnIndependentOfCustomerAndSupplierDebt() throws {
        let finance: Object = [
            "paidSales": 1, "paidMinor": 7_499_000, "dueMinor": 1_000, "profitMinor": 1_578_000,
            "openInvoices": 1, "payableMinor": 2_000, "debts": [["saleID": sale, "dueMinor": 1_000]],
            "invoices": [["id": "bank", "note": "Отель", "remainingMinor": 2_000]]
        ]
        let active = try fixture("departed", finance: finance)
        XCTAssertTrue(valid(active))
        XCTAssertTrue(active.allows(.return))
        XCTAssertFalse(active.allows(.close))
        XCTAssertFalse(try fixture(finance: finance).allows(.close))
        XCTAssertFalse(try fixture(finance: ["pendingCash": 2]).allows(.close))
        XCTAssertFalse(try fixture(finance: ["uncounted": 1]).allows(.close))
        XCTAssertFalse(try fixture(finance: ["review": true]).allows(.close))
        XCTAssertFalse(try fixture(finance: ["reconcile": true]).allows(.close))
        XCTAssertFalse(try fixture(blockers: ["UNKNOWN"]).allows(.close))
        XCTAssertFalse(valid(try fixture(finance: ["profitMinor": 1_580_999])))
        XCTAssertFalse(valid(try fixture(finance: ["totalMinor": Int.max])))
        XCTAssertTrue(try fixture().allows(.close))
        let closed = try fixture("closed")
        XCTAssertTrue(closed.allows(.reopen))
        XCTAssertFalse(closed.allows(.refundDue))
    }

    func testAttendanceAndRoleGuards() throws {
        XCTAssertTrue(try fixture("planned", owner: false).allows(.gather))
        XCTAssertFalse(try fixture("planned").allows(.depart))
        XCTAssertTrue(try fixture("gathering", owner: false).allows(.depart))
        for blocker in ["VISA", "TASKS", "INCIDENT", "DATE", "ASSIGN", "SCHEDULE", "TEAM", "SERVICES"] {
            XCTAssertFalse(try fixture("gathering", blockers: [blocker]).allows(.depart))
        }
    }

    func testChangeWireDataAndIssueReferences() throws {
        let data = try fixture()
        for text in ["", "  а ", "Строка\nстрока", String(repeating: "а", count: 161)] {
            XCTAssertNil(Snapshot.Change(snapshot: data, action: .close, note: text))
        }
        for input in ["0", "-1", "5.011", "5000000.01"] {
            XCTAssertNil(Snapshot.Change(snapshot: data, action: .dispute, note: "Спор", amount: input))
        }
        XCTAssertNil(Snapshot.Change(snapshot: data, action: .dispute, note: "Спор", amount: "1", reference: issueID))
        let change = try XCTUnwrap(Snapshot.Change(snapshot: data, action: .refundDue,
            note: "  Бронь  ", amount: "1,25", reference: sale.uppercased()))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(change)) as? Object)
        XCTAssertEqual(body["amountMinor"] as? Int, 125)
        XCTAssertEqual(body["stamp"] as? String, data.stamp)
        XCTAssertEqual(body["action"] as? String, "refundDue")
        XCTAssertEqual(body["reference"] as? String, sale)
        XCTAssertEqual(change.note, "Бронь")
        let issue: Object = ["id": issueID, "kind": "refundDue", "note": "Бронь",
                             "amountMinor": 125, "saleID": sale, "created": 1]
        let owing = try fixture(blockers: ["OPEN_ISSUE"], finance: ["issues": [issue]])
        XCTAssertTrue(valid(owing))
        XCTAssertFalse(owing.allows(.close))
        XCTAssertNil(Snapshot.Change(snapshot: owing, action: .resolve, note: "Вернул", reference: sale))
        let resolution = try XCTUnwrap(Snapshot.Change(snapshot: owing, action: .resolve, note: "Чек 101", reference: issueID))
        XCTAssertNil(resolution.amountMinor)
        XCTAssertEqual(resolution.reference, issueID)
    }

    @MainActor
    func testAckAppliesOnceWithoutExtraReadAndPreservesAudit() async throws {
        let data = try fixture()
        let change = try XCTUnwrap(Snapshot.Change(snapshot: data, action: .close, note: "Выписка 01"))
        let event: Object = ["id": change.id, "action": "close", "note": change.note, "actorID": "actor",
                             "created": 10, "paidMinor": 7_500_000, "expenseMinor": 5_919_000, "profitMinor": 1_581_000]
        let next = try fixture("closed", fields: ["revision": 5, "history": [event]])
        var calls = 0
        let session = DepartureCloseSession(organization: "agency", actor: "actor", departure: departure,
                                             owner: true, valid: { true }) { command in
            calls += 1
            return command == nil ? data : next
        }
        await session.run()
        await session.run(change)
        XCTAssertEqual(session.snapshot?.phase, .closed)
        XCTAssertEqual(session.snapshot?.history.first?.profitMinor, 1_581_000)
        XCTAssertEqual(session.feedback, 1)
        await session.run(change)
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(session.needsReload)
    }

    @MainActor
    func testUnknownOutcomeLocksWritesAndDeniedClearsFinancialData() async throws {
        let data = try fixture()
        let command = try XCTUnwrap(Snapshot.Change(snapshot: data, action: .close, note: "Документ 1"))
        var calls = 0
        let session = DepartureCloseSession(organization: "agency", actor: "actor", departure: departure,
                                             owner: true, valid: { true }) { _ in
            calls += 1
            if calls == 1 { return data }
            if calls == 2 { throw URLError(.timedOut) }
            throw AgencySalesContract.Rejected(status: 403, code: "DEPARTURE_CLOSE_FORBIDDEN")
        }
        await session.run()
        await session.run(command)
        XCTAssertTrue(session.needsReload)
        await session.run(command)
        XCTAssertEqual(calls, 2)
        await session.run()
        XCTAssertTrue(session.denied)
        XCTAssertNil(session.snapshot)
        XCTAssertFalse(session.ready)
    }

    @MainActor
    func testLeaseAndInflightReadRetirement() async throws {
        let data = try fixture()
        var valid = true
        var calls = 0
        var session: DepartureCloseSession!
        session = DepartureCloseSession(organization: "agency", actor: "actor", departure: departure,
                                        owner: true, valid: { valid }) { _ in
            calls += 1
            if calls == 1 {
                await session.run()
                session.suspendReads()
            }
            if calls == 3 { valid = false }
            return data
        }
        await session.run()
        XCTAssertEqual(calls, 1)
        XCTAssertNil(session.snapshot)
        await session.run()
        XCTAssertTrue(session.ready)
        await session.run()
        XCTAssertNil(session.snapshot)
        XCTAssertFalse(session.current)
        session = nil
    }
}

extension Master05DepartureCloseTests {
    func testPlanLocksAndPostDepartureAssignmentRepair() throws {
        typealias Work = AgencyDepartureWork
        let user = Work.Member(id: "actor", label: "Управляющий", role: "owner", token: "primary",
                                version: 1, cashier: false, guide: false)
        let service = Work.Item(title: "Перелёт", component: .flight, route: .manual, dueDay: 20_000,
                                serviceDay: 20_000, status: .done, assigneeID: "former", assignmentValid: false)
        let cash = Work.Item(title: "Касса", component: .cash, route: .manual, dueDay: 20_000,
                             serviceDay: 20_001, assigneeID: user.id, memberToken: user.token)
        var summary = Work.Summary(id: departure, name: "Комфорт", productName: "", startDay: 20_000, endDay: 20_001,
                                   capacity: 10, planRevision: 1, revision: 1, mode: .manual, archived: false,
                                   stale: false, totalTasks: 2, doneTasks: 1, makkahNights: 1, madinahNights: 0,
                                   hasMeals: false, hasZiyarat: false)
        let team = Work.Group(name: "Группа", seats: 10)
        func detail(_ current: Work.Summary) -> Work.Detail {
            Work.Detail(ok: true, canManage: true, actor: user.id, departure: current, budgetMinor: 1000,
                        currency: "USD", groups: [team], members: [user], contracts: [], tasks: [service, cash])
        }
        let legacy = try JSONDecoder().decode(Work.Summary.self, from: JSONEncoder().encode(summary))
        XCTAssertNil(legacy.phase)
        XCTAssertTrue(legacy.allowsModeChange)
        summary.modeLocked = true
        XCTAssertFalse(summary.allowsModeChange)
        summary.modeLocked = nil
        summary.phase = "gathering"
        XCTAssertTrue(summary.allowsPlanChanges)
        XCTAssertTrue(summary.allowsTaskEdits)
        XCTAssertFalse(summary.allowsModeChange)
        let encoded = try JSONEncoder().encode(summary)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String:Any])
        fields["mode"] = "hybrid"
        let hybrid = try JSONDecoder().decode(Work.Summary.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertFalse(hybrid.allowsTaskEdits)
        XCTAssertFalse(hybrid.allowsStatus(cash))
        XCTAssertTrue(hybrid.allowsGuide)
        var draft = try XCTUnwrap(Work.Plan(detail(summary)))
        draft.switchMode(.iumrah)
        XCTAssertNotNil(draft.issue(for: detail(summary)))
        for phase in ["departed", "returned"] {
            summary.phase = phase
            XCTAssertFalse(summary.allowsPlanChanges)
            XCTAssertTrue(summary.allowsStatus(cash))
            XCTAssertEqual(summary.allowsGuide, phase == "departed")
            let current = detail(summary)
            var repair = try XCTUnwrap(Work.Plan(current))
            XCTAssertTrue(current.repairOnly)
            XCTAssertNotNil(repair.issue(for: current))
            repair.replaceInactive(service.id, with: user, in: current)
            XCTAssertEqual(repair.tasks.first?.status, .done)
            XCTAssertFalse(summary.allowsStatus(repair.tasks[0]))
            XCTAssertNil(repair.issue(for: current))
            repair.tasks[0].title = "Иное"
            XCTAssertNotNil(repair.issue(for: current))
        }
        summary.phase = "closed"
        XCTAssertFalse(summary.allowsStatus(cash))
        XCTAssertFalse(summary.allowsGuide)
        XCTAssertNil(Work.Plan(detail(summary)))
    }

    func testJourneyReadOnlyAfterReturnAllowsDocumentRevocation() throws {
        typealias Work = JourneyWork
        let team = Work.Group(id: UUID().uuidString.lowercased(), name: "Группа", seats: 10, assigned: 1,
                              bus: "A", meeting: "Вход", meetingAt: nil, program: "Сбор",
                              guideName: "", guidePhone: "", guideAssigned: false)
        let doc = Work.Document(kind: .ticket, version: 1, pages: 1, issuedAt: 10)
        let person = Work.Person(saleID: sale, slot: 1, name: "Ali", verified: true, groupID: team.id,
                                 makkahHotel: "", makkahRoom: "", madinahHotel: "", madinahRoom: "",
                                 phone: nil, sharePhone: false, attendance: .present, issue: "", documents: [doc])
        var page = Work.Page(ok: true, canManage: true, role: .manager, revision: 2, departureID: departure,
                             page: 0, more: false, groups: [team], items: [person])
        let fallback = try Work.Roster(first: page, departureID: departure, role: .manager, fallbackPhase: "closed")
        XCTAssertFalse(fallback.canEdit)
        page.phase = "departed"
        let active = try Work.Roster(first: page, departureID: departure, role: .manager)
        XCTAssertFalse(active.canAssign)
        XCTAssertNoThrow(try Work.Change.check(person, in: active))
        var moved = person
        moved.groupID = nil
        XCTAssertThrowsError(try Work.Change.stay(moved, in: active))
        moved.groupID = team.id
        moved.makkahHotel = "Hotel"
        XCTAssertNoThrow(try Work.Change.stay(moved, in: active))
        for terminal in ["returned", "closed"] {
            page.phase = terminal
            let roster = try Work.Roster(first: page, departureID: departure, role: .manager)
            XCTAssertFalse(roster.canEdit)
            XCTAssertThrowsError(try Work.Change.check(person, in: roster))
            XCTAssertThrowsError(try Work.Change.stay(moved, in: roster))
            XCTAssertThrowsError(try Work.Change.group(team, consent: false, in: roster))
            let jpeg = Data([255,216] + Array(repeating: UInt8(0), count: 12) + [255,217])
            XCTAssertThrowsError(try Work.Change.issue(person, kind: .visa, name: "Ali",
                                                      verified: true, pages: [jpeg], in: roster))
            XCTAssertNoThrow(try Work.Change.revoke(person, document: doc, in: roster))
            let guide = Work.Page(ok: true, canManage: false, role: .guide, revision: 3,
                                  departureID: departure, page: 0, more: false, groups: [], items: [], phase: terminal)
            XCTAssertThrowsError(try Work.Roster(first: guide, departureID: departure, role: .guide))
        }
    }
}
