import SwiftUI
import CryptoKit

/// A fixed organization + group + personal session. No document bytes are
/// written to app storage, shared caches, logs or a local document database.
@MainActor
final class AgencyGroupStore: ObservableObject, Identifiable {
    typealias Ops = AgencyGroupContract
    typealias Sales = AgencySalesContract
    typealias API = KeplerOrganizations
    enum Status: Equatable { case loading, ready, reload, uncertain, accepted, blocked, denied, closed }
    struct Preview: Equatable {
        let document: Ops.Document
        let bytes: Data
        let revision: Int
    }
    private struct Attempt {
        let command: Ops.Command
        let revision: Int
        let requestID: String
        let body: Data
        let candidateID: UUID?
        var receipt: Sales.Receipt?
    }
    let id = UUID()
    let organization: API.Organization
    let groupID: String
    let expiresAt: Date
    private let api: API
    private let sessionID: UUID
    private let valid: @MainActor () -> Bool
    private var generation = UUID()
    private var readStarted: TimeInterval = 0
    private var highestRevision = 0
    private var attempt: Attempt?
    private var uploadedHashes = Set<Data>()
    @Published private(set) var status = Status.loading
    @Published private(set) var state: Ops.Snapshot?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var preview: Preview?
    @Published private(set) var candidates: [AgencyDocumentImport.Candidate] = []
    @Published private(set) var imported = 0
    @Published private(set) var clockTick = 0
    @Published private(set) var person: String?
    @Published private(set) var logistics: AgencyLogisticsDraft?
    @Published private(set) var logisticsNotice: String?
    @Published private(set) var providerRead: AgencyLogisticsContract.ProviderRead?
    @Published private(set) var providerNotice: String?
    private var providerStarted: TimeInterval?
    private var providerGeneration = UUID()
    struct InvitationDisplay {
        let payload: AgencyConnectContract.QRPayload
        let revision: Int
        let shownAtUptime: TimeInterval
    }
    @Published private(set) var invitation: InvitationDisplay?
    @Published private(set) var announcement: AgencyConnectContract.AnnouncementDraft?
    private var invitationGeneration = UUID()

