import XCTest
@testable import iumrahBusiness

final class Master07VendorTests: XCTestCase {
    private typealias Vendor = SupplyVendor
    private typealias Desk = SupplyDesk

    private func draft() -> Vendor.Draft {
        var value = Vendor.Draft(today: 20_000)
        value.title = "Мекка · два места"
        value.code = " makkah-twin "
        value.amount = "180,05"
        value.capacity = "25"
        value.deposit = "12,50"
        return value
    }

    func testStableCodeCalendarAndMinorUnits() throws {
        var value = draft()
        let command = try XCTUnwrap(value.command())
        XCTAssertEqual(command.code, "MAKKAH-TWIN")
        XCTAssertEqual(command.tariffMinor, 18_005)
        XCTAssertEqual(command.depositBps, 1250)
        XCTAssertEqual(command.revision, 0)
        let data = try JSONEncoder().encode(command)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertNil(json["supplier"])
        XCTAssertNil(json["supplierName"])
        value.code = "Рейс"
        XCTAssertNil(value.command())
        value = draft()
        value.endDay = value.startDay + 731
        XCTAssertNil(value.command())
        value.endDay -= 1
        XCTAssertNotNil(value.command())
    }

    func testWholePercentageAndCapacityBoundaries() {
        var value = draft()
        for invalid in ["01.001", "1e2", "-1", "100.01", ""] {
            value.deposit = invalid
            XCTAssertNil(value.command())
        }
        value.deposit = "100.00"
        XCTAssertEqual(value.command()?.depositBps, 10_000)
        value.deposit = "0"
        value.capacity = "0"
        value.amount = "10000000"
        XCTAssertEqual(value.command()?.tariffMinor, 1_000_000_000)
        value.amount = "10000000,01"
        XCTAssertNil(value.command())
        value = draft()
        value.hold = "4"
        XCTAssertNil(value.command())
        value.hold = "1441"
        XCTAssertNil(value.command())
        value.hold = "5"
        XCTAssertNotNil(value.command())
    }

    func testInclusiveOverridesAndSoldOutDays() throws {
        var value = draft()
        value.addPeriod()
        value.periods[0].endDay += 1
        value.periods[0].capacity = "0"
        value.addPeriod()
        XCTAssertEqual(value.periods[1].startDay, value.startDay + 2)
        let command = try XCTUnwrap(value.command())
        XCTAssertEqual(command.exceptions[0].capacity, 0)
        value.periods[1].startDay -= 1
        XCTAssertNil(value.command())
        value.periods[1].startDay += 1
        value.periods[1].endDay = value.endDay + 1
        XCTAssertNil(value.command())
        value.periods[1].endDay = value.endDay
        XCTAssertFalse(value.canAddPeriod)
        value.addPeriod()
        XCTAssertEqual(value.periods.count, 2)
    }

    func testArchivingAndRestoringKeepOneResource() throws {
        let draft = draft()
        let stock = Desk.Stock(id: draft.id, revision: 4, supplier: "hotel", supplierName: "Inn",
            component: "hotel", code: "TWIN", title: "Twin", unit: "room_night", currency: "SAR",
            capacity: 20, tariffMinor: 12_000, startDay: 20_000, endDay: 20_200,
            releaseDays: 5, paymentDays: 3, cancelDays: 10, depositBps: 2567, holdMinutes: 30,
            published: false, archived: true, exceptions: [])
        var edit = Vendor.Draft(stock)
        let restore = try XCTUnwrap(edit.command())
        XCTAssertEqual(restore.id, stock.id)
        XCTAssertEqual(restore.revision, 4)
        XCTAssertFalse(restore.archived)
        XCTAssertFalse(restore.published)
        XCTAssertFalse(restore.matches(stock))
        var earlier = try XCTUnwrap(edit.command(archived: true))
        earlier.revision = 3
        XCTAssertTrue(earlier.matches(stock))
        edit.code = "NEW"
        XCTAssertNil(edit.command())
        edit.code = stock.code
        edit.currency = "USD"
        XCTAssertNil(edit.command())
    }

