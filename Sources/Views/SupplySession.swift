import Foundation
import Observation

/// One lease per screen. An unknown write outcome blocks new changes until the
/// original command is retried verbatim or a fresh snapshot is obtained.
@MainActor @Observable
final class SupplySession<Snapshot, Command> {
    typealias Request = @MainActor (Command?) async throws -> Snapshot
    typealias Validate = @MainActor (Snapshot, Command?) -> Bool
    private let lease: @MainActor () -> Bool
    private let request: Request
    private let validate: Validate
    private var epoch = UUID()
    private var pending: Command?
    private(set) var snapshot: Snapshot?
    private(set) var busy = false
    private(set) var denied = false
    private(set) var needsReload = false
    private(set) var message: String?
    private(set) var feedback = 0

    var current: Bool { !denied && lease() }
    var ready: Bool { current && !busy && !needsReload && pending == nil && snapshot != nil }
    var retryable: Bool { current && !busy && pending != nil }

    init(valid: @escaping @MainActor () -> Bool, validate: @escaping Validate, request: @escaping Request) {
        self.lease = valid
        self.validate = validate
        self.request = request
    }

    func clear() {
        epoch = UUID()
        pending = nil
        busy = false
        needsReload = false
        snapshot = nil
        if !denied { message = nil }
    }

    @discardableResult
    func load(force: Bool = false) async -> Bool {
        guard current, !busy, !Task.isCancelled else { return false }
        if !force && (snapshot != nil || message != nil) { return ready }
        return await perform(nil)
    }

    @discardableResult
    func submit(_ command: Command) async -> Bool {
        guard ready, !Task.isCancelled else { return false }
        pending = command
        return await perform(command)
    }

    @discardableResult
    func retry() async -> Bool {
        guard retryable, !Task.isCancelled, let pending else { return false }
        return await perform(pending)
    }

    private func live(_ token: UUID) -> Bool {
        guard token == epoch else { return false }
        guard current else { clear(); return false }
        return true
    }

    private func perform(_ command: Command?) async -> Bool {
        let token = epoch
        busy = true
        defer { if token == epoch { busy = false } }
        do {
            let next = try await request(command)
            guard live(token), !Task.isCancelled || command != nil else { return false }
            guard validate(next, command) else {
                clear()
                needsReload = true
                message = "Не удалось сверить данные с ответом сервера. Обновите страницу."
                return false
            }
            snapshot = next
            message = nil
            needsReload = false
            pending = nil
            if command != nil { feedback += 1 }
            return true
        } catch {
            guard live(token), !Task.isCancelled || command != nil else { return false }
            reject(error, writing: command != nil)
            return false
        }
    }

    func reject(_ error: Error, writing: Bool = false) {
        let rejected = error as? AgencySalesContract.Rejected
        let status = rejected?.status
        let fault = error as? KeplerOrganizations.Fault
        if status == 401 || status == 403 || status == 404 || fault == .login || fault == .denied {
            clear()
            denied = true
            message = "Доступ к данным закрыт."
        } else if status == 409 && rejected?.code == "SUPPLY_PILOT_REQUIRED" {
            if writing { pending = nil }
            message = "Заказы у этого поставщика пока недоступны для выбранной услуги и выезда. Обратитесь к владельцу компании."
        } else if status == 409 || fault == .conflict {
            if writing { pending = nil }
            needsReload = true
            message = "Условия или остаток мест изменились. Обновите данные и проверьте заказ."
        } else if status == 400 || status == 413 || status == 422 || fault == .invalid {
            if writing { pending = nil }
            message = "Проверьте даты, количество мест и условия."
        } else if status == 429 || fault == .limited {
            if writing { pending = nil }
            message = "Слишком много запросов. Попробуйте чуть позже."
        } else if pending != nil {
            message = "Нет подтверждения от сервера. Повторите эту операцию или обновите список заказов."
        } else {
            needsReload = true
            message = "Не удалось загрузить данные. Проверьте подключение и повторите."
        }
    }
}

/// Both desks consume the same receipts. Read a single order in place, without
/// invalidating the list or replacing the selection during a page transition.
@MainActor @Observable
final class SupplyOrders {
    typealias D = SupplyDesk
    typealias Read = @MainActor (Int) async throws -> D.Desk
    typealias Exchange = @MainActor (_ orderID: String?, _ bytes: Data?) async throws -> D.Receipt

