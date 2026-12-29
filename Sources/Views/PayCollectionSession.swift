import Foundation
import Observation

/// One booking on one authenticated device. GET reads the local projection.
/// Checking Payments or posting a command is always an explicit separate action.
@MainActor @Observable
final class PayCollectionSession {
    typealias Exchange = @MainActor (Data?) async throws -> PayCollection
    private let org: String
    private let uid: String
    private let sale: String
    private let owner: Bool
    private let lease: @MainActor () -> Bool
    private let exchange: Exchange
    private var epoch = UUID()
    private var sample = ContinuousClock.now
    private var revision = 0
    private var pending: (command: PayCollection.Command, bytes: Data)?
    private(set) var snapshot: PayCollection?
    private(set) var busy = false
    private(set) var denied = false
    private(set) var stale = false
    private(set) var message: String?
    private(set) var receipt = 0
    private(set) var settlement = 0

    init(org: String, uid: String, sale: String, owner: Bool, valid: @escaping @MainActor () -> Bool,
         exchange: @escaping Exchange) {
        self.org = org
        self.uid = uid
        self.sale = sale
        self.owner = owner
        self.lease = valid
        self.exchange = exchange
    }

    convenience init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, saleID: String,
                     valid: @escaping @MainActor () -> Bool) {
        self.init(org: org.id, uid: client.uid, sale: saleID, owner: org.role == .owner, valid: valid) {
            try await client.collection(org, saleID: saleID, body: $0)
        }
    }

    var current: Bool { !denied && lease() }
    var ready: Bool { current && snapshot != nil && !busy && !stale && pending == nil }
    var retryAction: PayCollection.Action? { current && !busy && !stale ? pending?.command.action : nil }

    /// Anchor to the start of the request, so a slow response never extends
    /// a QR lifetime. ContinuousClock includes time spent asleep.
    func serverNow() -> Int {
        (snapshot?.now ?? 0) + max(0, Int(sample.duration(to: .now).components.seconds))
    }

    func clear(background: Bool = false) {
        epoch = UUID()
        busy = false
        stale = false
        message = nil
        snapshot = nil
        if !background || !current { pending = nil }
    }

    @discardableResult func load(force: Bool = false) async -> Bool {
        guard current, !busy, !Task.isCancelled, force || snapshot == nil else { return false }
        return await perform(nil)
    }

    @discardableResult func submit(_ command: PayCollection.Command) async -> Bool {
        guard ready, !Task.isCancelled, let snapshot, snapshot.revision == command.revision,
              let expected = snapshot.command(command.action, statement: command.statementID ?? ""),
              command.statementID == expected.statementID, command.amountMinor == expected.amountMinor,
              let bytes = try? JSONEncoder().encode(command) else { return false }
        pending = (command, bytes)
        return await perform(bytes)
    }

    @discardableResult func retry() async -> Bool {
        guard retryAction != nil, let pending, !Task.isCancelled else { return false }
        return await perform(pending.bytes)
    }

    private func live(_ key: UUID) -> Bool {
        guard key == epoch else { return false }
        guard current else { clear(); return false }
        return true
    }

    private func perform(_ body: Data?) async -> Bool {
        let key = epoch
        let start = ContinuousClock.now
        busy = true
        defer { if key == epoch { busy = false } }
        do {
            let next = try await exchange(body)
            guard live(key), !Task.isCancelled || body != nil else { return false }
            guard next.valid(org: org, actor: uid, sale: sale, isOwner: owner),
                  next.revision >= revision else {
                snapshot = nil
                stale = true
                message = "Не удалось сверить ответ с бронью. Обновите данные."
                return false
            }
            if body != nil {
                if next.issue == nil, next.item?.status == .settled,
                   (next.item?.netMinor ?? 0) > (snapshot?.item?.netMinor ?? 0) {
                    settlement += 1
                }
                receipt += 1
                pending = nil
            } else if let old = pending?.command,
                      old.revision != next.revision || !next.allowed.contains(old.action) ||
                        (old.action == .create && old.amountMinor != next.dueMinor) {
                // The server has advanced, or the cash balance changed. No
                // resending a stale command against a new balance.
                pending = nil
            }
            sample = start
            revision = next.revision
            snapshot = next
            stale = false
            message = pending == nil ? nil : Self.uncertain
            return true
        } catch {
            guard live(key), !Task.isCancelled || body != nil else { return false }
            failure(error)
            return false
        }
    }

    private static let uncertain = "Ответ не получен. Повтор использует тот же номер операции. До проверки не принимайте сумму повторно."

    private func failure(_ error: Error) {
        let rejected = error as? AgencySalesContract.Rejected
        let status = rejected?.status
        let fault = error as? KeplerOrganizations.Fault
        if fault == .denied || fault == .login || status == 401 || status == 403 || status == 404 {
            clear()
            denied = true
        } else if fault == .conflict || status == 409 {
            pending = nil
            stale = true
            switch rejected?.code {
            case "APPROVED_QUOTE_REQUIRED":
                message = "Для этого выезда нужна утверждённая разбивка стоимости в Payments."
            case "PAYMENT_AMOUNT_UNSUPPORTED":
                message = "Остаток выходит за пределы суммы для тестового платёжного канала."
            case "PAYMENT_BALANCE_CHANGED":
                message = "Остаток по брони изменился. Сверьте новую сумму."
            case "PAYMENT_CHECK_REQUIRED", "PAYMENT_EVIDENCE_MISMATCH":
                message = "Сверьте подтверждения платежей в кассе и в Payments."
            default:
                message = "Условия оплаты изменились. Сверьте состояние брони перед продолжением."
            }
        } else if fault == .invalid || status == 400 || status == 413 || status == 422 {
            pending = nil
            stale = true
            message = "Операция отклонена. Проверьте сумму и данные платежа."
        } else if fault == .limited || status == 429 {
            stale = true
            message = "Слишком много запросов. Обновите данные через минуту."
        } else if pending != nil && snapshot != nil {
            message = Self.uncertain
        } else {
            stale = true
            message = "Не удалось получить данные. Проверьте связь и повторите."
        }
    }
}