    private func order(_ status: String) -> Desk.Order {
        let spec = Desk.Spec(departure: UUID().uuidString, groupID: UUID().uuidString.lowercased(),
            component: "hotel", source: "catalog", startDay: 20_000, endDay: 20_000,
            quantity: 3, listingID: UUID().uuidString.lowercased(), listingRevision: 1)
        let rate = Desk.Quote(title: "Twin", code: "TWIN", unit: "room_night", currency: "USD",
            days: [.init(day: spec.startDay, capacity: 10, available: 3, deficit: 0, tariffMinor: 15000)],
            totalMinor: 45000, depositMinor: 4500, commitmentMinor: 0, cancelAt: 150, releaseAt: 160,
            paymentAt: 180, holdMinutes: 20, canHold: true, canRequest: true, canRecord: false, token: "")
        return Desk.Order(id: UUID().uuidString.lowercased(), revision: 1, agency: "agency", agencyName: "Travel",
            supplier: status == "recorded" ? nil : "hotel", supplierName: "Inn", spec: spec,
            status: status, created: 10, changed: 10, expires: 100, reference: nil, note: nil, quote: rate,
            events: [.init(action: "request", org: "agency", created: 10, reference: nil, tariffMinor: nil)])
    }

    func testAuthorityAndExpiryGateBothSides() {
        let request = order("requested")
        XCTAssertEqual(Vendor.actions(request, org: "hotel", now: 99), [.quote,.reject])
        XCTAssertEqual(Vendor.actions(request, org: "agency", now: 99), [.cancel])
        XCTAssertEqual(Vendor.actions(request, org: "other", now: 99), [])
        XCTAssertEqual(Vendor.actions(request, org: "hotel", now: 100), [])
        XCTAssertEqual(Vendor.actions(order("quoted"), org: "agency", now: 99), [.submit,.cancel])
        XCTAssertEqual(Vendor.actions(order("confirmed"), org: "agency", now: 149), [.cancel])
        XCTAssertEqual(Vendor.actions(order("confirmed"), org: "agency", now: 150), [])
        XCTAssertEqual(Vendor.actions(order("cancelPending"), org: "hotel", now: 151), [.approveCancel,.refuseCancel])
        XCTAssertEqual(Vendor.actions(order("cancelled"), org: "hotel", now: 151), [])
    }

    func testActionSpecificProofsAndNegotiatedTariff() {
        for action in [Vendor.Action.confirm, .reject, .approveCancel, .refuseCancel] {
            let detail = order(action == .confirm || action == .reject ? "pending" : "cancelPending")
            XCTAssertNil(action.command(order: detail, org: "hotel", now: 50, text: " "))
            XCTAssertNil(action.command(order: detail, org: "hotel", now: 50, text: String(repeating: "X", count: 121)))
            XCTAssertEqual(action.command(order: detail, org: "hotel", now: 50, text: " ABC ")?.reference, "ABC")
        }
        let quote = Vendor.Action.quote.command(order: order("requested"), org: "hotel", now: 80, text: "151,75")
        XCTAssertEqual(quote?.tariffMinor, 15175)
        XCTAssertNil(quote?.reference)
        XCTAssertNil(Vendor.Action.cancel.command(order: order("recorded"), org: "agency", now: 110, text: ""))
        XCTAssertNotNil(Vendor.Action.cancel.command(order: order("confirmed"), org: "agency", now: 110, text: ""))
    }

