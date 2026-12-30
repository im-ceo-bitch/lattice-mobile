import Foundation

struct ActiveSale: Codable, Identifiable, Equatable {
    let id, groupID, title, category: String
    let party, unitMinor, totalMinor, revision, startDay, changed: Int
    let state: String
    let hasContact: Bool
    var sandboxMode: SaleFulfillmentMode? = nil
    var sandboxPhase: SaleJourneyPhase? = nil
    var deliveryAttention: Bool? = nil
    var cashPaidMinor: Int?
    var cashDueMinor: Int?
    var cashRequestedMinor: Int?
    var reductionMinor: Int?
    var netTotalMinor: Int { totalMinor - (reductionMinor ?? 0) }
    var validSummary: Bool {
        let total = unitMinor.multipliedReportingOverflow(by: party)
        return (1...20).contains(party) && revision >= 0 && unitMinor > 0 &&
            (sandboxMode == nil) == (sandboxPhase == nil) &&
            SaleSandbox.isScoped(id) == (sandboxMode != nil) && (sandboxMode == nil || unitMinor == 150_000) &&
            !total.overflow && total.partialValue == totalMinor &&
            (0...totalMinor).contains(reductionMinor ?? 0) &&
            (cashPaidMinor == nil) == (cashDueMinor == nil) &&
            (cashPaidMinor.map { (0...netTotalMinor).contains($0) && cashDueMinor == netTotalMinor - $0 } ?? true) &&
            (cashRequestedMinor.map { $0 > 0 && $0 <= (cashDueMinor ?? 0) } ?? true) &&
            ["draft", "reserved", "cancelled"].contains(state) &&
            UUID(uuidString: id) != nil && UUID(uuidString: groupID) != nil
    }
    var stateTitle: String {
        if let sandboxPhase { return sandboxPhase.title }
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
        return (1...120).contains(v.name.count) && !v.phone.isEmpty && !v.backupPhone.isEmpty && v.phone != v.backupPhone && channels.count == v.channels.count && emailOK &&
            (v.channels.isEmpty ? !notificationConsent : notificationConsent) && (!v.channels.contains("email") || !v.email.isEmpty)
    }
}
struct ActiveSalePassport: Codable, Equatable, Sendable {
    var firstName = "", lastName = "", passport = "", nationality = "", sex = "X", birth = "", expiry = ""
    var verified = false
    var issuingCountry: String? = nil
    var issueDate: String? = nil
    var placeOfBirth: String? = nil
    var cleaned: Self {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var f = self
        f.firstName = clean(firstName)
        f.lastName = clean(lastName)
        f.passport = clean(passport).uppercased()
        f.nationality = clean(nationality).uppercased()
        f.birth = clean(birth)
        f.expiry = clean(expiry)
        f.issuingCountry = issuingCountry.map { clean($0).uppercased() }
        f.issueDate = issueDate.map(clean)
        f.placeOfBirth = placeOfBirth.map(clean)
        return f
    }
    var ready: Bool { ready(on: 0) }
    func ready(on startDay: Int, now: Date = Date()) -> Bool {
        let f = cleaned
        func country(_ value: String) -> Bool {
            value.utf8.count == 3 && value.utf8.allSatisfy { (65...90).contains($0) }
        }
        guard f.verified, (1...100).contains(f.firstName.count), (1...100).contains(f.lastName.count),
              (4...24).contains(f.passport.count), f.passport.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              country(f.nationality), ["M","F","X"].contains(f.sex),
              (f.issuingCountry ?? "").isEmpty || country(f.issuingCountry ?? ""),
              (f.placeOfBirth ?? "").count <= 120 else { return false }
        let today = Int(floor(now.timeIntervalSince1970 / 86400))
        guard let birth = Self.day(f.birth), let expiry = Self.day(f.expiry),
              birth <= today, expiry >= max(today, startDay), expiry > birth else { return false }
        if let raw = f.issueDate, !raw.isEmpty {
            guard let issued = Self.day(raw), (birth...today).contains(issued), issued < expiry else { return false }
        }
        return true
    }
    static func day(_ text: String) -> Int? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map({ $0.count }) == [4,2,2],
              text.utf8.allSatisfy({ $0 == 45 || (48...57).contains($0) }),
              let y = Int(parts[0]), (1800...9999).contains(y),
              let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let wanted = DateComponents(year: y, month: m, day: d)
        guard let date = calendar.date(from: wanted),
              calendar.dateComponents([.year,.month,.day], from: date) == wanted else { return nil }
        return Int(floor(date.timeIntervalSince1970 / 86400))
    }

}
struct ActiveSaleTraveler: Codable, Identifiable, Equatable {
    let slot: Int
    let fields: ActiveSalePassport
    let hasDocument: Bool
    let pdfVersion: Int?
    var verifiedAt: Int?
    var scansExpireAt: Int?
    var scansQuarantined: Bool?
    var needsErasure: Bool { hasDocument || scansQuarantined == true }
    var id: Int { slot }
}
struct ActiveSaleDetail: Decodable, Equatable {
    let ok: Bool
    let sale: ActiveSale
    let contact: ActiveSaleContact?
    let travelers: [ActiveSaleTraveler]
    var inventory: ActiveSaleInventory? = nil
    var portal: ActiveSalePortal? = nil
    var sandbox: SaleSandbox? = nil
    var consistent: Bool {
        guard ok, sale.validSummary, (sale.sandboxMode == nil) == (sandbox == nil),
              sandbox?.matches(sale) ?? true, sale.hasContact == (contact != nil),
              Set(travelers.map(\.slot)).count == travelers.count,
              travelers.allSatisfy({ (1...sale.party).contains($0.slot) }) else { return false }
        return inventory?.matches(sale) ?? true
    }
    var formsReady: Bool {
        consistent && contact?.ready == true && travelers.count == sale.party &&
        Set(travelers.map { $0.fields.cleaned.passport }).count == sale.party &&
        travelers.allSatisfy { ($0.verifiedAt ?? 0) > 0 && $0.fields.ready(on: sale.startDay) }
    }
}

