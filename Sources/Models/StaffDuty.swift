import Foundation

/// Responsibilities are local to a single company. Neither an owner nor a
/// platform administrator can be created by combining these values.
enum StaffDuty: String, Codable, CaseIterable, Identifiable, Sendable {
    case sales, booking, cashier, guide, admin
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sales: return "Менеджер по продажам"
        case .booking: return "Менеджер по бронированию"
        case .cashier: return "Кассир"
        case .guide: return "Гид"
        case .admin: return "Администратор компании"
        }
    }
    var detail: String {
        switch self {
        case .sales: return "Клиенты, активные продажи и оплата по правилам кассы."
        case .booking: return "Пакеты, выезды, поставщики и задачи команды."
        case .cashier: return "Заявки на оплату и операции своей кассы."
        case .guide: return "Сопровождение группы и назначенные задачи."
        case .admin: return "Профиль компании, оформление и доступ сотрудников."
        }
    }
    var symbol: String {
        switch self {
        case .sales: return "ticket"
        case .booking: return "calendar"
        case .cashier: return "banknote"
        case .guide: return "flag"
        case .admin: return "building.2"
        }
    }
    static func ordered(_ duties: Set<Self>) -> [Self] { allCases.filter(duties.contains) }
    static func label(_ duties: Set<Self>) -> String {
        ordered(duties).map(\.title).joined(separator: " · ")
    }
    static func storageRole(_ duties: Set<Self>) -> KeplerOrganizations.Role {
        if duties.contains(.admin) { return .admin }
        if !duties.isDisjoint(with: [.sales, .booking]) { return .operatorRole }
        return .viewer
    }
    static func legacy(_ role: KeplerOrganizations.Role, cashier: Bool, guide: Bool) -> Set<Self> {
        var duties = Set<Self>()
        if role == .admin { duties.insert(.admin) }
        if role == .admin || role == .operatorRole { duties.formUnion([.sales, .booking]) }
        if cashier || role == .cashier { duties.insert(.cashier) }
        if guide || role == .guide { duties.insert(.guide) }
        return duties
    }
}
