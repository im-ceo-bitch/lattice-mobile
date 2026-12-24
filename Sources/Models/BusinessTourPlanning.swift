import Foundation
import Combine
import CryptoKit

// Local planning records only. These are deliberately NOT BookingSummary,
// inventory, provider confirmations, or the future server Tour/Departure IDs.
enum BusinessPlanningSource: String, Codable, CaseIterable, Identifiable, Hashable {
    case own, supplier, mixed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .own: return "Собственные услуги"
        case .supplier: return "Услуги API-поставщиков"
        case .mixed: return "Смешанный пакет"
        }
    }
}

enum BusinessPackageCategory {
    static let values = ["Economy", "Standard", "Comfort", "Luxury"]
    static func title(_ value: String) -> String {
        switch value {
        case "Economy": return "Эконом"
        case "Standard": return "Стандарт"
        case "Comfort": return "Комфорт"
        case "Luxury": return "Люкс"
        default: return value
        }
    }
    static func symbol(_ value: String) -> String {
        switch value {
        case "Economy": return "suitcase.rolling"
        case "Standard": return "building.2"
        case "Comfort": return "star"
        default: return "sparkles"
        }
    }
}

struct BusinessHotelSelection: Codable, Equatable {
    let id, name, city: String
    var valid: Bool { !id.isEmpty && id.utf8.count <= 512 && !name.isEmpty && name.utf8.count <= 2048 && ["makkah", "madinah"].contains(city) }
}

struct BusinessFlightSelection: Codable, Equatable, Identifiable {
    let id, observedAt, outbound, inbound, outboundDay, inboundDay: String
    var valid: Bool {
        !id.isEmpty && id.utf8.count <= 512 && !observedAt.isEmpty && observedAt.utf8.count <= 64 &&
        !outbound.isEmpty && outbound.utf8.count <= 2048 && !inbound.isEmpty && inbound.utf8.count <= 2048 && outbound.utf8.count + inbound.utf8.count + 1 <= 4096 &&
        outboundDay.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil &&
        inboundDay.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }
    var summary: String { outbound + "\n" + inbound }
}

struct BusinessTourPlan: Codable, Identifiable, Equatable {
    var id = UUID()
    var revision = 0
    var updatedAt = Date()
    var archived = false
    var name = ""
    var source: BusinessPlanningSource = .own
    var category = "Standard"
    var origin = ""
    var makkahNights = 7
    var madinahNights = 3
    var flightPlan = ""
    var makkahHotelPlan = ""
    var madinahHotelPlan = ""
    var transportPlan = ""
    var visaPlan = ""
    var guidePlan = ""
    var inclusions = ""
    var conditions = ""
    var currency = "USD"
    var targetPrice = ""
    var makkahHotel: BusinessHotelSelection? = nil
    var madinahHotel: BusinessHotelSelection? = nil
    var mealPlan: String? = nil
    var ziyaratPlan: String? = nil
    var additionalZiyaratPlan: String? = nil
    var nights: Int { makkahNights + madinahNights }
    var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var price: Decimal? { BusinessPlanningRules.price(targetPrice) }

    var issues: [String] {
        var result: [String] = []
        if displayName.isEmpty { result.append("Введите название продукта.") }
        if origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append("Укажите город вылета.") }
        if !(1...90).contains(makkahNights) || !(0...90).contains(madinahNights) { result.append("Проверьте продолжительность проживания.") }
        if flightPlan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append("Опишите план перелёта.") }
        if makkahHotelPlan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append("Укажите план проживания в Мекке.") }
        if madinahNights > 0 && madinahHotelPlan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append("Укажите план проживания в Медине.") }
        for (title, value) in [("Транспорт", transportPlan), ("Виза", visaPlan), ("Гид", guidePlan)] {
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(title + " · опишите услугу или укажите «не включено».")
            }
        }
        if price == nil { result.append("Укажите плановую цену на человека.") }
        if conditions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append("Укажите условия изменения и отмены.") }
        return result
    }

    func duplicate() -> BusinessTourPlan {
        var copy = self
        copy.id = UUID(); copy.revision = 0; copy.archived = false; copy.updatedAt = Date()
        copy.name += " — копия"
        // Re-evaluate prices and supplier plans before making another product.
        copy.targetPrice = ""
        return copy
    }
}

enum BusinessPlanningRules {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Riyadh")!
        return calendar
    }
    static func wireDay(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    static func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }
    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = calendar.timeZone; formatter.dateStyle = .medium; formatter.timeStyle = .none
        return formatter.string(from: date)
    }
    static func plusDays(_ days: Int, to date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: day(date)) ?? day(date) }
    static func price(_ text: String) -> Decimal? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^[0-9]{1,8}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return nil }
        return value
    }
}

