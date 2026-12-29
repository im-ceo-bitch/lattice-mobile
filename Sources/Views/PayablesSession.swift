import Foundation
import Observation

/// A single visit owns a single snapshot. Commands are never resubmitted as a
/// side effect of switching tabs, scene transitions or returning to a screen.
@MainActor @Observable
final class PayablesSession {
    typealias Exchange = @MainActor (Data?) async throws -> Payables
    private let exchange: Exchange
    private let org: String
    private let uid: String
    private let lease: @MainActor () -> Bool
    private var epoch = UUID()
    private var revision = 0
    private var pending: (id: String, revision: Int, bytes: Data)?
    private(set) var data: Payables?
    private(set) var busy = false
    private(set) var denied = false
    private(set) var stale = false
    private(set) var message: String?
    private(set) var mutation = 0
    private(set) var feedback = 0

    init(org: String, uid: String, valid: @escaping @MainActor () -> Bool,
         exchange: @escaping Exchange) {
        self.org = org
        self.uid = uid
        self.lease = valid
        self.exchange = exchange
    }

    convenience init(client: KeplerOrganizations, org: KeplerOrganizations.Organization,
                     valid: @escaping @MainActor () -> Bool) {
        self.init(org: org.id, uid: client.uid,
                  valid: { org.role == .owner && org.showsFinance && valid() }) { bytes in
            try await client.payables(org, body: bytes)
        }
    }

    var current: Bool { !denied && lease() }
    var ready: Bool { current && data != nil && pending == nil && !busy && !stale }
    var retryID: String? { current && !busy ? pending?.id : nil }

    func clear(background: Bool = false) {
        epoch = UUID()
        message = nil
        busy = false
        stale = false
        data = nil
        if !background || !current { pending = nil }
    }

    @discardableResult func load(force: Bool = false) async -> Bool {
        guard current, !busy, !Task.isCancelled, force || data == nil else { return false }
        return await perform(nil)
    }

    @discardableResult func submit(_ draft: Payables.Draft, revision: Int) async -> Bool {
        guard ready, !Task.isCancelled, let data, revision == data.revision, let command = data.command(draft),
              let bytes = try? JSONEncoder().encode(command) else { return false }
        pending = (command.id, revision, bytes)
        return await perform(bytes)
    }

    @discardableResult func retry() async -> Bool {
        guard retryID != nil, let pending, !Task.isCancelled else { return false }
        return await perform(pending.bytes)
    }

    private func live(_ key: UUID) -> Bool {
        guard key == epoch else { return false }
        guard current else { clear(); return false }
        return true
    }

    private func perform(_ bytes: Data?) async -> Bool {
        let key = epoch
        busy = true
        defer { if key == epoch { busy = false } }
        do {
            let next = try await exchange(bytes)
            guard live(key), !Task.isCancelled || bytes != nil else { return false }
            guard next.valid(org: org, uid: uid), next.revision >= revision else {
                stale = true
                data = nil
                message = "Проверка полученных сумм не пройдена. Обновите расчёты."
                return false
            }
            if bytes != nil {
                if let operation = pending?.id, next.payments.contains(where: {
                    ($0.id == operation && $0.status == .paid) ||
                    $0.refunds.contains { $0.id == operation && $0.status == .received }
                }) { feedback += 1 }
                mutation += 1
                pending = nil
                message = nil
            } else if let previous = pending, next.revision != previous.revision {
                pending = nil
                mutation += 1
                message = "Расчёты изменились. Сверьте операцию № " + previous.id + " в журнале."
            } else {
                message = pending == nil ? nil : Self.uncertain
            }
            data = next
            revision = next.revision
            stale = false
            return true
        } catch {
            guard live(key), !Task.isCancelled || bytes != nil else { return false }
            let rejected = error as? AgencySalesContract.Rejected
            let status = rejected?.status ?? 0
            let fault = error as? KeplerOrganizations.Fault
            if [401,403,404].contains(status) || fault == .login || fault == .denied {
                clear()
                denied = true
            } else if [400,409,413,422].contains(status) || fault == .conflict || fault == .invalid {
                if bytes != nil { pending = nil }
                stale = true
                switch rejected?.code {
                case "PAYOUT_EVIDENCE_MISMATCH":
                    message = "Данные выписки не совпадают. Проверьте документ в Payments до повторной сверки."
                case "PAYOUT_NOT_CONFIGURED":
                    message = "Для этого поставщика тестовый канал недоступен. Проверьте настройки в Payments."
                case "PAYOUT_CHECK_REQUIRED":
                    message = "Резерв ещё не подтверждён. Проверьте статус в Payments. Не повторяйте перевод."
                case "PAYABLE_FUNDS_UNAVAILABLE", "PAYABLE_ALLOCATION_EXCEEDED":
                    message = "Доступный остаток изменился. Обновите расчёты и распределите сумму заново."
                case "PAYOUT_FEE_CHANGED":
                    message = "Комиссия изменилась. Проверьте новую сумму перед подтверждением."
                case "PAYABLE_ORDER_UNAVAILABLE":
                    message = "Заказ изменился. Сверьте статус заказа и данные поставщика."
                default:
                    message = "Операция отклонена. Обновите данные и сверьте остатки, реквизиты и номер документа."
                }
            } else {
                stale = true
                message = pending == nil ? "Не удалось обновить расчёты. Проверьте соединение." : Self.uncertain
            }
            return false
        }
    }

    private static let uncertain = "Нет подтверждения. Сверьте журнал или повторите тот же запрос с прежним номером операции."
}
