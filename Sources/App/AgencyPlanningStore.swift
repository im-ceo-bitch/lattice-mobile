import Foundation
import SwiftUI

/// A single personal access lease and a single selected organization. This
/// store has no disk cache, staff auth, or optimistic inventory mutations.
@MainActor
final class AgencyPlanningStore: ObservableObject {
    typealias API = KeplerOrganizations
    enum Status: Equatable { case idle, loading, ready, refreshRequired, denied, closed }
    enum Problem: LocalizedError, Equatable {
        case scopeEnded, stale, invalid, limit, productChanged, refreshRequired
        var errorDescription: String? {
            switch self {
            case .scopeEnded: return "Доступ к организации закрыт. Войдите снова."
            case .stale: return "Версия плана изменилась. Проверьте данные на сервере."
            case .invalid: return "Проверьте название, поля и допустимые размеры черновика."
            case .limit: return "Достигнут предел черновиков организации."
            case .productChanged: return "Нужна актуальная заполненная версия продукта."
            case .refreshRequired: return "Сначала обновите данные с сервера."
            }
        }
    }

    struct Receipt {
        let record: AgencyPlanningRecord
        let validation: BusinessServerDepartureValidation?
    }
    private struct CheckedDeparture {
        let plan: BusinessDeparturePlan
        let result: BusinessServerDepartureValidation
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var products: [BusinessTourPlan] = []
    @Published private(set) var departures: [BusinessDeparturePlan] = []
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    private var validations: [UUID: CheckedDeparture] = [:]

    let organization: API.Organization
    let sessionID: UUID
    let expiresAt: Date
    let client: API
    private let valid: @MainActor () -> Bool
    private var ticket = UUID()
    private var closed = false
    private let onSnapshot: @MainActor ([BusinessTourPlan], [BusinessDeparturePlan]) -> Void
    private let onMutationStarted: @MainActor () -> Void

    init(client: API, organization: API.Organization, expiresAt: Date,
         valid: @escaping @MainActor () -> Bool,
         onSnapshot: @escaping @MainActor ([BusinessTourPlan], [BusinessDeparturePlan]) -> Void = { _, _ in },
         onMutationStarted: @escaping @MainActor () -> Void = {}) {
        self.client = client; self.organization = organization
        self.sessionID = client.sessionID; self.expiresAt = expiresAt; self.valid = valid
        self.onSnapshot = onSnapshot; self.onMutationStarted = onMutationStarted
    }

    var scopeIsCurrent: Bool {
        !closed && expiresAt > Date() && valid() && client.sessionID == sessionID &&
            organization.canBook && AgencyPlanningContract.canEdit(role: organization.role.rawValue, legal: organization.legal)
    }
    var canWrite: Bool { scopeIsCurrent && status == .ready && !busy }
    var hasRoom: Bool { products.count + departures.count < AgencyPlanningContract.maximumRecords }
    var eligibleProducts: [BusinessTourPlan] { products.filter(AgencyPlanningContract.canStartDeparture) }

    func record(_ id: String) -> AgencyPlanningRecord? {
        if let product = products.first(where: { AgencyPlanningRecord.product($0).id == id }) { return .product(product) }
        if let departure = departures.first(where: { AgencyPlanningRecord.departure($0).id == id }) { return .departure(departure) }
        return nil
    }
    func validation(for plan: BusinessDeparturePlan) -> BusinessServerDepartureValidation? {
        guard scopeIsCurrent, let cached = validations[plan.id], cached.plan == plan else { return nil }
        return cached.result
    }

    func close() {
        closed = true; ticket = UUID(); busy = false; status = .closed; notice = nil
        products = []; departures = []; validations = [:]
    }

    private func check(_ expected: UUID) throws {
        try Task.checkCancellation()
        guard scopeIsCurrent, ticket == expected else { throw Problem.scopeEnded }
    }

    func refresh(policy: AgencyReadPolicy = .reload) async throws {
        guard scopeIsCurrent else { close(); throw Problem.scopeEnded }
        guard !busy else { throw Problem.refreshRequired }
        let key = ticket
        busy = true; if status != .ready { status = .loading }; notice = nil
        defer { if ticket == key { busy = false } }
        do {
            try check(key)
            let result = try await client.remotePlans(in: organization, policy: policy)
            try check(key)
            let nextProducts = result.products.sorted { $0.updatedAt > $1.updatedAt }
            let nextDepartures = result.departures.sorted { $0.startDate < $1.startDate }
            if products != nextProducts { products = nextProducts }
            if departures != nextDepartures { departures = nextDepartures }
            let currentDepartures = departures
            validations = validations.filter { id, value in currentDepartures.contains { $0.id == id && $0 == value.plan } }
            status = .ready
            onSnapshot(products, departures)
        } catch {
            if ticket == key {
                if !scopeIsCurrent { close() }
                else { fail(error) }
            }
            throw error
        }
    }

