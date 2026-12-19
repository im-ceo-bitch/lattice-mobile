import Foundation

// A candidate is only an index entry. Source bytes and recognized text never
// enter the review list. No inferred identity from names, position or filename.
struct GroupDocumentBatch {
    static let header = "group_id,client_id,kind,document_id"
    struct Candidate: Identifiable {
        let id = UUID()
        var group = ""
        var client = ""
        var kind = ""
        var reference = ""
        var pages = 0
        var error: String?
        var slot: String { kind + "|" + client }
        var key: String { kind + "|" + reference }
        var title: String { kind == "visa" ? "Виза" : kind == "ticket" ? "Билет" : "Документ" }
    }
    struct Row: Identifiable {
        let candidate: Candidate
        let index: Int
        let reason: String?
        var id: UUID { candidate.id }
    }
    var approved = [String: Candidate]()
    var preview = [Row]()
    var exceptions = [Row]()
    var history = [String]()

    static func parse(_ input: String) -> Candidate {
        let parts = input.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 4, UUID(uuidString: parts[0]) != nil, ["ticket","visa"].contains(parts[2]),
              [parts[1],parts[3]].allSatisfy({ token in
                  (1...96).contains(token.utf8.count) && token.utf8.allSatisfy {
                      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,95].contains($0)
                  }
              }) else { return Candidate(error: "Проверьте формат идентификаторов и вид документа.") }
        return Candidate(group: parts[0].uppercased(), client: parts[1], kind: parts[2], reference: parts[3])
    }

    mutating func prepare(_ items: [Candidate], group: UUID, members: [DepartureParty.Member]) {
        let clients = Set(members.compactMap(\.clientID))
        let valid = items.filter { $0.error == nil && $0.group == group.uuidString && clients.contains($0.client) }
        let keys = Dictionary(grouping: valid, by: \.key)
        let slots = Dictionary(grouping: valid, by: \.slot)
        let used = Set(approved.values.map(\.key))
        preview = items.enumerated().map { index, item in
            var reason = item.error
            if reason == nil {
                if item.group != group.uuidString { reason = "Другой выезд" }
                else if !clients.contains(item.client) { reason = "ID отсутствует в подборе" }
                else if used.contains(item.key) || approved[item.slot] != nil { reason = "Уже сверено или требуется замена" }
                else if keys[item.key]?.count != 1 || slots[item.slot]?.count != 1 { reason = "Повтор или неоднозначное совпадение" }
            }
            // Discard identifiers of foreign and ambiguous records.
            return Row(candidate: reason == nil ? item : Candidate(pages: item.pages, error: reason), index: index + 1, reason: reason)
        }
    }
    mutating func confirm(_ selection: Set<UUID>) {
        var count = 0
        for row in preview where selection.contains(row.id) && row.reason == nil {
            let item = row.candidate
            guard approved[item.slot] == nil, !approved.values.contains(where: { $0.key == item.key }) else { continue }
            approved[item.slot] = item
            count += 1
        }
        exceptions = Array((exceptions + preview.filter { $0.reason != nil }).suffix(1000))
        history.insert("Сверено · \(count)   Исключений · \(preview.filter { $0.reason != nil }.count)", at: 0)
        preview.removeAll()
    }
    mutating func remove(_ item: Candidate) {
        guard approved[item.slot]?.id == item.id else { return }
        approved.removeValue(forKey: item.slot)
        history.insert(item.title + " · снята локальная отметка", at: 0)
    }
}
