import Foundation

enum SupplierDesk {
    typealias Terms = SupplierProof.Terms
    typealias Verify = @Sendable (_ challenge: String, _ key: String, _ signature: String) -> Bool

    enum Action: String, Codable, Sendable, Identifiable {
        case invite, join, decline, withdraw, request, message, offer, importPDF = "import", accept, sign, end
        var id: String { rawValue }
        var label: String {
            switch self {
            case .invite: "Пригласить компанию"
            case .join: "Принять приглашение"
            case .decline: "Отклонить приглашение"
            case .withdraw: "Отозвать приглашение"
            case .request: "Запросить условия"
            case .message: "Написать сообщение"
            case .offer: "Предложить условия"
            case .importPDF: "Предложить договор из PDF"
            case .accept: "Согласовать условия"
            case .sign: "Подписать"
            case .end: "Завершить сотрудничество"
            }
        }
        var history: String {
            switch self {
            case .invite: "Приглашение"
            case .join: "Приглашение принято"
            case .decline: "Приглашение отклонено"
            case .withdraw: "Приглашение отозвано"
            case .request: "Запрос условий"
            case .message: "Сообщение"
            case .offer: "Предложение"
            case .importPDF: "Предложение с PDF"
            case .accept: "Условия согласованы"
            case .sign: "Подпись"
            case .end: "Сотрудничество завершено"
            }
        }
    }

    struct Party: Codable, Equatable, Identifiable, Sendable {
        let id, name, slug: String
        let verified: Bool
    }

    struct Card: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let agency, supplier: Party
        let inviter: String
        let component: AgencyPartner.Kind
        let title: String
        let revision, version, activeVersion: Int
        let state: String
        let expiry, changed: Int

