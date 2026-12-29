import XCTest
@testable import iumrahBusiness

final class Master06SupplierTests: XCTestCase {
    private typealias D = SupplierDesk
    private let agreement = UUID().uuidString.lowercased()
    private let acceptID = UUID().uuidString.lowercased()
    private let agency = SupplierProof.Signer(id: "company", name: "Safar", slug: "safar", owner: "staff", key: "A")
    private let supplier = SupplierProof.Signer(id: "inn", name: "Inn", slug: "inn", owner: "hotel", key: "B")
    private let terms = SupplierProof.Terms(number: "T-1", kind: "quota", unit: "room_night", currency: "SAR",
        startDay: 20475, endDay: 20650, paymentDays: 7, releaseDays: 4, tariffMinor: 12345, quota: 60, conditions: "Ужин\nشامل")

    private func fixture(_ state: String, revision: Int? = nil, owner: Bool = true, seller: Bool = false,
                         substitute: Bool = false, receipt: String? = nil) throws -> D.Detail {
        let proposed = ["offered","accepted","active"].contains(state)
        let accepted = ["accepted","active"].contains(state)
        let signature = receipt != nil
        let signed = state == "active"
        let proof = SupplierProof(agreementID: agreement, version: 1, component: "hotel", title: "Весна",
            agency: agency, supplier: supplier, terms: terms, proposer: supplier.id,
            importID: nil, importRevision: nil, pdfSHA256: nil, acceptID: acceptID)
        let challenge = String(decoding: try JSONEncoder().encode(proof), as: UTF8.self)
        var displayed = terms
        if substitute { displayed.quota += 1 }
        let edition = D.Edition(version: 1, proposer: supplier.id, terms: displayed, accepted: accepted,
            challenge: accepted ? challenge : nil, agencySignature: signed || signature ? "signature" : nil,
            supplierSignature: signed ? "hotel-signature" : nil, pdfSHA256: nil, importID: nil, importRevision: nil,
            agencySigner: agency, supplierSigner: supplier)
        var events: [D.Event] = []
        func add(_ action: D.Action, _ signer: SupplierProof.Signer, _ id: String = UUID().uuidString.lowercased()) {
            events.append(.init(id: id, revision: events.count + 1, action: action, org: signer.id,
                actor: signer.owner, created: 1080, text: nil, version: events.count < 2 ? 0 : 1))
        }
        add(.invite, supplier, agreement)
        if state != "invited" { add(.join, agency) }
        if proposed { add(.offer, supplier) }
        if accepted { add(.accept, agency, acceptID) }
        if signed || signature { add(.sign, agency, receipt ?? UUID().uuidString.lowercased()) }
        if signed { add(.sign, supplier) }
        let party = seller ? supplier : agency
        let card = D.Card(id: agreement,
            agency: .init(id: agency.id, name: agency.name, slug: agency.slug, verified: true),
            supplier: .init(id: supplier.id, name: supplier.name, slug: supplier.slug, verified: true),
            inviter: supplier.id, component: .hotel, title: "Весна", revision: revision ?? events.count,
            version: proposed ? 1 : 0, activeVersion: signed ? 1 : 0, state: state, expiry: 604800, changed: 1080)
        return D.Detail(ok: true, org: party.id, uid: party.owner, owner: owner, card: card, events: events,
            editions: proposed ? [edition] : [], canSign: owner && state == "accepted",
            canNegotiate: state != "invited", myKey: party.key)
    }

    func testRoleDirectionAndLimits() throws {
        XCTAssertTrue(try fixture("invited").allows(.join))
        XCTAssertFalse(try fixture("invited").allows(.withdraw))
        XCTAssertTrue(try fixture("invited", seller: true).allows(.withdraw))
        XCTAssertFalse(try fixture("invited", owner: false).allows(.join))
        XCTAssertFalse(try fixture("open", seller: true).allows(.request))
        XCTAssertTrue(try fixture("open", owner: false).allows(.request))
        XCTAssertFalse(try fixture("open", owner: false).allows(.importPDF))
        XCTAssertTrue(try fixture("open").allows(.importPDF))
        XCTAssertTrue(try fixture("offered").allows(.accept))
        XCTAssertFalse(try fixture("offered", seller: true).allows(.accept))
        XCTAssertFalse(try fixture("offered", owner: false).allows(.accept))
        XCTAssertTrue(try fixture("accepted").allows(.sign))
        XCTAssertFalse(try fixture("accepted", receipt: UUID().uuidString.lowercased()).allows(.sign))
        XCTAssertFalse(try fixture("active").allows(.sign))
        XCTAssertTrue(try fixture("active").allows(.offer))
        XCTAssertTrue(try fixture("active").allows(.request))
        XCTAssertFalse(try fixture("active", revision: 240).allows(.message))
        XCTAssertFalse(try fixture("active", revision: 245).allows(.request))
        XCTAssertFalse(try fixture("active", revision: 246).allows(.offer))
    }