    func save(_ submitted: AgencyPlanningRecord, original: AgencyPlanningRecord) async throws -> Receipt {
        guard scopeIsCurrent else { close(); throw Problem.scopeEnded }
        guard canWrite else { throw Problem.refreshRequired }
        guard AgencyPlanningContract.validForWrite(submitted), submitted.id == original.id,
              submitted.revision == original.revision else { throw Problem.invalid }

        let current = record(submitted.id)
        if submitted.revision == 0 {
            guard current == nil else { throw Problem.stale }
            guard hasRoom else { throw Problem.limit }
        } else {
            guard current == original else { throw Problem.stale }
        }
        if case .departure(let departure) = submitted {
            let historical: Bool
            if case .departure(let previous)? = current { historical = previous.product == departure.product }
            else { historical = false }
            // Only an unchanged historical snapshot may differ from the current
            // product. New departures and explicit adoption need the ready one.
            if !historical {
                guard eligibleProducts.contains(departure.product) else { throw Problem.productChanged }
            }
        }

        let key = ticket
        busy = true; notice = nil
        defer { if ticket == key { busy = false } }
        do {
            try check(key)
            onMutationStarted()
            let result: Receipt
            switch submitted {
            case .product(let product):
                let saved = try await client.saveProductPlan(product, in: organization)
                result = Receipt(record: .product(saved), validation: nil)
            case .departure(let departure):
                let saved = try await client.saveDeparturePlan(departure, in: organization)
                result = Receipt(record: .departure(saved.plan), validation: saved.validation)
            }
            try check(key)

            // Commit only the server's canonical response. No local revision
            // bump, availability, booking or payment update.
            var nextProducts = products
            var nextDepartures = departures
            switch result.record {
            case .product(let product):
                nextProducts.removeAll { $0.id == product.id }; nextProducts.append(product)
            case .departure(let departure):
                nextDepartures.removeAll { $0.id == departure.id }; nextDepartures.append(departure)
            }
            guard AgencyPlanningContract.validSnapshot(products: nextProducts, departures: nextDepartures) else {
                throw API.Fault.unavailable
            }
            let sortedProducts = nextProducts.sorted { $0.updatedAt > $1.updatedAt }
            let sortedDepartures = nextDepartures.sorted { $0.startDate < $1.startDate }
            if products != sortedProducts { products = sortedProducts }
            if departures != sortedDepartures { departures = sortedDepartures }
            if case .departure(let departure) = result.record, let validation = result.validation {
                validations[departure.id] = CheckedDeparture(plan: departure, result: validation)
            }
            status = .ready
            onSnapshot(products, departures)
            return result
        } catch {
            if ticket == key {
                if !scopeIsCurrent { close() }
                else { fail(error) }
            }
            throw error
        }
    }

    /// A lost HTTP response is not proof that the server did not commit. A
    /// fresh server read is required before allowing another explicit action.
    func reconcile(original: AgencyPlanningRecord, submitted: AgencyPlanningRecord) async throws
        -> AgencyPlanningContract.Reconciliation {
        try await refresh()
        guard scopeIsCurrent else { throw Problem.scopeEnded }
        return AgencyPlanningContract.reconcile(original: original, submitted: submitted, latest: record(submitted.id))
    }

    private func fail(_ error: Error) {
        products = []; departures = []; validations = [:]
        switch error as? API.Fault {
        case .denied, .login:
            status = .denied
        default:
            status = .refreshRequired
        }
        notice = Self.message(error)
    }

    static func message(_ error: Error) -> String {
        if let problem = error as? Problem { return problem.localizedDescription }
        switch error as? API.Fault {
        case .login: return "Личный доступ истёк. Войдите заново."
        case .denied: return "Организация недоступна для этой роли."
        case .conflict: return "Сервер отклонил версию, связанную запись или предел хранилища. Обновите план."
        case .invalid: return "Сервер не принял формат плана. Проверьте данные."
        case .limited: return "Лимит запросов. Подождите перед новой попыткой."
        default: return "Сервер не подтвердил результат. Проверьте последнюю версию перед повтором."
        }
    }
}
