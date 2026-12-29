import Foundation

/// A departure has one revision, even when it spans several pages or handsets.
/// The guide projection is intentionally separate from the sales projection.
enum JourneyWork {
    enum Role: String, Codable { case manager, guide, `operator` }
    enum Attendance: String, CaseIterable, Codable {
        case unknown, present, absent
        var title: String {
            switch self {
            case .unknown: return "Не отмечен"
            case .present: return "На месте"
            case .absent: return "Нет"
            }
        }
    }
    enum Kind: String, CaseIterable, Codable {
        case ticket, visa, voucher
        var title: String {
            switch self {
            case .ticket: return "Билет"
            case .visa: return "Виза"
            case .voucher: return "Ваучер"
            }
        }
        var symbol: String {
            switch self {
            case .ticket: return "airplane"
            case .visa: return "doc.text"
            case .voucher: return "bed.double"
            }
        }
    }
    struct Group: Codable, Equatable, Identifiable {
        let id, name: String
        let seats, assigned: Int
        var bus, meeting: String
        var meetingAt: Int?
        var program, guideName, guidePhone: String
        let guideAssigned: Bool

        var hasContact: Bool { !guidePhone.isEmpty || !guideName.isEmpty }
        var validDetails: Bool {
            [bus, meeting, guideName].allSatisfy { text($0) } && text(program, length: 1800, lines: true)
                && (guidePhone.isEmpty || phone(guidePhone)) && (!hasContact || guideAssigned)
                && (meetingAt.map { (1...8_640_000_000).contains($0) && !meeting.isEmpty } ?? true)
        }
    }
    struct Document: Codable, Equatable {
        let kind: Kind
        let version, pages, issuedAt: Int
    }
    struct Person: Codable, Equatable, Identifiable {
        let saleID: String
        let slot: Int
        let name: String
        let verified: Bool
        var groupID: String?
        var makkahHotel, makkahRoom, madinahHotel, madinahRoom: String
        let phone: String?
        var sharePhone: Bool
        var attendance: Attendance
        var issue: String
        let documents: [Document]
        // nil denotes a legacy, manual or hybrid response. An empty list
        // explicitly blocks all new issues for a managed departure.
        var allowedDocuments: [Kind]? = nil
        func allowsIssue(_ kind: Kind) -> Bool {
            guard let allowedDocuments else { return true }
            return groupID != nil && allowedDocuments.contains(kind)
        }
        var id: String { saleID + "/" + String(slot) }
        var display: String { name.isEmpty ? "Участник №\(slot)" : name }
        var path: [String] { [saleID, String(slot)] }
        var validStay: Bool {
            [makkahHotel, makkahRoom, madinahHotel, madinahRoom].allSatisfy { text($0) }
                && (!makkahHotel.isEmpty || makkahRoom.isEmpty) && (!madinahHotel.isEmpty || madinahRoom.isEmpty)
                && (!sharePhone || (groupID != nil && phone != nil))
        }
        func canCheck(_ role: Role) -> Bool { role != .operator && groupID != nil }
        func document(_ kind: Kind) -> Document? { documents.first { $0.kind == kind } }
    }

    struct Receipt: Decodable {
        let ok: Bool
        let revision: Int
        var phase: String? = nil
    }
    struct PDF: Decodable { let ok: Bool; let pdf: String; let version, pages: Int }
    struct Page: Decodable {
        let ok, canManage: Bool
        let role: Role
        let revision: Int
        let departureID: String
        let page: Int
        let more: Bool
        let groups: [Group]
        let items: [Person]
        var phase: String? = nil
    }
    enum Invalid: Error { case response, input }
    struct Roster: Equatable {
        let departureID: String
        let role: Role
        let revision: Int
        let groups: [Group]
        private(set) var items: [Person] = []
        private(set) var nextPage: Int? = 0

        let phase: String?
        private let reportedPhase: String?
        var canEdit: Bool { phase == nil || phase == "planned" || phase == "gathering" || phase == "departed" }
        var canAssign: Bool { canEdit && phase != "departed" }

