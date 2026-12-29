import Foundation
import Observation

/// One screen and lease. Reads are explicit, writes are never retried implicitly.
@Observable @MainActor
final class AgencyWorkSession<Value: Equatable> {
    private(set) var value: Value?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var needsReload = false
    private(set) var denied = false
    private var generation = UUID()

    func clear() {
        generation = UUID()
        value = nil
        message = nil
        busy = false
        needsReload = false
        denied = false
    }

    @discardableResult
    func run(writing: Bool = false, valid: @MainActor () -> Bool,
             request: @MainActor () async throws -> Value) async -> Bool {
        guard !busy, !denied, !(writing && needsReload), valid(), !Task.isCancelled else { return false }
        let token = generation
        busy = true
        defer { if token == generation { busy = false } }
        do {
            let next = try await request()
            guard token == generation, valid(), !Task.isCancelled else {
                if token == generation { clear() }
                return false
            }
            if value != next { value = next }
            message = nil
            needsReload = false
            return true
        } catch {
            guard token == generation else { return false }
            guard valid() else { clear(); return false }
            let rejected = error as? AgencySalesContract.Rejected
            if error is CancellationError && !writing { return false }
            if case KeplerOrganizations.Fault.login = error { deny() }
            else if case KeplerOrganizations.Fault.denied = error { deny() }
            else if let rejected {
                switch rejected.status {
                case 403, 404: deny()
                case 409:
                    needsReload = true
                    switch rejected.code {
                    case "RATE_CHANGED": message = "Условия договора изменились. Обновите данные и выберите тариф заново."
                    case "MEMBER_CHANGED", "ASSIGNMENT_CHANGED": message = "Состав команды изменился. Обновите назначения."
                    case "PLAN_INCOMPLETE": message = "Откройте выезд в разделе «Пакеты». Проверьте даты поездки и количество мест."
                    case "DIRECTORY_LIMIT": message = "Слишком много записей. Проверьте состав команды и действующие договоры."
                    default: message = "Есть более новая версия. Обновите данные перед сохранением."
                    }
                case 413: message = "План слишком большой. Сократите названия или число задач."
                case 429: message = "Слишком много запросов. Повторите чуть позже."
                default: message = "Проверьте даты, группы и назначения в плане."
                }
            } else if writing {
                needsReload = true
                message = "Не удалось подтвердить запись. Обновите данные, чтобы проверить результат."
            } else {
                message = "Не удалось загрузить данные. Проверьте подключение и повторите."
            }
            return false
        }
    }

    private func deny() {
        value = nil
        denied = true
        message = "Доступ к этим данным закрыт."
    }
}

extension AgencyWorkSession where Value == AgencyDepartureWork.Index {
    func replaceSummary(id: String, value next: AgencyDepartureWork.Summary?) {
        guard let current = value, let index = current.items.firstIndex(where: { $0.id == id }),
              current.items[index] != next else { return }
        var items = current.items
        if let next { items[index] = next } else { items.remove(at: index) }
        value = Value(ok: true, canManage: current.canManage, items: items)
    }
}
