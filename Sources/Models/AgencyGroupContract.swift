import Foundation

/// Wire contract for Kepler Business03. No local state machine, persistence,
/// publication or allocation. All status changes require Rust CAS receipts.
enum AgencyGroupContract {
    typealias Sales = AgencySalesContract
    static let maxFile = 192 * 1024
    static let maxBatch = 50
    static func enabled(config: Data?, salesEnabled: Bool) -> Bool {
        struct Flag: Decodable { let agency_group_enabled: Bool }
        guard salesEnabled, let config, let flag = try? JSONDecoder().decode(Flag.self, from: config) else { return false }
        return flag.agency_group_enabled
    }
    struct Member: Decodable, Identifiable, Equatable {
        let client, booking: String
        let status: Sales.BookingState
        let accepted: Bool
        var id: String { booking + ":" + client }
    }
    enum DocumentStatus: String, Codable {
        case required, submitted, approved, rejected
        var title: String {
            switch self {
            case .required: return "Ожидается файл"
            case .submitted: return "На проверке"
            case .approved: return "Одобрен"
            case .rejected: return "Отклонён"
            }
        }
    }
    struct Document: Decodable, Identifiable, Equatable {
        let id, label, booking, client: String
        let status: DocumentStatus
        let file, mime, uploadedBy: String?
        var valid: Bool {
            guard [id, booking, client].allSatisfy(Sales.id), Sales.field(label) else { return false }
            if status == .required { return file == nil && mime == nil && uploadedBy == nil }
            return file.map(Sales.id) == true && mime.map(AgencyGroupContract.MIME.contains) == true &&
                uploadedBy.map { Sales.field($0) } == true
        }
    }
    struct GroupTask: Decodable, Identifiable, Equatable {
        let id, title, group, createdBy: String
        let due: Int
        let done: Bool
        var valid: Bool { Sales.id(id) && Sales.id(group) && Sales.field(title) &&
            Sales.field(createdBy) && due > 0 && due < 4_102_444_800 }
    }
    static let MIME = Set(["application/pdf", "image/jpeg"])
    struct File: Decodable {
        let ok: Bool
        let content, mime: String
        let revision: Int
        func verified(for document: Document, revision expected: Int) -> Data? {
            guard ok, revision == expected, mime == document.mime, document.file != nil,
                  content.utf8.count <= 4 * ((AgencyGroupContract.maxFile + 2) / 3),
                  content.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                    (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
            var encoded = content.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let bytes = Data(base64Encoded: encoded), AgencyGroupContract.mimeOf(bytes) == mime, AgencyGroupContract.base64(bytes) == content else { return nil }
            return bytes
        }
    }
    static func mimeOf(_ bytes: Data) -> String? {
        guard !bytes.isEmpty, bytes.count <= maxFile else { return nil }
        if bytes.starts(with: Data("%PDF-".utf8)), bytes.suffix(5) == Data("%%EOF".utf8) { return "application/pdf" }
        if bytes.starts(with: [255,216,255]), bytes.suffix(2) == Data([255,217]) { return "image/jpeg" }
        return nil
    }
    static func base64(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    struct Snapshot {
        let organizationID: String
        let sales: Sales.Snapshot
        let group: Sales.Group
        let members: [Member]
        let tasks: [GroupTask]
        /// Documents are loaded for one explicit person, never presumed complete for a group.
        let selectedClient: String?
        let documents: [Document]
        /// Only events with provable group linkage; nil when Connect is off.
        let activity: [AgencyConnectContract.Activity]?
        let asOf: Int
        var revision: Int { sales.revision }
        var bookings: [Sales.Booking] { sales.bookings.filter { $0.group == group.id } }
        var activeBookings: [Sales.Booking] { bookings.filter { $0.status.occupies } }
        var personIDs: [String] { Array(Set(bookings.flatMap(\.people))).sorted() }
        func booking(_ id: String) -> Sales.Booking? {
            guard let book = sales.booking(id), book.group == group.id else { return nil }
            return book
        }
        func document(_ id: String) -> Document? { documents.first { $0.id == id } }
        static func assemble(organizationID: String, sales: Sales.Snapshot, groupID: String, roster: Sales.Envelope<[Member]>,
                             tasks: Sales.Envelope<[GroupTask]>, selectedClient: String?,
                             documents: Sales.Envelope<[Document]>?, activity: Sales.Envelope<[AgencyConnectContract.Activity]>? = nil) -> Self? {
            guard Sales.id(organizationID), !sales.overviewOnly, let group = sales.group(groupID), roster.valid, tasks.valid,
                  roster.revision == sales.revision, tasks.revision == sales.revision,
                  roster.updatedAt == tasks.updatedAt, roster.updatedAt == sales.updatedAt, Sales.unique(roster.data), Sales.unique(tasks.data),
                  tasks.data.allSatisfy({ $0.valid && sales.group($0.group) != nil }) else { return nil }
            let bookings = sales.bookings.filter { $0.group == groupID }
            let active = bookings.filter { $0.status.occupies }
            let expected = Set(active.flatMap { b in b.people.map { b.id + ":" + $0 } })
            guard expected == Set(roster.data.map(\.id)), roster.data.allSatisfy({ m in
                Sales.id(m.client) && Sales.id(m.booking) && sales.booking(m.booking)?.status == m.status
            }) else { return nil }
            var times = [sales.asOf, roster.asOf, tasks.asOf]
            var scoped: [Document] = []
            if let selectedClient {
                guard bookings.contains(where: { $0.people.contains(selectedClient) }),
                      let documents, documents.valid, documents.revision == sales.revision,
                      documents.updatedAt == roster.updatedAt, Sales.unique(documents.data),
                      documents.data.allSatisfy({ d in
                          d.valid && d.client == selectedClient && sales.booking(d.booking)?.people.contains(d.client) == true
                      }) else { return nil }
                times.append(documents.asOf)
                let ids = Set(bookings.map(\.id))
                scoped = documents.data.filter { ids.contains($0.booking) }
                // No two requirements with identical booking, person and label.
                guard Set(scoped.map { $0.booking + ":" + $0.client + ":" + $0.label }).count == scoped.count else { return nil }
            } else if documents != nil { return nil }
            var groupActivity: [AgencyConnectContract.Activity]?
            if let activity {
                guard activity.valid, activity.revision == sales.revision, activity.updatedAt == roster.updatedAt,
                      Sales.unique(activity.data), activity.data.allSatisfy({ $0.valid && $0.at <= activity.asOf }) else { return nil }
                times.append(activity.asOf)
                groupActivity = activity.data.filter { $0.belongs(to: groupID, sales: sales, tasks: tasks.data) }
                    .sorted { $0.at == $1.at ? $0.id < $1.id : $0.at > $1.at }
            }
            guard let oldest = times.min(), let newest = times.max(), newest - oldest <= 10,
                  !active.contains(where: { $0.status == .held && $0.until <= newest }) else { return nil }
            return Self(organizationID: organizationID, sales: sales, group: group, members: roster.data,
                        tasks: tasks.data.filter { $0.group == groupID }, selectedClient: selectedClient,
                        documents: scoped, activity: groupActivity, asOf: oldest)
        }
    }
    enum Command {
        case require(booking: String, client: String, label: String)
        case upload(document: Document, bytes: Data)
        case review(document: Document, status: DocumentStatus)
        case task(group: String, title: String, due: Int)
        case complete(String)
        case transition(booking: String, status: Sales.BookingState)
        case invite(Member)
        case withdraw(Member)
        case readActivity(AgencyConnectContract.Activity)

        var isCompletion: Bool {
            if case .transition(_, .completed) = self { return true }
            return false
        }
        var isConnect: Bool {
            switch self { case .invite, .withdraw, .readActivity: return true; default: return false }
        }
        var action: String {
            switch self {
            case .require: return "documents"
            case .upload: return "upload"
            case .review: return "review"
            case .task: return "tasks"
            case .complete: return "complete"
            case .transition: return "transition"
            case .invite: return "invite"
            case .withdraw: return "withdraw"
            case .readActivity: return "read"
            }
        }
        var target: String? {
            switch self {
            case .upload(let d, _), .review(let d, _): return d.id
            case .complete(let id), .transition(let id, _): return id
            case .invite(let m), .withdraw(let m): return m.booking
            case .readActivity(let event): return event.id
            default: return nil
            }
        }
        func encode(revision: Int, requestID: String) throws -> Data {
            guard (0..<Sales.maxRevision).contains(revision), (16...100).contains(requestID.utf8.count),
                  Sales.id(requestID), !requestID.contains("_") else { throw Invalid.input }
            var body: [String: Any] = ["requestID": requestID, "revision": revision]
            switch self {
            case .require(let book, let client, let label):
                guard Sales.id(book), Sales.id(client), Sales.field(label) else { throw Invalid.input }
                body["booking"] = book; body["client"] = client; body["label"] = label
            case .upload(let doc, let bytes):
                guard doc.valid, AgencyGroupContract.mimeOf(bytes) != nil else { throw Invalid.input }
                body["id"] = doc.id; body["content"] = AgencyGroupContract.base64(bytes)
            case .review(let doc, let status):
                guard doc.valid, status == .approved || status == .rejected else { throw Invalid.input }
                body["id"] = doc.id; body["status"] = status.rawValue
            case .task(let group, let title, let due):
                guard Sales.id(group), Sales.field(title), due > 0, due < 4_102_444_800 else { throw Invalid.input }
                body["group"] = group; body["title"] = title; body["due"] = due
            case .complete(let id):
                guard Sales.id(id) else { throw Invalid.input }; body["id"] = id
            case .transition(let id, let state):
                guard Sales.id(id), state == .documentsReady || state == .traveling || state == .completed else { throw Invalid.input }
                body["id"] = id; body["status"] = state.rawValue
            case .invite(let member), .withdraw(let member):
                guard Sales.id(member.booking), Sales.id(member.client), !member.accepted else { throw Invalid.input }
                body["booking"] = member.booking; body["client"] = member.client
            case .readActivity(let event):
                guard event.valid, !event.read else { throw Invalid.input }
                body["id"] = event.id
            }
            let bytes = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            guard bytes.count <= (action == "upload" ? 270_000 : Sales.maximumBody) else { throw Invalid.input }
            return bytes
        }
        func allowed(in s: Snapshot, role: String, legal: String, now: Int) -> Bool {
            guard Sales.canWrite(role: role, legal: legal), (0..<Sales.maxRevision).contains(s.revision) else { return false }
            func editable(_ id: String) -> Bool {
                guard let b = s.booking(id) else { return false }
                return b.status == .confirmed || (b.status == .held && b.until > now)
            }
            switch self {
            case .require(let booking, let client, let label):
                return Sales.field(label) && label == label.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    s.selectedClient == client && s.booking(booking)?.people.contains(client) == true &&
                    editable(booking) && !s.documents.contains { $0.booking == booking && $0.client == client && $0.label == label }
            case .upload(let doc, let bytes):
                return AgencyGroupContract.mimeOf(bytes) != nil && s.document(doc.id) == doc && editable(doc.booking) && (doc.status == .required || doc.status == .rejected)
            case .review(let doc, let status):
                return (status == .approved || status == .rejected) && Sales.manager(role) && s.document(doc.id) == doc && editable(doc.booking) && doc.status == .submitted
            case .task(let id, let title, let due): return id == s.group.id && Sales.field(title) &&
                title == title.trimmingCharacters(in: .whitespacesAndNewlines) && due > 0 && due < 4_102_444_800
            case .complete(let id): return s.tasks.contains { $0.id == id && !$0.done }
            case .transition(let id, let state):
                guard Sales.manager(role), let book = s.booking(id) else { return false }
                if state == .completed { return book.status == .traveling && now >= book.snapshot.end }
                guard book.documentsReady else { return false }
                return (book.status == .confirmed && state == .documentsReady) ||
                    (book.status == .documentsReady && state == .traveling && now >= book.snapshot.start)
            case .invite(let member), .withdraw(let member):
                return AgencyConnectContract.eligible(member, in: s, now: now)
            case .readActivity(let event):
                return !event.read && s.activity?.contains(event) == true
            }
        }
        func observed(id: String, in s: Snapshot) -> Bool {
            switch self {
            case .require(let book, let client, let label):
                guard let d = s.document(id) else { return false }
                return d.booking == book && d.client == client && d.label == label
            case .upload(let doc, let bytes):
                guard let d = s.document(id) else { return false }
                return d.booking == doc.booking && d.client == doc.client && d.label == doc.label &&
                    d.file != nil && d.file != doc.file && d.mime == AgencyGroupContract.mimeOf(bytes) && d.status != .required
            case .review(let doc, let state):
                guard let d = s.document(id) else { return false }
                return d.booking == doc.booking && d.client == doc.client && d.file == doc.file && d.status == state
            case .task(let group, let title, let due):
                return s.tasks.contains { $0.id == id && $0.group == group && $0.title == title && $0.due == due }
            case .complete: return s.tasks.contains { $0.id == id && $0.done }
            case .transition(_, let state): return s.booking(id)?.status == state
            case .invite(let m), .withdraw(let m):
                // Receipt proves operation, not current pass state. Rust does
                // not disclose pending/revoked/expiry status in roster.
                return id == m.booking && s.booking(id)?.people.contains(m.client) == true
            case .readActivity(let event):
                return s.activity?.contains(where: { $0.id == event.id && $0.read }) == true
            }
        }
        func matches(_ receipt: Sales.Receipt, revision: Int) -> Bool {
            receipt.ok && Sales.id(receipt.id) && (0..<Sales.maxRevision).contains(revision) &&
                receipt.revision == revision + 1 && (target.map { $0 == receipt.id } ?? true)
        }
    }
    /// Only a first successful invitation may contain a token. Keep this
    /// decoder distinct from sales; do not persist it in the pending attempt.
    struct WriteReply: Decodable {
        let ok: Bool
        let id: String
        let revision: Int
        let replayed: Bool
        let token: String?
        var receipt: Sales.Receipt { .init(ok: ok, id: id, revision: revision, replayed: replayed) }
        func valid(for command: Command, revision submitted: Int) -> Bool {
            guard command.matches(receipt, revision: submitted) else { return false }
            if case .invite = command {
                return replayed ? token == nil : token.map(AgencyConnectContract.validToken) == true
            }
            return token == nil
        }
    }
    enum Invalid: Error { case input }
    static func definitive(_ error: Sales.Rejected) -> Bool {
        error.definitive || ["INVALID_DOCUMENT_OWNER", "DUPLICATE_DOCUMENT", "BOOKING_CLOSED",
            "INVALID_DOCUMENT_STATE", "INVALID_FILE", "FILE_TOO_LARGE", "REVIEW_DENIED", "INVALID_DATE", "ALREADY_DONE", "INVALID_PARTICIPANT", "EMAIL_REQUIRED", "ALREADY_ACCEPTED"].contains(error.code)
    }
}