    init(api: API, organization: API.Organization, groupID: String, expiresAt: Date,
         valid: @escaping @MainActor () -> Bool) {
        self.api = api; self.organization = organization; self.groupID = groupID
        self.expiresAt = expiresAt; self.valid = valid; sessionID = api.sessionID
    }
    var current: Bool {
        status != .closed && status != .denied && API.agencyGroupEnabled &&
            expiresAt > Date() && valid() && api.sessionID == sessionID &&
            Sales.canWrite(role: organization.role.rawValue, legal: organization.legal)
    }
    var manager: Bool { Sales.manager(organization.role.rawValue) }
    var now: Int? {
        _ = clockTick
        guard let state else { return nil }
        return state.asOf + Int(max(0, ProcessInfo.processInfo.systemUptime - readStarted).rounded(.up))
    }
    var fresh: Bool {
        guard current, status == .ready, let state, let now,
              ProcessInfo.processInfo.systemUptime - readStarted <= Sales.freshness else { return false }
        return !state.activeBookings.contains { $0.status == .held && $0.until <= now }
    }
    var canWrite: Bool { fresh && !busy && attempt == nil }
    var pending: Bool { attempt != nil || status == .uncertain || status == .accepted || status == .blocked }
    var requestReference: String? { attempt?.requestID }
    var mayReplay: Bool { current && !busy && status == .uncertain && attempt?.receipt == nil }
    func tick() {
        clockTick = (clockTick + 1) % 1_000_000
        if !current { close(); return }
        if invitation != nil && !invitationVisible { clearInvitation() }
    }
    func permits(_ command: Ops.Command, revision: Int) -> Bool {
        guard canWrite, !command.isConnect || connectEnabled, !command.isCompletion || managementEnabled,
              let state, state.revision == revision, let now else { return false }
        return command.allowed(in: state, role: organization.role.rawValue, legal: organization.legal, now: now)
    }
    func close() {
        generation = UUID(); busy = false; status = .closed
        state = nil; preview = nil; attempt = nil; candidates = []; uploadedHashes = []; person = nil
        imported = 0; message = nil
        logistics = nil; logisticsNotice = nil; clearProvider()
        announcement = nil; clearInvitation()
    }
    func clearPreview() { preview = nil }
    func clearBatch() {
        guard !busy, !pending else { return }
        candidates = []; imported = 0
    }
    func discard(_ id: UUID) {
        guard !busy, !pending else { return }
        candidates.removeAll { $0.id == id }
    }
    private func check(_ key: UUID) throws {
        try Task.checkCancellation()
        guard current, key == generation else { throw API.Fault.login }
    }
    func select(_ id: String?) async {
        guard current, !busy, !pending, let state,
              id.map({ state.personIDs.contains($0) }) ?? true else { return }
        person = id; preview = nil; self.state = nil; clearProvider(); clearInvitation()
        await refresh()
    }
    func refresh() async {
        guard current, !busy else { return }
        busy = true; preview = nil; clearProvider(); clearInvitation()
        let key = generation
        if attempt == nil { status = .loading }
        defer { if key == generation { busy = false } }
        do { try await load(key) }
        catch { if key == generation { readFailure(error) } }
    }
    private func load(_ key: UUID) async throws {
        let started = ProcessInfo.processInfo.systemUptime
        let result = try await api.groupSnapshot(id: groupID, person: person, in: organization)
        try check(key)
        guard result.revision >= highestRevision, result.revision >= (attempt?.receipt?.revision ?? 0) else { throw API.Fault.conflict }
        highestRevision = result.revision; readStarted = started
        if let pending = attempt, let receipt = pending.receipt {
            guard pending.command.observed(id: receipt.id, in: result) else {
                state = nil; status = .accepted
                message = "Kepler принял запрос, но актуальное состояние не совпадает. Обновите; не создавайте повторную запись."
                return
            }
            // Upload read-back checks actual bytes, not just a submitted flag.
            if case .upload(_, let original) = pending.command {
                guard let doc = result.document(receipt.id) else { throw API.Fault.conflict }
                let actual = try await api.groupFile(doc, in: result, organization: organization)
                try check(key)
                guard actual == original else { throw API.Fault.conflict }
                uploadedHashes.insert(Data(SHA256.hash(data: original)))
                if let candidate = pending.candidateID {
                    candidates.removeAll { $0.id == candidate }; imported += 1
                }
            }
            attempt = nil; status = .ready; message = "Kepler подтвердил запись; данные сверены."
            switch pending.command {
            case .invite:
                message = "Kepler подтвердил выдачу. Текущий статус пропуска не предоставляется. Если QR не показан, после сверки можно явно выдать новый."
            case .withdraw:
                message = "Kepler подтвердил операцию отзыва на версии " + String(receipt.revision) +
                    ". Последующие изменения пропуска не видны в API."
            case .readActivity:
                message = "Личная отметка прочтения сверена с Kepler."
            default: break
            }
        } else if attempt != nil {
            if status != .blocked { status = .uncertain }
            message = "Результат исходного запроса неизвестен. Новые записи заблокированы."
        } else { status = .ready; message = nil }
        state = result
    }
    /// Preflight local files only. The importer runs off the main actor,
    /// never uploads, and has bounded total size and count.
    func stage(_ urls: [URL]) async {
        guard current, !busy, !pending, candidates.isEmpty else { return }
        guard !urls.isEmpty, urls.count <= Ops.maxBatch else {
            message = "Выберите от 1 до 50 отдельных PDF/JPEG, не ZIP."; return
        }
        busy = true
        let key = generation
        defer { if key == generation { busy = false } }
        let previous = uploadedHashes
        let results = await Task.detached(priority: .userInitiated) {
            AgencyDocumentImport.inspect(urls, alreadyUploaded: previous)
        }.value
        guard current, key == generation, !Task.isCancelled else { return }
        candidates = results; imported = 0
        message = "Файлы проверены локально. Назначьте каждый файл точному требованию; ничего не отправлено."
    }
    func open(_ doc: Ops.Document) async {
        guard current, fresh, !busy, !pending, let state, state.document(doc.id) == doc, doc.file != nil else { return }
        busy = true; preview = nil
        let key = generation
        defer { if key == generation { busy = false } }
        do {
            let data = try await api.groupFile(doc, in: state, organization: organization)
            try check(key)
            guard AgencyDocumentImport.safePreview(data) else {
                message = "Файл не прошёл локальную проверку содержимого. Проверка и одобрение недоступны."; return
            }
            preview = Preview(document: doc, bytes: data, revision: state.revision)
        } catch { if key == generation { readFailure(error) } }
    }
    func submit(_ command: Ops.Command, revision: Int, candidateID: UUID? = nil) async {
        guard permits(command, revision: revision) else {
            message = "Обновите контур и заново проверьте действие."; return
        }
        if case .upload(_, let bytes) = command {
            guard let candidateID, let item = candidates.first(where: { $0.id == candidateID }),
                  item.bytes == bytes, !uploadedHashes.contains(Data(SHA256.hash(data: bytes))),
                  AgencyDocumentImport.safePreview(bytes) else { return }
        }
        if case .review(let doc, _) = command {
            guard preview?.document == doc, preview?.revision == revision else { return }
        }
        let key = UUID().uuidString
        do {
            attempt = Attempt(command: command, revision: revision, requestID: key,
                body: try command.encode(revision: revision, requestID: key), candidateID: candidateID, receipt: nil)
        } catch { message = "Некорректные поля."; return }
        await perform()
    }
    func replay() async { guard mayReplay else { return }; await perform() }
    private func perform() async {
        guard current, !busy, let original = attempt, original.receipt == nil,
              !original.command.isConnect || connectEnabled, !original.command.isCompletion || managementEnabled else { return }
        let key = generation
        clearInvitation()
        let displayKey = invitationGeneration
        busy = true; status = .uncertain; state = nil; preview = nil; message = nil; clearProvider()
        defer { if key == generation { busy = false } }
        do {
            let reply = try await api.submitGroup(original.command, revision: original.revision,
                requestID: original.requestID, body: original.body, in: organization)
            try check(key)
            // Never retain reply.token in the attempt. A replay may confirm
            // the operation, but must not expose or regenerate its code.
            let receipt = reply.receipt
            attempt?.receipt = receipt; status = .accepted
            try await load(key)
            try check(key)
            if case .invite = original.command, displayKey == invitationGeneration,
               connectEnabled, fresh, let state, let now,
               let payload = AgencyConnectContract.initialPayload(command: original.command, receipt: reply,
                   submittedRevision: original.revision, beforeOrgID: organization.id,
                   groupID: groupID, after: state, now: now) {
                invitation = InvitationDisplay(payload: payload, revision: receipt.revision,
                    shownAtUptime: ProcessInfo.processInfo.systemUptime)
                message = "Получен одноразовый тестовый QR. Покажите только этому участнику; не пересылайте и не сохраняйте."
            }
        } catch {
            guard key == generation else { return }
            if !current { close(); return }
            if accessFailure(error) { deny(); return }
            if attempt?.receipt != nil { readFailure(error); return }
            if let rejection = error as? Sales.Rejected, rejection.code == "IDEMPOTENCY_CONFLICT" {
                status = .blocked; message = "Конфликт ключа операции. Нужна сверка на сервере."
            } else if let rejection = error as? Sales.Rejected, Ops.definitive(rejection) {
                attempt = nil; status = .reload
                switch rejection.code {
                case "ALREADY_ACCEPTED": message = "Kepler сообщает, что участие уже принято. Обновите реестр. Принятое членство не отзывается этим API."
                case "EMAIL_REQUIRED": message = "Kepler не подтвердил почту участника. Сверьте запись клиента перед выдачей."
                case "INVALID_PARTICIPANT": message = "Kepler отклонил участника или текущее состояние брони. Обновите группу."
                default: message = rejection.message
                }
            } else {
                status = .uncertain
                message = "Ответ не подтверждён. Допустим только точный повтор исходного запроса."
            }
        }
    }
    private func accessFailure(_ error: Error) -> Bool {
        switch error as? API.Fault { case .login, .denied: return true; default: return false }
    }
    private func deny() { close(); status = .denied; message = "Доступ Kepler закрыт. Войдите повторно." }
    private func readFailure(_ error: Error) {
        state = nil; preview = nil; clearProvider(); clearInvitation()
        if !current { close(); return }
        if accessFailure(error) { deny(); return }
        if attempt?.receipt != nil {
            status = .accepted; message = "Запись принята, но сверка не завершена. Обновите без повторной записи."
        } else if attempt != nil {
            if status != .blocked { status = .uncertain }
            message = "Сверка не завершена. Новая запись заблокирована."
        } else {
            status = .reload; message = "Kepler не подтвердил один снимок группы. Обновите; отсутствие ответа не означает пустой список."
        }
    }
}

