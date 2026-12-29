import Foundation
import XCTest
@testable import iumrahBusiness

final class Master07BuyerTests: XCTestCase {
    private typealias D = SupplyDesk
    private typealias Work = AgencyDepartureWork

    private let departure = "0fffffff-0000-4000-8000-000000000001"
    private let group = "10000000-0000-4000-8000-000000000002"
    private let listing = "20000000-0000-4000-8000-000000000003"
    private let orderID = "30000000-0000-4000-8000-000000000004"

    private func plan(_ mode: Work.Mode = .hybrid) -> Work.Detail {
        let summary = Work.Summary(id: departure, name: "Comfort", productName: "", startDay: 22000, endDay: 22009,
            capacity: 50, planRevision: 2, revision: 3, mode: mode, archived: false, stale: false,
            totalTasks: 0, doneTasks: 0, makkahNights: 5, madinahNights: 4, hasMeals: false, hasZiyarat: false)
        let rate = Work.Contract(id: UUID().uuidString.lowercased(), revision: 1, partnerRevision: 1, number: "A",
            partnerID: "p", partnerName: "Hotel", component: .hotel, kind: "quota", unit: "room_night",
            startDay: 22000, endDay: 22005, currency: "USD", tariffMinor: 14000, releaseDays: 1, paymentDays: 2, quota: 22)
        return Work.Detail(ok: true, canManage: true, actor: "u", departure: summary, budgetMinor: 0,
            currency: "USD", groups: [Work.Group(id: group, name: "Group", seats: 50)], members: [], contracts: [rate], tasks: [])
    }

    private func stock(published: Bool = true) -> D.Stock {
        D.Stock(id: listing, revision: 2, supplier: "hotel", supplierName: "Inn", component: "hotel",
                code: "M-1", title: "Twin", unit: "room_night", currency: "USD", capacity: 25, tariffMinor: 10000,
                startDay: 22000, endDay: 22030, releaseDays: 1, paymentDays: 1, cancelDays: 2,
                depositBps: 2000, holdMinutes: 60, published: published, archived: false, exceptions: [])
    }

    func testManagedOrderUsesLinkedCatalogAndCurrentGroup() {
        let work = plan(.iumrah)
        let focus = SupplyPurchaseDraft.Focus(groupID: group, component: "flight", people: 37, orderID: nil)
        var draft = SupplyPurchaseDraft(plan: work, today: 21990, verified: true, focus: focus)
        XCTAssertEqual(draft.groupID, group)
        XCTAssertEqual(draft.component, .flight)
        XCTAssertEqual(draft.count, "37")
        XCTAssertEqual(draft.source, .catalog)
        draft.select(.hotel, last: 22009)
        draft.listing = stock()
        XCTAssertNotNil(draft.specification(plan: work, org: "agency", verified: true, today: 21990))
        XCTAssertNil(draft.specification(plan: work, org: "agency", verified: false, today: 21990))
        draft.source = .manual
        draft.supplier = "Inn"
        draft.price = "100"
        XCTAssertNil(draft.specification(plan: work, org: "agency", verified: true, today: 21990))
        draft.source = .contract
        draft.contract = work.contracts[0]
        XCTAssertNil(draft.specification(plan: work, org: "agency", verified: true, today: 21990))
    }

    private var spec: D.Spec {
        D.Spec(departure: departure.uppercased(), groupID: group, component: "hotel", source: "catalog",
               startDay: 22000, endDay: 22001, quantity: 25, listingID: listing, listingRevision: 2)
    }

    private func quote(short: Bool, hold: Bool, total: Int = 500000) -> D.Quote {
        let days = [D.Day(day: 22000, capacity: 25, available: 25, deficit: 0, tariffMinor: 10000),
                    D.Day(day: 22001, capacity: 25, available: short ? 22 : 25, deficit: short ? 3 : 0, tariffMinor: 10000)]
        return D.Quote(title: "Inn", code: "M-1", unit: "room_night", currency: "USD", days: days,
              totalMinor: total, depositMinor: 100000, commitmentMinor: 0, cancelAt: 30000, releaseAt: 30000,
              paymentAt: 31000, holdMinutes: 60, canHold: hold, canRequest: true, canRecord: false, token: String(repeating: "c", count: 64))
    }

