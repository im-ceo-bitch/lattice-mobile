import Foundation

struct ActiveSale: Codable, Identifiable, Equatable {
    let id, groupID, title, category: String
    let party, unitMinor, totalMinor, revision, startDay, changed: Int
    let state: String
    let hasContact: Bool
    var stateTitle: String {
        switch state { case "draft": return "Черновик"; case "reserved": return "Места зарезервированы"; case "cancelled": return "Отменена"; default: return "Неизвестно" }
    }
    static func money(_ minor: Int) -> String {
        (Decimal(minor) / 100).formatted(.currency(code: "USD"))
    }
}
struct ActiveSaleContact: Codable, Equatable {
    var name = "", phone = "", email = "", backupPhone = ""
    var channels: [String] = []
    var notificationConsent = false
    enum CodingKeys: String, CodingKey { case name, phone, email, backupPhone, channels, notificationConsent }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name); phone = try c.decode(String.self, forKey: .phone)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        backupPhone = try c.decodeIfPresent(String.self, forKey: .backupPhone) ?? ""
        channels = try c.decodeIfPresent([String].self, forKey: .channels) ?? []
        notificationConsent = try c.decodeIfPresent(Bool.self, forKey: .notificationConsent) ?? false
    }
    static func normalizedPhone(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("+"), trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || "+-() ".contains($0)) }), trimmed.filter({$0 == "+"}).count == 1 else { return "" }
        let digits = trimmed.filter { $0.isASCII && $0.isNumber }
        guard (8...15).contains(digits.count), digits.first != "0" else { return "" }
        return "+" + digits
    }
    var cleaned: ActiveSaleContact {
        var value = self
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.phone = Self.normalizedPhone(phone)
        value.backupPhone = backupPhone.isEmpty ? "" : Self.normalizedPhone(backupPhone)
        value.email = email.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping.lowercased()
        value.channels = ["sms","email","whatsapp"].filter { channels.contains($0) }
        return value
    }
    var ready: Bool {
        let v = cleaned
        let emailOK = v.email.isEmpty || (v.email.contains("@") && v.email.contains(".") && !v.email.contains(where: { $0.isWhitespace }) && v.email.utf8.count <= 254)
        return !v.name.isEmpty && !v.phone.isEmpty && (backupPhone.isEmpty || !v.backupPhone.isEmpty) && emailOK &&
            (v.channels.isEmpty ? !notificationConsent : notificationConsent) && (!v.channels.contains("email") || !v.email.isEmpty)
    }
}
struct ActiveSalePassport: Codable, Equatable, Sendable {
    var firstName = "", lastName = "", passport = "", nationality = "", sex = "X", birth = "", expiry = ""
    var verified = false
    var issuingCountry: String? = nil
    var issueDate: String? = nil
    var placeOfBirth: String? = nil
    var ready: Bool { verified && !firstName.isEmpty && !lastName.isEmpty && passport.count >= 4 && nationality.count == 3 && birth.count == 10 && expiry.count == 10 }
}
struct ActiveSaleTraveler: Codable, Identifiable, Equatable {
    let slot: Int
    let fields: ActiveSalePassport
    let hasDocument: Bool
    let pdfVersion: Int?
    var id: Int { slot }
}
struct ActiveSaleDetail: Decodable, Equatable {
    let ok: Bool
    let sale: ActiveSale
    let contact: ActiveSaleContact?
    let travelers: [ActiveSaleTraveler]
}
struct ActiveSalePayment: Decodable, Equatable {
    struct Installment: Decodable, Identifiable, Equatable {
        let id: String
        let amountMinor, dueMinor: Int
        let active, overdue: Bool
    }
    let ok: Bool
    let state: String
    let paidMinor, dueMinor: Int
    let sandbox: Bool
    let installments: [Installment]
    let sessionID: String?
    var title: String {
        switch state {
        case "not_started": return "Платёж не начат"
        case "unpaid": return "Не оплачено"
        case "partial": return "Частично оплачено"
        case "paid": return "Оплачено в sandbox"
        case "review": return "Требуется финансовая проверка"
        case "session_created": return "Тестовая платёжная сессия"
        default: return "Статус неизвестен"
        }
    }
}
/// ICAO TD3: machine-readable data assists entry, never verifies document authenticity.
enum ActiveSaleMRZ {
    static func check(_ value: String, digit: Character) -> Bool {
        let weights = [7, 3, 1]
        var sum = 0
        for (i, c) in value.utf8.enumerated() {
            let n: Int
            switch c {
            case 48...57: n = Int(c - 48)
            case 65...90: n = Int(c - 65) + 10
            case 60: n = 0
            default: return false
            }
            sum += n * weights[i % 3]
        }
        return digit.wholeNumberValue == sum % 10
    }
    static func parse(_ lines: [String], now: Date = Date()) -> ActiveSalePassport? {
        let clean = lines.map { $0.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "<") } }.filter { $0.count == 44 }
        guard clean.count >= 2 else { return nil }
        for i in 0..<(clean.count - 1) {
            let a = Array(clean[i]), b = Array(clean[i+1])
            guard a[0] == "P", check(String(b[0..<9]), digit: b[9]), check(String(b[13..<19]), digit: b[19]),
                  check(String(b[21..<27]), digit: b[27]),
                  check(String(b[0..<10]) + String(b[13..<20]) + String(b[21..<43]), digit: b[43]) else { continue }
            let names = String(a[5..<44]).components(separatedBy: "<<")
            guard names.count >= 2 else { continue }
            let name: (String) -> String = { $0.replacingOccurrences(of: "<", with: " ").trimmingCharacters(in: .whitespaces) }
            let fmt = DateFormatter(); fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.calendar = Calendar(identifier: .gregorian); fmt.timeZone = TimeZone(secondsFromGMT: 0); fmt.dateFormat = "yyyy-MM-dd"; fmt.isLenient = false
            func expand(_ raw: String, birth: Bool) -> String? {
                guard raw.count == 6, let year = Int(raw.prefix(2)) else { return nil }
                let y = Calendar(identifier: .gregorian).component(.year, from: now)
                var full = y / 100 * 100 + year
                if birth && full > y { full -= 100 }
                if !birth && full < y - 20 { full += 100 }
                let text = String(format: "%04d-%@-%@", full, String(raw.dropFirst(2).prefix(2)), String(raw.suffix(2)))
                guard let date = fmt.date(from: text), fmt.string(from: date) == text else { return nil }
                return text
            }
            guard let birth = expand(String(b[13..<19]), birth: true), let expiry = expand(String(b[21..<27]), birth: false) else { continue }
            return ActiveSalePassport(firstName: name(names[1]), lastName: name(names[0]), passport: String(b[0..<9]).replacingOccurrences(of: "<", with: ""), nationality: String(b[10..<13]), sex: b[20] == "M" || b[20] == "F" ? String(b[20]) : "X", birth: birth, expiry: expiry, verified: false, issuingCountry: String(a[2..<5]))
        }
        return nil
    }
}

