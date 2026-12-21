import Foundation

// Presentation and wire validation only. Rust owns capacity, rates, mutations,
// idempotency, deadlines and payment evidence. No local sale or inventory store.
enum AgencySalesContract {
    static let maxRevision = 9_007_199_254_740_991
    static let maximumBody = 16_384
    static let maximumRows = 20_000
    static let freshness: TimeInterval = 30
    static func manager(_ role: String) -> Bool { role == "owner" || role == "admin" }
    static func canRead(role: String, legal: String) -> Bool {
        ["owner", "admin", "operator", "viewer"].contains(role) && legal != "suspended"
    }
    static func canWrite(role: String, legal: String) -> Bool { canRead(role: role, legal: legal) && role != "viewer" }

    /// Independent, off by default. Identity acceptance alone never enables sales.
    static func enabled(config: Data?, identityEnabled: Bool) -> Bool {
        struct Release: Decodable { let agency_sales_enabled: Bool }
        guard identityEnabled, let config, let policy = try? JSONDecoder().decode(Release.self, from: config) else { return false }
        return policy.agency_sales_enabled
    }
    static func id(_ value: String) -> Bool {
        (1...100).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
    static func field(_ value: String, maximum: Int = 256) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= maximum &&
            !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
    static func time(_ value: Int) -> Bool { (0...4_102_444_800).contains(value) }
    static func date(_ timestamp: Int) -> Date { Date(timeIntervalSince1970: Double(timestamp)) }
    static func timestamp(_ date: Date) -> Int? {
        let value = date.timeIntervalSince1970
        guard value.isFinite, value >= 0, value <= 4_102_444_800 else { return nil }
        return Int(value.rounded(.down))
    }
    static func dollars(_ cents: Int) -> Decimal { Decimal(cents) / Decimal(100) }
    static func phone(_ text: String) -> Bool {
        let digits = text.hasPrefix("+") ? String(text.dropFirst()) : text
        return (7...15).contains(digits.utf8.count) && digits.utf8.allSatisfy { (48...57).contains($0) }
    }
    static func unique<T: Identifiable>(_ records: [T]) -> Bool where T.ID: Hashable {
        records.count <= maximumRows && Set(records.map(\.id)).count == records.count
    }
    static func distinctIDs(_ ids: [String]) -> Bool {
        (1...100).contains(ids.count) && Set(ids).count == ids.count && ids.allSatisfy(id)
    }
    enum Tier: String, Codable, CaseIterable, Identifiable {
        case economy, standard, comfort, luxury
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case individual, group
        var id: String { rawValue }
        var title: String { self == .individual ? "Индивидуально" : "Группа" }
    }
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case adult, child, infant
        var id: String { rawValue }
        var title: String {
            switch self { case .adult: return "Взрослый"; case .child: return "Ребёнок"; case .infant: return "Младенец" }
        }
    }
    enum OfferState: String, Codable {
        case open, superseded, booked, void, expired
        var title: String {
            switch self { case .open: return "Открыто"; case .superseded: return "Заменено"; case .booked: return "Оформлено"; case .void: return "Отозвано"; case .expired: return "Истекло" }
        }
    }
    enum BookingState: String, Codable {
        case held, confirmed, documentsReady = "documents_ready", traveling, completed, cancelled, expired
        var title: String {
            switch self {
            case .held: return "Временный резерв"
            case .confirmed: return "Подтверждено"
            case .documentsReady: return "Документы готовы"
            case .traveling: return "В поездке"
            case .completed: return "Завершено"
            case .cancelled: return "Отменено"
            case .expired: return "Резерв истёк"
            }
        }
        var occupies: Bool { self == .held || self == .confirmed || self == .documentsReady || self == .traveling }
        var confirmedSeat: Bool { self == .confirmed || self == .documentsReady || self == .traveling }
    }

    struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let revision, asOf: Int
        let updatedAt: Int?
        let data: T
        var valid: Bool {
            ok && (0...AgencySalesContract.maxRevision).contains(revision) &&
                AgencySalesContract.time(asOf) &&
                (updatedAt.map { AgencySalesContract.time($0) && $0 <= asOf } ?? (revision == 0))
        }
    }
    struct Overview: Decodable {
        let groups, clients, occupied, activeBookings, openTasks, pendingDocuments: Int
        let scope: String
        struct Event: Decodable { let type, id: String; let at: Int }
        let nextDeparture: Event?
        // Deliberately do not decode or display a revenue estimate.
        var valid: Bool {
            scope == "workspace_only" && [groups, clients, occupied, activeBookings, openTasks, pendingDocuments].allSatisfy { (0...100_000_000).contains($0) } &&
                (nextDeparture.map { $0.type == "start" && AgencySalesContract.id($0.id) && AgencySalesContract.time($0.at) } ?? true)
        }
    }
    struct Group: Decodable, Identifiable, Equatable {
        let id, name, code, terms: String
        let capacity, start, end, cutoff, occupied, free: Int
        var valid: Bool {
            AgencySalesContract.id(id) && [name, code, terms].allSatisfy { AgencySalesContract.field($0) } &&
                (1...10_000).contains(capacity) && (0...capacity).contains(occupied) &&
                free == capacity - occupied && [start, end, cutoff].allSatisfy(AgencySalesContract.time) &&
                cutoff <= start && start < end
        }
    }
    struct Person: Decodable, Identifiable, Equatable {
        let id, name, clientKey, guardian, email, phone, language, room: String
        let kind: Kind
        var valid: Bool {
            AgencySalesContract.id(id) && AgencySalesContract.field(name) && AgencySalesContract.field(clientKey) &&
                AgencySalesContract.field(language) && ["", "unspecified", "together", "separate"].contains(room) &&
                email.utf8.count <= 254 && (phone.isEmpty || AgencySalesContract.phone(phone)) &&
                (kind == .adult ? (guardian.isEmpty && (!email.isEmpty || !phone.isEmpty)) : AgencySalesContract.id(guardian))
        }
    }
    struct Price: Decodable, Equatable {
        struct Component: Decodable, Equatable, Identifiable {
            let code, policy: String
            let amount: Int
            var id: String { code }
        }
        let version, currency: String
        let tier: Tier
        let travelers, adults, children, infants, rooms, makkahNights, madinahNights: Int
        let components: [Component]
        let services, support9, payment2, rounding, total, perPerson: Int
        var valid: Bool {
            // Validate representation/identity, not a rate formula or entitlement.
            let limit = 25_000_000
            guard version == "business-usd-v1", currency == "USD",
                  (1...100).contains(travelers), (1...100).contains(adults),
                  (0...100).contains(children), (0...100).contains(infants),
                  travelers == adults + children + infants, (1...adults).contains(rooms),
                  (1...90).contains(makkahNights), (0...90).contains(madinahNights),
                  (1...limit).contains(total), (1...limit).contains(perPerson),
                  [services, support9, payment2].allSatisfy({ (0...limit).contains($0) }),
                  (-limit...limit).contains(rounding),
                  (1...32).contains(components.count), AgencySalesContract.unique(components),
                  components.allSatisfy({ AgencySalesContract.field($0.code) && AgencySalesContract.field($0.policy) && (0...limit).contains($0.amount) }) else { return false }
            return components.reduce(0) { $0 + $1.amount } == services &&
                services + support9 + payment2 + rounding == total && perPerson * travelers == total
        }
    }
    struct Offer: Decodable, Identifiable, Equatable {
        let id, group, terms, previous: String
        let people: [String]
        let tier: Tier
        let mode: Mode
        let price: Price
        let version, rateVersion, created, until: Int
        let state: OfferState
        let booking: String?
        var valid: Bool {
            AgencySalesContract.id(id) && AgencySalesContract.id(group) && AgencySalesContract.field(terms) &&
                AgencySalesContract.distinctIDs(people) && (mode != .individual || people.count <= 5) &&
                price.valid && price.tier == tier && price.travelers == people.count &&
                (1...AgencySalesContract.maxRevision).contains(version) &&
                (1...AgencySalesContract.maxRevision).contains(rateVersion) &&
                AgencySalesContract.time(created) && AgencySalesContract.time(until) &&
                until > created && until - created <= 900 &&
                (version == 1 ? previous.isEmpty : AgencySalesContract.id(previous)) &&
                (state == .booked ? booking.map(AgencySalesContract.id) == true : booking == nil)
        }
    }
    struct Booking: Decodable, Identifiable, Equatable {
        struct Frozen: Decodable, Equatable {
            let id, code, name, terms: String
            let start, end, cutoff, capacity: Int
            let price: Price?
            let offer: String?
            let rateVersion, offerVersion: Int?
            let mode: Mode?
            var valid: Bool {
                guard AgencySalesContract.id(id), [code, name, terms].allSatisfy({ AgencySalesContract.field($0) }),
                      [start, end, cutoff].allSatisfy(AgencySalesContract.time),
                      cutoff <= start, start < end, (1...10_000).contains(capacity) else { return false }
                if let price {
                    return price.valid && offer.map(AgencySalesContract.id) == true &&
                        rateVersion.map { $0 > 0 } == true && offerVersion.map { $0 > 0 } == true && mode != nil
                }
                return offer == nil && rateVersion == nil && offerVersion == nil && mode == nil
            }
        }
        let id, group: String
        let people: [String]
        let status: BookingState
        let until, created: Int
        let snapshot: Frozen
        let documentsReady: Bool
        var valid: Bool {
            AgencySalesContract.id(id) && AgencySalesContract.id(group) && AgencySalesContract.distinctIDs(people) &&
                snapshot.valid && snapshot.id == group && (snapshot.price.map { $0.travelers == people.count } ?? true) &&
                AgencySalesContract.time(until) && AgencySalesContract.time(created) && until > created &&
                until - created <= 900 && until <= snapshot.cutoff
        }
    }

    /// All lists share one organization revision. Counts are compared with Rust's
    /// authoritative projection; if a hold expires between reads, reload instead
    /// of combining inconsistent counts or allocating a seat locally.
    struct Snapshot {
        let revision, asOf: Int
        let updatedAt: Int?
        let overview: Overview
        let groups: [Group]
        let people: [Person]
        let offers: [Offer]
        let bookings: [Booking]
        let overviewOnly: Bool
        struct SeatBreakdown: Equatable { let confirmed, held, free: Int }
        private let groupIndex: [String: Group]
        private let personIndex: [String: Person]
        private let offerIndex: [String: Offer]
        private let bookingIndex: [String: Booking]
        private let breakdownIndex: [String: SeatBreakdown]
        private init(revision: Int, asOf: Int, updatedAt: Int?, overview: Overview, groups: [Group], people: [Person],
                     offers: [Offer], bookings: [Booking], overviewOnly: Bool) {
            self.revision = revision; self.asOf = asOf; self.updatedAt = updatedAt; self.overview = overview
            self.groups = groups; self.people = people; self.offers = offers; self.bookings = bookings
            self.overviewOnly = overviewOnly
            groupIndex = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
            personIndex = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
            offerIndex = Dictionary(uniqueKeysWithValues: offers.map { ($0.id, $0) })
            bookingIndex = Dictionary(uniqueKeysWithValues: bookings.map { ($0.id, $0) })
            var held: [String: Int] = [:], confirmed: [String: Int] = [:]
            for booking in bookings {
                if booking.status == .held { held[booking.group, default: 0] += booking.people.count }
                if booking.status.confirmedSeat { confirmed[booking.group, default: 0] += booking.people.count }
            }
            breakdownIndex = Dictionary(uniqueKeysWithValues: groups.map {
                ($0.id, SeatBreakdown(confirmed: confirmed[$0.id, default: 0], held: held[$0.id, default: 0], free: $0.free))
            })
        }
        func group(_ id: String) -> Group? { groupIndex[id] }
        func person(_ id: String) -> Person? { personIndex[id] }
        func offer(_ id: String) -> Offer? { offerIndex[id] }
        func booking(_ id: String) -> Booking? { bookingIndex[id] }
        func seats(_ group: Group) -> SeatBreakdown? { breakdownIndex[group.id] }
        static func viewerSnapshot(_ reply: Envelope<Overview>) -> Self? {
            guard reply.valid, reply.data.valid else { return nil }
            return Self(revision: reply.revision, asOf: reply.asOf, updatedAt: reply.updatedAt, overview: reply.data,
                        groups: [], people: [], offers: [], bookings: [], overviewOnly: true)
        }
        static func assemble(_ summary: Envelope<Overview>, _ groups: Envelope<[Group]>,
                             _ people: Envelope<[Person]>, _ offers: Envelope<[Offer]>,
                             _ bookings: Envelope<[Booking]>) -> Self? {
            guard summary.valid, groups.valid, people.valid, offers.valid, bookings.valid,
                  summary.data.valid,
                  [groups.revision, people.revision, offers.revision, bookings.revision].allSatisfy({ $0 == summary.revision }),
                  [groups.updatedAt, people.updatedAt, offers.updatedAt, bookings.updatedAt].allSatisfy({ $0 == summary.updatedAt }),
                  AgencySalesContract.unique(groups.data), AgencySalesContract.unique(people.data), AgencySalesContract.unique(offers.data), AgencySalesContract.unique(bookings.data),
                  groups.data.allSatisfy(\.valid), people.data.allSatisfy(\.valid),
                  offers.data.allSatisfy(\.valid), bookings.data.allSatisfy(\.valid) else { return nil }
            let times = [summary.asOf, groups.asOf, people.asOf, offers.asOf, bookings.asOf]
            let oldest = times.min()!, newest = times.max()!
            guard newest - oldest <= 10 else { return nil }
            let groupByID = Dictionary(uniqueKeysWithValues: groups.data.map { ($0.id, $0) })
            let personByID = Dictionary(uniqueKeysWithValues: people.data.map { ($0.id, $0) })
            let offerByID = Dictionary(uniqueKeysWithValues: offers.data.map { ($0.id, $0) })
            let bookByID = Dictionary(uniqueKeysWithValues: bookings.data.map { ($0.id, $0) })
            guard Set(groups.data.map(\.code)).count == groups.data.count,
                  Set(people.data.map(\.clientKey)).count == people.data.count,
                  people.data.allSatisfy({ $0.kind == .adult || personByID[$0.guardian]?.kind == .adult }),
                  summary.data.groups == groups.data.count, summary.data.clients == people.data.count else { return nil }
            var occupied: [String: Int] = [:]
            var activeIDs: [String: Set<String>] = [:]
            for b in bookings.data {
                guard let g = groupByID[b.group], b.snapshot.code == g.code,
                      b.snapshot.terms == g.terms, b.snapshot.start == g.start, b.snapshot.end == g.end,
                      b.snapshot.cutoff == g.cutoff, b.snapshot.capacity == g.capacity,
                      b.people.allSatisfy({ personByID[$0] != nil }) else { return nil }
                if b.status == .held && b.until <= newest { return nil }
                if b.status == .expired && b.until > oldest { return nil }
                if let offerID = b.snapshot.offer {
                    guard let offer = offerByID[offerID], offer.booking == b.id, offer.state == .booked,
                          offer.group == b.group, offer.people == b.people, offer.price == b.snapshot.price,
                          offer.version == b.snapshot.offerVersion, offer.rateVersion == b.snapshot.rateVersion,
                          offer.terms == b.snapshot.terms, offer.mode == b.snapshot.mode else { return nil }
                }
                if b.status.occupies {
                    var ids = activeIDs[b.group, default: []]
                    guard ids.isDisjoint(with: b.people) else { return nil }
                    ids.formUnion(b.people); activeIDs[b.group] = ids
                    occupied[b.group, default: 0] += b.people.count
                }
            }
            for offer in offers.data {
                guard let g = groupByID[offer.group], offer.terms == g.terms,
                      offer.people.allSatisfy({ personByID[$0] != nil }) else { return nil }
                if offer.state == .open && offer.until <= newest { return nil }
                if offer.state == .expired && offer.until > oldest { return nil }
                if let booking = offer.booking {
                    guard bookByID[booking]?.snapshot.offer == offer.id else { return nil }
                }
                if !offer.previous.isEmpty {
                    guard let previous = offerByID[offer.previous], previous.group == offer.group,
                          previous.version == offer.version - 1 && previous.state == .superseded else { return nil }
                }
            }
            guard groups.data.allSatisfy({ $0.occupied == occupied[$0.id, default: 0] }),
                  summary.data.occupied == occupied.values.reduce(0, +),
                  summary.data.activeBookings == bookings.data.filter({ $0.status.occupies }).count else { return nil }
            if let next = summary.data.nextDeparture {
                guard let g = groupByID[next.id], g.start == next.at, next.at >= summary.asOf else { return nil }
            }
            return Self(revision: summary.revision, asOf: oldest, updatedAt: summary.updatedAt, overview: summary.data, groups: groups.data,
                        people: people.data, offers: offers.data, bookings: bookings.data, overviewOnly: false)
        }
    }

    struct GroupInput: Equatable {
        let name, code, terms: String
        let start, end, cutoff, capacity: Int
        var valid: Bool {
            [name, code, terms].allSatisfy { AgencySalesContract.field($0) } &&
                [start, end, cutoff].allSatisfy(AgencySalesContract.time) && cutoff <= start && start < end && (1...10_000).contains(capacity)
        }
    }
    struct PersonInput: Equatable {
        let name, clientKey, guardian, email, phone, language, room: String
        let kind: Kind
        let reviewed: Bool
        var valid: Bool {
            AgencySalesContract.field(name) && AgencySalesContract.field(clientKey) && AgencySalesContract.field(language) && reviewed &&
                (email.isEmpty || (AgencySalesContract.field(email, maximum: 254) && email.contains("@"))) &&
                (phone.isEmpty || AgencySalesContract.phone(phone)) &&
                (kind == .adult ? (guardian.isEmpty && (!email.isEmpty || !phone.isEmpty)) : AgencySalesContract.id(guardian)) &&
                ["unspecified", "together", "separate"].contains(room)
        }
    }
    struct OfferInput: Equatable {
        let group: String
        let people: [String]
        let tier: Tier
        let rooms: Int
        let mode: Mode
        let previous: String?
    }
    struct ReserveInput: Equatable {
        let group: String
        let people: [String]
        let offer: String
    }
    enum Action: String { case groups, clients, offers, bookings, voidOffer = "void-offer", transition }
    enum Command: Equatable {
        case group(GroupInput), client(PersonInput), offer(OfferInput), reserve(ReserveInput)
        case voidOffer(String), cancel(String), confirm(String)
        var action: Action {
            switch self {
            case .group: return .groups
            case .client: return .clients
            case .offer: return .offers
            case .reserve: return .bookings
            case .voidOffer: return .voidOffer
            case .cancel, .confirm: return .transition
            }
        }
        var targetID: String? {
            switch self { case .voidOffer(let id), .cancel(let id), .confirm(let id): return id; default: return nil }
        }
        /// Advisory screen validation. The command still requires a Rust CAS,
        /// revalidation of actual availability, rate versions and payment proof.
        func allowed(in s: Snapshot, role: String, legal: String, now: Int) -> Bool {
            guard !s.overviewOnly, AgencySalesContract.canWrite(role: role, legal: legal) else { return false }
            switch self {
            case .group(let v):
                return AgencySalesContract.manager(role) && v.valid && v.cutoff > now && !s.groups.contains { $0.code == v.code || $0.terms == v.terms }
            case .client(let v):
                return v.valid && !s.people.contains { $0.clientKey == v.clientKey } &&
                    (v.kind == .adult || s.person(v.guardian)?.kind == .adult)
            case .offer(let v):
                guard let g = s.group(v.group), g.cutoff > now, AgencySalesContract.distinctIDs(v.people), v.people.count <= g.free,
                      v.mode != .individual || v.people.count <= 5 else { return false }
                let selected = v.people.compactMap(s.person)
                let adults = selected.filter { $0.kind == .adult }.count
                let children = selected.filter { $0.kind == .child }.count
                guard selected.count == v.people.count, adults > 0, (1...adults).contains(v.rooms),
                      v.rooms * 5 >= adults + children,
                      selected.allSatisfy({ $0.kind == .adult || v.people.contains($0.guardian) }),
                      !s.bookings.contains(where: { $0.group == g.id && $0.status.occupies && !Set($0.people).isDisjoint(with: v.people) }) else { return false }
                if let previous = v.previous {
                    guard let old = s.offer(previous), old.group == v.group, old.people == v.people,
                          old.state == .open, old.until > now else { return false }
                }
                return true
            case .reserve(let v):
                guard let group = s.group(v.group), let offer = s.offer(v.offer),
                      group.cutoff > now, offer.until > now, offer.state == .open,
                      offer.group == v.group, offer.people == v.people, offer.terms == group.terms,
                      v.people.count <= group.free else { return false }
                return !s.bookings.contains { $0.group == v.group && $0.status.occupies && !Set($0.people).isDisjoint(with: v.people) }
            case .voidOffer(let target): return s.offer(target).map { $0.state == .open && $0.until > now } == true
            case .cancel(let target): return s.booking(target).map { $0.status == .held && $0.until > now } == true
            case .confirm(let target):
                return AgencySalesContract.manager(role) && legal == "verified" &&
                    s.booking(target).map { $0.status == .held && $0.until > now && $0.snapshot.offer != nil && $0.snapshot.price?.valid == true } == true
            }
        }

        func encode(revision: Int, requestID: String) throws -> Data {
            guard (0..<AgencySalesContract.maxRevision).contains(revision), (16...100).contains(requestID.utf8.count),
                  AgencySalesContract.id(requestID), !requestID.contains("_") else { throw WireError.invalid }
            var fields: [String: Any] = ["requestID": requestID, "revision": revision]
            switch self {
            case .group(let v):
                guard v.valid else { throw WireError.invalid }
                fields.merge(["name": v.name, "code": v.code, "terms": v.terms, "start": v.start,
                              "end": v.end, "cutoff": v.cutoff, "capacity": v.capacity]) { _, new in new }
            case .client(let v):
                guard v.valid else { throw WireError.invalid }
                fields.merge(["name": v.name, "clientKey": v.clientKey, "kind": v.kind.rawValue,
                              "guardian": v.guardian, "email": v.email, "phone": v.phone,
                              "language": v.language, "room": v.room, "reviewed": v.reviewed]) { _, new in new }
            case .offer(let v):
                guard AgencySalesContract.distinctIDs(v.people), AgencySalesContract.id(v.group), (1...100).contains(v.rooms),
                      v.previous.map(AgencySalesContract.id) ?? true else { throw WireError.invalid }
                fields.merge(["group": v.group, "people": v.people, "tier": v.tier.rawValue, "rooms": v.rooms,
                              "mode": v.mode.rawValue]) { _, new in new }
                if let previous = v.previous { fields["previous"] = previous }
            case .reserve(let v):
                guard AgencySalesContract.id(v.group), AgencySalesContract.distinctIDs(v.people), AgencySalesContract.id(v.offer) else { throw WireError.invalid }
                fields.merge(["group": v.group, "people": v.people, "offer": v.offer]) { _, new in new }
            case .voidOffer(let target), .cancel(let target), .confirm(let target):
                guard AgencySalesContract.id(target) else { throw WireError.invalid }
                fields["id"] = target
                if action == .transition { fields["status"] = self == .confirm(target) ? "confirmed" : "cancelled" }
            }
            let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
            guard data.count <= AgencySalesContract.maximumBody else { throw WireError.invalid }
            return data
        }
        /// Verify identity of the read-back object after the server receipt.
        /// Its current state may have advanced since the accepted command.
        func observed(id: String, in s: Snapshot) -> Bool {
            switch self {
            case .group(let v):
                return s.group(id).map { $0.code == v.code && $0.terms == v.terms && $0.name == v.name &&
                    $0.start == v.start && $0.end == v.end && $0.cutoff == v.cutoff && $0.capacity == v.capacity } == true
            case .client(let v):
                return s.person(id).map { $0.clientKey == v.clientKey && $0.name == v.name && $0.kind == v.kind &&
                    $0.guardian == v.guardian && $0.email == v.email && $0.phone == v.phone && $0.language == v.language && $0.room == v.room } == true
            case .offer(let v):
                return s.offer(id).map { $0.group == v.group && $0.people == v.people && $0.tier == v.tier &&
                    $0.mode == v.mode && $0.price.rooms == v.rooms && $0.previous == (v.previous ?? "") } == true
            case .reserve(let v):
                return s.booking(id).map { $0.group == v.group && $0.people == v.people && $0.snapshot.offer == v.offer } == true
            case .voidOffer(let target): return id == target && s.offer(id)?.state == .void
            case .cancel(let target): return id == target && s.booking(id)?.status == .cancelled
            case .confirm(let target):
                guard id == target, let status = s.booking(id)?.status else { return false }
                return status.confirmedSeat || status == .completed
            }
        }
    }
    enum WireError: Error { case invalid }
    struct Receipt: Decodable, Equatable {
        let ok: Bool
        let id: String
        let revision: Int
        let replayed: Bool
        func matches(revision submitted: Int, command: Command) -> Bool {
            ok && AgencySalesContract.id(id) && (0..<AgencySalesContract.maxRevision).contains(submitted) &&
                revision == submitted + 1 && (command.targetID.map { $0 == id } ?? true)
        }
    }
    struct Rejected: Error, Equatable {
        let status: Int
        let code: String
        var definitive: Bool {
            // Contracts and Change::apply return these before the batch commits.
            // Unknown gateway errors are not proof that a request did not commit.
            ["STALE_REVISION", "CONFLICT", "CAPACITY_EXCEEDED", "ALREADY_BOOKED", "DUPLICATE_MEMBER",
             "RATE_UNAVAILABLE", "RATE_ROUTE_MISMATCH", "RATE_EXPIRED", "REPRICE_REQUIRED",
             "OFFER_MISMATCH", "OFFER_CLOSED", "SALES_CLOSED", "EVIDENCE_REQUIRED", "PRICE_MISMATCH",
             "VERIFICATION_REQUIRED", "FORBIDDEN", "GUARDIAN_REQUIRED", "INVALID_GUARDIAN",
             "INVALID_OCCUPANCY", "INVALID_PARTY", "INVALID_MODE", "INVALID_GROUP", "DUPLICATE_CLIENT",
             "WORKSPACE_LIMIT", "TOO_LARGE", "INVALID_CONTACT", "INVALID_FIELD", "REVIEW_REQUIRED",
             "INVALID_TRANSITION", "INVALID_RATE_OR_QUANTITY", "INVALID_TIER", "INVALID_COMPONENT",
             "INVALID_BASIS", "INCOMPLETE_RATE", "PRICE_LIMIT", "INVALID_RATES", "UNSUPPORTED_CURRENCY",
             "NEGATIVE_COMPONENT_MARGIN", "SERVER_PRICE_ONLY", "INVALID_ROOM", "NOT_FOUND",
             "INVALID_JSON", "REQUEST_ID_REQUIRED"].contains(code)
        }
        var message: String {
            switch code {
            case "STALE_REVISION", "CONFLICT": return "Данные изменились. Обновите и заново проверьте условия."
            case "CAPACITY_EXCEEDED": return "Kepler не подтвердил достаточное количество мест."
            case "ALREADY_BOOKED", "DUPLICATE_MEMBER": return "Участник уже включён в активную бронь или повторяется."
            case "RATE_UNAVAILABLE", "RATE_ROUTE_MISMATCH", "RATE_EXPIRED", "REPRICE_REQUIRED": return "Актуальный тариф не подтверждён. Запросите новую цену после обновления."
            case "OFFER_MISMATCH", "OFFER_CLOSED": return "Предложение уже недоступно. Проверьте его состояние."
            case "SALES_CLOSED": return "Срок продаж истёк."
            case "EVIDENCE_REQUIRED", "PRICE_MISMATCH": return "Kepler не подтвердил оплату, тариф и наличие по этой брони."
            case "VERIFICATION_REQUIRED", "FORBIDDEN": return "Недостаточно полномочий или не пройдена проверка организации."
            case "GUARDIAN_REQUIRED", "INVALID_GUARDIAN": return "Для несовершеннолетнего нужен ответственный взрослый в составе."
            case "INVALID_OCCUPANCY", "INVALID_PARTY", "INVALID_MODE": return "Проверьте состав и размещение."
            case "INVALID_GROUP": return "Проверьте код, вместимость и даты группы."
            case "DUPLICATE_CLIENT": return "Запись уже существует. Проверьте список клиентов."
            case "IDEMPOTENCY_CONFLICT": return "Конфликт ключа операции. Не создавайте повтор до проверки."
            case "WORKSPACE_LIMIT", "TOO_LARGE": return "Достигнут предел рабочего пространства Kepler."
            case "INVALID_CONTACT", "INVALID_FIELD", "REVIEW_REQUIRED": return "Проверьте данные участника."
            case "INVALID_TRANSITION": return "Текущее состояние брони не допускает это действие."
            default: return status == 429 ? "Слишком много запросов. Обновите позже." : "Kepler отклонил действие. Проверьте актуальные данные."
            }
        }
    }
}