        init(first: Page, departureID: String, role: Role, fallbackPhase: String? = nil) throws {
            reportedPhase = first.phase
            phase = first.phase ?? fallbackPhase
            self.departureID = departureID
            self.role = role
            revision = first.revision
            groups = first.groups
            guard role != .guide || canEdit, UUID(uuidString: departureID) != nil,
                  revision >= 0, groups.count <= 50,
                  Set(groups.map(\.id)).count == groups.count,
                  groups.allSatisfy({ UUID(uuidString: $0.id) != nil && (1...1000).contains($0.seats)
                      && (0...$0.seats).contains($0.assigned) }) else { throw Invalid.response }
            try append(first)
        }

        mutating func append(_ value: Page) throws {
            guard value.ok, value.phase == reportedPhase, nextPage == value.page, value.departureID == departureID,
                  value.role == role, value.canManage == (role == .manager),
                  value.groups == groups, value.revision == revision, value.items.count <= 40,
                  !value.more || value.items.count == 40, value.page < 25,
                  items.count + value.items.count <= 1000 else { throw Invalid.response }
            let ids = Set(groups.map(\.id))
            var seen = Set(items.map(\.id))
            for p in value.items {
                guard UUID(uuidString: p.saleID)?.uuidString.lowercased() == p.saleID,
                      (1...20).contains(p.slot), seen.insert(p.id).inserted,
                      p.groupID.map(ids.contains) ?? true,
                      p.phone.map(phone) ?? true,
                      role != .guide || (p.groupID != nil && p.documents.isEmpty && (p.phone == nil || p.sharePhone)),
                      p.allowedDocuments.map({ role != .guide && Set($0).count == $0.count }) ?? true,
                      Set(p.documents.map(\.kind)).count == p.documents.count,
                      p.documents.allSatisfy({ $0.version > 0 && (1...4).contains($0.pages) && $0.issuedAt > 0 })
                else { throw Invalid.response }
            }
            items += value.items
            nextPage = value.more ? value.page + 1 : nil
        }
        func filtered(saleID: String?, groupID: String?, query: String, filter: Filter) -> [Person] {
            let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return items.filter { p in
                (saleID == nil || p.saleID == saleID?.lowercased()) && (groupID == nil || groupID == p.groupID)
                    && (search.isEmpty || p.display.localizedCaseInsensitiveContains(search))
                    && filter.matches(p)
            }
        }
    }

    enum Filter: String, CaseIterable {
        case all = "Все"
        case issue = "Проблемы"
        case missing = "Не на месте"
        case unassigned = "Без группы"
        case ticket = "Без билета"
        case visa = "Без визы"
        case voucher = "Без ваучера"
        func matches(_ p: Person) -> Bool {
            switch self {
            case .all: return true
            case .issue: return !p.issue.isEmpty
            case .missing: return p.attendance != .present
            case .unassigned: return p.groupID == nil
            case .ticket: return p.document(.ticket) == nil
            case .visa: return p.document(.visa) == nil
            case .voucher: return p.document(.voucher) == nil
            }
        }
    }

    /// Each mutation has its own allowlist. In particular, a guide never writes
    /// rooms, consent, names or an issue resolution along with an attendance mark.
    struct Change {
        let path: [String]
        let revision: Int
        let data: Data
        let phase: String?
        private init<T: Encodable>(_ path: [String], _ roster: Roster, _ input: T) throws {
            self.path = path
            phase = roster.phase
            revision = roster.revision
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            data = try encoder.encode(input)
            guard data.count <= 2_000_000 else { throw Invalid.input }
        }

        static func group(_ g: Group, consent: Bool, in roster: Roster) throws -> Self {
            struct Body: Encodable {
                let expectedRevision: Int
                let bus, meeting: String
                let meetingAt: Int?
                let program, guideName, guidePhone: String
                let guideConsent: Bool
            }
            guard roster.canEdit, roster.role == .manager, g.validDetails, consent || !g.hasContact,
                  roster.groups.contains(where: { $0.id == g.id && $0.guideAssigned == g.guideAssigned })
            else { throw Invalid.input }
            return try Self(["group", g.id], roster, Body(expectedRevision: roster.revision, bus: g.bus,
                meeting: g.meeting, meetingAt: g.meetingAt, program: g.program, guideName: g.guideName,
                guidePhone: g.guidePhone, guideConsent: g.hasContact && consent))
        }

