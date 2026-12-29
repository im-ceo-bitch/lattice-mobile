import XCTest
@testable import iumrahBusiness

final class Master05CashTests: XCTestCase {
    private let fixture = """
    {"ok":true,"org":"travel","uid":"staff","mode":"cashier","revision":10,"now":1000,
     "owner":false,"cashier":true,"canCollect":true,"canRequest":false,
     "accounts":[{"id":"staff","canOpen":false,"canRecover":false,"balanceMinor":15500,"pendingMinor":3000}],
     "members":[{"id":"staff","label":"Кассир","role":"viewer","cashier":true}],
     "pockets":[{"account":"staff","currency":"USD","amountMinor":500,"bookMinor":500,"pendingMinor":0,"pendingBookMinor":0},
                {"account":"staff","currency":"UZS","amountMinor":187500000,"bookMinor":15000,"pendingMinor":37500000,"pendingBookMinor":3000}],
     "checks":[{"account":"staff","changed":80,"balanced":false,"dirty":false,"note":"Пересчёт",
                "differenceMinor":0,"discrepancies":[{"currency":"UZS","expectedMinor":187500000,"actualMinor":187499900}]}],
     "groups":[],"sales":[],"pending":[],"entries":[],"moreEntries":false,"moreSales":false,"morePending":false,
     "shift":{"since":80,"openingMinor":15500,"incomingMinor":0,"outgoingMinor":0,"expectedMinor":15500}}
    """

    private func decode(_ modified: String? = nil) throws -> AgencyFinance {
        try JSONDecoder().decode(AgencyFinance.self, from: Data((modified ?? fixture).utf8))
    }

    func testExactForeignAmountsAndRateBounds() {
        XCTAssertEqual(FinanceAmount.rate(" 12,5 "), 12_500_000)
        XCTAssertEqual(FinanceAmount.rate("0.000001"), 1)
        XCTAssertEqual(FinanceAmount.rate("1000000"), 1_000_000_000_000)
        for text in ["0", "1000000.000001", "1.1234567", "1 234", "3.", "-5", ".2", "3e4", "３"] {
            XCTAssertNil(FinanceAmount.rate(text), text)
        }
        XCTAssertEqual(FinanceAmount.prorate(1, by: 1, over: 2), 1)
        XCTAssertNil(FinanceAmount.prorate(1, by: 1, over: 3))
        let limit = FinanceAmount.maxMinor
        XCTAssertEqual(FinanceAmount.prorate(limit, by: limit, over: limit), limit)
        XCTAssertNil(FinanceAmount.prorate(limit, by: limit, over: 1))
        XCTAssertNil(FinanceAmount.prorate(5, by: 1, over: 0))
        let maxReceipt = FinanceTender(amount: "5000000000000", currency: "UZS", rate: "1000000")
        XCTAssertEqual(maxReceipt.bookValue(from: nil), 500_000_000)
    }

    func testForeignRemainderAndReservedFunds() throws {
        let snapshot = try decode()
        let som = try XCTUnwrap(snapshot.balances(for: "staff").last)
        XCTAssertEqual(som.availableMinor, 150_000_000)
        XCTAssertEqual(som.cost(of: 150_000_000), 12_000)
        XCTAssertNil(som.cost(of: 150_000_001))
        // Reserved amount was collected at a different rate. Never spend or reprice it.
        let varied = AgencyFinance.Pocket(account: "staff", currency: "SAR", amountMinor: 500, bookMinor: 125,
                                         pendingMinor: 100, pendingBookMinor: 27)
        XCTAssertEqual(varied.cost(of: 200), 49)
        XCTAssertEqual(varied.cost(of: 400), 98)
        XCTAssertNil(varied.cost(of: 399))
        XCTAssertNil(varied.cost(of: 1))
        XCTAssertNil(FinanceTender(amount: "1", currency: "EUR").bookValue(from: varied))
    }

