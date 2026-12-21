import Foundation

/// Read-only projection and presentation of Business03. Monetary calculations,
/// settlement, recognition, financial close and payment execution belong to
/// Kepler / Payments. An operational history never constitutes a ledger.
enum AgencyManagementContract {
    typealias Sales = AgencySalesContract
    typealias Ops = AgencyGroupContract

    static func enabled(config: Data?, groupEnabled: Bool) -> Bool {
        struct Flag: Decodable { let agency_management_enabled: Bool }
        guard groupEnabled, let config, let flag = try? JSONDecoder().decode(Flag.self, from: config) else { return false }
        return flag.agency_management_enabled
    }

    struct Event: Decodable, Identifiable, Hashable {
        enum Kind: String, Decodable, CaseIterable {
            case cutoff, start, end, task
            var title: String {
                switch self {
                case .cutoff: return "Закрытие продаж"
                case .start: return "Начало выезда"
                case .end: return "Окончание выезда"
                case .task: return "Срок задачи"
                }
            }
            var symbol: String {
                switch self {
                case .cutoff: return "calendar.badge.clock"
                case .start: return "airplane.departure"
                case .end: return "airplane.arrival"
                case .task: return "checklist"
                }
            }
        }
        let type: Kind
        let target: String
        let at: Int
        enum CodingKeys: String, CodingKey { case type, target = "id", at }
        var id: String { type.rawValue + ":" + target }
        var valid: Bool { Sales.id(target) && Sales.time(at) }
    }

    struct Schedule {
        let organizationID: String
        let revision, asOf: Int
        let events: [Event]
        let tasks: [Ops.GroupTask]
        private let taskIndex: [String: Ops.GroupTask]
        func task(_ id: String) -> Ops.GroupTask? { taskIndex[id] }
        func group(for event: Event) -> String? {
            event.type == .task ? task(event.target)?.group : event.target
        }
        static func assemble(organizationID: String, sales: Sales.Snapshot,
                             calendar: Sales.Envelope<[Event]>, tasks: Sales.Envelope<[Ops.GroupTask]>) -> Self? {
            guard Sales.id(organizationID), !sales.overviewOnly, calendar.valid, tasks.valid,
                  calendar.revision == sales.revision, tasks.revision == sales.revision,
                  calendar.updatedAt == sales.updatedAt, tasks.updatedAt == sales.updatedAt,
                  Sales.unique(calendar.data), Sales.unique(tasks.data),
                  calendar.data.allSatisfy(\.valid),
                  tasks.data.allSatisfy({ $0.valid && sales.group($0.group) != nil }) else { return nil }
            let earliest = min(sales.asOf, calendar.asOf, tasks.asOf)
            let latest = max(sales.asOf, calendar.asOf, tasks.asOf)
            guard latest - earliest <= 10 else { return nil }
            let open = tasks.data.filter { !$0.done }
            guard open.count == sales.overview.openTasks else { return nil }
            let groupEvents = sales.groups.flatMap { group in
                [Event(type: .cutoff, target: group.id, at: group.cutoff),
                 Event(type: .start, target: group.id, at: group.start),
                 Event(type: .end, target: group.id, at: group.end)]
            }
            let taskEvents = open.map { Event(type: .task, target: $0.id, at: $0.due) }
            // Exact typed ID + timestamp set: do not infer links from names or
            // allow completed or foreign task IDs masquerading as departures.
            guard Set(calendar.data) == Set(groupEvents + taskEvents) else { return nil }
            return Self(organizationID: organizationID, revision: sales.revision, asOf: earliest,
                        events: calendar.data.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at },
                        tasks: tasks.data,
                        taskIndex: Dictionary(uniqueKeysWithValues: tasks.data.map { ($0.id, $0) }))
        }
    }

    /// Derived labels from bookings, not group lifecycle commands. A date alone
    /// never moves a trip into history. A completed booking is not evidence of
    /// physical attendance, financial close or supplier settlement.
    struct Outcome: Identifiable {
        let group: Sales.Group
        let active, completed, cancelledOrExpired: [Sales.Booking]
        var id: String { group.id }
        var completedParticipants: Int { completed.reduce(0) { $0 + $1.people.count } }
        var isHistorical: Bool { active.isEmpty && !completed.isEmpty && group.end <= asOf }
        var needsCompletionReview: Bool { !active.isEmpty && group.end <= asOf }
        var unresolved: Bool { !active.isEmpty }
        let asOf: Int
    }
    static func outcomes(in sales: Sales.Snapshot) -> [Outcome] {
        guard !sales.overviewOnly else { return [] }
        let byGroup = Dictionary(grouping: sales.bookings, by: \.group)
        return sales.groups.map { group in
            let records = byGroup[group.id] ?? []
            return Outcome(group: group, active: records.filter { $0.status.occupies },
                           completed: records.filter { $0.status == .completed },
                           cancelledOrExpired: records.filter { $0.status == .cancelled || $0.status == .expired },
                           asOf: sales.asOf)
        }.sorted { $0.group.end == $1.group.end ? $0.id < $1.id : $0.group.end > $1.group.end }
    }

    /// Existing GET margin/{offer}. Rust returns internal quote estimates in
    /// USD cents, no updatedAt, no org or offer echo. The authenticated route,
    /// exact offer identity from the scoped sales snapshot and equal revision
    /// are mandatory. Never persist these manager-only data.
    struct MarginReply: Decodable {
        struct Quote: Decodable {
            struct Component: Decodable, Identifiable {
                let code: String
                let cost, retail, margin: Int
                var id: String { code }
            }
            let supplier, markupPercent, markup, calculated, priceAdjustment, componentMargin, estimatedMargin: Int
            let components: [Component]

            func matches(_ price: Sales.Price) -> Bool {
                let limit = 25_000_000
                guard price.valid, (0...limit).contains(supplier), (0...1000).contains(markupPercent),
                      [markup, calculated].allSatisfy({ (0...limit * 100).contains($0) }),
                      [priceAdjustment, componentMargin, estimatedMargin].allSatisfy({ (-limit...limit).contains($0) }),
                      components.count == price.components.count, Sales.unique(components),
                      components.allSatisfy({ Sales.field($0.code) && (0...limit).contains($0.cost) &&
                          (0...limit).contains($0.retail) && (-limit...limit).contains($0.margin) &&
                          $0.retail - $0.cost == $0.margin }) else { return false }
                let publicLines = Dictionary(uniqueKeysWithValues: price.components.map { ($0.code, $0.amount) })
                // Check wire consistency, not pricing policy or financial recognition.
                return components.allSatisfy { publicLines[$0.code] == $0.retail } &&
                    components.reduce(0) { $0 + $1.cost } == supplier &&
                    components.reduce(0) { $0 + $1.margin } == componentMargin &&
                    calculated + priceAdjustment == price.total &&
                    price.total - supplier - price.payment2 == estimatedMargin
            }
        }
        let ok: Bool
        let revision, asOf: Int
        let data: Quote
        func verified(offer: Sales.Offer, sales: Sales.Snapshot, role: String) -> Bool {
            ok && Sales.manager(role) && !sales.overviewOnly && sales.offer(offer.id) == offer &&
            revision == sales.revision && Sales.time(asOf) && abs(asOf - sales.asOf) <= 10 &&
            data.matches(offer.price)
        }
    }
}