    private func held() -> D.Order {
        D.Order(id: orderID, revision: 1, agency: "agency", agencyName: "Tours", supplier: "hotel",
                supplierName: "Inn", spec: spec, status: "held", created: 1000, changed: 1000, expires: 2200,
                reference: nil, note: nil, quote: quote(short: false, hold: true),
                events: [.init(action: "hold", org: "agency", created: 1000, reference: nil, tariffMinor: nil)])
    }

    func testHotelUsesOccupiedNightsAndOnlySelectedDepartureGroup() throws {
        for mode in Work.Mode.allCases {
            let detail = plan(mode)
            var draft = SupplyPurchaseDraft(plan: detail, today: 21950, verified: true)
            draft.count = "25"
            draft.source = .catalog
            draft.listing = stock()
            let spec = try XCTUnwrap(draft.specification(plan: detail, org: "agency", verified: true, today: 21950))
            XCTAssertEqual(spec.startDay, 22000)
            XCTAssertEqual(spec.endDay, 22004)
            XCTAssertEqual(spec.departure, departure.uppercased())
            XCTAssertEqual(spec.groupID, group)
            XCTAssertNil(draft.specification(plan: detail, org: "hotel", verified: true, today: 21950))
            XCTAssertNil(draft.specification(plan: detail, org: "agency", verified: false, today: 21950))
            draft.listing = stock(published: false)
            XCTAssertNil(draft.specification(plan: detail, org: "agency", verified: true, today: 21950))
            draft.listing = stock()
            draft.groupID = UUID().uuidString
            XCTAssertNil(draft.specification(plan: detail, org: "agency", verified: true, today: 21950))
        }
    }

    func testContractForStandardCannotBeAppliedToDeluxeAtSameHotel() throws {
        let trip = plan()
        let standard = UUID().uuidString.lowercased(), deluxe = UUID().uuidString.lowercased()
        let rate = Work.Contract(id: standard, revision: 3, partnerRevision: 1,
            number: "Standard", partnerID: standard, partnerName: "Inn", component: .hotel,
            kind: "quota", unit: "room_night", startDay: 22000, endDay: 22030, currency: "USD",
            tariffMinor: 12000, releaseDays: 1, paymentDays: 1, quota: 25,
            editionDigest: String(repeating: "c", count: 64), supplierOrg: "hotel")
        let details = Work.Detail(ok: true, canManage: true, actor: "u", departure: trip.departure,
            budgetMinor: 0, currency: "USD", groups: trip.groups, members: [], contracts: [rate], tasks: [])
        var draft = SupplyPurchaseDraft(plan: details, today: 21990, verified: true)
        draft.contract = rate
        var product = stock()
        XCTAssertTrue(draft.matches(product, org: "agency"))
        product.contractIDs = [deluxe]
        XCTAssertTrue(product.valid)
        draft.listing = product
        XCTAssertFalse(draft.matches(product, org: "agency"))
        XCTAssertNil(draft.specification(plan: details, org: "agency", verified: true, today: 21990))
        product.contractIDs = []
        let snapshot = try JSONDecoder().decode(D.Stock.self, from: JSONEncoder().encode(product))
        XCTAssertEqual(snapshot.contractIDs, [])
        XCTAssertFalse(draft.matches(snapshot, org: "agency"))
        product.contractIDs = [standard]
        draft.listing = product
        XCTAssertEqual(draft.specification(plan: details, org: "agency", verified: true, today: 21990)?.contractID, standard)
        product.contractIDs = [standard, standard]
        XCTAssertFalse(product.valid)
        product.contractIDs = ["not-an-agreement"]
        XCTAssertFalse(product.valid)
        product.contractIDs = (0...100).map { _ in UUID().uuidString.lowercased() }
        XCTAssertFalse(product.valid)
    }

    func testPrivateContractAndManualFlightKeepDistinctWireShapes() throws {
        let detail = plan()
        var draft = SupplyPurchaseDraft(plan: detail, today: 21950, verified: false)
        draft.contract = try XCTUnwrap(detail.contracts.first)
        let contract = try XCTUnwrap(draft.specification(plan: detail, org: "agency", verified: false, today: 21950))
        XCTAssertEqual(contract.contractID, detail.contracts.first?.id)
        XCTAssertNil(contract.listingID)
        XCTAssertNil(contract.manualTariffMinor)
        draft.end = 22007
        XCTAssertNil(draft.specification(plan: detail, org: "agency", verified: false, today: 21950))
        draft.select(.flight, last: detail.departure.endDay)
        draft.source = .manual
        draft.supplier = "Airline"
        draft.price = "101,01"
        let flight = try XCTUnwrap(draft.specification(plan: detail, org: "agency", verified: false, today: 21950))
        XCTAssertEqual(flight.startDay, flight.endDay)
        XCTAssertEqual(flight.manualTariffMinor, 10101)
        XCTAssertNil(flight.contractID)
        draft.price = "1.009"
        XCTAssertNil(draft.specification(plan: detail, org: "agency", verified: false, today: 21950))
    }

