import Foundation
import XCTest
@testable import iumrahBusiness

final class Master09PayablesTests: XCTestCase {
    typealias P = Payables
    let first = "a0000000-0000-4000-8000-000000000001"
    let second = "b0000000-0000-4000-8000-000000000002"
    let invoiceID = "c0000000-0000-4000-8000-000000000003"
    let transfer = "d0000000-0000-4000-8000-000000000004"
    let statement = "e0000000-0000-4000-8000-000000000005"

    func snapshot(invoiced: Bool = true, channel: P.Channel = .kepler, advance: Int = 0,
                  cash: Int = 50_000, revision: Int = 1, available: Int? = nil) -> P {
        let orders = [first,second].map { key in
            P.Order(id:key,departure:key,departureName:"Trip",supplier:"hotel",supplierName:"Makkah",
                title:"Accommodation",component:"hotel",currency:"USD",mode:"hybrid",
                partner:.init(recipient:"target",feeBps:125,fixMinor:5),invoiceID:invoiced ? invoiceID : nil,
                totalMinor:10_000,depositMinor:1_200,paidMinor:0,refundedMinor:0,heldMinor:0,
                blocked:false,cancelled:false,closed:false)
        }
        let invoice = P.Invoice(id:invoiceID,supplier:"hotel",number:"2027/01",orderIDs:[first,second],
            dueDay:20_010,terms:nil,channel:channel,totalMinor:20_000,paidMinor:0,refundedMinor:0,heldMinor:0)
        let payment = P.Payment(id:transfer,supplier:"hotel",channel:channel,account:.bank,status:.paid,
            amountMinor:advance,feeMinor:10,availableMinor:available ?? advance,refundedMinor:0,reference:"TEST-09",
            recipient:"target",created:1_728_000_000,allocations:[],refunds:[])
        return P(ok:true,org:"agency",uid:"owner",revision:revision,now:1_728_000_000,bankMinor:50_000,cashMinor:cash,
                 orders:orders,invoices:invoiced ? [invoice] : [],payments:advance == 0 ? [] : [payment])
    }

    func testCollectiveInvoiceAndExplicitDeferral() throws {
        let desk = snapshot(invoiced:false)
        XCTAssertTrue(desk.valid(org:"agency",uid:"owner"))
        var form = P.Draft(action:.invoice,supplier:"hotel",channel:.kepler,selected:[first,second],day:desk.today,number:"MK-2027")
        let command = try XCTUnwrap(desk.command(form))
        XCTAssertEqual(command.orderIDs,[first,second])
        XCTAssertNil(snapshot().command(form))
        form.selected.insert(transfer)
        XCTAssertNil(desk.command(form))
        var later = P.Draft(action:.defer,supplier:"hotel",channel:.kepler,invoiceID:invoiceID,day:20_011)
        XCTAssertNil(snapshot().command(later))
        later.terms = "Signed extension"
        XCTAssertEqual(snapshot().command(later)?.dueDay,20_011)
        later.day = 20_010
        XCTAssertNil(snapshot().command(later))
    }

    func testPartnerRateRoundUpAndNoStatusOrBankKeys() throws {
        let desk = snapshot()
        var form = P.Draft(action:.pay,supplier:"hotel",channel:.kepler,selected:[first],amounts:[first:"10,01"])
        let command = try XCTUnwrap(desk.command(form))
        XCTAssertEqual(command.feeMinor,18)
        XCTAssertEqual(command.amountMinor,1_001)
        XCTAssertEqual(command.recipient,"target")
        let bytes = try JSONEncoder().encode(command)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        XCTAssertEqual(Set(keys.keys), ["action","id","revision","supplier","channel","account","recipient","amountMinor","feeMinor","allocations"])
        form.account = .cash
        XCTAssertNil(desk.command(form))
        form.account = .bank
        form.amounts[first] = "100.01"
        XCTAssertNil(desk.command(form))
        form.amounts[first] = "1e2"
        XCTAssertNil(desk.command(form))
    }

    func testAdvanceCanBeSplitOnlyAcrossInvoicedOrdersWithinBalance() throws {
        let desk = snapshot(advance:3_000)
        XCTAssertTrue(desk.valid(org:"agency",uid:"owner"))
        XCTAssertFalse(desk.valid(org:"agency",uid:"someone"))
        XCTAssertFalse(desk.valid(org:"foreign",uid:"owner"))
        XCTAssertFalse(snapshot(advance:3_000,available:3_001).valid(org:"agency",uid:"owner"))
        var form = P.Draft(action:.allocate,supplier:"hotel",channel:.kepler,paymentID:transfer,
                           selected:[first,second],amounts:[first:"12",second:"18"])
        let result = try XCTUnwrap(desk.command(form))
        XCTAssertEqual(result.allocations?.map(\.amountMinor),[1200,1800])
        XCTAssertNil(result.feeMinor)
        XCTAssertNil(result.account)
        form.amounts[second] = "18.01"
        XCTAssertNil(desk.command(form))
        XCTAssertNil(snapshot(invoiced:false,advance:5_000).command(form))
        form.channel = .manual
        XCTAssertNil(desk.command(form))
    }

    func testCashReceiptNeedsEvidenceAndAvailableBalance() {
        let desk = snapshot(channel:.manual,cash:1_200)
        var form = P.Draft(action:.pay,supplier:"hotel",channel:.manual,account:.cash,
                           selected:[first],amounts:[first:"12"])
        XCTAssertNil(desk.command(form))
        form.reference = "iu9.payout.fake"
        XCTAssertNil(desk.command(form))
        form.reference = "Cash/234"
        XCTAssertEqual(desk.command(form)?.recipient,"Makkah")
        XCTAssertEqual(desk.command(form)?.feeMinor,0)
        form.amounts[first] = "12.01"
        XCTAssertNil(desk.command(form))
    }

    func testRefundDoesNotAcceptCustomerOrUnrelatedStatement() throws {
        let desk = snapshot(advance:3_000)
        var form = P.Draft(action:.refund,supplier:"hotel",channel:.kepler,paymentID:transfer,amount:"30")
        XCTAssertEqual(desk.command(form)?.amountMinor,3_000)
        form.orderID = first
        XCTAssertNil(desk.command(form))
        let request = P.Draft(action:.reconcile,supplier:"hotel",channel:.kepler,paymentID:transfer,statement:statement)
        XCTAssertNil(desk.command(request))
    }

    @MainActor func testTimeoutReplaysIdenticalRequestAndStopsAfterAccessRevocation() async throws {
        let base = snapshot()
        let next = snapshot(revision:2)
        var requests: [Data] = []
        var calls = 0
        var access = true
        let session = PayablesSession(org:"agency",uid:"owner",valid:{ access }) { body in
            calls += 1
            guard let body else { return base }
            requests.append(body)
            if requests.count == 1 { throw URLError(.timedOut) }
            return next
        }
        await session.load()
        await session.load()
        XCTAssertEqual(calls,1)
        let draft = P.Draft(action:.defer,supplier:"hotel",channel:.kepler,invoiceID:invoiceID,
                            day:20_012,terms:"Agreement")
        await session.submit(draft,revision:0)
        XCTAssertEqual(calls,1)
        await session.submit(draft,revision:1)
        XCTAssertEqual(session.retryID,draft.id)
        XCTAssertFalse(session.ready)
        await session.retry()
        XCTAssertEqual(requests.count,2)
        XCTAssertEqual(requests.first,requests.last)
        XCTAssertEqual(session.mutation,1)
        access = false
        XCTAssertFalse(session.ready)
        await session.load(force:true)
        XCTAssertEqual(calls,3)
    }
}