struct ActiveSaleInventory: Decodable, Equatable, Identifiable, Sendable {
    let groupID: String
    let groupRevision, capacity, reserved, held, available, now: Int
    let expiresAt: Int?
    let open, current: Bool
    var id: String { groupID }
    var valid: Bool {
        UUID(uuidString: groupID) != nil && groupRevision > 0 && (1...1000).contains(capacity) &&
        (0...capacity).contains(reserved) && (0...(capacity - reserved)).contains(held) &&
        available == capacity - reserved - held && now > 0 &&
        (expiresAt.map { $0 > now && $0 - now <= 900 } ?? true)
    }
    func matches(_ sale: ActiveSale) -> Bool {
        valid && UUID(uuidString: groupID) == UUID(uuidString: sale.groupID) &&
        (expiresAt == nil || (current && sale.state == "draft" && held >= sale.party))
    }
    func secondsLeft(elapsed: Int) -> Int {
        guard valid, let expiresAt else { return 0 }
        return max(0, expiresAt - now - max(0, elapsed))
    }
    func unchanged(since other: Self) -> Bool {
        // Server timestamps change even when nothing visible has changed.
        return groupID == other.groupID && groupRevision == other.groupRevision &&
            capacity == other.capacity && reserved == other.reserved && held == other.held &&
            expiresAt == other.expiresAt && open == other.open && current == other.current
    }
}

