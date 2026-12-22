import Foundation

// Session-only editor. No assignment, entitlement or provider status is issued here.
struct GroupOperationsDraft {
    enum City: String, CaseIterable { case makkah = "Мекка", madinah = "Медина" }
    enum Service: String, CaseIterable {
        case flight = "Перелёт", hotel = "Отели", transport = "Транспорт", guide = "Гид"
    }
    struct Unit: Identifiable, Hashable {
        let size: Int
        let index: Int
        var id: String { "\(size)-\(index)" }
        var label: String { "\(size) мест · №\(index)" }
    }
    struct Stay {
        var assignments: [UUID: String] = [:]
        var accessible = Set<String>()
        var sharingChecked = Set<UUID>()
    }
    struct Visit: Identifiable, Equatable {
        var id = UUID()
        var service: Service = .transport
        var label = ""
        var start: Date
        var end: Date
        var participants = Set<UUID>()
        var limit = 1
        var resource = ""
        var all = true
        func audience(_ people: [DepartureParty.Member]) -> Set<UUID> {
            all ? Set(people.map(\.id)) : participants
        }
    }
    var stays = [City: Stay]()
    var needsAccess = Set<UUID>()
    var visits = [Visit]()
    var changes = [String]()
    var documents = GroupDocumentBatch()
    var announcement = ""
    var audience = Set<UUID>()
    var language = ""
    var consentChecked = false

    static func units(_ plan: BusinessRoomPlan) -> [Unit] {
        [plan.single,plan.twin,plan.triple,plan.quad].enumerated().flatMap { offset, count in
            (0..<max(0,min(count,1000))).map { Unit(size: offset + 1, index: $0 + 1) }
        }
    }

    func roomIssues(city: City, units: [Unit], people: [DepartureParty.Member]) -> [String] {
        let stay = stays[city] ?? Stay()
        guard Set(units.map(\.id)).count == units.count else { return ["Повторяющиеся номера. Проверьте план размещения."] }
        let valid = Dictionary(uniqueKeysWithValues: units.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: people) { stay.assignments[$0.id] ?? "" }
        var issues = [String]()
        for key in grouped.keys.sorted() {
            guard let occupants = grouped[key] else { continue }
            guard let unit = valid[key] else {
                issues.append("Без размещения · " + String(occupants.count))
                continue
            }
            if occupants.count > unit.size { issues.append(unit.label + " · превышена вместимость") }
            for person in occupants {
                let companion = occupants.first { $0.id == person.companion && $0.id != person.id }
                if person.kind != .adult && companion?.kind != .adult {
                    issues.append(person.name + " · нужен сопровождающий в той же комнате")
                }
                if person.room == .together && companion == nil {
                    issues.append(person.name + " · выбранный сосед в другой комнате")
                }
                if person.room == .separate && occupants.count > 1 {
                    issues.append(person.name + " · требуется отдельное размещение")
                }
                if occupants.count > 1 && !stay.sharingChecked.contains(person.id) {
                    issues.append(person.name + " · проверьте правила совместного проживания")
                }
                if needsAccess.contains(person.id) && !stay.accessible.contains(key) {
                    issues.append(person.name + " · нужна доступная комната")
                }
            }
        }
        return issues
    }