struct ActiveSalePDFVersion: Decodable, Identifiable, Equatable {
    let version, pages, created: Int
    var id: Int { version }
}
struct ActiveSaleConnect: Decodable, Equatable {
    struct Channel: Decodable, Identifiable, Equatable {
        let channel, state: String
        let changed: Int
        var id: String { channel }
        var title: String {
            switch channel { case "sms": return "SMS"; case "email": return "Email"; case "whatsapp": return "WhatsApp"; default: return channel }
        }
        var stateTitle: String {
            switch state {
            case "pending": return "В очереди"
            case "blocked": return "Не подключено"
            case "sending": return "Отправляется"
            case "accepted": return "Принято провайдером"
            case "delivered": return "Доставлено"
            case "failed": return "Не доставлено"
            case "unknown": return "Результат неизвестен"
            default: return "Неизвестно"
            }
        }
    }
    let ok, ready: Bool
    let state: String
    let inviteID, url: String?
    let expires: Int?
    let channels: [Channel]
    var invitationURL: URL? {
        guard state == "issued", let url, let parts = URLComponents(string: url),
              parts.scheme == "https", parts.host == "iumrah.app", parts.path == "/connect",
              parts.port == nil, parts.user == nil, parts.password == nil, parts.query == nil,
              let fragment = parts.fragment, fragment.range(of: "^invite=[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              let expires, Date(timeIntervalSince1970: Double(expires)) > Date() else { return nil }
        return parts.url
    }
}