struct ActiveSaleClientPage: Decodable, Equatable {
    struct Row: Decodable, Identifiable, Equatable, Hashable {
        let saleID, name, title, state: String
        let slot, revision, startDay: Int
        var sandboxMode: SaleFulfillmentMode? = nil
        var sandboxPhase: SaleJourneyPhase? = nil
        var id: String { saleID.lowercased() + "/" + String(slot) }
    }
    let ok, more: Bool
    let page, revision: Int
    let items: [Row]
    var valid: Bool {
        ok && revision >= 0 && page >= 0 && items.count <= 40 && (!more || items.count == 40) &&
        Set(items.map(\.id)).count == items.count && items.allSatisfy {
            ($0.sandboxMode == nil) == ($0.sandboxPhase == nil) && SaleSandbox.isScoped($0.saleID) == ($0.sandboxMode != nil) &&
            UUID(uuidString: $0.saleID) != nil && (1...20).contains($0.slot) &&
            $0.revision >= 0 && !$0.name.isEmpty && ["draft","reserved"].contains($0.state)
        }
    }
}
struct ActiveSalePayment: Decodable, Equatable {
    /// QA opt-in for the pre-collections travel schedule. No legacy traffic
    /// on a production sale or the invitation screen.
    static var legacyDiagnostics: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["IUMRAH_LEGACY_PAY_DIAGNOSTICS"] == "1"
        #else
        false
        #endif
    }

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
                if birth && (full > y || (full == y && raw.suffix(4) > fmt.string(from: now).suffix(5).filter({ $0 != "-" })[...])) { full -= 100 }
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
    var cashPaidMinor: Int?
    var cashDueMinor: Int?
    var cashRequestedMinor: Int?
    var reductionMinor: Int?

    func validBalance(original: Int) -> Bool {
        guard original > 0, (0...original).contains(reductionMinor ?? 0),
              let paid = cashPaidMinor, let due = cashDueMinor else { return false }
        let net = original - (reductionMinor ?? 0)
        return (0...net).contains(paid) && due == net - paid &&
            (cashRequestedMinor.map { $0 > 0 && $0 <= due } ?? true)
    }

    enum Topic: String, Encodable { case invite, document }
    struct Retry: Encodable, Equatable {
        let inviteID: String
        let topic: Topic
        let attempt: String
    }
    struct Channel: Decodable, Identifiable, Equatable {
        var attempt: String? = nil
        var retries: Int? = nil
        var retryable: Bool? = nil
        var isValid: Bool {
            ["sms", "email", "whatsapp", "telegram"].contains(channel) &&
            ["pending", "blocked", "sending", "accepted", "delivered", "failed", "unknown", "withdrawn"].contains(state) &&
            changed > 0 && (0...3).contains(retries ?? 0) &&
            (attempt == nil || UUID(uuidString: attempt ?? "") != nil) &&
            (retryable != true || (attempt != nil && state == "failed" && (retries ?? 0) < 3))
        }
        let channel, state: String
        let changed: Int
        var id: String { channel }
        var title: String {
            switch channel { case "sms": return "SMS"; case "email": return "Email"; case "whatsapp": return "WhatsApp"; case "telegram": return "Telegram"; default: return channel }
        }
        var stateTitle: String {
            switch state {
            case "pending": return "В очереди"
            case "blocked": return "Не подключено"
            case "sending": return "Отправляется"
            case "accepted": return "Принято провайдером"
            case "delivered": return "Доставлено"
            case "failed": return "Не доставлено"
            case "withdrawn": return "Отозвано"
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
    let documentChannels: [Channel]?
    // Messenger approval is independent of the ability to verify a traveler.
    // Older servers do not provide per-sale OTP capability.
    var otpChannels: [String]? = nil
    var verificationHint: String? {
        guard let methods = otpChannels, !methods.isEmpty else { return nil }
        switch Set(methods) {
        case ["sms"]: return "Код придёт по SMS на основной номер."
        case ["email"]: return "Код придёт на почту контактного лица."
        case ["sms", "email"]: return "Код можно получить по SMS или на почту контактного лица."
        default: return nil
        }
    }
    var validChannels: Bool {
        [channels, documentChannels ?? []].allSatisfy { group in
            group.count <= 4 && Set(group.map(\.channel)).count == group.count && group.allSatisfy(\.isValid)
        }
    }

    // Match the exact server attempt again after the confirmation dialog.
    // A second phone may already have retried, disconnected or revoked the invitation.
    func retry(topic: Topic, channel: Channel) -> Retry? {
        let items = topic == .invite ? channels : (documentChannels ?? [])
        guard ok, ready, state == "issued", invitationURL != nil, validChannels, items.contains(channel),
              let inviteID, UUID(uuidString: inviteID) != nil, channel.retryable == true,
              channel.state == "failed", let attempt = channel.attempt else { return nil }
        return Retry(inviteID: inviteID, topic: topic, attempt: attempt)
    }

    var invitationURL: URL? {
        guard state == "issued", let url, let parts = URLComponents(string: url),
              parts.scheme == "https", parts.host == "iumrah.app", parts.percentEncodedHost == "iumrah.app", parts.percentEncodedPath == "/connect",
              parts.port == nil, parts.user == nil, parts.password == nil, parts.query == nil,
              let fragment = parts.percentEncodedFragment, fragment.range(of: #"\Ainvite=[A-Za-z0-9_-]{43}\z"#, options: .regularExpression) != nil,
              let expires, Date(timeIntervalSince1970: Double(expires)) > Date() else { return nil }
        return parts.url
    }
}

/// Show field labels only. Keep the old revision locked when another device
/// edited the same form, even if both employees appear to have entered the same value.
struct ActiveSaleEditConflict: Error, Equatable {
    let changes: [String]
    let retryRevision: Int?

    init(base: ActiveSaleDetail, latest: ActiveSaleDetail, editing slot: Int) {
        var labels: [String] = []
        let a = base.contact, b = latest.contact
        if a?.name != b?.name { labels.append("Имя контактного лица") }
        if a?.phone != b?.phone { labels.append("Основной номер") }
        if a?.backupPhone != b?.backupPhone { labels.append("Резервный номер") }
        if a?.email != b?.email { labels.append("Почта") }
        if a?.channels != b?.channels || a?.notificationConsent != b?.notificationConsent {
            labels.append("Уведомления и согласие")
        }
        var changedHere = slot == 0 && a != b
        let keys: [(KeyPath<ActiveSalePassport,String>,String)] = [
            (\.firstName,"имя"), (\.lastName,"фамилия"), (\.passport,"номер паспорта"),
            (\.nationality,"гражданство"), (\.birth,"дата рождения"), (\.expiry,"срок действия"), (\.sex,"пол")
        ]
        for i in 1...max(1, min(20, latest.sale.party)) {
            let old = base.travelers.first { $0.slot == i }
            let new = latest.travelers.first { $0.slot == i }
            guard old != new else { continue }
            if i == slot { changedHere = true }
            var names: [String] = []
            if let lhs = old?.fields, let rhs = new?.fields {
                for (path,name) in keys where lhs[keyPath: path] != rhs[keyPath: path] { names.append(name) }
                if lhs.issueDate != rhs.issueDate { names.append("дата выдачи") }
                if lhs.issuingCountry != rhs.issuingCountry { names.append("страна выдачи") }
                if lhs.placeOfBirth != rhs.placeOfBirth { names.append("место рождения") }
                if old?.pdfVersion != new?.pdfVersion || old?.hasDocument != new?.hasDocument ||
                    old?.scansExpireAt != new?.scansExpireAt { names.append("сканы") }
            } else { names.append(new == nil ? "анкета удалена" : "анкета добавлена") }
            labels.append("Паломник \(i) · " + (names.isEmpty ? "проверка анкеты" : names.joined(separator: ", ")))
        }
        if latest.sale.state != base.sale.state { labels.append("Статус продажи") }
        if latest.inventory?.expiresAt != base.inventory?.expiresAt { labels.append("Удержание мест") }
        if latest.portal != base.portal { labels.append("Сверка документов и оплаты") }
        changes = labels.isEmpty ? ["Версия продажи"] : labels
        retryRevision = !changedHere && latest.sale.state == "draft" &&
            latest.sale.id == base.sale.id && latest.sale.revision > base.sale.revision &&
            latest.sale.groupID == base.sale.groupID && latest.sale.party == base.sale.party &&
            latest.sale.totalMinor == base.sale.totalMinor ? latest.sale.revision : nil
    }
}

// The server selects the ledger and owns all transitions. A practice sale has
// the same identity, version clock and list/detail lifecycle as a standard sale.
enum SaleFulfillmentMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual, hybrid, iumrah
    var id: String { rawValue }
    var exampleLabel: String { "Пример · " + title }
    var onlineLabel: String { self == .manual ? "Перевод" : "iumrah Pay" }
    var title: String {
        switch self {
        case .manual: return "Самостоятельно"
        case .hybrid: return "Гибридный"
        case .iumrah: return "Через iumrah"
        }
    }
    var subtitle: String {
        switch self {
        case .manual: return "Компания оформляет все услуги напрямую"
        case .hybrid: return "Отели через iumrah, остальные услуги напрямую"
        case .iumrah: return "Все услуги и расчёты с поставщиками через iumrah"
        }
    }
}

enum SaleJourneyPhase: String, Codable, Sendable {
    case draft, reserved, documents, gathering, departed, returned, audited, closed, cancelled
    var title: String {
        switch self {
        case .draft: return "Черновик"
        case .reserved: return "Забронировано"
        case .documents: return "Документы готовы"
        case .gathering: return "Группа в сборе"
        case .departed: return "В поездке"
        case .returned: return "Группа вернулась"
        case .audited: return "Касса сверена"
        case .closed: return "Выезд закрыт"
        case .cancelled: return "Отменена"
        }
    }
}

struct SaleSandbox: Decodable, Equatable {
    enum Action: String, Codable, CaseIterable, Identifiable {
        case contact, verify, reserve, cancel, cash, online, direct, order, confirm, pay
        case reconcile, documents, gather, depart, `return`, audit, close
        var id: String { rawValue }
    }
    struct Event: Decodable, Equatable, Identifiable {
        let id: String
        let revision: Int
        let action: Action
        let at: Int
        let amountMinor, slot: Int?
    }
    struct Command: Encodable, Equatable {
        let id: String
        let expectedRevision: Int
        let action: Action
        let amountMinor, slot: Int?
        init(_ action: Action, revision: Int, amount: Int? = nil, slot: Int? = nil) {
            self.id = UUID().uuidString.lowercased()
            self.action = action
            expectedRevision = revision
            amountMinor = amount
            self.slot = slot
        }
        func matches(_ event: Event) -> Bool {
            event.id == id && event.action == action && event.revision == expectedRevision + 1
                && event.slot == slot && event.amountMinor == amountMinor
        }
    }
    static func isScoped(_ id: String) -> Bool {
        id.lowercased().hasPrefix("f17e5a1e-") && UUID(uuidString: id) != nil
    }
    static func saleID() -> String { "f17e5a1e" + UUID().uuidString.lowercased().dropFirst(8) }
    let mode: SaleFulfillmentMode
    let phase: SaleJourneyPhase
    let contact: ActiveSaleContact
    let allowed: [Action]
    let cashMinor, onlineMinor, directMinor, platformMinor, feeMinor, expenseMinor, profitMinor: Int
    let history: [Event]
    func has(_ action: Action) -> Bool { history.contains { $0.action == action } }
    var settledMinor: Int {
        (has(.direct) ? directMinor : 0) + (has(.reconcile) ? platformMinor + feeMinor : 0)
    }
    func matches(_ sale: ActiveSale) -> Bool {
        let price = sale.totalMinor
        guard sale.sandboxMode == mode, sale.sandboxPhase == phase,
              history.count < 5000, sale.revision == history.count + 1,
              Set(history.map(\.id)).count == history.count, Set(allowed).count == allowed.count,
              [cashMinor,onlineMinor,directMinor,platformMinor,feeMinor,expenseMinor].allSatisfy({ (0...price).contains($0) }),
              cashMinor + onlineMinor == sale.cashPaidMinor,
              directMinor + platformMinor + feeMinor == expenseMinor,
              profitMinor == price - expenseMinor,
              directMinor + platformMinor == 100_000 * sale.party,
              platformMinor == (mode == .manual ? 0 : mode == .hybrid ? 21_000 : 100_000) * sale.party,
              feeMinor == platformMinor / 100 else { return false }
        var cash = 0, online = 0
        for (index, event) in history.enumerated() {
            guard event.revision == index + 2, UUID(uuidString: event.id) != nil, event.at > 0 else { return false }
            if event.action == .cash || event.action == .online {
                guard let amount = event.amountMinor, (1...price).contains(amount) else { return false }
                if event.action == .cash { cash += amount } else { online += amount }
            }
            if event.action == .verify, !(1...sale.party).contains(event.slot ?? 0) { return false }
        }
        guard cash == cashMinor, online == onlineMinor else { return false }
        switch phase {
        case .draft: return sale.state == "draft"
        case .cancelled: return sale.state == "cancelled" && allowed.isEmpty
        case .closed: return sale.state == "reserved" && allowed.isEmpty && sale.cashDueMinor == 0 &&
            settledMinor == expenseMinor && has(.audit) && has(.close)
        default: return sale.state == "reserved"
        }
    }
}
