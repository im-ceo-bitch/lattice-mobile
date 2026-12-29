import Foundation

/// Archived entries remain readable as historical evidence. These records do
/// not establish partner approval, a reservation or an outgoing payment.
struct AgencyPartner: Decodable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case flight, hotel, transfer, meal, guide, visa, ziyarat, other
        var title: String {
            switch self {
            case .flight: return "Авиабилеты"
            case .hotel: return "Отель"
            case .transfer: return "Трансфер"
            case .meal: return "Питание"
            case .guide: return "Гид"
            case .visa: return "Визы"
            case .ziyarat: return "Зияраты"
            case .other: return "Другие услуги"
            }
        }
        var symbol: String {
            switch self {
            case .flight: return "airplane"
            case .hotel: return "bed.double"
            case .transfer: return "bus"
            case .meal: return "fork.knife"
            case .guide: return "person.2"
            case .visa: return "doc.text"
            case .ziyarat: return "map"
            case .other: return "building.2"
            }
        }
    }
    let id, name: String
    let kind: Kind
    let contact: String
    let revision: Int
    let archived: Bool
    let author, editor: String
    let created, changed: Int
}

struct AgencyPartnerContract: Decodable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case price, quota, guarantee
        var title: String {
            switch self {
            case .price: return "Только цена"
            case .quota: return "Квота"
            case .guarantee: return "Обязательный выкуп"
            }
        }
    }
    enum Unit: String, Codable, CaseIterable, Sendable {
        case person, roomNight = "room_night", group
        var title: String {
            switch self {
            case .person: return "За человека"
            case .roomNight: return "За номер в сутки"
            case .group: return "За группу"
            }
        }
    }
    let id, partner, number: String
    let kind: Kind
    let startDay, endDay, releaseDays, paymentDays, tariffMinor: Int
    let currency: String
    let unit: Unit
    let quota, revision: Int
    let archived: Bool
    let author, editor: String
    let created, changed: Int

    // Evidence belongs to this revision. Never infer approval from a PDF.
    var agreementID: String?
    var confirmedVersion: Int?
    var importShared: Bool?

    var confirmation: String {
        if let version = confirmedVersion, version > 0, agreementID != nil {
            return "Обе стороны подписали версию № " + String(version)
        }
        return importShared == true ? "Оригинал PDF уже передавали партнёру. Эта редакция не подтверждена действующим договором."
            : "Внесено вручную · Подтверждения от поставщика нет"
    }

    func status(on day: Int) -> String {
        if archived { return "В архиве" }
        if day > endDay { return "Срок истёк" }
        if day < startDay { return "Срок ещё не начался" }
        if day == endDay { return "Действует до конца дня" }
        return "Действует"
    }

    var amount: String {
        (Decimal(tariffMinor) / 100).formatted(.currency(code: currency).precision(.fractionLength(0...2)))
    }
}

struct AgencyPartnerDirectory: Decodable, Equatable, Sendable {
    let ok: Bool
    let partners: [AgencyPartner]
    let contracts: [AgencyPartnerContract]

    func available(for day: Int, kind: AgencyPartner.Kind? = nil) -> [AgencyPartnerContract] {
        guard ok else { return [] }
        let active = Set(partners.lazy.filter { !$0.archived && (kind == nil || kind == $0.kind) }.map(\.id))
        return contracts.filter {
            !$0.archived && active.contains($0.partner) && $0.startDay <= day && day <= $0.endDay
        }.sorted { ($0.endDay, $0.id) < ($1.endDay, $1.id) }
    }

    var isValid: Bool {
        guard ok, partners.count <= 300, contracts.count <= 1000 else { return false }
        let ids = Set(partners.map(\.id))
        return ids.count == partners.count && Set(contracts.map(\.id)).count == contracts.count &&
            partners.allSatisfy { partner in
                AgencyPartnerRules.identifier(partner.id) && partner.revision > 0 &&
                    AgencyPartnerWrite(partner).valid
            } && contracts.allSatisfy { contract in
                ids.contains(contract.partner) && AgencyPartnerRules.identifier(contract.id) &&
                    contract.revision > 0 && AgencyContractWrite(contract, partnerRevision: 1).valid
            }
    }
}

