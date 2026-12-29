import XCTest
@testable import iumrahBusiness

final class Master04JourneyTests: XCTestCase {
    typealias Work = JourneyWork
    private let departure = UUID().uuidString
    private let groupID = UUID().uuidString.lowercased()
    private let sale = UUID().uuidString.lowercased()
    private let jpeg = Data([0xff, 0xd8] + Array(repeating: UInt8(1), count: 14) + [0xff, 0xd9])
    private let doc = Work.Document(kind: .ticket, version: 4, pages: 1, issuedAt: 1700000000)

    private func group(assigned: Int = 1, guide: Bool = true) -> Work.Group {
        Work.Group(id: groupID, name: "А", seats: 50, assigned: assigned, bus: "", meeting: "",
                   program: "", guideName: "", guidePhone: "", guideAssigned: guide)
    }
    private func person(saleID: String? = nil, phone: String? = nil, slot: Int = 1, verified: Bool = true,
                        docs: [Work.Document] = []) -> Work.Person {
        Work.Person(saleID: saleID ?? sale, slot: slot, name: "Aziz Ali", verified: verified, groupID: groupID,
            makkahHotel: "", makkahRoom: "", madinahHotel: "", madinahRoom: "", phone: phone,
            sharePhone: false, attendance: .unknown, issue: "", documents: docs)
    }
    private func page(_ people: [Work.Person], role: Work.Role = .manager, revision: Int = 7,
                      page: Int = 0, more: Bool = false, groups: [Work.Group]? = nil) -> Work.Page {
        Work.Page(ok: true, canManage: role == .manager, role: role, revision: revision, departureID: departure,
                  page: page, more: more, groups: groups ?? [group()], items: people)
    }
    private func roster(_ people: [Work.Person], role: Work.Role = .manager,
                        groups: [Work.Group]? = nil) throws -> Work.Roster {
        try Work.Roster(first: page(people, role: role, groups: groups), departureID: departure, role: role)
    }
    private func json(_ change: Work.Change) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: change.data) as? [String: Any])
    }

    func testSingleClockAcrossPagesRejectsDuplicatesAndChangedAssignments() throws {
        let first = (0..<40).map { _ in person(saleID: UUID().uuidString.lowercased()) }
        var list = try Work.Roster(first: page(first, more: true), departureID: departure, role: .manager)
        XCTAssertEqual(list.nextPage, 1)
        XCTAssertThrowsError(try list.append(page([person()], revision: 8, page: 1)))
        XCTAssertThrowsError(try list.append(page([first[2]], page: 1)))
        XCTAssertThrowsError(try list.append(page([person()], page: 2)))
        XCTAssertThrowsError(try list.append(page([person()], page: 1, groups: [group(guide: false)])))
        XCTAssertEqual(list.items, first)
        try list.append(page([person()], page: 1))
        XCTAssertNil(list.nextPage)
        XCTAssertEqual(list.items.count, 41)
        XCTAssertThrowsError(try list.append(page([], page: 2)))
    }

    func testProjectionAndDepartureFailClosed() {
        XCTAssertThrowsError(try Work.Roster(first: page([]), departureID: UUID().uuidString, role: .manager))
        XCTAssertThrowsError(try Work.Roster(first: page([]), departureID: departure, role: .guide))
        XCTAssertThrowsError(try roster([person(slot: 0)]))
        XCTAssertThrowsError(try roster([person(slot: 21)]))
        XCTAssertThrowsError(try roster([person(docs: [doc, doc])]))
        XCTAssertThrowsError(try roster([person(phone: "invalid")]))
        var p = person()
        p.groupID = UUID().uuidString
        XCTAssertThrowsError(try roster([p]))
    }

    func testGuideMayReadOnlyAssignedAndConsentedContact() throws {
        var p = person(phone: "+998901234567")
        XCTAssertThrowsError(try roster([p], role: .guide))
        p.sharePhone = true
        let safe = try roster([p], role: .guide)
        XCTAssertEqual(safe.items.first?.phone, p.phone)
        XCTAssertThrowsError(try roster([person(docs: [doc])], role: .guide))
        p.groupID = nil
        XCTAssertThrowsError(try roster([p], role: .guide))
        XCTAssertFalse(p.validStay)
    }

    func testGuideCheckIsMinimalAndCannotCloseOrReplaceIssue() throws {
        var p = person()
        p.issue = "Не пришёл к автобусу"
        let list = try roster([p], role: .guide)
        p.attendance = .absent
        let command = try Work.Change.check(p, in: list)
        XCTAssertEqual(command.path, ["check", sale, "1"])
        let body = try json(command)
        XCTAssertEqual(Set(body.keys), ["expectedRevision", "attendance", "issue"])
        XCTAssertEqual(body["expectedRevision"] as? Int, list.revision)
        XCTAssertEqual(body["attendance"] as? String, "absent")
        p.issue = ""
        XCTAssertThrowsError(try Work.Change.check(p, in: list))
        p.issue = "Другая"
        XCTAssertThrowsError(try Work.Change.check(p, in: list))
        XCTAssertThrowsError(try Work.Change.stay(p, in: list))
        XCTAssertThrowsError(try Work.Change.group(group(), consent: true, in: list))
        XCTAssertThrowsError(try Work.Change.issue(list.items[0], kind: .visa, name: p.name,
                                                   verified: true, pages: [jpeg], in: list))
    }

    func testAttendanceRequiresGroupAndExcludesOperator() throws {
        var p = person()
        let list = try roster([p], role: .operator)
        XCTAssertThrowsError(try Work.Change.check(p, in: list))
        p.groupID = nil
        XCTAssertThrowsError(try Work.Change.check(p, in: roster([p])))
        p.groupID = groupID
        p.issue = "Нужна помощь"
        let manager = try roster([p])
        p.issue = ""
        XCTAssertNoThrow(try Work.Change.check(p, in: manager))
    }

    func testSaleScopeAndReadinessNotInferredFromPayment() throws {
        let other = UUID().uuidString.lowercased()
        let list = try roster([person(docs: [doc]), person(slot: 2), person(saleID: other)])
        XCTAssertEqual(list.filtered(saleID: sale.uppercased(), groupID: groupID, query: " azIZ ", filter: .ticket).map(\.slot), [2])
        XCTAssertEqual(list.filtered(saleID: sale, groupID: nil, query: "", filter: .visa).count, 2)
        XCTAssertEqual(list.filtered(saleID: nil, groupID: nil, query: "", filter: .missing).count, 3)
    }

    func testContactAndGroupConsentAreExplicit() throws {
        let list = try roster([])
        var g = group()
        g.guideName = "Гид"
        g.guidePhone = "+998901234567"
        g.program = "Сбор\nТрансфер"
        XCTAssertThrowsError(try Work.Change.group(g, consent: false, in: list))
        let payload = try json(Work.Change.group(g, consent: true, in: list))
        XCTAssertEqual(payload["guideConsent"] as? Bool, true)
        XCTAssertNil(payload["guideAssigned"])
        g.guidePhone = "+998 90"
        XCTAssertFalse(g.validDetails)
        var orphan = group(guide: false)
        orphan.guideName = "Гид"
        XCTAssertFalse(orphan.validDetails)
    }

    func testPlacementRejectsFullTransferAndUnauthorisedReassignment() throws {
        var p = person(phone: "+998901234567")
        p.groupID = nil
        let list = try roster([p], groups: [group(assigned: 50)])
        p.groupID = groupID
        XCTAssertThrowsError(try Work.Change.stay(p, in: list))
        p.attendance = .present
        let op = try roster([p], role: .operator)
        p.groupID = nil
        XCTAssertThrowsError(try Work.Change.stay(p, in: op))
        p.groupID = groupID
        p.madinahRoom = "42"
        XCTAssertFalse(p.validStay)
        p.madinahHotel = "Hotel"
        p.sharePhone = true
        let payload = try json(Work.Change.stay(p, in: op))
        XCTAssertEqual(payload["sharePhone"] as? Bool, true)
        XCTAssertNil(payload["phone"])
        XCTAssertNil(payload["attendance"])
    }

    func testManagedIssuanceRequiresAConfirmationForThisPersonAndService() throws {
        var p = person()
        p.allowedDocuments = [.ticket]
        let group = try roster([p])
        XCTAssertNoThrow(try Work.Change.issue(p, kind: .ticket, name: p.name, verified: true, pages: [jpeg], in: group))
        XCTAssertThrowsError(try Work.Change.issue(p, kind: .visa, name: p.name, verified: true, pages: [jpeg], in: group))
        p.allowedDocuments = []
        XCTAssertThrowsError(try Work.Change.issue(p, kind: .ticket, name: p.name, verified: true, pages: [jpeg], in: roster([p])))
        p.allowedDocuments = [.ticket, .ticket]
        XCTAssertThrowsError(try roster([p]))
        p.allowedDocuments = [.ticket]
        p.groupID = nil
        XCTAssertFalse(p.allowsIssue(.ticket))
    }

    func testIssueRequiresConfirmedIdentityBoundedPagesAndAcknowledgement() throws {
        let p = person()
        let list = try roster([p], role: .operator)
        func issue(_ name: String, _ checked: Bool = true, _ pages: [Data]) throws -> Work.Change {
            try .issue(p, kind: .ticket, name: name, verified: checked, pages: pages, in: list)
        }
        XCTAssertThrowsError(try issue("Aziz", true, [jpeg]))
        XCTAssertThrowsError(try issue("Aziz Ali", false, [jpeg]))
        XCTAssertThrowsError(try issue("Aziz Ali", true, []))
        XCTAssertThrowsError(try issue("Aziz Ali", true, Array(repeating: jpeg, count: 5)))
        XCTAssertThrowsError(try issue("Aziz Ali", true, [Data("fake".utf8)]))
        let command = try issue(" aziz   ALI ", true, [jpeg, jpeg])
        XCTAssertEqual(command.path, ["document", sale, "1", "ticket"])
        XCTAssertEqual(try json(command)["pages"] as? [String], [jpeg.base64EncodedString(), jpeg.base64EncodedString()])
        let unverified = person(verified: false)
        XCTAssertThrowsError(try Work.Change.issue(unverified, kind: .visa, name: p.name,
                                                   verified: true, pages: [jpeg], in: roster([unverified])))
    }

    func testDocumentCannotBeSilentlyReplacedOrRevokedByStaleVersion() throws {
        let p = person(docs: [doc])
        let list = try roster([p])
        XCTAssertThrowsError(try Work.Change.issue(p, kind: .ticket, name: p.name, verified: true, pages: [jpeg], in: list))
        let stale = Work.Document(kind: .ticket, version: 3, pages: 1, issuedAt: 1700000000)
        XCTAssertThrowsError(try Work.Change.revoke(p, document: stale, in: list))
        let command = try Work.Change.revoke(p, document: doc, in: list)
        XCTAssertEqual(command.path, ["document", sale, "1", "ticket", "revoke"])
        XCTAssertEqual(try json(command)["version"] as? Int, 4)
    }
}
