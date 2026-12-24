import Foundation

/// A plan is a versioned Kepler draft, never a booking, inventory balance, or
/// payment record. The model reuses the established Swift Codable field names.
enum AgencyPlanningRecord: Identifiable, Equatable {
    case product(BusinessTourPlan)
    case departure(BusinessDeparturePlan)

    var id: String {
        switch self {
        case .product(let value): return "product-" + value.id.uuidString
        case .departure(let value): return "departure-" + value.id.uuidString
        }
    }
    var revision: Int {
        switch self {
        case .product(let value): return value.revision
        case .departure(let value): return value.revision
        }
    }
    var name: String {
        switch self {
        case .product(let value): return value.displayName
        case .departure(let value): return value.displayName
        }
    }
    var archived: Bool {
        switch self {
        case .product(let value): return value.archived
        case .departure(let value): return value.archived
        }
    }

    /// Only the top-level revision and timestamp are server-managed. All
    /// submitted content, including the embedded product snapshot, must match.
    func sameContent(as other: Self) -> Bool {
        switch (self, other) {
        case (.product(var lhs), .product(let rhs)):
            lhs.revision = rhs.revision; lhs.updatedAt = rhs.updatedAt
            return lhs == rhs
        case (.departure(var lhs), .departure(let rhs)):
            lhs.revision = rhs.revision; lhs.updatedAt = rhs.updatedAt
            return lhs == rhs
        default: return false
        }
    }
    func withArchive(_ archived: Bool) -> Self {
        switch self {
        case .product(var value): value.archived = archived; return .product(value)
        case .departure(var value): value.archived = archived; return .departure(value)
        }
    }
}

enum AgencyPlanningContract {
    static let maximumRecords = 500
    static let maximumBodyBytes = 65_536
    static let maximumRevision = 1_000_000_000

    enum Reconciliation: Equatable {
        case committed
        case unchanged
        case conflict
    }

    enum WireError: Error { case invalid, tooLarge, invalidSnapshot }

    static func canEdit(role: String, legal: String) -> Bool {
        ["owner", "admin", "operator"].contains(role) && legal != "suspended"
    }

