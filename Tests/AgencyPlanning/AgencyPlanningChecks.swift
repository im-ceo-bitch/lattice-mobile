import Foundation

@main
struct AgencyPlanningChecks {
    static func main() throws {
        typealias Contract = AgencyPlanningContract
        var product = BusinessTourPlan()
        product.name = "Safa \"Comfort\""
        product.origin = "Ташкент"
        product.flightPlan = "TAS / JED"
        product.makkahHotelPlan = "План отеля"
        product.madinahHotelPlan = "План отеля"
        product.transportPlan = "План трансфера"
        product.visaPlan = "Не включено"
        product.guidePlan = "Не включено"
        product.conditions = "По договору"
        product.targetPrice = "1200,50"
        product.revision = 1
        product.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        precondition(Contract.canStartDeparture(product))
        precondition(Contract.canEdit(role: "owner", legal: "unverified"))
        precondition(Contract.canEdit(role: "admin", legal: "verified"))
        precondition(Contract.canEdit(role: "operator", legal: "unverified"))
        precondition(!Contract.canEdit(role: "viewer", legal: "verified"))
        precondition(!Contract.canEdit(role: "owner", legal: "suspended"))

        var incomplete = product
        incomplete.targetPrice = ""
        precondition(Contract.validForWrite(.product(incomplete)))
        precondition(!Contract.canStartDeparture(incomplete))
        incomplete = product
        incomplete.currency = "SAR"
        precondition(!Contract.canStartDeparture(incomplete))
        incomplete = product
        incomplete.archived = true
        precondition(!Contract.canStartDeparture(incomplete))
        incomplete = product
        incomplete.name = String(repeating: "а", count: 1025)
        precondition(!Contract.validForWrite(.product(incomplete)))
        incomplete = product
        incomplete.revision = Contract.maximumRevision
        precondition(!Contract.validForWrite(.product(incomplete)))

        var departure = BusinessDeparturePlan(product: product)
        departure.minimum = 10
        departure.maximum = 20
        departure.targetPrice = "1300"
        var capacity = BusinessCapacityPlan()
        capacity.flightSeats = 20
        capacity.returnSeats = 20
        capacity.makkah.twin = 10
        capacity.madinah.twin = 10
        capacity.vehicles = [BusinessVehiclePlan(count: 1, seats: 20)]
        departure.capacityPlan = capacity
        precondition(Contract.validForWrite(.departure(departure)))
        let pd = try Contract.encodeProduct(product)
        let pbody = try JSONSerialization.jsonObject(with: pd) as! [String: Any]
        precondition(pbody["expectedRevision"] as? Int == 1)
        let bytes = try Contract.encodeDeparture(departure)
        let envelope = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        let body = envelope["plan"] as! [String: Any]
        let snapshot = body["product"] as! [String: Any]
        precondition(envelope["expectedRevision"] as? Int == 0)
        precondition(snapshot["name"] as? String == product.name)
        precondition(snapshot["revision"] as? Int == 1)
        let wire = String(decoding: bytes, as: UTF8.self)
        precondition(wire.contains("\"updatedAt\":800000000.0,"))
        let decoded = try JSONDecoder().decode(BusinessDeparturePlan.self, from: JSONSerialization.data(withJSONObject: body))
        precondition(decoded == departure)

        // Stage 1: selected supplier IDs are preserved, and date changes
        // invalidate a dated flight selection without touching product history.
        var selectedProduct = product
        selectedProduct.makkahHotel = BusinessHotelSelection(id: "catalog-hotel-id", name: product.makkahHotelPlan, city: "makkah")
        selectedProduct.mealPlan = "Завтрак"
        precondition(Contract.validForWrite(.product(selectedProduct)))
        let selectedBytes = try JSONEncoder().encode(selectedProduct)
        let selectedDecoded = try JSONDecoder().decode(BusinessTourPlan.self, from: selectedBytes)
        precondition(selectedDecoded == selectedProduct)
        selectedProduct.makkahHotelPlan = "Новый отель"
        precondition(!Contract.validForWrite(.product(selectedProduct)))
        var dated = departure
        let flight = BusinessFlightSelection(id: "test-route", observedAt: "2026-12-24T12:00:00Z",
            outbound: "TAS → JED", inbound: "MED → TAS",
            outboundDay: BusinessPlanningRules.wireDay(dated.startDate),
            inboundDay: BusinessPlanningRules.wireDay(dated.endDate))
        dated.selectedFlight = flight; dated.flightResource = flight.summary
        precondition(Contract.validForWrite(.departure(dated)))
        dated.endDate = BusinessPlanningRules.plusDays(1, to: dated.endDate)
        precondition(!Contract.validForWrite(.departure(dated)))
        dated.moveStart(to: BusinessPlanningRules.plusDays(1, to: dated.startDate))
        precondition(dated.selectedFlight == nil && dated.flightResource.isEmpty)

        var stored = departure
        stored.revision = 1
        stored.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_001)
        precondition(Contract.matchesReceipt(submitted: .departure(departure), saved: .departure(stored)))
        precondition(Contract.validSnapshot(products: [product], departures: [stored]))
        precondition(!Contract.validSnapshot(products: [], departures: [stored]))
        precondition(!Contract.validSnapshot(products: [product, product], departures: [stored]))
        precondition(!Contract.validSnapshot(products: [product], departures: [stored, stored]))
        var newer = product
        newer.revision = 2
        newer.name = "Safa Comfort II"
        newer.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_002)
        precondition(Contract.validSnapshot(products: [newer], departures: [stored]))
        precondition(Contract.canAdopt(newer, into: stored))
        var altered = stored
        altered.product.name = "Mutated same revision"
        precondition(!Contract.validSnapshot(products: [product], departures: [altered]))
        guard let copy = Contract.duplicateDeparture(stored, latest: newer) else { preconditionFailure("duplicate") }
        precondition(copy.id != stored.id && copy.revision == 0 && copy.product == newer)
        precondition(copy.targetPrice.isEmpty && copy.capacityPlan == nil && copy.flightResource.isEmpty)
        var adopted = stored
        adopted.adopt(newer)
        precondition(adopted.product == newer && adopted.capacityPlan == nil && adopted.targetPrice.isEmpty)

        precondition(Contract.reconcile(original: .departure(departure), submitted: .departure(departure), latest: .departure(stored)) == .committed)
        precondition(Contract.reconcile(original: .departure(departure), submitted: .departure(departure), latest: nil) == .unchanged)
        var changed = stored
        changed.name = "Other operator"
        changed.revision = 2
        precondition(Contract.reconcile(original: .departure(stored), submitted: .departure(stored), latest: .departure(changed)) == .conflict)
        precondition(Contract.reconcile(original: .departure(stored), submitted: .departure(stored), latest: .departure(stored)) == .unchanged)

        func validation(_ json: String) throws -> BusinessServerDepartureValidation {
            try JSONDecoder().decode(BusinessServerDepartureValidation.self, from: Data(json.utf8))
        }
        let ready = try validation(#"{"readyForReview":true,"issues":[],"gaps":[],"bookingAllowed":false}"#)
        precondition(Contract.validationIsSafe(ready, for: stored))
        let unauthorized = try validation(#"{"readyForReview":true,"issues":[],"gaps":[],"bookingAllowed":true}"#)
        precondition(!Contract.validationIsSafe(unauthorized, for: stored))
        let error = try validation(#"{"readyForReview":false,"issues":["INVALID_CAPACITY"],"bookingAllowed":false}"#)
        precondition(Contract.validationIsSafe(error, for: stored))
        let gap = try validation(#"{"readyForReview":false,"issues":[],"gaps":[{"resource":"flight","seats":19,"missing":1}],"bookingAllowed":false}"#)
        precondition(Contract.validationIsSafe(gap, for: stored))
        let wrong = try validation(#"{"readyForReview":false,"issues":[],"gaps":[{"resource":"flight","seats":19,"missing":2}],"bookingAllowed":false}"#)
        precondition(!Contract.validationIsSafe(wrong, for: stored))
        let missing = try validation(#"{"readyForReview":true,"issues":[],"bookingAllowed":false}"#)
        precondition(!Contract.validationIsSafe(missing, for: stored))

        let many = (0...Contract.maximumRecords).map { _ -> BusinessTourPlan in
            var plan = product; plan.id = UUID(); return plan
        }
        precondition(!Contract.validSnapshot(products: many, departures: []))
        var oversized = departure
        oversized.product.conditions = String(repeating: "\n", count: 4096)
        oversized.capacityPlan?.vehicles = (0..<1000).map { _ in BusinessVehiclePlan(count: 1000, seats: 1000) }
        do {
            _ = try Contract.encodeDeparture(oversized)
            preconditionFailure("oversized payload accepted")
        } catch Contract.WireError.tooLarge {}
        print("Agency planning native value checks passed")
    }
}
