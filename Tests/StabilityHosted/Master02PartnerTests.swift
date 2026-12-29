import Foundation
import XCTest
@testable import iumrahBusiness

final class Master02PartnerTests: XCTestCase {
    private let company = "3b1433b1-e178-40b8-bd6e-b7da3eb8217b"
    private let rate = "2c0fe4f5-f2d7-491a-a6e6-29c7c87048a7"

    private func partner(archived: Bool = false) -> AgencyPartner {
        .init(id: company, name: "Hotel", kind: .hotel, contact: "", revision: 2,
              archived: archived, author: "employee", editor: "employee", created: 100, changed: 100)
    }

    private func contract(archived: Bool = false, partner: String? = nil) -> AgencyPartnerContract {
        .init(id: rate, partner: partner ?? company, number: "A-26", kind: .quota,
              startDay: 20819, endDay: 20847, releaseDays: 7, paymentDays: 10,
              tariffMinor: 5_020, currency: "SAR", unit: .roomNight, quota: 25,
              revision: 4, archived: archived, author: "owner", editor: "admin", created: 100, changed: 200)
    }

    func testMatchingRatesIncludeBothEdgesAndExcludeArchive() {
        let valid = AgencyPartnerDirectory(ok: true, partners: [partner()], contracts: [contract()])
        XCTAssertTrue(valid.isValid)
        XCTAssertEqual(valid.available(for: 20819, kind: .hotel), [contract()])
        XCTAssertEqual(valid.available(for: 20847), [contract()])
        XCTAssertTrue(valid.available(for: 20847, kind: .flight).isEmpty)
        XCTAssertTrue(valid.available(for: 20818).isEmpty)
        XCTAssertTrue(valid.available(for: 20848).isEmpty)
        let old = AgencyPartnerDirectory(ok: true, partners: [partner(archived: true)], contracts: [contract()])
        let expired = AgencyPartnerDirectory(ok: true, partners: [partner()], contracts: [contract(archived: true)])
        XCTAssertTrue(old.available(for: 20820).isEmpty)
        XCTAssertTrue(expired.available(for: 20820).isEmpty)
    }

    func testDuplicateIdentifiersAndForeignRatesFailClosed() {
        let foreign = AgencyPartnerDirectory(ok: true, partners: [partner()], contracts: [contract(partner: "other")])
        XCTAssertFalse(foreign.isValid)
        XCTAssertTrue(foreign.available(for: 20820).isEmpty)
        XCTAssertFalse(AgencyPartnerDirectory(ok: true, partners: [partner(),partner()], contracts: []).isValid)
        XCTAssertFalse(AgencyPartnerDirectory(ok: true, partners: [partner()], contracts: [contract(),contract()]).isValid)
        XCTAssertFalse(AgencyPartnerDirectory(ok: false, partners: [], contracts: []).isValid)
    }

    func testExactTariffAndCurrencyInput() {
        XCTAssertEqual(AgencyPartnerRules.minor("0,01"), 1)
        XCTAssertEqual(AgencyPartnerRules.minor("10,5"), 1_050)
        XCTAssertEqual(AgencyPartnerRules.minor("25.20"), 2_520)
        XCTAssertEqual(AgencyPartnerRules.minor("10000000000"), AgencyPartnerRules.maxAmount)
        for input in ["", "0", "-1", ".6", "3.", "1.2.3", "2.009", "1e3", "10000000000.01", "٤٢"] {
            XCTAssertNil(AgencyPartnerRules.minor(input), input)
        }
        for value in [1,20,100,123456,AgencyPartnerRules.maxAmount] {
            XCTAssertEqual(AgencyPartnerRules.minor(AgencyPartnerRules.editAmount(value)), value)
        }
    }

    func testOriginalIsMandatoryOnlyOnceAndNeverSentOnCorrection() throws {
        var terms = AgencyContractWrite(nil, partnerRevision: 2, today: 20819)
        terms.number = "H-31"; terms.tariffMinor = 175
        XCTAssertFalse(terms.valid)
        terms.pdf = Data(("%PDF-1.4\n" + String(repeating: " ", count: 20) + "%%EOF").utf8)
        XCTAssertTrue(terms.valid)
        terms.kind = .quota
        XCTAssertFalse(terms.valid)
        terms.quota = 25
        XCTAssertTrue(terms.valid)
        terms.endDay = 20818
        XCTAssertFalse(terms.valid)
        var edit = AgencyContractWrite(contract(), partnerRevision: 2)
        XCTAssertTrue(edit.valid)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(edit)) as? [String: Any])
        XCTAssertNil(wire["pdf"])
        XCTAssertEqual(wire["unit"] as? String, "room_night")
        XCTAssertEqual(wire["partnerRevision"] as? Int, 2)
        XCTAssertEqual(wire["revision"] as? Int, 4)
        edit.pdf = terms.pdf
        XCTAssertFalse(edit.valid)
    }

    func testDepartureCalendarUsesSaudiMidnight() {
        let midnight = Date(timeIntervalSince1970: Double(20819 * 86400 - 10800))
        XCTAssertEqual(AgencyPartnerRules.day(midnight), 20819)
        XCTAssertEqual(AgencyPartnerRules.day(midnight.addingTimeInterval(-1)), 20818)
        for day in [0, 20819, 47846] {
            XCTAssertEqual(AgencyPartnerRules.day(AgencyPartnerRules.date(day)), day)
        }
    }
}