        func valid(for org: String) -> Bool {
            AgencyPartnerRules.identifier(id) && agency.id != supplier.id &&
            SupplierDesk.validText(title, limit: 100, multiline: false) &&
            [agency.id, supplier.id].contains(org) && [agency.id, supplier.id].contains(inviter) &&
            (1...250).contains(revision) && (0...30).contains(version) && (0...version).contains(activeVersion) &&
            ["invited","expired","declined","withdrawn","open","requested","offered","accepted","active","ended"].contains(state)
        }
        func other(_ org: String) -> Party { agency.id == org ? supplier : agency }
        func inbound(_ org: String) -> Bool { state == "invited" && inviter != org }
        func status(_ org: String) -> String {
            switch state {
            case "invited": inbound(org) ? "Входящее приглашение" : "Приглашение отправлено"
            case "expired": "Срок приглашения истёк"
            case "withdrawn": "Приглашение отозвано"
            case "declined": "Приглашение отклонено"
            case "open": "Обсуждение"
            case "requested": "Запрошены условия"
            case "offered": "На согласовании"
            case "accepted": "Ожидает подписей"
            case "active": "Обе подписи получены"
            default: "Завершено"
            }
        }
    }

    struct Page: Decodable, Sendable {
        let ok: Bool
        let org, uid: String
        let owner, verified: Bool
        let slug: String
        let items: [Card]
        let more: Bool
    }

    struct Event: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let revision: Int
        let action: Action
        let org, actor: String
        let created: Int
        let text: String?
        let version: Int
    }

    struct Edition: Codable, Equatable, Identifiable, Sendable {
        let version: Int
        let proposer: String
        let terms: Terms
        let accepted: Bool
        let challenge, agencySignature, supplierSignature, pdfSHA256, importID: String?
        let importRevision: Int?
        let agencySigner, supplierSigner: SupplierProof.Signer
        var id: Int { version }
        var signed: Bool { agencySignature != nil && supplierSignature != nil }
    }

    struct Document: Decodable, Sendable {
        let ok: Bool
        let version: Int
        let pdf: Data
        let sha256: String

        func valid(for edition: Edition, digest: String) -> Bool {
            ok && version == edition.version && sha256 == edition.pdfSHA256 && digest == sha256 &&
            (32...AgencyPartnerRules.maxPDF).contains(pdf.count) && pdf.starts(with: "%PDF-".utf8)
        }
    }

    struct Detail: Decodable, Sendable {
        let ok: Bool
        let org, uid: String
        let owner: Bool
        let card: Card
        let events: [Event]
        let editions: [Edition]
        let canSign, canNegotiate: Bool
        let myKey: String?

        var agency: Bool { org == card.agency.id }
        var latest: Edition? { editions.last }
        var active: Edition? { editions.first { $0.version == card.activeVersion } }

        func proof(for edition: Edition) -> SupplierProof? {
            guard let event = events.first(where: { $0.action == .accept && $0.version == edition.version }),
                  event.org == card.other(edition.proposer).id else { return nil }
            return SupplierProof(agreementID: card.id, version: edition.version, component: card.component.rawValue,
                title: card.title, agency: edition.agencySigner, supplier: edition.supplierSigner,
                terms: edition.terms, proposer: edition.proposer, importID: edition.importID,
                importRevision: edition.importRevision, pdfSHA256: edition.pdfSHA256, acceptID: event.id)
        }

        func valid(for organization: String, actor: String, id: String, owner expected: Bool, verify: Verify) -> Bool {
            guard ok, organization == org, actor == uid, expected == owner, id == card.id,
                  card.valid(for: org), card.revision == events.count, card.version == editions.count,
                  Set(events.map(\.id)).count == events.count,
                  events.enumerated().allSatisfy({ index, item in
                      AgencyPartnerRules.identifier(item.id) && item.revision == index + 1 &&
                      [card.agency.id, card.supplier.id].contains(item.org)
                  }) else { return false }
            for (index, item) in editions.enumerated() {
                guard item.version == index + 1, item.agencySigner.id == card.agency.id,
                      item.agencySigner.name == card.agency.name, item.agencySigner.slug == card.agency.slug,
                      item.supplierSigner.name == card.supplier.name, item.supplierSigner.slug == card.supplier.slug,
                      item.supplierSigner.owner != item.agencySigner.owner,
                      item.supplierSigner.id == card.supplier.id,
                      [card.agency.id,card.supplier.id].contains(item.proposer),
                      item.terms.valid, (item.importID == nil) == (item.pdfSHA256 == nil),
                      (item.importID == nil) == (item.importRevision == nil) else { return false }
                if item.accepted {
                    guard let challenge = item.challenge, let reviewed = proof(for: item),
                          reviewed.matches(challenge: challenge) else { return false }
                    if let s = item.agencySignature, !verify(challenge, item.agencySigner.key, s) { return false }
                    if let s = item.supplierSignature, !verify(challenge, item.supplierSigner.key, s) { return false }
                } else if item.challenge != nil || item.agencySignature != nil || item.supplierSignature != nil {
                    return false
                }
            }
            guard card.activeVersion == 0 || active?.signed == true else { return false }
            switch card.state {
            case "active": return active?.version == card.version && active?.signed == true
            case "accepted": return latest?.accepted == true && latest?.signed == false
            case "offered": return latest?.accepted == false
            default: return true
            }
        }

        func allows(_ action: Action) -> Bool {
            guard card.revision < 250 else { return false }
            let joined = ["open","requested","offered","accepted","active"].contains(card.state)
            switch action {
            case .invite: return false
            case .join, .decline: return owner && card.inbound(org)
            case .withdraw: return owner && card.state == "invited" && card.inviter == org
            case .message: return joined && canNegotiate && card.revision < 240
            case .request:
                return agency && canNegotiate && card.revision < 245 && card.version < 30 && ["open","active"].contains(card.state)
            case .offer, .importPDF:
                return joined && canNegotiate && card.revision < 246 && card.version < 30 && (action == .offer || (owner && agency))
            case .end: return joined && owner
            case .accept:
                guard owner, canNegotiate, card.state == "offered", latest?.proposer == card.other(org).id,
                      let offer = events.last(where: { $0.action == .offer || $0.action == .importPDF }) else { return false }
                return offer.version == card.version && offer.actor != uid && offer.org == latest?.proposer
            case .sign:
                guard owner, canSign, card.state == "accepted", card.agency.verified, card.supplier.verified,
                      let latest, let key = myKey, let challenge = latest.challenge,
                      let proof = proof(for: latest), proof.matches(challenge: challenge),
                      proof.signer(org: org, actor: uid)?.key == key else { return false }
                return agency ? latest.agencySignature == nil : latest.supplierSignature == nil
            }
        }
    }

    struct Command: Encodable, Equatable, Sendable {
        var id = UUID().uuidString.lowercased()
        let action: Action
        var revision: Int?
        var targetSlug, side, title: String?
        var component: AgencyPartner.Kind?
        var publicKey, text: String?
        var terms: Terms?
        var importID: String?
        var importRevision: Int?
        var conditions, signature: String?
        var version: Int?
    }

    static func validText(_ value: String, limit: Int, required: Bool = true, multiline: Bool = true) -> Bool {
        (!required || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        value.unicodeScalars.count <= limit &&
        !value.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 10: return !multiline
            case 0...31, 127...159, 0x202A...0x202E, 0x2066...0x2069, 0x200B, 0xFEFF: return true
            default: return false
            }
        }
    }
}

