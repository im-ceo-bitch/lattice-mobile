import Foundation
import Observation

/// The list and each presented agreement have their own read lifetime. A write
/// carries the revision reviewed on screen. Its response replaces the snapshot.
@MainActor @Observable
final class SupplierSession {
    typealias Command = SupplierDesk.Command
    typealias Detail = SupplierDesk.Detail
    typealias Read = @MainActor (Int) async throws -> SupplierDesk.Page
    typealias Send = @MainActor (String?, Command?) async throws -> Detail
    typealias Enroll = @MainActor () async throws -> String
    typealias Sign = @MainActor (String, String) async throws -> String

    let org, actor: String
    let owner: Bool
    private let lease: @MainActor () -> Bool
    private let read: Read
    private let request: Send
    private let enroll: Enroll
    private let sign: Sign
    private let verify: SupplierDesk.Verify
    private let changed: @MainActor () -> Void
    private var epoch = UUID()
    private var nextPage = 0
    private var pending: (target: String?, command: Command)?
    private(set) var cards: [SupplierDesk.Card] = []
    private(set) var more = false
    private(set) var slug: String?
    private(set) var verified = false
    private(set) var detail: Detail?
    private(set) var denied = false
    private(set) var busy = false
    private(set) var needsReload = false
    private(set) var message: String?
    private(set) var feedback = 0
    var current: Bool { lease() && !denied }
    var ready: Bool { current && !busy && !needsReload && pending == nil }
    var retryable: Bool { current && !busy && pending != nil }

    init(org: String, actor: String, owner: Bool, valid: @escaping @MainActor () -> Bool,
         read: @escaping Read, request: @escaping Send, enroll: @escaping Enroll,
         sign: @escaping Sign, verify: @escaping SupplierDesk.Verify, changed: @escaping @MainActor () -> Void) {
        self.org = org
        self.actor = actor
        self.owner = owner
        self.lease = valid
        self.read = read
        self.request = request
        self.enroll = enroll
        self.sign = sign
        self.verify = verify
        self.changed = changed
    }

    func clear() {
        epoch = UUID()
        nextPage = 0
        more = false
        slug = nil
        verified = false
        pending = nil
        detail = nil
        cards = []
        busy = false
        needsReload = false
        message = nil
    }

    func dismissNotice() {
        if !needsReload && !retryable && !denied { message = nil }
    }

    private func live(_ token: UUID) -> Bool {
        guard token == epoch else { return false }
        guard current else { clear(); return false }
        return true
    }

    func list(append: Bool = false, force: Bool = false) async {
        guard current, !busy, !Task.isCancelled, append ? more : force || slug == nil else { return }
        let token = epoch
        busy = true
        defer { if token == epoch { busy = false } }
        do {
            let page = try await read(append ? nextPage : 0)
            guard live(token), !Task.isCancelled else { return }
            guard page.ok, page.org == org, page.uid == actor, page.owner == owner, page.items.count <= 100,
                  Set(page.items.map(\.id)).count == page.items.count,
                  page.items.allSatisfy({ $0.valid(for: org) }) else { revoke(); return }
            let ids = Set(cards.map(\.id))
            if append { cards += page.items.filter { !ids.contains($0.id) } }
            else { cards = page.items }
            nextPage = append ? nextPage + 1 : 1
            slug = page.slug
            verified = page.verified
            more = page.more
            pending = nil
            message = nil
            needsReload = false
        } catch {
            guard live(token), !Task.isCancelled else { return }
            reject(error)
        }
    }

    func load(_ id: String, force: Bool = false) async {
        guard current, !busy, !Task.isCancelled, AgencyPartnerRules.identifier(id),
              force || id != detail?.card.id else { return }
        let token = epoch
        busy = true
        defer { if epoch == token { busy = false } }
        if detail?.card.id != id { detail = nil }
        await perform(id, nil, token)
    }

    func leaveDetail() {
        epoch = UUID()
        detail = nil
        pending = nil
        busy = false
        needsReload = false
        message = nil
    }