struct BusinessDeparturePlan: Codable, Identifiable, Equatable {
    var id = UUID()
    var revision = 0
    var updatedAt = Date()
    var archived = false
    // Value snapshot: editing a template does not rewrite an earlier plan.
    var product: BusinessTourPlan
    var name = ""
    var startDate: Date
    var endDate: Date
    var salesDeadline: Date
    var minimum = 10
    var maximum = 50
    var targetPrice = ""
    var flightResource = ""
    var selectedFlight: BusinessFlightSelection? = nil
    var hotelResource = ""
    var transferResource = ""
    var visaResource = ""
    var guideResource = ""
    var responsibleRole = ""
    var directSales = true
    var capacityPlan: BusinessCapacityPlan? = nil

    init(product: BusinessTourPlan) {
        self.product = product
        name = product.displayName
        let start = BusinessPlanningRules.plusDays(30, to: Date())
        startDate = start
        endDate = BusinessPlanningRules.plusDays(product.nights, to: start)
        salesDeadline = BusinessPlanningRules.plusDays(-7, to: start)
        // Plan terms may be copied; live rates/availability must be revalidated.
        targetPrice = ""
    }
    var price: Decimal? { BusinessPlanningRules.price(targetPrice) }
    var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var issues: [String] { product.issues + scheduleIssues + resourceIssues + salesIssues }

    var scheduleIssues: [String] {
        var result: [String] = []
        let today = BusinessPlanningRules.day(Date())
        let start = BusinessPlanningRules.day(startDate), end = BusinessPlanningRules.day(endDate)
        if displayName.isEmpty { result.append("Введите название выезда.") }
        if start <= today || end <= start { result.append("Укажите будущие даты выезда и возвращения.") }
        if end < plannedEnd { result.append("Между выездом и возвращением меньше ночей, чем в программе.") }
        if !(1...1000).contains(minimum) || !(1...1000).contains(maximum) || minimum > maximum { result.append("Минимум мест не должен превышать максимум.") }
        return result
    }

    var resourceIssues: [String] {
        var result: [String] = []
        if let capacityPlan {
            result += capacityPlan.gaps(target: maximum, madinahIncluded: product.madinahNights > 0)
        } else { result.append("Нет расчёта вместимости.") }
        let resources = [("Перелёт", flightResource), ("Отели", hotelResource),
                         ("Транспорт", transferResource), ("Визы", visaResource), ("Гид", guideResource)]
        for (title, value) in resources where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.append(title + " · укажите ресурс или отметьте, что услуга не включена.")
        }
        return result
    }

    var salesIssues: [String] {
        var result: [String] = []
        let start = BusinessPlanningRules.day(startDate)
        let deadline = BusinessPlanningRules.day(salesDeadline), today = BusinessPlanningRules.day(Date())
        if responsibleRole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append("Укажите ответственного за выезд.") }
        if deadline < today || deadline >= start { result.append("Дедлайн продаж должен быть до выезда и не в прошлом.") }
        if price == nil { result.append("Укажите новую плановую цену выезда.") }
        if !directSales { result.append("Выберите прямой канал продаж.") }
        return result
    }
    var plannedEnd: Date { BusinessPlanningRules.plusDays(product.nights, to: startDate) }

    // Shift suggestions only. Custom deadlines and return dates stay explicit.
    mutating func moveStart(to proposed: Date) {
        let linkedEnd = BusinessPlanningRules.day(endDate) == plannedEnd
        let linkedDeadline = BusinessPlanningRules.day(salesDeadline) == BusinessPlanningRules.plusDays(-7, to: startDate)
        if BusinessPlanningRules.day(startDate) != BusinessPlanningRules.day(proposed) { selectedFlight = nil; flightResource = "" }
        startDate = BusinessPlanningRules.day(proposed)
        if linkedEnd { endDate = plannedEnd }
        if linkedDeadline { salesDeadline = BusinessPlanningRules.plusDays(-7, to: startDate) }
    }

    mutating func adopt(_ newer: BusinessTourPlan) {
        guard !archived, !newer.archived, newer.id == product.id,
              newer.revision > product.revision, newer.issues.isEmpty else { return }
        if name == product.displayName { name = newer.displayName }
        product = newer
        endDate = plannedEnd
        targetPrice = ""
        capacityPlan = nil
        flightResource = ""; selectedFlight = nil
        hotelResource = ""
        transferResource = ""
        visaResource = ""
        guideResource = ""
    }

    func duplicate() -> BusinessDeparturePlan {
        var copy = BusinessDeparturePlan(product: product)
        copy.name = displayName + " — новый выезд"
        copy.minimum = minimum; copy.maximum = maximum
        copy.responsibleRole = responsibleRole; copy.directSales = directSales
        // Resource reservations, dates and rates are intentionally not copied.
        return copy
    }
}