    func testSplitAndExternalConfirmation() throws {
        let tender = FinanceTender(amount: "1250000", currency: "UZS", rate: "12500",
                                   split: true, bankPart: "60,5", reference: " A1/2026-24.1_B ")
        let value = try XCTUnwrap(tender.bookValue(from: nil))
        var command = FinanceCommand(revision: 10, kind: "collect", amountMinor: value, note: "Выписка")
        tender.apply(to: &command, incoming: true, requiresReference: true)
        XCTAssertEqual(command.amountMinor, 10_000)
        XCTAssertEqual(command.bankPartMinor, 6050)
        XCTAssertEqual(command.currency, "UZS")
        XCTAssertEqual(command.rateMicros, 12_500_000_000)
        XCTAssertEqual(command.nativeMinor, 125_000_000)
        XCTAssertEqual(command.bankReference, "A1/2026-24.1_B")
        XCTAssertTrue(FinanceAmount.validBankReference(tender.bankReference))
        for ref in ["", "AB", "ABC 1", "A\nB", "СЧЁТ", "A+1", "IU9.pay.ab", "iu8.test", String(repeating: "Z", count: 81)] {
            XCTAssertFalse(FinanceAmount.validBankReference(ref))
        }
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
        XCTAssertEqual(payload["id"] as? String, command.id)
        XCTAssertEqual(payload["bankPartMinor"] as? Int, 6050)
        XCTAssertNil(payload["counts"])
        var refund = FinanceCommand(revision: 11, kind: "refund")
        FinanceTender(amount: "1", currency: "EUR", rate: "old").apply(to: &refund, incoming: false, requiresReference: false)
        XCTAssertNil(refund.rateMicros)
        XCTAssertNil(refund.bankReference)
        XCTAssertNil(refund.bankPartMinor)
    }

    func testPhysicalCountDoesNotInventFXGainOrHideDiscrepancy() throws {
        let snapshot = try decode()
        XCTAssertTrue(snapshot.valid(for: "travel", actor: "staff", sale: nil, group: nil))
        XCTAssertNil(snapshot.reconcile(account: "staff", text: ["USD": "5"]))
        XCTAssertNil(snapshot.reconcile(account: "bank", text: ["USD": "5"]))
        XCTAssertNil(snapshot.reconcile(account: "staff", text: ["USD": "5", "UZS": "0", "EUR": "1"]))
        let exact = try XCTUnwrap(snapshot.reconcile(account: "staff", text: ["USD": "5", "UZS": "1875000"]))
        XCTAssertFalse(exact.mismatch)
        XCTAssertEqual(exact.amountMinor, 15500)
        let missing = try XCTUnwrap(snapshot.reconcile(account: "staff", text: ["USD": "5", "UZS": "1874999"]))
        XCTAssertEqual(missing.amountMinor, exact.amountMinor)
        XCTAssertEqual(missing.counts["UZS"], 187_499_900)
        XCTAssertTrue(missing.mismatch)
        let empty = try XCTUnwrap(snapshot.reconcile(account: "staff", text: ["USD": "0", "UZS": "0"]))
        XCTAssertTrue(empty.mismatch)
        XCTAssertEqual(empty.amountMinor, 15000)
    }

