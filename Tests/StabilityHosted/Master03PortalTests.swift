import Foundation
import XCTest
@testable import iumrahBusiness

final class Master03PortalTests: XCTestCase {
    private typealias Portal = ActiveSalePortal

    private func state(_ region: Portal.Scope = .uz, paid: Int = 0) -> Portal {
        Portal(region: region, scope: paid > 0 ? .uz : nil, checked: nil, paymentChecked: nil,
               paidMinor: paid, documents: nil, payment: nil, canReserve: paid > 0, canFinish: false)
    }

    func testDocumentNumbersAndExactInvoiceAmount() throws {
        let portal = state()
        var draft = Portal.Draft(portal)
        draft.registration = "REG/2026"
        draft.contract = "A_789"
        draft.invoice = "INV-1001"
        draft.amount = "4500,00"
        XCTAssertNil(draft.command(state: portal, revision: 6, total: 450000))
        draft.confirmed = true
        let response = try XCTUnwrap(draft.command(state: portal, revision: 6, total: 450000))
        XCTAssertEqual(response.expectedRevision, 6)
        XCTAssertEqual(response.kind, "uz")
        XCTAssertEqual(response.amountMinor, 450000)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
        XCTAssertNil(object["receipt"])
        draft.amount = "4500.001"
        XCTAssertNil(draft.command(state: portal, revision: 6, total: 450000))
        draft.amount = "4499.99"
        XCTAssertNil(draft.command(state: portal, revision: 6, total: 450000))
        draft.amount = "4500"
        draft.invoice = "INV-001\nname"
        XCTAssertNil(draft.command(state: portal, revision: 6, total: 450000))
        draft.invoice = "INV-001"
        draft.date = Date().addingTimeInterval(172800)
        XCTAssertNil(draft.command(state: portal, revision: 6, total: 450000))
    }

    func testUnknownScopeRequiresAnExplicitChoiceAndCannotOverrideUZ() {
        let unknown = state(.unknown)
        var draft = Portal.Draft(unknown)
        draft.confirmed = true
        XCTAssertNil(draft.command(state: unknown, revision: 1, total: 1))
        draft.choice = .other
        XCTAssertEqual(draft.command(state: unknown, revision: 1, total: 1)?.kind, "other")
        XCTAssertNil(draft.command(state: state(), revision: 1, total: 1))
    }

    func testPaymentMatchesReceivedTotalNotBookingPrice() throws {
        let portal = state(paid: 300000)
        var draft = Portal.Draft(portal)
        draft.confirmed = true
        draft.amount = "4500"
        draft.receipt = "PAY-008"
        XCTAssertNil(draft.command(state: portal, revision: 8, total: 450000))
        draft.amount = "3000"
        let command = try XCTUnwrap(draft.command(state: portal, revision: 8, total: 450000))
        XCTAssertEqual(command.kind, "payment")
        XCTAssertEqual(command.amountMinor, 300000)
        XCTAssertNil(command.invoice)
        XCTAssertNil(command.contract)
        XCTAssertNil(command.registration)
    }

    func testLimitsAndCalendarDayAtTashkentMidnight() {
        XCTAssertNil(Portal.reference("...."))
        XCTAssertNil(Portal.reference(String(repeating: "A", count: 81)))
        for amount in ["1.", "9.111", "1e5", "-500", ".43", "0,0.5", "1000000000000000000000000"] {
            XCTAssertNil(Portal.minor(amount))
        }
        let day = Portal.date(21000)
        XCTAssertEqual(Portal.day(day.addingTimeInterval(-1)), 20999)
        XCTAssertEqual(Portal.day(day), 21000)
        XCTAssertEqual(Portal.day(day.addingTimeInterval(86399)), 21000)
    }
}
