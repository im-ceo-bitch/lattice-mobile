import Foundation

/// The exact UTF-8 challenge, including field order and escaping, is retained
/// by the edition. This view only checks what is being presented for review.
struct SupplierProof: Codable, Equatable, Sendable {
    struct Signer: Codable, Equatable, Sendable {
        let id, name, slug, owner, key: String
    }

    struct Terms: Codable, Equatable, Sendable {
        var number, kind, unit, currency: String
        var startDay, endDay, paymentDays, releaseDays, tariffMinor, quota: Int
        var conditions: String
    }

    static let scope = "iumrah.business.supplier.v1"
    let domain, agreementID: String
    let version: Int
    let component, title: String
    let agency, supplier: Signer
    let terms: Terms
    let proposer: String
    let importID: String?
    let importRevision: Int?
    let pdfSHA256: String?
    let acceptID: String

    init(agreementID: String, version: Int, component: String, title: String,
         agency: Signer, supplier: Signer, terms: Terms, proposer: String,
         importID: String?, importRevision: Int?, pdfSHA256: String?, acceptID: String) {
        domain = Self.scope
        self.agreementID = agreementID
        self.version = version
        self.component = component
        self.title = title
        self.agency = agency
        self.supplier = supplier
        self.terms = terms
        self.proposer = proposer
        self.importID = importID
        self.importRevision = importRevision
        self.pdfSHA256 = pdfSHA256
        self.acceptID = acceptID
    }

    /// Explicit nulls distinguish an edition created here from a projection
    /// that omitted its import metadata. Never sign a re-encoded payload.
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(domain, forKey: .domain)
        try fields.encode(agreementID, forKey: .agreementID)
        try fields.encode(version, forKey: .version)
        try fields.encode(component, forKey: .component)
        try fields.encode(title, forKey: .title)
        try fields.encode(agency, forKey: .agency)
        try fields.encode(supplier, forKey: .supplier)
        try fields.encode(terms, forKey: .terms)
        try fields.encode(proposer, forKey: .proposer)
        try fields.encode(importID, forKey: .importID)
        try fields.encode(importRevision, forKey: .importRevision)
        try fields.encode(pdfSHA256, forKey: .pdfSHA256)
        try fields.encode(acceptID, forKey: .acceptID)
    }

    func signer(org: String, actor: String) -> Signer? {
        [agency, supplier].first {
            $0.id.utf8.elementsEqual(org.utf8) && $0.owner.utf8.elementsEqual(actor.utf8)
        }
    }

    func matches(challenge: String) -> Bool {
        guard let decoded = Self.parse(challenge: challenge), self == decoded else { return false }
        // Swift String equality folds canonically equivalent Unicode sequences.
        // Require exact bytes for every textual field too.
        return zip(textFields, decoded.textFields).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }

    private var textFields: [String] {
        [domain, agreementID, component, title, proposer, importID ?? "", pdfSHA256 ?? "", acceptID,
         agency.id, agency.name, agency.slug, agency.owner, agency.key,
         supplier.id, supplier.name, supplier.slug, supplier.owner, supplier.key,
         terms.number, terms.kind, terms.unit, terms.currency, terms.conditions]
    }

    static func parse(challenge: String) -> SupplierProof? {
        guard (1...32_768).contains(challenge.utf8.count) else { return nil }
        let data = Data(challenge.utf8)
        guard let value = try? JSONDecoder().decode(Self.self, from: data),
              value.domain == scope, value.version > 0,
              !value.agency.id.isEmpty, !value.supplier.id.isEmpty,
              value.agency.id != value.supplier.id,
              [value.agency.id, value.supplier.id].contains(value.proposer),
              !value.agency.owner.isEmpty, !value.supplier.owner.isEmpty,
              value.agency.key != value.supplier.key,
              UUID(uuidString: value.agreementID) != nil,
              UUID(uuidString: value.acceptID) != nil,
              value.validImport, completeSchema(data) else { return nil }
        return value
    }

    private var validImport: Bool {
        if let importID, let importRevision, let pdfSHA256 {
            return UUID(uuidString: importID) != nil && importRevision > 0 &&
                pdfSHA256.utf8.count == 64 && pdfSHA256.utf8.allSatisfy {
                    (48...57).contains($0) || (97...102).contains($0)
                }
        }
        return importID == nil && importRevision == nil && pdfSHA256 == nil
    }

    private static func completeSchema(_ data: Data) -> Bool {
        // JSONDecoder already required all nonoptional keys. The three import
        // keys must be present even when null. Reject added or repeated fields
        // that could be invisible on the signing screen or in another parser.
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["importID"] != nil, object["importRevision"] != nil,
              object["pdfSHA256"] != nil else { return false }
        var inString = false, escaped = false, fields = 0
        for byte in data {
            if escaped { escaped = false }
            else if inString && byte == 92 { escaped = true }
            else if byte == 34 { inString.toggle() }
            else if !inString && byte == 58 { fields += 1 }
        }
        return fields == 13 + 5 + 5 + 11
    }
}
