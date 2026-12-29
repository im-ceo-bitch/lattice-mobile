import Foundation
import XCTest
@testable import iumrahBusiness

final class Master08CollectionTests: XCTestCase {
    private typealias Pay = PayCollection
    private let sale = "50000000-0000-4000-8000-000000000001"
    private let order = "60000000-0000-4000-8000-000000000002"
    private let claim = "70000000-0000-4000-8000-000000000003"
    private var validLink: String {
        "https://iumrah-backend.helloiumrah.workers.dev/api/business/v1/pay#" + order + "." + String(repeating: "x", count: 43)
    }

    private func item(_ status: Pay.Status, url: String? = nil, gross: Int = 0, debited: Int = 0,
                      captured: Int = 0, cases: [Pay.ReturnCase] = []) -> Pay.Item {
        Pay.Item(id: order, status: status, amountMinor: 150_000, onlineMinor: gross, refundedMinor: debited,
                 capturedMinor: captured, disputedMinor: 0, updated: 990, expires: 1600, url: url, returns: cases)
    }

    private func snapshot(_ item: Pay.Item? = nil, paid: Int = 300_000, revision: Int? = nil,
                          owner: Bool = true, enabled: Bool = true, sandbox: Bool = true,
                          reduction: Int? = nil, _ allowed: [Pay.Action]? = nil) -> Pay {
        Pay(ok: true, org: "agency", uid: "actor", saleID: sale, now: 1000,
            revision: revision ?? (item == nil ? 0 : 1), enabled: enabled, sandbox: sandbox, owner: owner,
            totalMinor: 450_000, paidMinor: paid, dueMinor: 450_000 - paid - (reduction ?? 0),
            allowed: allowed ?? (item == nil ? [.create] : [.refresh]), item: item, issue: nil,
            reductionMinor: reduction)
    }
    private func valid(_ p: Pay) -> Bool {
        p.valid(org: "agency", actor: "actor", sale: sale, isOwner: p.owner)
    }

