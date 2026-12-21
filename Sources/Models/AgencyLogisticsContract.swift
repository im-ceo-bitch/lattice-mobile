import Foundation

/// Read-only projection of the existing Rust gateway. It does not expose
/// provider credentials, internal commands, or a service booking interface.
enum AgencyLogisticsContract {
    typealias Sales = AgencySalesContract
    static func enabled(config: Data?, groupEnabled: Bool) -> Bool {
        struct Flag: Decodable { let agency_logistics_enabled: Bool }
        guard groupEnabled, let config, let policy = try? JSONDecoder().decode(Flag.self, from: config) else { return false }
        return policy.agency_logistics_enabled
    }
    enum Service: String, Codable, CaseIterable, Identifiable {
        case flights, hotels, visa, transfer, guide, esim, train, insurance, meals, care, payments
        var id: String { rawValue }
        var title: String {
            switch self {
            case .flights: return "Перелёт"
            case .hotels: return "Отели"
            case .visa: return "Виза"
            case .transfer: return "Транспорт"
            case .guide: return "Сопровождение"
            case .esim: return "eSIM"
            case .train: return "Поезд"
            case .insurance: return "Страхование"
            case .meals: return "Питание"
            case .care: return "Care"
            case .payments: return "Платёжное задание"
            }
        }
        var providerIDs: Set<String> {
            switch self {
            case .flights: return ["flight_fixture", "flight_alt"]
            case .hotels: return ["nuitee_fixture"]
            case .visa: return ["visa_fixture"]
            case .transfer: return ["transfer_fixture"]
            case .guide: return ["guide_fixture"]
            case .esim: return ["esim_fixture"]
            case .train: return ["train_fixture"]
            case .insurance: return ["insurance_fixture"]
            case .meals: return ["meals_fixture"]
            case .care: return ["care_fixture"]
            case .payments: return ["payments_fixture"]
            }
        }
    }
    enum JobState: String, Codable {
        case ready, leased, ok, failed, expired, review
        var title: String {
            switch self {
            case .ready: return "В очереди"
            case .leased: return "Обрабатывается"
            case .ok: return "Задание выполнено"
            case .failed: return "Ошибка"
            case .expired: return "Срок истёк"
            case .review: return "Требует проверки"
            }
        }
    }
    struct Job: Decodable, Identifiable, Equatable {
        let service: Service
        let provider: String
        let state: JobState
        let attempt: Int
        let valid_until: Int?
        var id: Service { service }
        var valid: Bool {
            service.providerIDs.contains(provider) && (0...4).contains(attempt) &&
                (valid_until.map { Sales.time($0) && $0 > 0 } ?? true)
        }
    }
    struct Reply: Decodable {
        let ok: Bool
        let environment: String
        let data: [Job]
        var valid: Bool {
            ok && environment == "sandbox" && data.count <= Service.allCases.count &&
                Sales.unique(data) && data.allSatisfy(\.valid)
        }
    }
    /// Projection has no revision/asOf. Do not merge into Group readiness.
    struct ProviderRead: Equatable {
        let organizationID, groupID, bookingID: String
        let groupRevision: Int
        let jobs: [Job]
        let receivedAt: Date
        func matches(_ snapshot: AgencyGroupContract.Snapshot) -> Bool {
            organizationID == snapshot.organizationID && groupID == snapshot.group.id &&
                groupRevision == snapshot.revision && snapshot.booking(bookingID)?.status.occupies == true
        }
    }
}