extension AgencyGroupStore {
    var logisticsEnabled: Bool { API.agencyLogisticsEnabled && current }
    var logisticsEditable: Bool {
        guard logisticsEnabled, !busy, !pending, status == .ready, let state,
              let logistics, logistics.matches(state) else { return false }
        return true // local worksheet edits do not submit server mutations
    }
    func startLogistics(reset: Bool = false) {
        guard logisticsEnabled, !busy, !pending, fresh, let state,
              let scope = AgencyLogisticsDraft.Scope(state), logistics == nil || reset else { return }
        logistics = AgencyLogisticsDraft(scope: scope)
        logisticsNotice = nil
    }
    func editLogistics(_ change: (inout AgencyLogisticsDraft) -> Bool) {
        guard logisticsEditable, var draft = logistics else { return }
        if change(&draft) {
            logistics = draft; logisticsNotice = nil
        } else {
            logisticsNotice = "Изменение не применено. Проверьте ограничения черновика, состав и вместимость."
        }
    }
    func clearProvider() {
        providerRead = nil; providerNotice = nil; providerStarted = nil; providerGeneration = UUID()
    }
    var providerCurrent: Bool {
        _ = clockTick
        guard logisticsEnabled, let state, let providerRead, providerRead.matches(state),
              let providerStarted, ProcessInfo.processInfo.systemUptime - providerStarted <= Sales.freshness else { return false }
        return fresh
    }
    func loadProviders(_ bookingID: String) async {
        guard logisticsEnabled, canWrite, let state, state.booking(bookingID)?.status.occupies == true else { return }
        clearProvider(); busy = true
        let key = generation
        let selectionKey = providerGeneration
        let started = ProcessInfo.processInfo.systemUptime
        defer { if key == generation { busy = false } }
        do {
            let result = try await api.logisticsProviders(bookingID: bookingID, in: state, organization: organization)
            try check(key)
            guard selectionKey == providerGeneration else { return }
            guard API.agencyLogisticsEnabled, let current = self.state, fresh, result.matches(current) else { throw API.Fault.conflict }
            providerRead = result; providerStarted = started
        } catch {
            guard key == generation else { return }
            if !self.current { close(); return }
            if accessFailure(error) { deny(); return }
            guard selectionKey == providerGeneration else { return }
            clearProvider()
            providerNotice = "Kepler не подтвердил доступ к заданиям поставщиков. Это не пустой список и не подтверждение услуг."
        }
    }
}