    func testCashFirstCaptureAndCreditedAmountsAreSeparate() throws {
        let cash = snapshot()
        XCTAssertTrue(valid(cash))
        let create = try XCTUnwrap(cash.command(.create))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(create)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "action", "revision", "amountMinor"])
        XCTAssertEqual(object["amountMinor"] as? Int, 150_000)
        let captured = snapshot(item(.captured, captured: 150_000), [.refresh, .reconcile])
        XCTAssertTrue(valid(captured))
        XCTAssertEqual(captured.dueMinor, 150_000)
        let credited = snapshot(item(.settled, gross: 150_000, captured: 150_000), paid: 450_000)
        XCTAssertTrue(valid(credited))
        XCTAssertEqual(credited.dueMinor, 0)
        XCTAssertNil(credited.command(.create))
        XCTAssertFalse(valid(snapshot(item(.settled, gross: 150_001), paid: 450_000)))
        XCTAssertFalse(valid(snapshot(item(.refunded, gross: 150_000, debited: 150_001))))
        XCTAssertFalse(valid(snapshot(item(.settled, gross: 150_000), paid: 100_000)))
    }

    func testOnlyExactServerQRUntilDeadline() {
        let open = item(.open, url: validLink)
        XCTAssertTrue(valid(snapshot(open)))
        XCTAssertEqual(open.paymentLink(at: 1599)?.absoluteString, validLink)
        XCTAssertNil(open.paymentLink(at: 1600))
        XCTAssertNil(item(.review, url: validLink).paymentLink(at: 1100))
        let unsafe = [
            validLink.replacingOccurrences(of: order, with: claim),
            validLink.replacingOccurrences(of: "https:", with: "http:"),
            validLink.replacingOccurrences(of: ".dev/", with: ".dev.evil.example/"),
            validLink.replacingOccurrences(of: "pay#", with: "pay?x#"),
            validLink.replacingOccurrences(of: "https://", with: "https://user@"),
            String(validLink.dropLast()), String(validLink.dropLast()) + "/",
            validLink + "#", validLink + "?test=1"
        ]
        for url in unsafe {
            let candidate = item(.open, url: url)
            XCTAssertNil(candidate.paymentLink(at: 1000))
            XCTAssertFalse(valid(snapshot(candidate)))
        }
        XCTAssertFalse(valid(snapshot(open, paid: 400_000)))
    }

    func testScopeAndOperatorCapabilitiesFailClosed() {
        let cash = snapshot()
        XCTAssertFalse(cash.valid(org: "other", actor: "actor", sale: sale, isOwner: true))
        XCTAssertFalse(cash.valid(org: "agency", actor: "other", sale: sale, isOwner: true))
        XCTAssertFalse(cash.valid(org: "agency", actor: "actor", sale: order, isOwner: true))
        XCTAssertFalse(cash.valid(org: "agency", actor: "actor", sale: sale, isOwner: false))
        XCTAssertFalse(valid(snapshot(enabled: false)))
        XCTAssertFalse(valid(snapshot(sandbox: false)))
        XCTAssertFalse(valid(snapshot(item(.review), owner: false, [.capture])))
        XCTAssertFalse(valid(snapshot(item(.captured), owner: false, [.reconcile])))
        let disabled = snapshot(nil, enabled: false, [])
        XCTAssertTrue(valid(disabled))
        XCTAssertNil(disabled.command(.create))
    }

    func testOnlyStatementReferenceAndNeverCardOrLocalStatus() throws {
        let p = snapshot(item(.captured, captured: 150_000), [.reconcile])
        XCTAssertNil(p.command(.reconcile))
        XCTAssertNil(p.command(.reconcile, statement: "confirmed"))
        XCTAssertNil(p.command(.capture))
        let command = try XCTUnwrap(p.command(.reconcile, statement: " " + claim + "\n"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "action", "revision", "statementID"])
        XCTAssertEqual(object["statementID"] as? String, claim)
    }

    func testRecoveredDisputeNeverDoubleCounts() {
        let record = Pay.ReturnCase(id: claim, kind: .dispute, status: "recovered", amountMinor: 50_000, revision: 4)
        let recovered = item(.settled, gross: 200_000, debited: 50_000, captured: 150_000, cases: [record])
        XCTAssertTrue(valid(snapshot(recovered, paid: 450_000)))
        XCTAssertEqual(recovered.netMinor, 150_000)
        XCTAssertFalse(valid(snapshot(item(.dispute, cases: [record, record]))))
        let unknown = Pay.ReturnCase(id: claim, kind: .refund, status: "new_status", amountMinor: 10_000, revision: 1)
        XCTAssertEqual(unknown.detail, "На проверке")
    }

    @MainActor
    func testExplicitRetryIsByteIdenticalAndNeverAutomatic() async throws {
        let initial = snapshot()
        let next = snapshot(item(.open, url: validLink))
        var writes = [Data]()
        var reads = 0
        let session = PayCollectionSession(org: "agency", uid: "actor", sale: sale, owner: true, valid: { true }) { body in
            guard let body else { reads += 1; return initial }
            writes.append(body)
            if writes.count == 1 { throw KeplerOrganizations.Fault.unavailable }
            return next
        }
        await session.load()
        await session.load()
        XCTAssertEqual(reads, 1)
        let command = try XCTUnwrap(initial.command(.create))
        await session.submit(command)
        XCTAssertFalse(session.ready)
        XCTAssertEqual(session.retryAction, .create)
        await session.submit(command)
        XCTAssertEqual(writes.count, 1)
        await session.retry()
        XCTAssertEqual(writes.first, writes.last)
        XCTAssertEqual(writes.count, 2)
        XCTAssertEqual(session.receipt, 1)
        XCTAssertEqual(session.snapshot, next)
        await session.submit(command)
        XCTAssertEqual(writes.count, 2)
        session.clear(background: true)
        XCTAssertNil(session.snapshot)
    }

    @MainActor
    func testChangedCashBalanceAndDeniedSessionPreventRetry() async throws {
        let first = snapshot()
        let changed = snapshot(paid: 320_000)
        var reads = 0
        var writes = 0
        let session = PayCollectionSession(org: "agency", uid: "actor", sale: sale, owner: true, valid: { true }) { body in
            if body != nil { writes += 1; throw KeplerOrganizations.Fault.unavailable }
            reads += 1
            if reads > 2 { throw KeplerOrganizations.Fault.denied }
            return reads == 1 ? first : changed
        }
        await session.load()
        let old = try XCTUnwrap(first.command(.create))
        await session.submit(old)
        session.clear(background: true)
        await session.load()
        XCTAssertNil(session.retryAction)
        await session.retry()
        await session.submit(old)
        XCTAssertEqual(writes, 1)
        await session.load(force: true)
        XCTAssertNil(session.snapshot)
        XCTAssertTrue(session.denied)
    }

    @MainActor
    func testLateReadAfterRoleRevocationIsDiscarded() async {
        let p = snapshot(item(.open, url: validLink))
        var granted = true
        let session = PayCollectionSession(org: "agency", uid: "actor", sale: sale, owner: true, valid: { granted }) { _ in
            granted = false
            return p
        }
        await session.load()
        XCTAssertNil(session.snapshot)
        XCTAssertFalse(session.ready)
    }

    func testVoluntaryReductionNeverReopensDebtButDisputeCan() {
        let refund = item(.refunded, gross: 150_000, debited: 50_000, captured: 150_000)
        let voluntary = snapshot(refund, paid: 400_000, reduction: 50_000)
        XCTAssertTrue(valid(voluntary))
        XCTAssertEqual(voluntary.netTotalMinor, 400_000)
        XCTAssertEqual(voluntary.dueMinor, 0)
        let disputed = snapshot(item(.dispute, gross: 150_000, debited: 50_000, captured: 150_000), paid: 400_000)
        XCTAssertTrue(valid(disputed))
        XCTAssertEqual(disputed.netTotalMinor, 450_000)
        XCTAssertEqual(disputed.dueMinor, 50_000)
        var inconsistent = voluntary
        inconsistent.reductionMinor = nil
        XCTAssertFalse(valid(inconsistent))
        inconsistent.reductionMinor = -1
        XCTAssertFalse(valid(inconsistent))
        inconsistent.reductionMinor = Int.max
        XCTAssertFalse(valid(inconsistent))
        let full = Pay.Item(id: order, status: .refunded, amountMinor: 450_000, onlineMinor: 450_000,
                            refundedMinor: 450_000, capturedMinor: 450_000, disputedMinor: 0,
                            updated: 990, expires: nil, url: nil, returns: [])
        let closed = snapshot(full, paid: 0, reduction: 450_000)
        XCTAssertTrue(valid(closed))
        XCTAssertEqual(closed.netTotalMinor, 0)
        XCTAssertEqual(closed.dueMinor, 0)
    }

    func testActiveSaleAndConnectUseOriginalPriceAndReductionOnce() throws {
        var booking = ActiveSale(id: sale, groupID: order, title: "Tour", category: "comfort",
                                 party: 3, unitMinor: 150_000, totalMinor: 450_000, revision: 4, startDay: 22_000,
                                 changed: 1, state: "reserved", hasContact: true,
                                 cashPaidMinor: 400_000, cashDueMinor: 0, reductionMinor: 50_000)
        XCTAssertTrue(booking.validSummary)
        XCTAssertEqual(booking.netTotalMinor, 400_000)
        let json = """
        {"ok":true,"ready":false,"state":"not_created","channels":[],
         "cashPaidMinor":400000,"cashDueMinor":0,"reductionMinor":50000}
        """
        var connect = try JSONDecoder().decode(ActiveSaleConnect.self, from: Data(json.utf8))
        XCTAssertTrue(connect.validBalance(original: booking.totalMinor))
        booking.cashDueMinor = 50_000
        connect.cashDueMinor = 50_000
        XCTAssertFalse(booking.validSummary)
        XCTAssertFalse(connect.validBalance(original: booking.totalMinor))
        connect.reductionMinor = nil
        booking.reductionMinor = nil
        XCTAssertTrue(booking.validSummary)
        XCTAssertTrue(connect.validBalance(original: booking.totalMinor))
        booking.reductionMinor = Int.min
        connect.reductionMinor = Int.min
        XCTAssertFalse(booking.validSummary)
        XCTAssertFalse(connect.validBalance(original: booking.totalMinor))
    }

    func testFinanceAcceptsAdjustedZeroPriceButNeverNegativeBalance() throws {
        let json = """
        {"ok":true,"org":"agency","uid":"actor","mode":"managers","revision":10,"now":100,
         "owner":false,"cashier":false,"canCollect":true,"canRequest":true,
         "accounts":[{"id":"actor","canOpen":false,"canRecover":false,"balanceMinor":0,"pendingMinor":0}],
         "members":[{"id":"actor","label":"Staff","role":"operator","cashier":false}],
         "groups":[],"sales":[{"id":"\(sale)","groupID":"\(order)","actor":"actor","title":"Tour","startDay":22000,
         "party":1,"totalMinor":0,"paidMinor":0,"dueMinor":0}],"pending":[],"entries":[],
         "moreEntries":false,"moreSales":false,"morePending":false,
         "shift":{"openingMinor":0,"incomingMinor":0,"outgoingMinor":0,"expectedMinor":0}}
        """
        func check(_ fixture: String) throws -> Bool {
            let response = try JSONDecoder().decode(AgencyFinance.self, from: Data(fixture.utf8))
            return response.valid(for: "agency", actor: "actor", sale: sale, group: nil)
        }
        XCTAssertTrue(try check(json))
        XCTAssertFalse(try check(json.replacingOccurrences(of: #""totalMinor":0"#, with: #""totalMinor":-1"#)))
        XCTAssertFalse(try check(json.replacingOccurrences(of: #""dueMinor":0"#, with: #""dueMinor":99"#)))
    }
}