    func testAvailabilityIntegrityAndExactDeficit() {
        let partial = quote(short: true, hold: false)
        XCTAssertTrue(partial.valid(for: spec))
        XCTAssertEqual(partial.days.filter { $0.deficit > 0 }.map(\.day), [22001])
        XCTAssertEqual(partial.days.last?.deficit, 3)
        XCTAssertFalse(quote(short: true, hold: false, total: 123).valid(for: spec))
        let impossible = D.Preview(ok: true, org: "agency", uid: "u", now: 123, quote: quote(short: true, hold: true))
        XCTAssertFalse(impossible.valid(org: "agency", actor: "u", spec: spec))
        let receipt = D.Receipt(ok: true, org: "agency", uid: "u", now: 1000, order: held())
        XCTAssertTrue(receipt.valid(org: "agency", actor: "u"))
        XCTAssertFalse(receipt.valid(org: "other", actor: "u"))
    }

    @MainActor
    func testDeduplicationAndRetryKeepsOriginalBytes() async throws {
        var reads = 0
        var attempts: [Data] = []
        let item = held()
        let session = SupplyOrders(org: "agency", actor: "u", owner: true, valid: { true }, read: { _ in
            reads += 1
            return D.Desk(ok: true, org: "agency", uid: "u", owner: true, verified: true, now: 999, items: [], more: false)
        }, exchange: { path, data in
            XCTAssertNil(path)
            attempts.append(try XCTUnwrap(data))
            if attempts.count == 1 { throw URLError(.timedOut) }
            return D.Receipt(ok: true, org: "agency", uid: "u", now: 1000, order: item)
        })
        await session.load()
        await session.load()
        XCTAssertEqual(reads, 1)
        let command = D.Create(id: item.id, action: "hold", spec: item.spec, token: item.quote.token)
        let first = await session.create(command)
        XCTAssertFalse(first)
        XCTAssertTrue(session.retryable)
        let blocked = await session.create(command)
        XCTAssertFalse(blocked)
        let recovered = await session.retry()
        XCTAssertTrue(recovered)
        XCTAssertEqual(attempts.count, 2)
        XCTAssertEqual(attempts.first, attempts.last)
        XCTAssertEqual(session.orders, [item])
        XCTAssertEqual(session.feedback, 1)
    }

    @MainActor
    func testPilotDenialLeavesExistingOrdersAndSessionAvailable() async {
        let item = held()
        var reads = 0
        let session = SupplyOrders(org: "agency", actor: "u", owner: true, valid: { true }, read: { _ in
            reads += 1
            return D.Desk(ok: true, org: "agency", uid: "u", owner: true, verified: true, now: 999, items: [item], more: false)
        }, exchange: { _, _ in
            throw AgencySalesContract.Rejected(status: 409, code: "SUPPLY_PILOT_REQUIRED")
        })
        await session.load()
        let blocked = await session.create(D.Create(id: UUID().uuidString.lowercased(), action: "hold",
                                                    spec: item.spec, token: item.quote.token))
        XCTAssertFalse(blocked)
        XCTAssertTrue(session.ready)
        XCTAssertFalse(session.retryable)
        XCTAssertEqual(session.orders, [item])
        XCTAssertTrue(session.message?.contains("поставщика") == true)
        XCTAssertEqual(reads, 1)
    }

    @MainActor
    func testCompanyLeaseInvalidatesInFlightOrderRead() async {
        var valid = true
        let item = held()
        let session = SupplyOrders(org: "agency", actor: "u", owner: true, valid: { valid }, read: { _ in
            valid = false
            return D.Desk(ok: true, org: "agency", uid: "u", owner: true, verified: true, now: 999, items: [item], more: false)
        }, exchange: { _, _ in throw URLError(.badServerResponse) })
        await session.load()
        XCTAssertFalse(session.current)
        XCTAssertTrue(session.orders.isEmpty)
        XCTAssertFalse(session.ready)
    }
}