    private static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.utf8.count <= 2048 && !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
    private static func bounded(_ strings: [String]) -> Bool { strings.allSatisfy { $0.utf8.count <= 4096 } }
    private static func validDate(_ date: Date) -> Bool {
        let number = date.timeIntervalSinceReferenceDate
        return number.isFinite && (-978_307_200.0...7_000_000_000.0).contains(number)
    }
    static func validProduct(_ plan: BusinessTourPlan) -> Bool {
        validName(plan.name) && (0...maximumRevision).contains(plan.revision) && validDate(plan.updatedAt) &&
        (0...90).contains(plan.makkahNights) && (0...90).contains(plan.madinahNights) &&
        (plan.makkahHotel.map { $0.valid && $0.city == "makkah" && $0.name == plan.makkahHotelPlan } ?? true) &&
        (plan.madinahHotel.map { $0.valid && $0.city == "madinah" && $0.name == plan.madinahHotelPlan } ?? true) &&
        bounded([plan.mealPlan ?? "", plan.ziyaratPlan ?? "", plan.additionalZiyaratPlan ?? ""]) &&
        bounded([plan.category, plan.origin, plan.flightPlan, plan.makkahHotelPlan, plan.madinahHotelPlan,
                 plan.transportPlan, plan.visaPlan, plan.guidePlan, plan.inclusions, plan.conditions, plan.currency, plan.targetPrice])
    }
    static func validCapacity(_ value: BusinessCapacityPlan?) -> Bool {
        guard let value else { return true } // incomplete drafts are allowed
        func rooms(_ room: BusinessRoomPlan) -> Bool {
            [room.single, room.twin, room.triple, room.quad].allSatisfy { (0...1000).contains($0) }
        }
        return rooms(value.makkah) && rooms(value.madinah) &&
            (0...1_000_000).contains(value.flightSeats) && (0...1_000_000).contains(value.returnSeats) &&
            value.vehicles.count <= 1000 && Set(value.vehicles.map(\.id)).count == value.vehicles.count &&
            value.vehicles.allSatisfy { (0...1000).contains($0.count) && (1...1000).contains($0.seats) }
    }
    static func validDeparture(_ plan: BusinessDeparturePlan) -> Bool {
        validName(plan.name) && (0...maximumRevision).contains(plan.revision) &&
        [plan.updatedAt, plan.startDate, plan.endDate, plan.salesDeadline].allSatisfy(validDate) &&
        validProduct(plan.product) && plan.product.revision > 0 &&
        (0...1000).contains(plan.minimum) && (0...1000).contains(plan.maximum) &&
        bounded([plan.targetPrice, plan.flightResource, plan.hotelResource, plan.transferResource,
                 plan.visaResource, plan.guideResource, plan.responsibleRole]) && validCapacity(plan.capacityPlan) && (plan.selectedFlight.map { $0.valid && $0.outboundDay == BusinessPlanningRules.wireDay(plan.startDate) && $0.inboundDay == BusinessPlanningRules.wireDay(plan.endDate) && $0.summary == plan.flightResource } ?? true)
    }
    static func validForWrite(_ record: AgencyPlanningRecord) -> Bool {
        guard (0..<maximumRevision).contains(record.revision) else { return false }
        switch record {
        case .product(let value): return validProduct(value)
        case .departure(let value): return validDeparture(value)
        }
    }
    static func validSnapshot(products: [BusinessTourPlan], departures: [BusinessDeparturePlan]) -> Bool {
        guard products.count + departures.count <= maximumRecords,
              Set(products.map(\.id)).count == products.count,
              Set(departures.map(\.id)).count == departures.count,
              products.allSatisfy({ $0.revision > 0 && validProduct($0) }),
              departures.allSatisfy({ $0.revision > 0 && validDeparture($0) }) else { return false }
        let byID = Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0) })
        return departures.allSatisfy { plan in
            guard let current = byID[plan.product.id] else { return false }
            return current.revision >= plan.product.revision &&
                (current.revision != plan.product.revision || current == plan.product)
        }
    }

    /// UI hints only; the backend is still the authority at each PUT. The
    /// current Kepler contract accepts only USD for product readiness.
    static func productHints(_ product: BusinessTourPlan) -> [String] {
        var hints = product.issues
        if product.currency != "USD" { hints.append("Проверка Kepler пока поддерживает только USD.") }
        if product.archived { hints.append("Продукт в архиве.") }
        if !validProduct(product) { hints.append("Проверьте допустимую длину и формат полей.") }
        let fields = [product.name, product.origin, product.flightPlan, product.makkahHotelPlan,
                      product.transportPlan, product.visaPlan, product.guidePlan, product.conditions] +
            (product.madinahNights > 0 ? [product.madinahHotelPlan] : [])
        if fields.contains(where: { field in
            field.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) &&
                $0.value != 9 && $0.value != 10 && $0.value != 13 }
        }) {
            hints.append("Удалите недопустимые управляющие символы.")
        }
        return hints
    }
    static func canStartDeparture(_ product: BusinessTourPlan) -> Bool {
        product.revision > 0 && productHints(product).isEmpty
    }
    static func canAdopt(_ latest: BusinessTourPlan, into departure: BusinessDeparturePlan) -> Bool {
        !departure.archived && latest.id == departure.product.id && latest.revision > departure.product.revision &&
        canStartDeparture(latest)
    }
    static func duplicateDeparture(_ departure: BusinessDeparturePlan, latest: BusinessTourPlan) -> BusinessDeparturePlan? {
        guard !departure.archived, latest.id == departure.product.id, canStartDeparture(latest) else { return nil }
        // New lifecycle: current product, new ID, new dates, no rates, no capacity,
        // no resource assignments. Never copy the historical snapshot by accident.
        var copy = BusinessDeparturePlan(product: latest)
        copy.name = departure.displayName + " — новый выезд"
        copy.minimum = departure.minimum; copy.maximum = departure.maximum
        copy.responsibleRole = departure.responsibleRole; copy.directSales = departure.directSales
        return copy
    }
    static func validationIsSafe(_ value: BusinessServerDepartureValidation?, for plan: BusinessDeparturePlan) -> Bool {
        guard let value, !value.bookingAllowed,
              value.issues.count <= 100, value.issues.allSatisfy({ $0.utf8.count <= 256 }),
              (value.gaps?.count ?? 0) <= 5 else { return false }
        let gaps = value.gaps ?? []
        guard Set(gaps.map(\.resource)).count == gaps.count,
              gaps.allSatisfy({ ["flight", "makkah", "madinah", "transport", "return"].contains($0.resource) &&
                  (0...1_000_000_000).contains($0.seats) && (1...1000).contains($0.missing) &&
                  $0.seats < plan.maximum && $0.missing == plan.maximum - $0.seats }) else { return false }
        if value.readyForReview {
            return value.gaps != nil && value.issues.isEmpty && gaps.isEmpty &&
                plan.capacityPlan != nil &&
                (1...1000).contains(plan.minimum) && plan.minimum <= plan.maximum
        }
        return !value.issues.isEmpty || !gaps.isEmpty
    }
    static func matchesReceipt(submitted: AgencyPlanningRecord, saved: AgencyPlanningRecord) -> Bool {
        validForWrite(submitted) && saved.id == submitted.id && saved.revision == submitted.revision + 1 &&
        submitted.sameContent(as: saved)
    }
    static func reconcile(original: AgencyPlanningRecord, submitted: AgencyPlanningRecord,
                          latest: AgencyPlanningRecord?) -> Reconciliation {
        guard original.id == submitted.id && original.revision == submitted.revision else { return .conflict }
        if let latest, matchesReceipt(submitted: submitted, saved: latest) { return .committed }
        if original.revision == 0 && latest == nil { return .unchanged }
        if latest == original { return .unchanged }
        return .conflict
    }

    private struct Write<T: Encodable>: Encodable { let expectedRevision: Int; let plan: T }
    static func encodeProduct(_ product: BusinessTourPlan) throws -> Data {
        guard validForWrite(.product(product)) else { throw WireError.invalid }
        return try limited(JSONEncoder().encode(Write(expectedRevision: product.revision, plan: product)))
    }

    /// Rust stores product.updatedAt as a JSON floating number, including .0
    /// on whole seconds. Swift JSONEncoder may emit an integer for that Double;
    /// serde_json Value equality on the embedded canonical snapshot is sensitive
    /// to the number representation. Keep the exact Double representation for
    /// that one server-stamped field; all other fields use Codable.
    static func encodeDeparture(_ departure: BusinessDeparturePlan) throws -> Data {
        guard validForWrite(.departure(departure)) else { throw WireError.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Write(expectedRevision: departure.revision, plan: departure))
        let product = try encoder.encode(departure.product)
        let date = try encoder.encode(departure.product.updatedAt)
        guard var envelope = String(data: data, encoding: .utf8),
              var snapshot = String(data: product, encoding: .utf8),
              let dateText = String(data: date, encoding: .utf8) else { throw WireError.invalidSnapshot }
        let dateKey = "\"updatedAt\":" + dateText
        let canonical = "\"updatedAt\":" + String(departure.product.updatedAt.timeIntervalSinceReferenceDate)
        guard let dateRange = snapshot.range(of: dateKey + ",") else { throw WireError.invalidSnapshot }
        snapshot.replaceSubrange(dateRange, with: canonical + ",")
        guard let original = String(data: product, encoding: .utf8),
              let range = envelope.range(of: "\"product\":" + original) else { throw WireError.invalidSnapshot }
        envelope.replaceSubrange(range, with: "\"product\":" + snapshot)
        return try limited(Data(envelope.utf8))
    }
    private static func limited(_ data: Data) throws -> Data {
        guard data.count <= maximumBodyBytes else { throw WireError.tooLarge }
        return data
    }
}