    func testSupplierCalendarVerifiesIdentityEveryDayAndBlackout() {
        let stock = Desk.Stock(id: UUID().uuidString.lowercased(), revision: 3, supplier: "hotel", supplierName: "Inn",
            component: "hotel", code: "KING", title: "King", unit: "room_night", currency: "USD",
            capacity: 25, tariffMinor: 12_500, startDay: 20_000, endDay: 20_001,
            releaseDays: 5, paymentDays: 3, cancelDays: 10, depositBps: 1000, holdMinutes: 30,
            published: true, archived: false,
            exceptions: [.init(startDay: 20_001, endDay: 20_001, capacity: 0, tariffMinor: 18_000)])
        func calendar(_ days: [Vendor.CalendarDay]) -> Vendor.Calendar {
            .init(ok: true, org: "hotel", uid: "owner", now: 1234, stock: stock, days: days)
        }
        let free = Vendor.CalendarDay(day: 20_000, capacity: 25, held: 2, committed: 1, available: 22, tariffMinor: 12_500)
        let closed = Vendor.CalendarDay(day: 20_001, capacity: 0, held: 0, committed: 0, available: 0, tariffMinor: 18_000)
        let wrong = Vendor.CalendarDay(day: 20_000, capacity: 25, held: 2, committed: 1, available: 23, tariffMinor: 12_500)
        let good = calendar([free, closed])
        XCTAssertTrue(good.valid(org: "hotel", actor: "owner", id: stock.id))
        XCTAssertFalse(good.valid(org: "other", actor: "owner", id: stock.id))
        XCTAssertFalse(good.valid(org: "hotel", actor: "other", id: stock.id))
        XCTAssertFalse(good.valid(org: "hotel", actor: "owner", id: "wrong"))
        for invalid in [[wrong, closed], [free, free], [closed, free], [free]] {
            XCTAssertFalse(calendar(invalid).valid(org: "hotel", actor: "owner", id: stock.id))
        }
    }

    func testContractSelectionDefaultsClosedAndNeverWidensSilently() throws {
        var value = draft()
        let publicPrice = try XCTUnwrap(value.command())
        XCTAssertEqual(publicPrice.contractIDs, [])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(publicPrice)) as? [String:Any])
        XCTAssertEqual(body["contractIDs"] as? [String], [])
        value.published = false
        XCTAssertNil(value.command())
        value.setScope(.selected)
        XCTAssertNil(value.command())
        let id = UUID().uuidString.lowercased()
        let rate = Vendor.Rate(component: "hotel", unit: "room_night", currency: "USD",
                               startDay: 20_001, endDay: 20_010, number: "Q1", tariffMinor: 11_000)
        XCTAssertTrue(value.allowContract(id, rate: rate))
        XCTAssertFalse(value.allowContract(id, rate: rate))
        XCTAssertFalse(value.allowContract("bad", rate: rate))
        XCTAssertEqual(value.command()?.contractIDs, [id])
        value.currency = "SAR"
        XCTAssertNil(value.command())
        value.currency = "USD"
        value.startDay = 20_011
        XCTAssertNil(value.command())
        value.startDay = 20_010
        XCTAssertEqual(value.command()?.contractIDs, [id])
        value.removeContract(id)
        XCTAssertNil(value.command())
        value.setScope(.all)
        let unrestricted = try XCTUnwrap(value.command())
        XCTAssertNil(unrestricted.contractIDs)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(unrestricted)) as? [String:Any])
        XCTAssertNil(json["contractIDs"])
    }

    func testExistingContractIDsRemainScopedAcrossArchiveAndCanBeRemoved() throws {
        let id = UUID().uuidString.lowercased()
        let stock = Desk.Stock(id: UUID().uuidString.lowercased(), revision: 8, supplier: "hotel", supplierName: "Inn",
            component: "hotel", code: "STD", title: "Standard", unit: "room_night", currency: "SAR",
            capacity: 20, tariffMinor: 12_000, startDay: 20_000, endDay: 20_200,
            releaseDays: 0, paymentDays: 3, cancelDays: 10, depositBps: 2567, holdMinutes: 30,
            published: true, archived: false, exceptions: [], contractIDs: [id])
        var edit = Vendor.Draft(stock)
        XCTAssertEqual(edit.contractScope, .selected)
        XCTAssertEqual(edit.command(archived: true)?.contractIDs, [id])
        edit.removeContract(id)
        XCTAssertNil(edit.command())
        edit.setScope(.none)
        XCTAssertEqual(edit.command()?.contractIDs, [])
        var incorrect = try XCTUnwrap(edit.command())
        incorrect.revision = 7
        XCTAssertFalse(incorrect.matches(stock))
    }
}