extension AgencyGroupStore {
    var managementEnabled: Bool { API.agencyManagementEnabled && current }
    var connectEnabled: Bool { API.agencyConnectEnabled && current }
    var invitationVisible: Bool {
        _ = clockTick
        guard connectEnabled, fresh, !pending, !busy, let invitation, let state, let now,
              ProcessInfo.processInfo.systemUptime - invitation.shownAtUptime < 30,
              invitation.revision == state.revision, invitation.payload.org == organization.id,
              let member = state.members.first(where: {
                  $0.booking == invitation.payload.booking && $0.client == invitation.payload.client
              }) else { return false }
        return AgencyConnectContract.eligible(member, in: state, now: now)
    }
    func clearInvitation() {
        invitation = nil; invitationGeneration = UUID()
    }
    func startAnnouncement(reset: Bool = false) {
        guard connectEnabled, !busy, !pending, fresh, let state,
              announcement == nil || reset else { return }
        announcement = AgencyConnectContract.AnnouncementDraft(state)
    }
    func editAnnouncement(_ change: (inout AgencyConnectContract.AnnouncementDraft) -> Void) {
        guard connectEnabled, status == .ready, !busy, !pending, let state,
              var draft = announcement, draft.matches(state) else { return }
        change(&draft)
        guard draft.matches(state), draft.audience.isSubset(of: Set(draft.roster.map(\.id))) else { return }
        announcement = draft
    }
}