private struct BusinessPlanningFile: Codable {
    var version = 1
    var products: [BusinessTourPlan] = []
    var departures: [BusinessDeparturePlan] = []
}

private enum BusinessPlanningError: LocalizedError {
    case unavailable, changed, invalidName, invalidSchema
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Нет доступа к локальным черновикам."
        case .changed: return "Черновик изменён в другом окне. Закройте редактор и откройте актуальную версию."
        case .invalidName: return "Введите название черновика."
        case .invalidSchema: return "Формат черновиков не поддерживается. Запись остановлена."
        }
    }
}

/// No passengers, tokens, provider secrets, confirmations, or payment records
/// are stored here. Account/endpoint scoped, iOS complete-protection, no backup.
/// Mutations read latest disk state and reject stale revisions across windows.
@MainActor final class BusinessTourPlanningStore: ObservableObject {
    @Published private(set) var products: [BusinessTourPlan] = []
    @Published private(set) var departures: [BusinessDeparturePlan] = []
    @Published private(set) var error: String?
    let owner: String
    private let file: URL?
    init(owner: String, endpoint: URL = AppConfig.apiBaseURL) {
        self.owner = owner
        if owner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            file = nil
        } else {
            let scope = endpoint.absoluteString + "\n" + owner
            let key = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
            file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("OperatorPlans", isDirectory: true)
                .appendingPathComponent("OperatorTourPlans-" + key + ".json")
        }
        reload()
    }
    private func read() throws -> BusinessPlanningFile {
        guard let file else { throw BusinessPlanningError.unavailable }
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return BusinessPlanningFile() }
        let value = try JSONDecoder().decode(BusinessPlanningFile.self, from: data)
        guard value.version == 1,
              Set(value.products.map(\.id)).count == value.products.count,
              Set(value.departures.map(\.id)).count == value.departures.count else { throw BusinessPlanningError.invalidSchema }
        return value
    }
    private func publish(_ data: BusinessPlanningFile) {
        products = data.products.sorted { $0.updatedAt > $1.updatedAt }
        departures = data.departures.sorted { $0.updatedAt > $1.updatedAt }
        error = nil
    }
    func reload() {
        do { publish(try read()) }
        catch { products = []; departures = []; self.error = error.localizedDescription }
    }
    private func mutate(_ change: (inout BusinessPlanningFile) throws -> Void) -> Bool {
        do {
            guard let file else { throw BusinessPlanningError.unavailable }
            var data = try read()
            try change(&data)
            // Protect the parent directory from backup before creating its data.
            var directory = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var flags = URLResourceValues(); flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            try JSONEncoder().encode(data).write(to: file, options: [.atomic, .completeFileProtection])
            publish(data); return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func saveProduct(_ draft: BusinessTourPlan) -> Bool {
        mutate { data in
            guard !draft.displayName.isEmpty else { throw BusinessPlanningError.invalidName }
            var next = draft
            if let index = data.products.firstIndex(where: { $0.id == draft.id }) {
                guard data.products[index].revision == draft.revision else { throw BusinessPlanningError.changed }
                next.revision += 1; next.updatedAt = Date(); data.products[index] = next
            } else {
                guard draft.revision == 0 else { throw BusinessPlanningError.changed }
                next.revision = 1; next.updatedAt = Date(); data.products.append(next)
            }
        }
    }
    func saveDeparture(_ draft: BusinessDeparturePlan) -> Bool {
        mutate { data in
            guard !draft.displayName.isEmpty else { throw BusinessPlanningError.invalidName }
            var next = draft
            let existing = data.departures.first { $0.id == draft.id }
            if existing?.product != draft.product {
                guard data.products.contains(where: { $0 == draft.product && !$0.archived && $0.issues.isEmpty }) else {
                    throw BusinessPlanningError.changed
                }
            }
            if let index = data.departures.firstIndex(where: { $0.id == draft.id }) {
                guard data.departures[index].revision == draft.revision else { throw BusinessPlanningError.changed }
                next.revision += 1; next.updatedAt = Date(); data.departures[index] = next
            } else {
                guard draft.revision == 0 else { throw BusinessPlanningError.changed }
                next.revision = 1; next.updatedAt = Date(); data.departures.append(next)
            }
        }
    }
}