extension SupplierProof.Terms {
    init(_ c: AgencyPartnerContract, conditions: String = "") {
        self.init(number: c.number, kind: c.kind.rawValue, unit: c.unit.rawValue, currency: c.currency,
                  startDay: c.startDay, endDay: c.endDay, paymentDays: c.paymentDays,
                  releaseDays: c.releaseDays, tariffMinor: c.tariffMinor, quota: c.quota, conditions: conditions)
    }

    var valid: Bool {
        guard let kind = AgencyPartnerContract.Kind(rawValue: kind), AgencyPartnerContract.Unit(rawValue: unit) != nil,
              SupplierDesk.validText(number, limit: 80, multiline: false), number.utf8.count <= 180,
              number == number.trimmingCharacters(in: .whitespacesAndNewlines),
              SupplierDesk.validText(conditions, limit: 1200, required: false),
              AgencyPartnerRules.dateRange.contains(startDay), AgencyPartnerRules.dateRange.contains(endDay),
              endDay >= startDay, (0...3650).contains(paymentDays), (0...3650).contains(releaseDays),
              (1...AgencyPartnerRules.maxAmount).contains(tariffMinor),
              AgencyPartnerRules.currencies.contains(currency) else { return false }
        return kind == .price ? (quota == 0 && releaseDays == 0) : (1...100_000).contains(quota)
    }
}

/// Keep empty and invalid money/quantity input editable. Only the reviewed
/// minor-unit amount and calendar days are sent to the service.
struct SupplierTermsDraft {
    var number, kind, unit, currency: String
    var startDay, endDay: Int
    var payment, release, amount, quota, conditions: String

    init(previous: SupplierProof.Terms?, hotel: Bool = false, today: Int = AgencyPartnerRules.day(.now)) {
        number = previous?.number ?? ""
        kind = previous?.kind ?? "price"
        unit = previous?.unit ?? (hotel ? "room_night" : "person")
        currency = previous?.currency ?? "USD"
        startDay = previous?.startDay ?? today
        endDay = previous?.endDay ?? min(today + 364, AgencyPartnerRules.dateRange.upperBound)
        payment = String(previous?.paymentDays ?? 0)
        release = String(previous?.releaseDays ?? 0)
        amount = previous.map { AgencyPartnerRules.editAmount($0.tariffMinor) } ?? ""
        quota = previous.flatMap { $0.quota > 0 ? String($0.quota) : nil } ?? ""
        conditions = previous?.conditions ?? ""
    }

    var terms: SupplierProof.Terms? {
        func integer(_ s: String) -> Int { s.utf8.allSatisfy { (48...57).contains($0) } ? Int(s) ?? -1 : -1 }
        guard let minor = AgencyPartnerRules.minor(amount) else { return nil }
        let result = SupplierProof.Terms(number: number.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind, unit: unit, currency: currency, startDay: startDay, endDay: endDay,
            paymentDays: integer(payment), releaseDays: kind == "price" ? 0 : integer(release),
            tariffMinor: minor, quota: kind == "price" ? 0 : integer(quota),
            conditions: conditions.trimmingCharacters(in: .whitespacesAndNewlines))
        return result.valid ? result : nil
    }
}
