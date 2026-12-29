import Foundation
import Observation

@MainActor @Observable
final class GroupFulfillmentSession {
    typealias Snapshot = GroupFulfillment
    typealias Exchange = @MainActor (Data?) async throws -> Snapshot

    private let org, uid, departure: String
    private let lease: @MainActor () -> Bool
    private let exchange: Exchange
    private var epoch = UUID()
    private var sample = ContinuousClock.now
    private var pending: (id: String, bytes: Data)?
    private(set) var snapshot: Snapshot?
    private(set) var busy = false
    private(set) var denied = false
    private(set) var message: String?
    private(set) var feedback = 0
    var current: Bool { !denied && lease() }
    var ready: Bool { current && !busy && message == nil && snapshot != nil && pending == nil }
    var retryID: String? { current && !busy ? pending?.id : nil }
    var serverNow: Int { (snapshot?.now ?? 0) + max(0, Int(sample.duration(to: .now).components.seconds)) }

    init(org: String, uid: String, departure: String, valid: @escaping @MainActor () -> Bool,
         exchange: @escaping Exchange) {
        self.org = org
        self.uid = uid
        self.departure = departure
        self.lease = valid
        self.exchange = exchange
    }

    convenience init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, departure: String,
                     valid: @escaping @MainActor () -> Bool) {
        self.init(org: org.id, uid: client.uid, departure: departure,
                  valid: { org.role == .owner && org.managesDepartureWork && org.showsFinance && valid() }) { bytes in
            try await client.fulfillment(org, departure: departure, body: bytes)
        }
    }

    func clear() {
        epoch = UUID()
        busy = false
        message = nil
        snapshot = nil
        pending = nil
    }

    @discardableResult
    func load(force: Bool = false) async -> Bool {
        guard current, !busy, !Task.isCancelled else { return false }
        guard force || (snapshot == nil && message == nil) else { return ready }
        return await request(nil)
    }

    @discardableResult
    func submit(_ change: Snapshot.Command) async -> Bool {
        guard ready, let snapshot, !Task.isCancelled else { return false }
        guard change.valid(for: snapshot, now: serverNow), let bytes = try? JSONEncoder().encode(change) else {
            message = "Срок предложения или условия изменились. Обновите данные перед подтверждением."
            return false
        }
        pending = (change.id, bytes)
        return await request(bytes)
    }

    @discardableResult
    func retry() async -> Bool {
        guard retryID != nil, let pending, !Task.isCancelled else { return false }
        return await request(pending.bytes)
    }

    private func receive(_ key: UUID) -> Bool {
        guard key == epoch else { return false }
        guard current else { clear(); return false }
        return true
    }

    private func request(_ bytes: Data?) async -> Bool {
        let key = epoch
        busy = true
        defer { if epoch == key { busy = false } }
        do {
            let response = try await exchange(bytes)
            guard receive(key), !Task.isCancelled || bytes != nil else { return false }
            guard response.valid(org: org, uid: uid, departure: departure) else {
                snapshot = nil
                message = "Не удалось проверить выезд и суммы. Обновите данные."
                return false
            }
            sample = .now
            if response != snapshot { snapshot = response }
            if bytes != nil { feedback += 1 }
            pending = nil
            message = nil
            return true
        } catch {
            guard receive(key), !Task.isCancelled || bytes != nil else { return false }
            let rejection = error as? AgencySalesContract.Rejected
            let fault = error as? KeplerOrganizations.Fault
            let status = rejection?.status ?? 0
            if [401,403,404].contains(status) || fault == .login || fault == .denied {
                clear()
                denied = true
                return false
            }
            if [400,409,413,422].contains(status) || fault == .invalid || fault == .conflict {
                pending = nil
                switch rejection?.code {
                case "FULFILLMENT_MODE":
                    snapshot = nil
                    message = "План изменился. Вернитесь к выезду и проверьте способ оформления."
                case "FULFILLMENT_LIMIT":
                    message = "Сверьте бюджет и лимит выезда перед отправкой."
                case "FULFILLMENT_BLOCKED":
                    message = "Обновите данные, затем проверьте сроки и средства по каждому заказу."
                default:
                    message = "Условия изменились. Обновите данные и подтвердите решение заново."
                }
            } else {
                message = pending == nil ? "Не удалось загрузить оформление. Проверьте подключение." :
                    "Нет ответа. Сверьте заказы или повторите тот же запрос. Новый заказ создавать не нужно."
            }
            return false
        }
    }
}