    @discardableResult
    func submit(_ draft: Command) async -> Bool {
        guard ready, !Task.isCancelled else { return false }
        var command = draft
        let target: String?
        if command.action == .invite {
            guard owner, let slug, let label = command.targetSlug, label != slug,
                  AgencyIdentityPolicy.validDomainLabel(label), command.component != nil,
                  ["agency", "supplier"].contains(command.side ?? ""),
                  SupplierDesk.validText(command.title ?? "", limit: 100, multiline: false) else { return false }
            target = nil
        } else {
            guard let detail, detail.allows(command.action),
                  detail.card.revision == command.revision else { conflict(); return false }
            target = detail.card.id
        }

        let token = epoch
        busy = true
        message = nil
        defer { if epoch == token { busy = false } }
        do {
            if command.action == .invite || command.action == .join {
                command.publicKey = try await enroll()
            } else if command.action == .sign {
                guard let detail, let key = detail.myKey, let edition = detail.latest,
                      let challenge = edition.challenge, command.version == edition.version else {
                    conflict()
                    return false
                }
                let signature = try await sign(challenge, key)
                guard live(token), !Task.isCancelled, self.detail?.card.id == target,
                      self.detail?.card.revision == command.revision,
                      self.detail?.latest?.challenge?.utf8.elementsEqual(challenge.utf8) == true,
                      verify(challenge, key, signature) else { return false }
                command.signature = signature
            }
            guard live(token), !Task.isCancelled else { return false }
            return await perform(target, command, token)
        } catch {
            if live(token) { message = error.localizedDescription }
            return false
        }
    }

    /// A lost response may be retried with the same UUID, public key and
    /// signature. Never silently sign a replacement version after a conflict.
    @discardableResult
    func retry() async -> Bool {
        guard retryable, let pending, !Task.isCancelled else { return false }
        let token = epoch
        busy = true
        defer { if epoch == token { busy = false } }
        return await perform(pending.target, pending.command, token)
    }

    @discardableResult
    private func perform(_ target: String?, _ command: Command?, _ token: UUID) async -> Bool {
        if let command { pending = (target, command) }
        do {
            let result = try await request(target, command)
            guard live(token), !Task.isCancelled || command != nil else { return false }
            let id = target ?? command?.id ?? ""
            let valid = await Task.detached(priority: .userInitiated) { [org, actor, owner, verify] in
                result.valid(for: org, actor: actor, id: id, owner: owner, verify: verify)
            }.value
            guard live(token), !Task.isCancelled || command != nil else { return false }
            guard valid else {
                clear()
                needsReload = true
                message = "Не удалось сверить стороны, условия или подписи. Обновите данные."
                return false
            }
            if let command {
                guard result.events.contains(where: {
                    $0.id == command.id && $0.action == command.action && $0.org == org && $0.actor == actor
                }) else { conflict(); return false }
                feedback += 1
                // Messages and ordinary offers do not change the private PDF directory.
                if result.agency && [.importPDF, .sign, .end].contains(command.action) { changed() }
            }
            let card = result.card
            guard !cards.contains(where: { $0.id == id && $0.revision > card.revision }) else {
                conflict()
                return false
            }
            if command != nil || cards.first(where: { $0.id == id }) != card {
                cards.removeAll { $0.id == id }
                cards.insert(card, at: 0)
            }
            // A supplier may have signed this company's imported document
            // from another device while this screen was open.
            if command == nil, result.agency, let previous = detail?.card, previous.id == card.id,
               previous.activeVersion != card.activeVersion || (previous.state != "ended" && card.state == "ended"),
               result.editions.contains(where: { $0.importID != nil }) { changed() }
            pending = nil
            detail = result
            needsReload = false
            message = nil
            return true
        } catch {
            guard live(token), !Task.isCancelled || command != nil else { return false }
            reject(error)
            return false
        }
    }

    private func revoke() {
        clear()
        denied = true
        message = "Доступ к переговорам закрыт."
    }

    private func conflict() {
        pending = nil
        needsReload = true
        message = "Другая сторона уже внесла изменения. Обновите договор и проверьте условия заново."
    }

    func reject(_ error: Error) {
        let status = (error as? AgencySalesContract.Rejected)?.status
        let fault = error as? KeplerOrganizations.Fault
        if status == 403 || fault == .login || fault == .denied {
            revoke()
        } else if (status == 404 || status == 409 || fault == .conflict) && pending?.command.action == .invite {
            pending = nil
            message = "Сверьте адрес с партнёром и проверьте исходящие приглашения. Лимит — 50 приглашений в сутки."
        } else if status == 404 {
            revoke()
        } else if status == 409 || fault == .conflict {
            conflict()
        } else if status == 422 || status == 400 || fault == .invalid {
            pending = nil
            message = "Проверьте адрес, условия и права подписанта."
        } else if status == 429 || fault == .limited {
            pending = nil
            message = "Слишком много запросов. Повторите позже."
        } else if pending != nil {
            message = "Нет ответа сервера. Повторите отправку с тем же номером операции или обновите историю."
        } else {
            needsReload = true
            message = "Не удалось получить данные. Проверьте подключение и повторите."
        }
    }
}