    func testOwnerSeesBankGapAndUTCActivityOnlyOnce() throws {
        let owner = """
        {"ok":true,"org":"travel","uid":"lead","mode":"hybrid","revision":8,"now":864500,
         "owner":true,"cashier":false,"canCollect":true,"canRequest":true,
         "members":[{"id":"lead","label":"Владелец","role":"owner","cashier":false}],
         "accounts":[{"id":"lead","canOpen":false,"canRecover":false,"balanceMinor":4500000,"pendingMinor":0},
                     {"id":"bank","canOpen":false,"canRecover":false,"balanceMinor":2500000,"pendingMinor":0}],
         "pockets":[{"account":"lead","currency":"USD","amountMinor":4500000,"bookMinor":4500000,"pendingMinor":0,"pendingBookMinor":0},
                    {"account":"bank","currency":"USD","amountMinor":2500000,"bookMinor":2500000,"pendingMinor":0,"pendingBookMinor":0}],
         "checks":[{"account":"bank","changed":864100,"balanced":true,"dirty":false,"note":"Выписка","differenceMinor":0,"discrepancies":[]}],
         "entries":[{"id":"00000000-0000-4000-8000-000000000001","kind":"bankCheck","actor":"lead","source":"bank","note":"Выписка",
                     "expectedMinor":2500000,"seq":8,"created":864100,"amountMinor":2500000,"discrepancies":[]}],
         "recentDays":[{"day":10,"receivedMinor":7000000,"refundedMinor":0,"expenseMinor":0}],
         "groups":[{"id":"G","title":"Комфорт","manual":true,"startDay":20,"party":50,"count":50,"paidCount":46,"totalMinor":7500000,
                    "paidMinor":7000000,"dueMinor":500000,"expenseMinor":0}],
         "sales":[],"pending":[],"moreEntries":false,"moreSales":false,"morePending":false,
         "totals":{"salesMinor":7500000,"receivedMinor":7000000,"refundedMinor":0,"dueMinor":500000,"expenseMinor":0,"bankMinor":2500000,
                   "cashMinor":4500000,"payableMinor":3170000,"openingMinor":0,"paidGroups":0,"partialGroups":1,"unpaidGroups":0,
                   "dayMinor":7000000,"weekMinor":7000000,"monthMinor":7000000},
         "shift":{"openingMinor":0,"incomingMinor":4500000,"outgoingMinor":0,"expectedMinor":4500000}}
        """
        let snapshot = try decode(owner)
        XCTAssertTrue(snapshot.valid(for: "travel", actor: "lead", sale: nil, group: nil))
        XCTAssertEqual(snapshot.totals?.bankGap, 670000)
        XCTAssertEqual(snapshot.recentDays?.first?.receivedMinor, 7000000)
        XCTAssertEqual(snapshot.groups.first?.manual, true)
        XCTAssertFalse(snapshot.closed(group: "G"))
        let closed = try decode(owner.replacingOccurrences(of: #""manual":true"#, with: #""manual":true,"phase":"closed""#))
        XCTAssertTrue(closed.valid(for: "travel", actor: "lead", sale: nil, group: nil))
        XCTAssertTrue(closed.closed(group: "g"))
        XCTAssertFalse(closed.closed(group: nil))
        XCTAssertEqual(snapshot.entries.first?.discrepancies, [])
        let oldMismatch = owner.replacingOccurrences(of: #""amountMinor":2500000,"discrepancies":[]"#,
            with: #""amountMinor":2499999,"discrepancies":[{"currency":"USD","expectedMinor":2500000,"actualMinor":2499999}]"#)
        XCTAssertTrue(try decode(oldMismatch).valid(for: "travel", actor: "lead", sale: nil, group: nil))
        let swapped = owner.replacingOccurrences(of: #""cashMinor":4500000"#, with: #""cashMinor":2500000"#)
            .replacingOccurrences(of: #""bankMinor":2500000"#, with: #""bankMinor":4500000"#)
        XCTAssertFalse(try decode(swapped).valid(for: "travel", actor: "lead", sale: nil, group: nil))
        let leaked = fixture.replacingOccurrences(of: #""sales":[]"#,
            with: #""sales":[],"recentDays":[{"day":0,"receivedMinor":1,"refundedMinor":0,"expenseMinor":0}]"#)
        XCTAssertFalse(try decode(leaked).valid(for: "travel", actor: "staff", sale: nil, group: nil))
    }

    func testSaleLockWithoutCompanyTotals() throws {
        let manager = fixture.replacingOccurrences(of: #""role":"viewer""#, with: #""role":"operator""#)
            .replacingOccurrences(of: #""canRequest":false"#, with: #""canRequest":true"#)
            .replacingOccurrences(of: #""sales":[]"#, with: """
            "sales":[{"id":"sale","groupID":"G","title":"Комфорт","actor":"staff","startDay":10,
            "party":1,"totalMinor":1000,"paidMinor":1000,"dueMinor":0,"phase":"closed"}]
            """)
        let closed = try decode(manager)
        XCTAssertTrue(closed.valid(for: "travel", actor: "staff", sale: "sale", group: nil))
        XCTAssertTrue(closed.closed(group: nil, sale: "SALE"))
        XCTAssertTrue(closed.closed(group: "G"))
        XCTAssertFalse(closed.closed(group: "other"))
        for phase in ["planned", "gathering", "departed", "returned"] {
            let active = try decode(manager.replacingOccurrences(of: "closed", with: phase))
            XCTAssertTrue(active.valid(for: "travel", actor: "staff", sale: "sale", group: nil))
            XCTAssertFalse(active.closed(group: "G", sale: "sale"))
        }
        let invalid = try decode(manager.replacingOccurrences(of: "closed", with: "unsupported"))
        XCTAssertFalse(invalid.valid(for: "travel", actor: "staff", sale: "sale", group: nil))
    }

    func testUntrustedBalancesAndChecksNeverAppear() throws {
        for (old, new) in [
            (#""bookMinor":15000"#, #""bookMinor":15001"#),
            (#""pendingBookMinor":3000"#, #""pendingBookMinor":2999"#),
            (#""currency":"UZS""#, #""currency":"USD""#),
            (#""currency":"UZS""#, #""currency":"GBP""#),
            (#""account":"staff""#, #""account":"bank""#),
            (#""balanced":false"#, #""balanced":true"#),
            (#""checks":"#, #""unexpected":"#),
            (#""pendingMinor":37500000"#, #""pendingMinor":200000000"#),
            (#""actualMinor":187499900"#, #""actualMinor":-1"#)
        ] {
            let snapshot = try decode(fixture.replacingOccurrences(of: old, with: new))
            XCTAssertFalse(snapshot.valid(for: "travel", actor: "staff", sale: nil, group: nil), new)
        }
    }
}