enum AgencyPartnerRules {
    static let currencies = ["USD", "SAR", "UZS", "EUR"]
    static let maxAmount = 1_000_000_000_000
    static let maxPDF = 1_250_000
    static let dateRange = 0...47_846
    /// Match the existing Saudi departure calendar. Keep dates as days on
    /// the wire, independent of the device's current location and DST.
    static let timeZone = TimeZone(secondsFromGMT: 10_800) ?? .gmt

    static func day(_ date: Date) -> Int { Int(floor((date.timeIntervalSince1970 + 10_800) / 86_400)) }
    static func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400 - 10_800) }
    static func label(_ day: Int) -> String {
        date(day).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: timeZone))
    }
    static func identifier(_ id: String) -> Bool {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id else { return false }
        return id != "00000000-0000-0000-0000-000000000000"
    }
    static func valid(_ value: String, letters: Int, bytes: Int, required: Bool = true) -> Bool {
        (!required || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
            value.unicodeScalars.count <= letters && value.utf8.count <= bytes &&
            !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
    /// Monetary input never goes through Double, and exceeding two decimal
    /// places is invalid rather than silently rounded.
    static func minor(_ input: String) -> Int? {
        let clean = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = clean.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({
            !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) }
        }), let whole = Int(parts[0]), whole <= maxAmount / 100 else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= 2, let rest = Int((fraction + "00").prefix(2)) else { return nil }
        let amount = whole * 100 + rest
        return (1...maxAmount).contains(amount) ? amount : nil
    }
    static func editAmount(_ value: Int) -> String {
        let whole = String(value / 100)
        return value % 100 == 0 ? whole : whole + String(format: ".%02d", value % 100)
    }
}

struct AgencyPartnerWrite: Encodable, Equatable, Sendable {
    var name: String
    var kind: AgencyPartner.Kind
    var contact: String
    var archived: Bool
    let revision: Int

    init(_ prior: AgencyPartner?) {
        name = prior?.name ?? ""
        contact = prior?.contact ?? ""
        kind = prior?.kind ?? .hotel
        archived = prior?.archived ?? false
        revision = prior?.revision ?? 0
    }
    var valid: Bool {
        AgencyPartnerRules.valid(name, letters: 120, bytes: 300) &&
            AgencyPartnerRules.valid(contact, letters: 180, bytes: 400, required: false)
    }
}

struct AgencyContractWrite: Encodable, Equatable, Sendable {
    var number: String
    var kind: AgencyPartnerContract.Kind
    var startDay, endDay, releaseDays, paymentDays, tariffMinor: Int
    var currency: String
    var unit: AgencyPartnerContract.Unit
    var quota: Int
    var archived: Bool
    let revision, partnerRevision: Int
    var pdf: Data?

    init(_ prior: AgencyPartnerContract?, partnerRevision: Int, today: Int = AgencyPartnerRules.day(.now)) {
        self.partnerRevision = partnerRevision
        revision = prior?.revision ?? 0
        number = prior?.number ?? ""
        kind = prior?.kind ?? .price
        startDay = prior?.startDay ?? today
        endDay = prior?.endDay ?? min(today + 364, AgencyPartnerRules.dateRange.upperBound)
        releaseDays = prior?.releaseDays ?? 0
        paymentDays = prior?.paymentDays ?? 0
        tariffMinor = prior?.tariffMinor ?? 0
        quota = prior?.quota ?? 0
        currency = prior?.currency ?? "USD"
        unit = prior?.unit ?? .person
        archived = prior?.archived ?? false
    }
    var valid: Bool {
        guard AgencyPartnerRules.valid(number, letters: 80, bytes: 180),
              partnerRevision > 0, AgencyPartnerRules.dateRange.contains(startDay),
              AgencyPartnerRules.dateRange.contains(endDay), endDay >= startDay,
              (0...3650).contains(releaseDays), (0...3650).contains(paymentDays),
              (1...AgencyPartnerRules.maxAmount).contains(tariffMinor),
              AgencyPartnerRules.currencies.contains(currency),
              kind == .price ? (quota == 0 && releaseDays == 0) : (1...100_000).contains(quota)
        else { return false }
        if revision == 0 {
            guard !archived, let pdf else { return false }
            return (32...AgencyPartnerRules.maxPDF).contains(pdf.count) && pdf.starts(with: "%PDF-".utf8)
        }
        return pdf == nil
    }
}
