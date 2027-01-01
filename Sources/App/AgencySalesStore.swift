import SwiftUI
import Foundation

/// One scoped workspace, ephemeral data only. Server revisions and receipts
/// are the source of truth. All writes are explicitly reviewed by the operator.
@MainActor
final class AgencySalesStore: ObservableObject {
    typealias Sales = AgencySalesContract
    typealias API = KeplerOrganizations
    enum Status: Equatable { case idle, loading, ready, reloadRequired, uncertain, accepted, blocked, denied, closed }
    struct Outcome: Identifiable {
        let id: String
        let action: Sales.Action
    }
    private struct Attempt {
        let command: Sales.Command
        let revision: Int
        let requestID: String
        let body: Data
        var receipt: Sales.Receipt?
    }
    let organization: API.Organization
    let expiresAt: Date
    let sessionID: UUID
    private let client: API
    private let valid: @MainActor () -> Bool
    @Published private(set) var snapshot: Sales.Snapshot?
    @Published private(set) var plans: [BusinessDeparturePlan] = []
    @Published private(set) var status = Status.idle
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var outcome: Outcome?
    @Published private(set) var clockTick = 0
    private var attempt: Attempt?
    private var generation = UUID()
    private var closed = false
    private var readStarted: TimeInterval = 0
    private var highestRevision = 0
    @Published private(set) var managementSchedule: AgencyManagementContract.Schedule?
    @Published private(set) var managementMargin: AgencyManagementContract.MarginReply?
    @Published private(set) var marginOfferID: String?
    @Published private(set) var managementNotice: String?
    private var managementGeneration = UUID()
    var managementEnabled: Bool { API.agencyManagementEnabled && scopeIsCurrent }
    var visibleSchedule: AgencyManagementContract.Schedule? {
        guard managementEnabled, fresh, !needsResolution, let snapshot, let schedule = managementSchedule,
              schedule.organizationID == organization.id, schedule.revision == snapshot.revision else { return nil }
        return schedule
    }
    func visibleMargin(for offer: Sales.Offer) -> AgencyManagementContract.MarginReply? {
        guard managementEnabled, isManager, fresh, !needsResolution, marginOfferID == offer.id,
              let snapshot, let reply = managementMargin,
              reply.verified(offer: offer, sales: snapshot, role: organization.role.rawValue) else { return nil }
        return reply
    }
    // Scope fence for back navigation, refresh, sign-out and any new
    // selection. The same store owns the authoritative sales revision.
    func clearManagementReads() {
        managementGeneration = UUID()
        managementSchedule = nil; managementMargin = nil; marginOfferID = nil; managementNotice = nil
    }
    func clearMargin() {
        managementGeneration = UUID()
        managementMargin = nil; marginOfferID = nil; managementNotice = nil
    }
    func loadManagementSchedule() async {
        guard managementEnabled, !isViewer, fresh, !busy, attempt == nil, let s = snapshot else { return }
        clearManagementReads()
        let key = generation, readKey = managementGeneration
        busy = true
        defer { if key == generation { busy = false } }
        do {
            let value = try await client.managementSchedule(in: organization, sales: s)
            try check(key)
            guard readKey == managementGeneration, fresh, snapshot?.revision == s.revision else { return }
            managementSchedule = value
        } catch {
            guard key == generation, readKey == managementGeneration else { return }
            if !scopeIsCurrent { close() }
            else if isAccessFailure(error) { deny() }
            else { managementNotice = "Календарь и задачи не подтверждены. Обновите реестр, затем запросите их снова." }
        }
    }
    func loadManagementMargin(_ offer: Sales.Offer) async {
        guard managementEnabled, isManager, fresh, !busy, attempt == nil,
              let s = snapshot, s.offer(offer.id) == offer else { return }
        clearMargin()
        let key = generation, readKey = managementGeneration
        busy = true
        defer { if key == generation { busy = false } }
        do {
            let value = try await client.managementMargin(offer: offer, in: organization, sales: s)
            try check(key)
            guard readKey == managementGeneration, fresh, snapshot?.revision == s.revision else { return }
            managementMargin = value; marginOfferID = offer.id
        } catch {
            guard key == generation, readKey == managementGeneration else { return }
            if !scopeIsCurrent { close() }
            else if isAccessFailure(error) { deny() }
            else { managementNotice = "Расчёт предложения не получен. Проверьте свежую версию Kepler." }
        }
    }