    func visitIssues(_ item: Visit, plan: BusinessDeparturePlan, people: [DepartureParty.Member]) -> [String] {
        var problems = [String]()
        let selected = item.audience(people)
        let known = Set(people.map(\.id))
        if item.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append("Добавьте маршрут или задачу.") }
        let resource = DepartureParty.normalized(item.resource)
        if resource.isEmpty { problems.append("Укажите исполнителя или ресурс.") }
        if item.start >= item.end || item.start < BusinessPlanningRules.day(plan.startDate) ||
            item.end > BusinessPlanningRules.plusDays(1, to: plan.endDate) {
            problems.append("Проверьте время и границы выезда.")
        }
        if selected.isEmpty || !selected.isSubset(of: known) { problems.append("Уточните участников.") }
        if selected.count > min(item.limit, plan.maximum) { problems.append("Недостаточно мест для выбранных участников.") }
        for person in people where selected.contains(person.id) && person.kind != .adult {
            if !people.contains(where: { $0.id == person.companion && $0.kind == .adult && selected.contains($0.id) }) {
                problems.append(person.name + " · добавьте сопровождающего")
            }
        }
        for other in visits where other.id != item.id && item.start < other.end && other.start < item.end {
            let sameResource = item.service == other.service && resource == DepartureParty.normalized(other.resource)
            let samePeople = !selected.isDisjoint(with: other.audience(people))
            if sameResource || (samePeople && item.service != .hotel && other.service != .hotel && item.service != .guide && other.service != .guide) ||
                (samePeople && item.service == other.service) {
                problems.append("Пересечение · " + other.label)
            }
        }
        return problems
    }

    mutating func record(_ text: String) {
        changes.insert(text, at: 0)
        changes = Array(changes.prefix(100))
    }
    mutating func apply(_ item: Visit) {
        let replacing = visits.contains { $0.id == item.id }
        visits.removeAll { $0.id == item.id }
        visits.append(item)
        visits.sort { $0.start < $1.start }
        record(item.service.rawValue + (replacing ? " · изменён план" : " · добавлено в план"))
    }
}

extension GroupOperationsDraft {
    // Never infer a safe roommate from a name, sex or surname. Propose only
    // explicitly linked parties or single rooms and never overwrite prior work.
    func propose(city: City, units: [Unit], people: [DepartureParty.Member]) -> [UUID:String] {
        let stay = stays[city] ?? Stay()
        var occupied = Set(stay.assignments.values)
        var result = [UUID:String]()
        let linked = people.filter { $0.kind != .adult || $0.room == .together }
        var clusters = [[DepartureParty.Member]]()
        var visited = Set<UUID>()
        for person in people where !visited.contains(person.id) {
            var ids: Set<UUID> = [person.id]
            var changed = true
            while changed {
                changed = false
                for member in linked {
                    guard let other = member.companion, ids.contains(member.id) || ids.contains(other) else { continue }
                    if ids.insert(member.id).inserted { changed = true }
                    if ids.insert(other).inserted { changed = true }
                }
            }
            visited.formUnion(ids)
            let group = people.filter { ids.contains($0.id) }
            guard group.count == ids.count, group.count <= 4,
                  !group.contains(where: { stay.assignments[$0.id] != nil }),
                  group.count == 1 || !group.contains(where: { $0.room == .separate }),
                  group.allSatisfy({ guest in
                      let other = group.first { $0.id == guest.companion && $0.id != guest.id }
                      return (guest.kind == .adult || other?.kind == .adult) && (guest.room != .together || other != nil)
                  }) else { continue }
            clusters.append(group)
        }
        for group in clusters.sorted(by: { $0.count > $1.count }) {
            let needs = group.contains { needsAccess.contains($0.id) }
            guard let unit = units.first(where: {
                !occupied.contains($0.id) && $0.size == group.count && (!needs || stay.accessible.contains($0.id))
            }) else { continue }
            occupied.insert(unit.id)
            for member in group { result[member.id] = unit.id }
        }
        return result
    }
}

// Session cache is keyed to the original local revision, not a server identity.
struct GroupWorkSnapshot {
    let owner: String
    let revision: Int
    var work: GroupOperationsDraft

    mutating func reconcile(_ members: [DepartureParty.Member]) {
        let ids = Set(members.map(\.id))
        for city in GroupOperationsDraft.City.allCases {
            guard var stay = work.stays[city] else { continue }
            stay.assignments = stay.assignments.filter { ids.contains($0.key) }
            stay.sharingChecked.removeAll()
            work.stays[city] = stay
        }
        work.needsAccess.formIntersection(ids)
        work.audience.formIntersection(ids)
        work.consentChecked = false
        work.documents.preview.removeAll()
        let clients = Set(members.compactMap(\.clientID))
        work.documents.approved = work.documents.approved.filter { clients.contains($0.value.client) }
    }
}