    let org: String
    let owner: Bool
    private let actor: String
    private let lease: @MainActor () -> Bool
    private let read: Read
    private let exchange: Exchange
    private var pending: Write?
    private var page = 0
    private var epoch = UUID()
    private var clock = 0
    private var sample = ContinuousClock.now
    private(set) var verified = false
    private(set) var orders: [D.Order] = []
    private(set) var busy = false
    private(set) var denied = false
    private(set) var message: String?
    private(set) var more = false
    private(set) var needsReload = false
    private(set) var feedback = 0

    var loaded: Bool { page > 0 }
    var current: Bool { !denied && lease() }
    var authorized: Bool { current }
    var ready: Bool { current && loaded && !busy && !needsReload && pending == nil }
    var retryable: Bool { current && !busy && pending != nil }
    var retryID: String? { pending?.id }

    private struct Write {
        let id, action: String
        let revision: Int
        let spec: D.Spec
        let bytes: Data
        var creating: Bool { revision == 0 }
    }

    convenience init(client: KeplerOrganizations, org: KeplerOrganizations.Organization,
                     valid: @escaping @MainActor () -> Bool) {
        self.init(org: org.id, actor: client.uid, owner: org.role == .owner,
                  valid: { org.managesDepartureWork && valid() }, read: { page in
            let path = page == 0 ? ["supply"] : ["supply", "page", String(page)]
            return try await client.masterRequest("GET", org: org, path: path)
        }, exchange: { orderID, body in
            let path = orderID.map { ["supply", $0] } ?? ["supply"]
            return try await client.masterRequest(body == nil ? "GET" : "POST", org: org, path: path, body: body)
        })
    }

    init(org: String, actor: String, owner: Bool, valid: @escaping @MainActor () -> Bool,
         read: @escaping Read, exchange: @escaping Exchange) {
        self.org = org
        self.actor = actor
        self.owner = owner
        self.lease = valid
        self.read = read
        self.exchange = exchange
    }

    func clear() {
        epoch = UUID()
        pending = nil
        page = 0
        clock = 0
        busy = false
        needsReload = false
        verified = false
        orders = []
        more = false
        if !denied { message = nil }
    }

    func serverNow() -> Int {
        clock == 0 ? 0 : clock + max(0, Int(sample.duration(to: .now).components.seconds))
    }

    private func sync(_ seconds: Int) {
        clock = max(serverNow(), seconds)
        sample = .now
    }

    private func live(_ token: UUID) -> Bool {
        guard token == epoch else { return false }
        guard current else { clear(); return false }
        return true
    }

    @discardableResult
    func load(force: Bool = false) async -> Bool {
        guard current, !busy, !Task.isCancelled else { return false }
        if !force && (loaded || message != nil) { return ready }
        return await fetch(page: 0)
    }

    @discardableResult
    func loadMore() async -> Bool {
        guard ready, more, !Task.isCancelled else { return false }
        return await fetch(page: page)
    }

    private func fetch(page requested: Int) async -> Bool {
        let token = epoch
        busy = true
        defer { if token == epoch { busy = false } }
        do {
            let result = try await read(requested)
            guard live(token), !Task.isCancelled else { return false }
            guard result.valid(org: org, actor: actor, owner: owner) else { return untrusted() }
            let existing = Dictionary(uniqueKeysWithValues: orders.map { ($0.id, $0.revision) })
            if result.items.contains(where: { $0.revision < (existing[$0.id] ?? 0) }) { return conflict() }
            if requested == 0 {
                orders = result.items
            } else {
                let fresh = Dictionary(uniqueKeysWithValues: result.items.map { ($0.id, $0) })
                orders = orders.map { fresh[$0.id] ?? $0 } + result.items.filter { existing[$0.id] == nil }
            }
            sync(result.now)
            verified = result.verified
            page = requested + 1
            more = result.more
            needsReload = false
            message = nil
            pending = nil
            return true
        } catch {
            guard live(token), !Task.isCancelled else { return false }
            reject(error, writing: false)
            return false
        }
    }

    @discardableResult
    func refresh(orderID: String) async -> Bool {
        guard current, !busy, !Task.isCancelled, D.uuid(orderID), retryID == nil || retryID == orderID else { return false }
        return await perform(orderID: orderID, command: nil)
    }