    init(client: API, organization: API.Organization, expiresAt: Date, valid: @escaping @MainActor () -> Bool) {
        self.client = client; self.organization = organization; self.expiresAt = expiresAt
        self.sessionID = client.sessionID; self.valid = valid
    }
    var scopeIsCurrent: Bool {
        !closed && API.agencySalesEnabled && expiresAt > Date() && valid() && client.sessionID == sessionID &&
            (organization.canSell || organization.registryOnly) &&
            Sales.canRead(role: organization.role.rawValue, legal: organization.legal)
    }
    var isViewer: Bool { organization.role == .viewer }
    var isManager: Bool { Sales.manager(organization.role.rawValue) }
    var serverNow: Int? {
        guard let snapshot else { return nil }
        // Monotonic elapsed time only; expiration is always decided by Rust.
        _ = clockTick
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - readStarted)
        return snapshot.asOf + Int(elapsed.rounded(.up))
    }
    var fresh: Bool {
        _ = clockTick
        guard let snapshot, let now = serverNow, scopeIsCurrent, status == .ready,
              ProcessInfo.processInfo.systemUptime - readStarted <= Sales.freshness else { return false }
        return !snapshot.bookings.contains { $0.status == .held && $0.until <= now } &&
            !snapshot.offers.contains { $0.state == .open && $0.until <= now }
    }
    var canWrite: Bool {
        fresh && !busy && attempt == nil && Sales.canWrite(role: organization.role.rawValue, legal: organization.legal)
    }
    var needsResolution: Bool { status == .uncertain || status == .accepted || status == .blocked }
    var mayReplay: Bool { scopeIsCurrent && !busy && status == .uncertain && attempt?.receipt == nil }
    var requestReference: String? { attempt?.requestID }
    func tick() {
        clockTick = (clockTick + 1) % 1_000_000
        if !scopeIsCurrent { close(); return }
        if !fresh && (managementSchedule != nil || managementMargin != nil) { clearManagementReads() }
    }
    func maySubmit(_ command: Sales.Command, revision: Int) -> Bool {
        guard canWrite, let current = snapshot, current.revision == revision, let now = serverNow else { return false }
        return command.allowed(in: current, role: organization.role.rawValue, legal: organization.legal, now: now)
    }
    func clearOutcome() { outcome = nil }
    func groupWorkspace(_ id: String) -> AgencyGroupStore? {
        guard API.agencyGroupEnabled, canWrite, snapshot?.group(id) != nil else { return nil }
        return AgencyGroupStore(api: client, organization: organization, groupID: id, expiresAt: expiresAt,
                                valid: { [weak self] in self?.scopeIsCurrent == true })
    }

    func close() {
        closed = true; generation = UUID(); busy = false; status = .closed
        snapshot = nil; plans = []; attempt = nil; outcome = nil; notice = nil; clearManagementReads()
    }
    private func check(_ key: UUID) throws {
        try Task.checkCancellation()
        guard key == generation, scopeIsCurrent else { throw API.Fault.login }
    }

    // Reads can be retried manually; writes never run on automatic refresh.
    func refresh() async {
        guard scopeIsCurrent else { close(); return }
        guard !busy else { return }
        let key = generation
        busy = true
        defer { if key == generation { busy = false } }
        clearManagementReads()
        if attempt == nil { status = .loading }
        do {
            try await load(key)
        } catch {
            if key == generation { failedRead(error) }
        }
    }

    func loadPlans() async {
        guard scopeIsCurrent, isManager, !busy, attempt == nil else { return }
        let key = generation
        busy = true
        defer { if key == generation { busy = false } }
        do {
            let value = try await client.remotePlans(in: organization)
            try check(key)
            plans = value.departures.filter { !$0.archived }.sorted { $0.startDate < $1.startDate }
        } catch {
            if key == generation {
                plans = []
                if !scopeIsCurrent { close() }
                else if isAccessFailure(error) { deny() }
                else { notice = "Не удалось прочитать сохранённые планы. Обновите данные." }
            }
        }
    }

    func submit(_ command: Sales.Command, reviewedRevision: Int) async {
        guard maySubmit(command, revision: reviewedRevision) else {
            notice = "Перед записью обновите данные и заново проверьте действие."
            return
        }
        let requestID = UUID().uuidString
        do {
            let body = try command.encode(revision: reviewedRevision, requestID: requestID)
            attempt = Attempt(command: command, revision: reviewedRevision, requestID: requestID, body: body, receipt: nil)
        } catch { notice = "Некорректные поля запроса."; return }
        outcome = nil
        await performAttempt()
    }
    /// Exact original body only; no new key, revision, price or participant list.
    func replaySameRequest() async {
        guard mayReplay else { return }
        await performAttempt()
    }
    private func performAttempt() async {
        guard scopeIsCurrent, !busy, let original = attempt, original.receipt == nil else { return }
        let key = generation
        busy = true; status = .uncertain; notice = nil; snapshot = nil; clearManagementReads()
        defer { if key == generation { busy = false } }
        do {
            let receipt = try await client.submitSales(original.command, revision: original.revision,
                requestID: original.requestID, body: original.body, in: organization)
            try check(key)
            attempt?.receipt = receipt
            status = .accepted
            // A receipt without read-back is not used to update seats or price.
            try await load(key)
        } catch {
            guard key == generation else { return }
            if !scopeIsCurrent { close(); return }
            if isAccessFailure(error) { deny(); return }
            if attempt?.receipt != nil { failedRead(error); return }
            if let rejected = error as? Sales.Rejected {
                notice = rejected.message
                if rejected.code == "IDEMPOTENCY_CONFLICT" {
                    status = .blocked // no new action until human investigation
                } else if rejected.definitive {
                    // Rust returns its canonical error before committing this
                    // exact key/body (PRIOR is checked before revision/validation).
                    attempt = nil; status = .reloadRequired
                } else {
                    status = .uncertain
                    notice = "Неизвестный ответ Kepler. Не создавайте новый запрос до сверки исходной записи."
                }
            } else {
                status = .uncertain
                notice = "Ответ не подтверждён. Не создавайте новую операцию. Повторите только исходный запрос или прочитайте актуальные данные."
            }
        }
    }

    private func load(_ key: UUID) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        let result = try await client.salesSnapshot(in: organization)
        try check(key)
        guard result.revision >= (attempt?.receipt?.revision ?? 0),
              result.revision >= highestRevision else { throw API.Fault.conflict }
        readStarted = started
        highestRevision = result.revision
        snapshot = result
        if let pending = attempt {
            if let receipt = pending.receipt {
                guard pending.command.observed(id: receipt.id, in: result) else {
                    snapshot = nil; status = .accepted
                    notice = "Kepler подтвердил команду, но объект ещё не удалось сверить. Обновите данные, не повторяйте запись."
                    return
                }
                outcome = Outcome(id: receipt.id, action: pending.command.action)
                attempt = nil; status = .ready
                notice = "Операция подтверждена сервером. Данные перечитаны."
            } else if status != .blocked {
                status = .uncertain
                notice = "Данные обновлены, но результат исходной команды неизвестен. Только точный повтор того же запроса может вернуть подтверждение."
            }
        } else {
            status = .ready; notice = nil
        }
    }
    private func failedRead(_ error: Error) {
        snapshot = nil; clearManagementReads()
        if !scopeIsCurrent { close(); return }
        if isAccessFailure(error) { deny(); return }
        if attempt?.receipt != nil {
            status = .accepted
            notice = "Команда принята, но повторное чтение не завершено. Обновите, не повторяйте запись."
        } else if attempt != nil {
            if status != .blocked { status = .uncertain }
            notice = "Не удалось проверить текущую версию. Новая запись заблокирована."
        } else {
            status = .reloadRequired
            switch error as? API.Fault {
            case .conflict: notice = "Версии или остатки изменились в ходе чтения. Обновите."
            default: notice = "Kepler не подтвердил данные. Не считаем отсутствие ответа пустым списком."
            }
        }
    }
    private func isAccessFailure(_ error: Error) -> Bool {
        switch error as? API.Fault { case .login, .denied: return true; default: return false }
    }
    private func deny() {
        snapshot = nil; plans = []; attempt = nil; outcome = nil; clearManagementReads()
        status = .denied; notice = "Доступ к операционному пространству закрыт. Войдите повторно."
    }
}
