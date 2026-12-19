import Foundation

// A transient planning selection. This model has no serialization or submission path.
struct DepartureParty {
    enum Kind: String, CaseIterable {
        case adult = "Взрослый", child = "Ребёнок", infant = "Младенец"
    }
    enum Room: String, CaseIterable {
        case unspecified = "Уточнить", together = "Вместе", separate = "Раздельно"
    }
    struct Member: Identifiable, Equatable {
        let id = UUID()
        let clientID: String?
        var name: String
        var kind: Kind = .adult
        var companion: UUID?
        var room: Room = .unspecified
        var phone = ""
        var email = ""
        var language = ""
        var reviewed = false

        var contactIssue: String? {
            let number = phone.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
            if !number.isEmpty {
                let digits = number.filter { $0.isNumber }
                let body = number.hasPrefix("+") ? number.dropFirst() : number[...]
                if !(7...15).contains(digits.count) || !body.allSatisfy({ "0123456789 ()-".contains($0) }) {
                    return "Проверьте телефон."
                }
            }
            if !address.isEmpty {
                let parts = address.split(separator: "@", omittingEmptySubsequences: false)
                if parts.count != 2 || parts[0].isEmpty || !parts[1].contains(".") ||
                    parts[1].hasPrefix(".") || parts[1].hasSuffix(".") || address.contains("..") ||
                    address.contains(where: { $0.isWhitespace }) { return "Проверьте адрес почты." }
            }
            if kind == .adult && number.isEmpty && address.isEmpty { return "Укажите телефон или почту." }
            if language.isEmpty { return "Выберите язык общения." }
            return nil
        }
    }
    private(set) var members: [Member] = []
    static func normalized(_ name: String) -> String {
        name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }
    func matchingName(_ name: String) -> Bool {
        members.contains { Self.normalized($0.name) == Self.normalized(name) }
    }
    mutating func add(_ member: Member, limit: Int) -> Bool {
        guard members.count < limit, !Self.normalized(member.name).isEmpty,
              !members.contains(where: { $0.id == member.id }) else { return false }
        if let key = member.clientID {
            guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !members.contains(where: { $0.clientID == key }) else { return false }
        }
        members.append(member)
        return true
    }
    mutating func remove(_ id: UUID) {
        members.removeAll { $0.id == id }
        for i in members.indices where members[i].companion == id {
            members[i].companion = nil
            members[i].reviewed = false
        }
    }
    mutating func update(_ member: Member) {
        guard let i = members.firstIndex(where: { $0.id == member.id }),
              members[i].clientID == member.clientID else { return }
        var next = member
        var previous = members[i]
        previous.reviewed = member.reviewed
        if previous != member || member.contactIssue != nil || Self.normalized(member.name).isEmpty {
            next.reviewed = false
        }
        members[i] = next
        if member.kind != .adult {
            for j in members.indices where members[j].companion == member.id && members[j].kind != .adult {
                members[j].companion = nil
                members[j].reviewed = false
            }
        }
    }
    var issues: [String] {
        members.compactMap { member in
            if Self.normalized(member.name).isEmpty { return "Заполните имя паломника." }
            let companion = members.first { $0.id == member.companion && $0.id != member.id }
            if member.kind != .adult && companion?.kind != .adult {
                return member.name + " · выберите взрослого сопровождающего"
            }
            if member.room == .together && companion == nil {
                return member.name + " · укажите соседа по комнате"
            }
            if member.room == .together && companion?.room == .separate {
                return member.name + " · уточните разные пожелания по размещению"
            }
            return nil
        }
    }
    func estimate(at unitPrice: Decimal?) -> Decimal? {
        guard !members.isEmpty, members.allSatisfy({ $0.kind == .adult }), let price = unitPrice, price > 0 else { return nil }
        return price * Decimal(members.count)
    }
}

// Window-local only. In particular, this selection must never enter the tour
// template, a duplicated departure, a backup or the individual checkout.
struct DepartureSelections {
    private var owner: String?
    private var values: [UUID: DepartureParty] = [:]

    func party(for id: UUID, login: String?) -> DepartureParty {
        guard let login, !login.isEmpty, owner == login else { return DepartureParty() }
        return values[id] ?? DepartureParty()
    }

    mutating func replace(_ value: DepartureParty, for id: UUID, login: String) {
        guard !login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if login != owner { values.removeAll(); owner = login }
        values[id] = value.members.isEmpty ? nil : value
    }

    mutating func remove(_ id: UUID) { values[id] = nil }
}
