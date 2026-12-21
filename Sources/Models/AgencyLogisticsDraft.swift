import Foundation

/// Ephemeral operator worksheet, NOT a booking engine. Only manual unit and
/// passenger selections; client-side checks detect obvious conflicts for
/// review. No supplier inventory, actual room numbers, publication, role
/// grants, cross-group availability or server assignment is implied.
struct AgencyLogisticsDraft {
    typealias Sales = AgencySalesContract
    typealias Ops = AgencyGroupContract
    static let maximumGuests = 1000
    static let maximumRooms = 1000
    static let maximumEvents = 200
    struct Guest: Identifiable, Equatable {
        let client, booking, name, guardian, preference: String
        let kind: Sales.Kind
        let tier: Sales.Tier?
        let makkahNights, madinahNights, bookedRooms: Int?
        var id: String { booking + ":" + client }
    }
    struct Scope: Equatable {
        let organizationID, groupID, terms: String
        let start, end: Int
        let guests: [Guest]
        /// Held, cancelled and expired places are not included as assignments.
        init?(_ state: Ops.Snapshot) {
            let rows = state.members.filter { $0.status.confirmedSeat }
            guard rows.count <= AgencyLogisticsDraft.maximumGuests else { return nil }
            let guests = rows.compactMap { row -> Guest? in
                guard let person = state.sales.person(row.client),
                      let booking = state.booking(row.booking), booking.status == row.status,
                      booking.people.contains(row.client) else { return nil }
                return Guest(client: person.id, booking: booking.id, name: person.name, guardian: person.guardian,
                             preference: person.room, kind: person.kind, tier: booking.snapshot.price?.tier,
                             makkahNights: booking.snapshot.price?.makkahNights, madinahNights: booking.snapshot.price?.madinahNights,
                             bookedRooms: booking.snapshot.price?.rooms)
            }.sorted { $0.id < $1.id }
            guard guests.count == rows.count, Set(guests.map(\.id)).count == guests.count,
                  Set(guests.map(\.client)).count == guests.count else { return nil }
            self.organizationID = state.organizationID; self.groupID = state.group.id; self.terms = state.group.terms
            self.start = state.group.start; self.end = state.group.end; self.guests = guests
        }
        var ids: Set<String> { Set(guests.map(\.id)) }
        /// Keep a minor with the exact responsible adult in the same booking.
        /// If no such adult is in this subset, require manual/server resolution.
        func unaccompanied(_ audience: Set<String>) -> [Guest] {
            let selected = guests.filter { audience.contains($0.id) }
            let adults = Set(selected.filter { $0.kind == .adult }.map { $0.booking + ":" + $0.client })
            return selected.filter { $0.kind != .adult && !adults.contains($0.booking + ":" + $0.guardian) }
        }
    }
    enum City: String, CaseIterable, Identifiable {
        case makkah, madinah
        var id: String { rawValue }
        var title: String { self == .makkah ? "Мекка" : "Медина" }
    }
    enum Coverage: String, CaseIterable, Identifiable {
        case unspecified, included, excluded
        var id: String { rawValue }
        var title: String {
            switch self {
            case .unspecified: return "Не уточнено"
            case .included: return "В плане"
            case .excluded: return "Не предусмотрено"
            }
        }
    }
    enum RoomCategory: String, CaseIterable, Identifiable {
        case unspecified, men, women, family, privateRoom, shared
        var id: String { rawValue }
        var title: String {
            switch self {
            case .unspecified: return "Категория не уточнена"
            case .men: return "Мужская"
            case .women: return "Женская"
            case .family: return "Семейная"
            case .privateRoom: return "Приватная"
            case .shared: return "Совместная по условиям"
            }
        }
    }
    struct Room: Identifiable, Equatable {
        let id = UUID()
        let ordinal, capacity: Int
        var accessible = false
        var category = RoomCategory.unspecified
        var guests = Set<String>()
        var reviewed = false
        var title: String { "Комната " + String(ordinal) + " · " + String(capacity) + " мест" }
    }
    struct Stay: Equatable {
        var coverage = Coverage.unspecified
        var hotel = ""
        var start, end: Int
        var rooms: [Room] = []
        var needsAccessible = Set<String>()
        var nextOrdinal = 1
        var assigned: Set<String> { Set(rooms.flatMap(\.guests)) }
        var seats: Int { rooms.reduce(0) { $0 + $1.capacity } }
    }
    enum Kind: String, CaseIterable, Identifiable {
        case transfer, guide
        var id: String { rawValue }
        var title: String { self == .transfer ? "Трансфер" : "Гид" }
    }
    struct Event: Identifiable, Equatable {
        var id = UUID()
        let kind: Kind
        var title = ""
        var resource = "" // operator-entered stable plan resource code, not a server identity
        var contactLabel = "" // provider/guide display name only
        var from = ""
        var to = ""
        var meeting = ""
        var languages = ""
        var start, end: Int
        var capacity = 1
        var escortSeats = 0
        var guests = Set<String>()
        var reviewed = false
        var normalizedResource: String {
            resource.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }
    let id = UUID()
    let scope: Scope
    private(set) var stays: [City: Stay]
    private(set) var events: [Event] = []
    init(scope: Scope) {
        self.scope = scope
        self.stays = Dictionary(uniqueKeysWithValues: City.allCases.map {
            ($0, Stay(start: scope.start, end: scope.end))
        })
    }
    func stay(_ city: City) -> Stay { stays[city] ?? Stay(start: scope.start, end: scope.end) }
    func matches(_ state: Ops.Snapshot) -> Bool { Scope(state) == scope }
    static func bounded(_ text: String) -> Bool { Sales.field(text, maximum: 256) }
    func period(_ start: Int, _ end: Int) -> Bool {
        Sales.time(start) && Sales.time(end) && start >= scope.start && end <= scope.end && start < end
    }
    func stayIssues(_ city: City, _ value: Stay) -> [String] {
        guard value.coverage == .included else {
            return value.coverage == .unspecified ? ["Уточните, предусмотрено ли проживание."] : []
        }
        var issues: [String] = []
        if !Self.bounded(value.hotel) { issues.append("Укажите гостиницу из плана.") }
        if !period(value.start, value.end) { issues.append("Уточните период в пределах выезда.") }
        for other in City.allCases where other != city {
            let s = stay(other)
            if s.coverage == .included && value.start < s.end && s.start < value.end {
                issues.append("Периоды Мекки и Медины пересекаются; проверьте маршрут.")
            }
        }
        if value.seats < scope.guests.count { issues.append("Недостаточно мест в введённом номерном фонде.") }
        let left = scope.ids.subtracting(value.assigned).count
        if left > 0 { issues.append("Без черновой комнаты: " + String(left)) }
        let unresolved = value.rooms.filter { !$0.guests.isEmpty && !$0.reviewed }.count
        if unresolved > 0 { issues.append("Комнаты без ручной сверки: " + String(unresolved)) }
        if value.rooms.contains(where: { !$0.guests.isEmpty && $0.category == .unspecified }) {
            issues.append("Не уточнены категории занятых комнат.")
        }
        if value.rooms.contains(where: { !roomIssues($0, in: value).isEmpty }) { issues.append("Есть конфликты состава или доступности.") }
        return issues
    }
    func roomIssues(_ room: Room, in value: Stay) -> [String] {
        var issues: [String] = []
        if room.guests.count > room.capacity { issues.append("Превышена вместимость.") }
        if !room.guests.isSubset(of: scope.ids) { issues.append("Состав изменился.") }
        if !scope.unaccompanied(room.guests).isEmpty { issues.append("Ребёнок без ответственного взрослого в этой комнате.") }
        if !room.accessible && !room.guests.isDisjoint(with: value.needsAccessible) { issues.append("Нужна доступная комната.") }
        return issues
    }
    mutating func configure(_ city: City, coverage: Coverage, hotel: String, start: Int, end: Int) -> Bool {
        var s = stay(city)
        guard coverage == .included || s.rooms.isEmpty else { return false }
        if coverage == .included {
            guard Self.bounded(hotel), period(start, end) else { return false }
        }
        s.coverage = coverage; s.hotel = coverage == .included ? hotel : ""
        s.start = start; s.end = end
        for i in s.rooms.indices { s.rooms[i].reviewed = false }
        stays[city] = s; return true
    }
    mutating func addRooms(_ city: City, count: Int, capacity: Int, accessible: Bool, category: RoomCategory = .unspecified) -> Bool {
        var s = stay(city)
        guard s.coverage == .included, (1...100).contains(count), (1...4).contains(capacity),
              s.rooms.count + count <= Self.maximumRooms else { return false }
        for _ in 0..<count {
            var room = Room(ordinal: s.nextOrdinal, capacity: capacity)
            room.accessible = accessible; room.category = category
            s.nextOrdinal += 1; s.rooms.append(room)
        }
        stays[city] = s; return true
    }
    mutating func removeRoom(_ city: City, id: UUID) -> Bool {
        var s = stay(city)
        guard let room = s.rooms.first(where: { $0.id == id }), room.guests.isEmpty else { return false }
        s.rooms.removeAll { $0.id == id }; stays[city] = s; return true
    }
    mutating func setAccessibility(_ city: City, guests: Set<String>) -> Bool {
        guard guests.isSubset(of: scope.ids) else { return false }
        var s = stay(city); s.needsAccessible = guests
        for i in s.rooms.indices { s.rooms[i].reviewed = false }
        stays[city] = s; return true
    }
    /// Move a selected set atomically inside a SINGLE stay. Never assign an
    /// unknown passenger or silently move their companion. Removing a guardian
    /// must not strand a minor; manual review reopens every affected room.
    mutating func move(_ city: City, members: Set<String>, to destination: UUID?) -> Bool {
        var s = stay(city)
        guard s.coverage == .included, !members.isEmpty, members.isSubset(of: scope.ids),
              destination.map({ id in s.rooms.contains { $0.id == id } }) ?? true else { return false }
        var touched = Set<UUID>()
        for i in s.rooms.indices where !s.rooms[i].guests.isDisjoint(with: members) || s.rooms[i].id == destination {
            touched.insert(s.rooms[i].id)
            s.rooms[i].guests.subtract(members)
            if s.rooms[i].id == destination { s.rooms[i].guests.formUnion(members) }
            s.rooms[i].reviewed = false
        }
        guard !touched.isEmpty, s.rooms.filter({ touched.contains($0.id) }).allSatisfy({ roomIssues($0, in: s).isEmpty }) else { return false }
        stays[city] = s; return true
    }
    mutating func categorize(_ city: City, id: UUID, category: RoomCategory) -> Bool {
        var s = stay(city)
        guard let i = s.rooms.firstIndex(where: { $0.id == id }) else { return false }
        s.rooms[i].category = category; s.rooms[i].reviewed = false
        stays[city] = s; return true
    }
    mutating func reviewRoom(_ city: City, id: UUID, checked: Bool) -> Bool {
        var s = stay(city)
        guard let i = s.rooms.firstIndex(where: { $0.id == id }), !s.rooms[i].guests.isEmpty,
              !checked || (s.rooms[i].category != .unspecified && roomIssues(s.rooms[i], in: s).isEmpty) else { return false }
        s.rooms[i].reviewed = checked; stays[city] = s; return true
    }
    func eventIssues(_ item: Event) -> [String] {
        var problems: [String] = []
        if !Self.bounded(item.title) || !Self.bounded(item.contactLabel) ||
            !Sales.id(item.normalizedResource) || !Self.bounded(item.meeting) {
            problems.append("Укажите название, исполнителя, код ресурса и место сбора.")
        }
        if !period(item.start, item.end) { problems.append("Период должен быть внутри выезда.") }
        if item.guests.isEmpty || !item.guests.isSubset(of: scope.ids) { problems.append("Укажите участников из подтверждённого состава.") }
        if !scope.unaccompanied(item.guests).isEmpty { problems.append("Добавьте ответственного взрослого к ребёнку.") }
        switch item.kind {
        case .transfer:
            if !Self.bounded(item.from) || !Self.bounded(item.to) || item.from.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == item.to.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() { problems.append("Укажите разные точки маршрута.") }
            if !(1...1000).contains(item.capacity) || !(0...1000).contains(item.escortSeats) ||
                item.guests.count + item.escortSeats > item.capacity { problems.append("Недостаточно мест с учётом сопровождающих.") }
        case .guide:
            if !Self.bounded(item.languages) { problems.append("Укажите язык сопровождения.") }
        }
        for other in events where other.id != item.id && item.start < other.end && other.start < item.end {
            // A guide may accompany a transfer. Duplicate resources and
            // overlapping passenger assignments within each service are flagged.
            if item.kind == other.kind && (item.normalizedResource == other.normalizedResource ||
                !item.guests.isDisjoint(with: other.guests)) { problems.append("Пересечение в черновике: " + other.title + " · " + other.resource) }
        }
        var seen = Set<String>()
        return problems.filter { seen.insert($0).inserted }
    }
    mutating func saveEvent(_ item: Event) -> Bool {
        guard events.count < Self.maximumEvents || events.contains(where: { $0.id == item.id }),
              eventIssues(item).isEmpty else { return false }
        var candidate = item; candidate.reviewed = false
        events.removeAll { $0.id == item.id }; events.append(candidate)
        events.sort { $0.start == $1.start ? $0.id.uuidString < $1.id.uuidString : $0.start < $1.start }
        return true
    }
    mutating func removeEvent(_ id: UUID) { events.removeAll { $0.id == id } }
    mutating func reviewEvent(_ id: UUID, checked: Bool) -> Bool {
        guard let i = events.firstIndex(where: { $0.id == id }), !checked || eventIssues(events[i]).isEmpty else { return false }
        events[i].reviewed = checked; return true
    }
}
