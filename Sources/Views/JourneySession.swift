import Foundation
import Observation

/// One in-memory roster per navigation destination. A short clock read checks
/// access while it is visible. Never publish half a list or replay a write.
@MainActor @Observable
final class JourneySession {
    typealias Work = JourneyWork
    private let client: KeplerOrganizations
    private let org: KeplerOrganizations.Organization
    private let id: String
    private let role: Work.Role
    private let fallbackPhase: String?
    private let lease: @MainActor () -> Bool
    private var epoch = UUID()
    private(set) var roster: Work.Roster?
    private(set) var writing = false
    private(set) var loading = false
    private(set) var checking = false
    private(set) var message: String?
    private(set) var denied = false
    private(set) var needsReload = false
    private(set) var feedback = 0
    private var root: [String] { ["journey", id] + (role == .guide ? ["guide"] : []) }
    var current: Bool { !denied && lease() }
    var ready: Bool { current && !writing && !loading && !needsReload }

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, id: String,
         guide: Bool, fallbackPhase: String? = nil, valid: @escaping @MainActor () -> Bool) {
        self.client = client
        self.org = org
        self.id = id.uppercased()
        role = guide ? .guide : org.managesDepartureWork ? .manager : .operator
        self.fallbackPhase = fallbackPhase
        lease = valid
    }

    func suspendReads() {
        guard !writing else { return }
        epoch = UUID()
        checking = false
        loading = false
    }

    func clearValidationError() {
        if !needsReload && !denied { message = nil }
    }

    func clear() {
        epoch = UUID()
        roster = nil
        writing = false
        checking = false
        loading = false
        if !denied { message = nil }
        needsReload = false
    }

    private func read(_ token: UUID) async throws -> Work.Roster {
        let first: Work.Page = try await client.masterRequest("GET", org: org, path: root + ["page", "0"])
        if role == .guide, let phase = first.phase ?? fallbackPhase, !["planned", "gathering", "departed"].contains(phase) {
            throw KeplerOrganizations.Fault.denied
        }
        var list = try Work.Roster(first: first, departureID: id, role: role, fallbackPhase: fallbackPhase)
        while let page = list.nextPage {
            guard current, token == epoch else { throw CancellationError() }
            try Task.checkCancellation()
            let path = root + ["page", String(page), String(list.revision)]
            let next: Work.Page = try await client.masterRequest("GET", org: org, path: path)
            try list.append(next)
        }
        return list
    }

    func load(ifChanged: Bool = false) async {
        guard current, !writing, !loading, !checking, !Task.isCancelled else { return }
        let token = epoch
        let previous = roster?.revision
        defer { if token == epoch { loading = false; checking = false } }
        do {
            if ifChanged, let previous {
                checking = true
                let clock: Work.Receipt = try await client.masterRequest("GET", org: org, path: root + ["clock"])
                guard token == epoch, current, !Task.isCancelled, !writing, previous == roster?.revision else { return }
                guard clock.ok, clock.revision >= 0 else { throw Work.Invalid.response }
                if role == .guide, let phase = clock.phase, !["planned", "gathering", "departed"].contains(phase) {
                    throw KeplerOrganizations.Fault.denied
                }
                if clock.revision == previous && (clock.phase == nil || clock.phase == roster?.phase) { return }
            }
            loading = true
            let next = try await read(token)
            guard token == epoch, current, !Task.isCancelled else { return }
            if next != roster { roster = next }
            message = nil
            needsReload = false
        } catch {
            guard token == epoch, !Task.isCancelled, !writing, current else { return }
            reject(error, mutation: false)
        }
    }

    func save(_ change: Work.Change) async -> Bool {
        guard ready, !Task.isCancelled else { return false }
        guard change.revision == roster?.revision, change.phase == roster?.phase else {
            message = "Данные изменились. Сверьте изменения перед сохранением."
            needsReload = true
            return false
        }
        // Retire any in-flight clock request before changing the roster.
        epoch = UUID()
        let token = epoch
        checking = false
        writing = true
        message = nil
        defer { if token == epoch { writing = false } }
        var acknowledged = false
        do {
            let result: Work.Receipt = try await client.masterRequest("PUT", org: org,
                path: root + change.path, body: change.data)
            guard result.ok, result.revision > change.revision else { throw Work.Invalid.response }
            acknowledged = true
            guard token == epoch, current else { return false }
            let next = try await read(token)
            guard token == epoch, current else { return false }
            guard next.revision >= result.revision else { throw Work.Invalid.response }
            roster = next
            feedback += 1
            return true
        } catch {
            guard token == epoch, current else { return false }
            reject(error, mutation: true)
            if acknowledged && !denied {
                message = "Сохранено. Обновите список, чтобы увидеть изменения."
                needsReload = true
            }
            return false
        }
    }

    func pdf(for p: Work.Person, document: Work.Document) async -> Data? {
        guard ready, role != .guide, roster?.items.contains(p) == true, p.documents.contains(document) else { return nil }
        let token = epoch
        do {
            let path = root + ["document"] + p.path + [document.kind.rawValue, String(document.version)]
            let reply: Work.PDF = try await client.masterRequest("GET", org: org, path: path)
            guard token == epoch, current, !Task.isCancelled, roster?.items.contains(p) == true,
                  reply.ok, reply.version == document.version, reply.pages == document.pages,
                  let data = Data(base64Encoded: reply.pdf), data.starts(with: Data("%PDF-".utf8))
            else { return nil }
            return data
        } catch {
            if token == epoch && !Task.isCancelled && current { reject(error, mutation: false) }
            return nil
        }
    }

    private func reject(_ error: Error, mutation: Bool) {
        let failure = error as? AgencySalesContract.Rejected
        let fault = error as? KeplerOrganizations.Fault
        if fault == .login || fault == .denied || failure?.status == 403 || failure?.status == 404 {
            clear()
            denied = true
            message = "Доступ к поездке закрыт. Проверьте назначение в плане выезда."
            return
        }
        needsReload = true
        switch failure?.code {
        case "JOURNEY_PLAN_REQUIRED":
            roster = nil
            message = "Сначала составьте или обновите план выезда в разделе «Календарь и задачи»."
        case "GROUP_FULL": message = "В группе нет свободных мест. Обновите список и выберите другую группу."
        case "JOURNEY_CHANGED": message = "Состав поездки изменился. Обновите список и проверьте данные."
        case "NAME_MISMATCH": message = "Имя не совпадает с анкетой. Сверьте документ."
        case "INVALID_DOCUMENT": message = "Проверьте имя и качество страниц документа."
        case "INVALID_JOURNEY": message = "Проверьте группу, дату сбора, контакты и согласия."
        default:
            if failure?.status == 429 { message = "Слишком много запросов. Повторите чуть позже." }
            else if failure?.status == 413 { message = "Документ слишком большой. Попробуйте отсканировать заново." }
            else if mutation { message = "Не удалось подтвердить запись. Обновите список перед повторной попыткой." }
            else { message = "Не удалось получить данные поездки. Проверьте подключение." }
        }
        if mutation, [400, 413, 422].contains(failure?.status ?? 0) { needsReload = false }
        // Never leave an offline copy of the guide's contacts or a stale PDF
        // on screen after access and consent can no longer be confirmed.
        if needsReload && (!mutation || role == .guide) { roster = nil }
    }
}