        static func stay(_ p: Person, in roster: Roster) throws -> Self {
            struct Body: Encodable {
                let expectedRevision: Int
                let groupID: String?
                let makkahHotel, makkahRoom, madinahHotel, madinahRoom: String
                let sharePhone: Bool
            }
            guard roster.canEdit, roster.role != .guide, p.validStay, let old = roster.items.first(where: { $0.id == p.id }),
                  p.groupID == old.groupID || (roster.canAssign && old.issue.isEmpty && (roster.role == .manager || old.attendance == .unknown)),
                  p.groupID == nil || roster.groups.contains(where: { $0.id == p.groupID && ($0.assigned < $0.seats || p.groupID == old.groupID) })
            else { throw Invalid.input }
            return try Self(["person"] + p.path, roster, Body(expectedRevision: roster.revision,
                groupID: p.groupID, makkahHotel: p.makkahHotel, makkahRoom: p.makkahRoom,
                madinahHotel: p.madinahHotel, madinahRoom: p.madinahRoom, sharePhone: p.sharePhone))
        }

        static func check(_ p: Person, in roster: Roster) throws -> Self {
            struct Body: Encodable { let expectedRevision: Int; let attendance: Attendance; let issue: String }
            guard roster.canEdit, let old = roster.items.first(where: { $0.id == p.id }), old.canCheck(roster.role),
                  roster.role == .manager || old.issue.isEmpty || old.issue == p.issue, text(p.issue, length: 300, lines: true)
            else { throw Invalid.input }
            return try Self(["check"] + p.path, roster,
                            Body(expectedRevision: roster.revision, attendance: p.attendance, issue: p.issue))
        }

        static func issue(_ p: Person, kind: Kind, name: String, verified: Bool,
                          pages: [Data], in roster: Roster) throws -> Self {
            struct Body: Encodable { let expectedRevision: Int; let name: String; let verified: Bool; let pages: [Data] }
            guard roster.canEdit, roster.role != .guide, roster.items.contains(p), p.verified, p.allowsIssue(kind), p.document(kind) == nil,
                  verified, sameName(name, p.name), (1...4).contains(pages.count),
                  pages.allSatisfy({ (16...360000).contains($0.count) && $0.starts(with: [0xff,0xd8]) && $0.suffix(2) == Data([0xff,0xd9]) }),
                  pages.reduce(0, { $0 + $1.count }) <= 1_200_000
            else { throw Invalid.input }
            return try Self(["document"] + p.path + [kind.rawValue], roster,
                            Body(expectedRevision: roster.revision, name: name.split(whereSeparator: \.isWhitespace).joined(separator: " "), verified: true, pages: pages))
        }

        static func revoke(_ p: Person, document: Document, in roster: Roster) throws -> Self {
            struct Body: Encodable { let expectedRevision, version: Int }
            guard roster.role != .guide, roster.items.contains(p), p.documents.contains(document)
            else { throw Invalid.input }
            return try Self(["document"] + p.path + [document.kind.rawValue, "revoke"], roster,
                            Body(expectedRevision: roster.revision, version: document.version))
        }
    }

    static func sameName(_ input: String, _ expected: String) -> Bool {
        func key(_ value: String) -> String { value.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        return !key(expected).isEmpty && key(input) == key(expected)
    }
    static func phone(_ value: String) -> Bool {
        value.range(of: #"^\+[1-9][0-9]{7,14}\z"#, options: .regularExpression) != nil
    }
    static func text(_ value: String, length: Int = 100, lines: Bool = false) -> Bool {
        value.unicodeScalars.count <= length && !value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) && !(lines && $0 == "\n")
        }
    }
}
