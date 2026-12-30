import Foundation

enum DemoMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case manual, hybrid, iumrah
    var id: String { rawValue }

    var steps: [String] {
        let all = ["plan", "sale", "advance", "order", "approve", "pay", "reconcile", "documents",
                   "gather", "depart", "return", "balance", "audit", "close"]
        return self == .manual ? all.filter { $0 != "approve" && $0 != "reconcile" } : all
    }
}

struct DemoEvent: Decodable, Identifiable, Sendable {
    let id: String
    let action: String
    let day: Int
    let paidMinor: Int
    let expenseMinor: Int
}

struct DemoOrder: Decodable, Identifiable, Sendable {
    var id: String { component }
    let component: String
    let route: String
    let amountMinor: Int
    let status: String
}

struct DemoTrip: Decodable, Sendable {
    let mode: DemoMode
    let generation: String
    let revision: Int
    let next: String?
    let phase: String
    let paidMinor, expenseMinor, feeMinor, profitMinor: Int
    let bankMinor, cashMinor, heldMinor: Int
    let day, startDay, endDay, documents: Int
    let attended: Bool
    let orders: [DemoOrder]
    let reference: String
    let history: [DemoEvent]
    let version: Int
    let sandbox: Bool
    var steps: [String] { mode.steps }

    // Never substitute local financial data for an invalid server response.
    func valid(for expected: DemoMode) -> Bool {
        guard sandbox, version == 1, mode == expected,
              UUID(uuidString: generation) != nil,
              (0...steps.count).contains(revision), history.count == revision,
              next == (revision == steps.count ? nil : steps[revision]),
              history.map(\.action) == Array(steps.prefix(revision)),
              Set(history.map(\.id)).count == revision,
              history.allSatisfy({ UUID(uuidString: $0.id) != nil && (1...100_000).contains($0.day)
                && (0...150_000).contains($0.paidMinor) && (0...200_000).contains($0.expenseMinor) }),
              (history.last?.paidMinor ?? 0) == paidMinor, (history.last?.expenseMinor ?? 0) == expenseMinor,
              [bankMinor, cashMinor, heldMinor, feeMinor].allSatisfy({ (0...350_000).contains($0) }),
              feeMinor <= expenseMinor, heldMinor <= bankMinor,
              paidMinor - expenseMinor == profitMinor, bankMinor + cashMinor == 200_000 + profitMinor
        else { return false }
        let done = Set(history.map(\.action))
        let expectedPhase = [( "close", "closed"), ("return", "returned"), ("depart", "departed"),
                             ("gather", "gathering"), ("plan", "planned")].first { done.contains($0.0) }?.1 ?? "draft"
        guard phase == expectedPhase, attended == done.contains("gather"),
              (history.last?.day ?? 0) == day,
              documents == (done.contains("documents") ? 3 : 0),
              reference.isEmpty == !done.contains("sale"), reference.count <= 12,
              paidMinor == (done.contains("balance") ? 150_000 : done.contains("advance") ? 50_000 : 0)
        else { return false }
        if revision > 0 && (!(1...100_000).contains(startDay) || !(startDay...100_000).contains(endDay)) {
            return false
        }
        if !done.contains("order") { return orders.isEmpty && expenseMinor == 0 && heldMinor == 0 }
        guard orders.count == 7, Set(orders.map(\.component)) == ["flight","hotel","visa","transfer","guide","meal","ziyarat"]
        else { return false }
        for order in orders {
            let viaPlatform = mode == .iumrah || (mode == .hybrid && order.component == "hotel")
            let status: String
            if !viaPlatform { status = done.contains("pay") ? "paid" : "recorded" }
            else if done.contains("reconcile") { status = "paid" }
            else if done.contains("pay") { status = "reserved" }
            else { status = done.contains("approve") ? "confirmed" : "pending" }
            guard order.route == (viaPlatform ? "iumrah" : "manual"), order.status == status,
                  (1...200_000).contains(order.amountMinor) else { return false }
        }
        let paid = orders.filter { $0.status == "paid" }.reduce(0) { $0 + $1.amountMinor }
        return paid + feeMinor == expenseMinor && (next != nil || heldMinor == 0)
    }
}

struct PresentationCommand: Codable, Sendable {
    let action: String
    let generation: String
    let revision: Int
    let id: String
    init(_ trip: DemoTrip, action: String) {
        self.action = action
        generation = trip.generation
        revision = trip.revision
        id = UUID().uuidString.lowercased()
    }
}

struct PresentationAccess: Codable, Sendable {
    let key: String
    let device: String
    var isValid: Bool {
        (32...128).contains(key.utf8.count) && key.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        } && UUID(uuidString: device) != nil
    }
}