    func testExactChallengeActorOrganizationAndBothProofs() throws {
        let original = try fixture("active")
        XCTAssertTrue(original.valid(for: agency.id, actor: agency.owner, id: agreement, owner: true,
            verify: { _, key, signature in signature == (key == "A" ? "signature" : "hotel-signature") }))
        XCTAssertFalse(original.valid(for: agency.id, actor: agency.owner, id: agreement, owner: true,
            verify: { _, key, _ in key == "A" }))
        XCTAssertFalse(original.valid(for: supplier.id, actor: agency.owner, id: agreement, owner: true, verify: { _,_,_ in true }))
        XCTAssertFalse(original.valid(for: agency.id, actor: supplier.owner, id: agreement, owner: true, verify: { _,_,_ in true }))
        let substituted = try fixture("accepted", substitute: true)
        XCTAssertFalse(substituted.valid(for: agency.id, actor: agency.owner, id: agreement, owner: true, verify: { _,_,_ in true }))
        XCTAssertFalse(substituted.allows(.sign))
    }

    func testDatesMoneyControlCharactersAndQuota() {
        var draft = SupplierTermsDraft(previous: terms)
        XCTAssertEqual(draft.terms, terms)
        draft.amount = "123,456"
        XCTAssertNil(draft.terms)
        draft.amount = "123,45"
        draft.number = String(repeating: "旅", count: 61)
        XCTAssertNil(draft.terms)
        draft.number = "АБ"
        draft.conditions = "عرض\nسعر"
        XCTAssertNotNil(draft.terms)
        for scalar in ["\u{200b}", "\u{202a}", "\u{feff}", "\u{2069}", "\r"] {
            draft.conditions = "Terms" + scalar + "300"
            XCTAssertNil(draft.terms)
        }
        draft.conditions = ""
        draft.quota = "0"
        XCTAssertNil(draft.terms)
        draft.kind = "price"
        XCTAssertEqual(draft.terms?.releaseDays, 0)
        draft.startDay = draft.endDay + 1
        XCTAssertNil(draft.terms)
    }

    func testCommandShapeAndOriginalIntegrity() throws {
        let command = D.Command(action: .importPDF, revision: 3, importID: agreement, importRevision: 2, conditions: "")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), Set(["action","id","revision","importID","importRevision","conditions"]))
        XCTAssertEqual(json["action"] as? String, "import")
        let pdf = Data(("%PDF-1.7\n" + String(repeating: "x", count: 30)).utf8)
        let edition = D.Edition(version: 2, proposer: agency.id, terms: terms, accepted: false, challenge: nil,
            agencySignature: nil, supplierSignature: nil, pdfSHA256: "testhash", importID: agreement,
            importRevision: 1, agencySigner: agency, supplierSigner: supplier)
        let document = D.Document(ok: true, version: 2, pdf: pdf, sha256: "testhash")
        XCTAssertTrue(document.valid(for: edition, digest: "testhash"))
        XCTAssertFalse(document.valid(for: edition, digest: "other"))
        XCTAssertFalse(D.Document(ok: true, version: 1, pdf: pdf, sha256: "testhash").valid(for: edition, digest: "testhash"))
    }

    @MainActor
    func testNoReentryNoRepeatReadsAndExactRetry() async throws {
        var reads = 0, writes = 0, signatures = 0
        var pending: D.Command?
        let info = try fixture("accepted")
        let session = SupplierSession(org: agency.id, actor: agency.owner, owner: true, valid: { true },
            read: { _ in throw CancellationError() }, request: { id, command in
                XCTAssertEqual(id, self.agreement)
                guard let command else { reads += 1; return info }
                writes += 1
                if writes == 1 { pending = command; throw URLError(.timedOut) }
                XCTAssertEqual(command, pending)
                return try self.fixture("accepted", receipt: command.id)
            }, enroll: { throw CancellationError() }, sign: { challenge, key in
                signatures += 1
                XCTAssertEqual(challenge, info.latest?.challenge)
                XCTAssertEqual(key, self.agency.key)
                return "signature"
            }, verify: { _,_,_ in true }, changed: {})
        await session.load(agreement)
        await session.load(agreement)
        XCTAssertEqual(reads, 1)
        let command = D.Command(action: .sign, revision: info.card.revision, version: 1)
        let initial = await session.submit(command)
        XCTAssertFalse(initial)
        XCTAssertTrue(session.retryable)
        let repeated = await session.submit(command)
        XCTAssertFalse(repeated)
        let resolved = await session.retry()
        XCTAssertTrue(resolved)
        XCTAssertEqual(signatures, 1)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(session.feedback, 1)
        XCTAssertEqual(session.detail?.latest?.agencySignature, "signature")
    }

    @MainActor
    func testSessionChangeDuringOwnerPromptPreventsPost() async throws {
        var lease = true
        let info = try fixture("accepted")
        let session = SupplierSession(org: agency.id, actor: agency.owner, owner: true, valid: { lease },
            read: { _ in throw CancellationError() }, request: { _, command in
                XCTAssertNil(command)
                return info
            }, enroll: { throw CancellationError() }, sign: { _,_ in
                lease = false
                return "signature"
            }, verify: { _,_,_ in true }, changed: {})
        await session.load(agreement)
        let result = await session.submit(.init(action: .sign, revision: info.card.revision, version: 1))
        XCTAssertFalse(result)
        XCTAssertNil(session.detail)
        XCTAssertFalse(session.current)
    }
}
