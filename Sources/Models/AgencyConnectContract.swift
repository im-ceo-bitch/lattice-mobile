import Foundation

/// Operator-side Business03 projection. The signed-in recipient, not this
/// application, calls participate. An invitation never grants agency roles.
enum AgencyConnectContract {
    typealias Sales = AgencySalesContract
    typealias Group = AgencyGroupContract
    static func enabled(config: Data?, groupEnabled: Bool) -> Bool {
        struct Flag: Decodable { let agency_connect_enabled: Bool }
        guard groupEnabled, let config, let policy = try? JSONDecoder().decode(Flag.self, from: config) else { return false }
        return policy.agency_connect_enabled
    }
    static func eligible(_ member: Group.Member, in snapshot: Group.Snapshot, now: Int) -> Bool {
        guard snapshot.members.contains(member), !member.accepted,
              let booking = snapshot.booking(member.booking), booking.status == member.status,
              booking.people.contains(member.client), let person = snapshot.sales.person(member.client),
              person.kind == .adult, Sales.field(person.email, maximum: 254) else { return false }
        switch booking.status {
        case .held: return booking.until > now
        case .confirmed, .documentsReady: return true
        default: return false
        }
    }

    /// Only exact opaque IDs and a canonical Rust 32-byte, base64url
    /// one-time token. No email, name, passport, route URL or credentials.
    static func validToken(_ token: String) -> Bool {
        guard token.utf8.count == 43, Sales.id(token) else { return false }
        let standard = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let bytes = Data(base64Encoded: standard), bytes.count == 32 else { return false }
        return Group.base64(bytes) == token
    }
    struct QRPayload: Codable, Equatable {
        let org, booking, client, token: String
        var valid: Bool { [org, booking, client].allSatisfy(Sales.id) && AgencyConnectContract.validToken(token) }
        func encode() throws -> Data {
            guard valid else { throw Group.Invalid.input }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(self)
        }
    }
    /// Local UI display authorization, not a proof of current token validity.
    /// Only an initial receipt at the EXACT subsequently read revision may
    /// expose the payload. Replay receipts deliberately contain no token.
    static func initialPayload(command: Group.Command, receipt: Group.WriteReply,
                               submittedRevision: Int, beforeOrgID: String, groupID: String,
                               after: Group.Snapshot, now: Int) -> QRPayload? {
        guard case .invite(let member) = command, !receipt.replayed,
              receipt.valid(for: command, revision: submittedRevision), let token = receipt.token,
              after.organizationID == beforeOrgID, after.group.id == groupID,
              after.revision == receipt.revision,
              let row = after.members.first(where: { $0.id == member.id }),
              eligible(row, in: after, now: now) else { return nil }
        let result = QRPayload(org: beforeOrgID, booking: member.booking, client: member.client, token: token)
        return result.valid ? result : nil
    }

    /// Organization event registry. These are operational events, NOT a
    /// delivery ledger, official announcement feed or pilgrim chat.
    struct Activity: Decodable, Identifiable, Equatable {
        let id, action, target: String
        let at: Int
        let read: Bool
        var valid: Bool { Sales.id(id) && Sales.id(target) && Sales.id(action) && Sales.time(at) }
        var title: String {
            switch action {
            case "groups": return "Выезд создан"
            case "offers": return "Предложение создано или изменено"
            case "void-offer": return "Предложение отозвано"
            case "bookings": return "Бронирование оформлено"
            case "transition": return "Статус бронирования изменён"
            case "invite": return "Выдано персональное приглашение"
            case "withdraw": return "Запрошен отзыв приглашения"
            case "participate": return "Персональное участие принято"
            case "tasks": return "Задача создана"
            case "complete": return "Задача завершена"
            default: return "Операция Kepler"
            }
        }
        /// The server event doesn't include client/group IDs for document
        /// changes or CRM events. Do not infer their scope from a name or
        /// guessed ID. Keep only explicit group/booking/offer/task references.
        func belongs(to groupID: String, sales: Sales.Snapshot, tasks: [Group.GroupTask]) -> Bool {
            switch action {
            case "groups": return target == groupID
            case "bookings", "transition", "invite", "withdraw", "participate":
                return sales.booking(target)?.group == groupID
            case "offers", "void-offer":
                return sales.offer(target)?.group == groupID
            case "tasks", "complete":
                return tasks.contains { $0.id == target && $0.group == groupID }
            default: return false
            }
        }
    }

    /// A draft is local only, with exact group roster binding. It is not sent
    /// to the task or event registry, a recipient, or a messenger.
    struct AnnouncementDraft: Equatable {
        let organizationID, groupID: String
        let roster: [Group.Member]
        var title = ""
        var text = ""
        var language = "ru"
        var audience = Set<String>()
        init(_ snapshot: Group.Snapshot) {
            organizationID = snapshot.organizationID; groupID = snapshot.group.id
            roster = snapshot.members.sorted { $0.id < $1.id }
        }
        func matches(_ snapshot: Group.Snapshot) -> Bool {
            organizationID == snapshot.organizationID && groupID == snapshot.group.id &&
                roster == snapshot.members.sorted { $0.id < $1.id }
        }
        var valid: Bool {
            Sales.field(title, maximum: 120) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                text.utf8.count <= 2000 && !text.unicodeScalars.contains(where: {
                    CharacterSet.controlCharacters.contains($0) && $0.value != 10
                }) && ["ru", "uz", "uz-Cyrl", "en", "ar"].contains(language) &&
                !audience.isEmpty && audience.isSubset(of: Set(roster.map(\.id)))
        }
        var acceptedAudienceCount: Int { roster.filter { $0.accepted && audience.contains($0.id) }.count }
    }
}