    @discardableResult
    func create(_ command: D.Create) async -> Bool {
        guard ready, !Task.isCancelled, D.uuid(command.id), command.spec.valid, !command.token.isEmpty,
              ["hold","request","record"].contains(command.action),
              !orders.contains(where: { $0.id == command.id }),
              let bytes = try? JSONEncoder().encode(command) else { return false }
        let write = Write(id: command.id, action: command.action, revision: 0, spec: command.spec, bytes: bytes)
        return await perform(orderID: write.id, command: write)
    }

    @discardableResult
    func change(order: D.Order, command: D.Change) async -> Bool {
        guard ready, !Task.isCancelled, D.uuid(command.id) else { return false }
        guard order.revision == command.revision, orders.first(where: { $0.id == order.id }) == order,
              let bytes = try? JSONEncoder().encode(command) else { return conflict() }
        let write = Write(id: order.id, action: command.action, revision: order.revision, spec: order.spec, bytes: bytes)
        return await perform(orderID: order.id, command: write)
    }

    @discardableResult
    func retry() async -> Bool {
        guard retryable, let pending, !Task.isCancelled else { return false }
        return await perform(orderID: pending.id, command: pending)
    }

    private func perform(orderID: String, command: Write?) async -> Bool {
        let token = epoch
        busy = true
        if let command { pending = command }
        defer { if token == epoch { busy = false } }
        do {
            let result = try await exchange(command?.creating == true ? nil : orderID, command?.bytes)
            guard live(token), !Task.isCancelled || command != nil else { return false }
            let value = result.order
            guard result.valid(org: org, actor: actor), value.id == orderID else { return untrusted() }
            if let local = orders.first(where: { $0.id == orderID }), local.revision > value.revision {
                return conflict()
            }
            if let command {
                // A quote can reserve the supplier's latest calendar revision.
                // Every other field, including dates and group, stays pinned.
                var expected = command.spec
                if command.action == "quote" || value.events.dropFirst(command.revision).contains(where: { $0.action == "quote" }) {
                    expected.listingRevision = value.spec.listingRevision
                }
                guard value.spec == expected, value.revision > command.revision,
                      value.events.dropFirst(command.revision).first?.action == command.action,
                      value.events.dropFirst(command.revision).first?.org == org else { return conflict() }
                feedback += 1
            }
            if command == nil, let index = orders.firstIndex(where: { $0.id == orderID }) {
                orders[index] = value
            } else {
                orders.removeAll { $0.id == orderID }
                orders.insert(value, at: 0)
            }
            sync(result.now)
            needsReload = false
            pending = nil
            message = nil
            return true
        } catch {
            guard live(token), !Task.isCancelled || command != nil else { return false }
            reject(error, writing: command != nil)
            return false
        }
    }

    private func untrusted() -> Bool {
        clear()
        needsReload = true
        message = "Не удалось сверить заказ и права доступа. Обновите данные."
        return false
    }

    private func conflict() -> Bool {
        needsReload = true
        pending = nil
        message = "Заказ, цена или остаток мест изменились. Обновите данные и проверьте условия."
        return false
    }

    func reject(_ error: Error, writing: Bool = false) {
        let rejected = error as? AgencySalesContract.Rejected
        let status = rejected?.status
        let fault = error as? KeplerOrganizations.Fault
        if status == 401 || status == 403 || status == 404 || fault == .denied || fault == .login {
            clear()
            denied = true
            message = "Доступ к заказам закрыт."
        } else if status == 409 && rejected?.code == "SUPPLY_PILOT_REQUIRED" {
            if writing { pending = nil }
            message = "Заказы у этого поставщика пока недоступны для выбранной услуги и выезда. Обратитесь к владельцу компании."
        } else if status == 409 || fault == .conflict {
            _ = conflict()
        } else if status == 429 || fault == .limited {
            if writing { pending = nil }
            message = "Слишком много запросов. Попробуйте чуть позже."
        } else if status == 400 || status == 413 || status == 422 || fault == .invalid {
            if writing { pending = nil }
            message = "Проверьте сроки, количество мест и реквизиты заказа."
        } else if pending != nil {
            message = "Сервер не ответил. Повторите эту операцию или обновите список заказов."
        } else {
            needsReload = true
            message = "Не удалось загрузить заказы. Проверьте подключение и повторите."
        }
    }
}
