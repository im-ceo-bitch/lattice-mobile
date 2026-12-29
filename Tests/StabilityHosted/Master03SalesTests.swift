import XCTest
@testable import iumrahBusiness

final class Master03SalesTests: XCTestCase {
    private let group = UUID().uuidString
    private let saleID = UUID().uuidString.lowercased()
    private func passport(_ n: Int) -> ActiveSalePassport {
        ActiveSalePassport(firstName: "Aziz", lastName: "Test", passport: "aa000\(n)",
            nationality: "uzb", sex: "M", birth: "1992-02-29", expiry: "2098-12-01", verified: true)
    }
    private func contact() -> ActiveSaleContact {
        var c = ActiveSaleContact()
        c.name = "Test"
        c.phone = "+998 90 123 45 67"
        c.backupPhone = "+998901234568"
        return c
    }
    private func detail(_ people: [ActiveSaleTraveler]) -> ActiveSaleDetail {
        let sale = ActiveSale(id: saleID, groupID: group, title: "March", category: "Comfort",
            party: 3, unitMinor: 150000, totalMinor: 450000, revision: 9, startDay: 21000,
            changed: 1, state: "draft", hasContact: true)
        return ActiveSaleDetail(ok: true, sale: sale, contact: contact(), travelers: people)
    }

    func testThreeIndependentConfirmationsAndNumbers() {
        func passenger(_ slot: Int, _ num: Int, reviewed: Bool = true) -> ActiveSaleTraveler {
            ActiveSaleTraveler(slot: slot, fields: passport(num), hasDocument: false, pdfVersion: nil,
                verifiedAt: reviewed ? 123 : nil)
        }
        let pair = [passenger(1,1),passenger(2,2)]
        XCTAssertTrue(detail(pair+[passenger(3,3)]).formsReady)
        XCTAssertFalse(detail(pair).formsReady)
        XCTAssertFalse(detail(pair+[passenger(3,3,reviewed: false)]).formsReady)
        XCTAssertFalse(detail(pair+[passenger(3,1)]).formsReady)
        XCTAssertFalse(detail(pair+[passenger(1,3)]).consistent)
        XCTAssertFalse(detail(pair+[passenger(4,3)]).consistent)
    }

    func testContactNeedsSecondDistinctNormalizedNumberAndPermission() {
        var c = contact()
        XCTAssertTrue(c.ready)
        c.backupPhone = ""
        XCTAssertFalse(c.ready)
        c.backupPhone = "+998(90)1234567"
        XCTAssertFalse(c.ready)
        c = contact()
        c.channels = ["email"]
        XCTAssertFalse(c.ready)
        c.notificationConsent = true
        XCTAssertFalse(c.ready)
        c.email = "test@example.invalid"
        XCTAssertTrue(c.ready)
        c.channels = ["unknown"]
        XCTAssertFalse(c.ready)
    }

    func testManualDatesAndDepartureCutoff() throws {
        var f = passport(1)
        XCTAssertTrue(f.ready)
        XCTAssertEqual(f.cleaned.passport,"AA0001")
        XCTAssertEqual(f.cleaned.nationality,"UZB")
        let final = try XCTUnwrap(ActiveSalePassport.day(f.expiry))
        XCTAssertTrue(f.ready(on: final))
        XCTAssertFalse(f.ready(on: final+1))
        XCTAssertNil(ActiveSalePassport.day("1991-02-29"))
        XCTAssertNil(ActiveSalePassport.day("1992-2-29"))
        f.issueDate = "1980-01-01"
        XCTAssertFalse(f.ready)
        f.issueDate = "2020-01-01"
        f.verified = false
        XCTAssertFalse(f.ready)
    }

    func testHoldClockMovesWithoutReloadingVisibleCounts() {
        func inventory(_ time: Int, _ free: Int = 0) -> ActiveSaleInventory {
            ActiveSaleInventory(groupID: group,groupRevision: 4,capacity: 50,reserved: 47,
                held: 3,available: free,now: time,expiresAt: 1900,open: true,current: true)
        }
        let seats = inventory(1000)
        XCTAssertTrue(seats.valid)
        XCTAssertTrue(seats.unchanged(since: inventory(1003)))
        XCTAssertEqual(seats.secondsLeft(elapsed: 899),1)
        XCTAssertEqual(seats.secondsLeft(elapsed: 900),0)
        XCTAssertEqual(seats.secondsLeft(elapsed: 1500),0)
        XCTAssertFalse(inventory(1000,1).valid)
        XCTAssertFalse(inventory(999).valid)
    }

    func testDirectoryRejectsDuplicateSlotAndBrokenContinuation() {
        let row = ActiveSaleClientPage.Row(saleID: saleID,name: "Test",title: "Comfort",
            state: "draft",slot: 1,revision: 4,startDay: 21000)
        XCTAssertTrue(ActiveSaleClientPage(ok:true,more:false,page:0,revision:9,items:[row]).valid)
        XCTAssertFalse(ActiveSaleClientPage(ok:true,more:false,page:0,revision:9,items:[row,row]).valid)
        XCTAssertFalse(ActiveSaleClientPage(ok:true,more:true,page:0,revision:9,items:[row]).valid)
    }

    func testAnEditCanResumeOnlyWhenItsOwnFormIsUnchanged() {
        let old = ActiveSaleTraveler(slot: 1, fields: passport(1), hasDocument: false, pdfVersion: nil, verifiedAt: 111)
        let other = ActiveSaleTraveler(slot: 1, fields: passport(2), hasDocument: false, pdfVersion: nil, verifiedAt: 112)
        let start = detail([old])
        var c = contact()
        c.backupPhone = "+998901111111"
        let revised = ActiveSale(id: saleID, groupID: group, title: "March", category: "Comfort",
            party: 3, unitMinor: 150000, totalMinor: 450000, revision: 10, startDay: 21000,
            changed: 2, state: "draft", hasContact: true)
        let updated = ActiveSaleDetail(ok:true, sale:revised, contact:c, travelers:[other])
        let issue = ActiveSaleEditConflict(base: start, latest: updated, editing: 1)
        XCTAssertNil(issue.retryRevision)
        XCTAssertEqual(issue.changes, ["Резервный номер", "Паломник 1 · номер паспорта"])
        XCTAssertNil(ActiveSaleEditConflict(base: start, latest: updated, editing: 0).retryRevision)
        XCTAssertEqual(ActiveSaleEditConflict(base: start, latest: updated, editing: 2).retryRevision, 10)
    }
}
