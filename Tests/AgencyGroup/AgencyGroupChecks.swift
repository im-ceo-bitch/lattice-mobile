import Foundation

/// Synthetic wire fixtures. Run with --require-swift on an Apple developer host.
@main
struct AgencyGroupChecks {
    typealias S = AgencySalesContract
    typealias G = AgencyGroupContract
    static func main() throws {
        let now = 1_800_000_000
        let ids = (0..<50).map { "person-" + String($0) }
        let group = "group-test", other = "group-other", booking = "booking-test", history = "historical"
        let key = "01234567-0123-4567-ABCD-012345678901"
        func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
            try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]))
        }
        func envelope<T: Decodable>(_ type: T.Type, _ object: Any, rev: Int = 7, at: Int = 1_800_000_000) throws -> S.Envelope<T> {
            try decode(S.Envelope<T>.self, ["ok": true, "revision": rev, "asOf": at, "updatedAt": now - 1, "data": object])
        }
        func groupBase(_ id: String, code: String) -> [String: Any] {
            ["id": id, "name": code, "code": code, "terms": "terms-v1", "capacity": 60,
             "start": now + 1000, "end": now + 2000, "cutoff": now + 500]
        }
        var g = groupBase(group, code: "001"); g["occupied"] = 50; g["free"] = 10
        var o = groupBase(other, code: "002"); o["occupied"] = 0; o["free"] = 60
        let people: [[String: Any]] = ids.map { id in
            ["id": id, "name": "Synthetic " + id, "clientKey": "key-" + id, "guardian": "", "email": id + "@example.invalid",
             "phone": "", "language": "ru", "room": "", "kind": "adult"]
        }
        func sales(ready: Bool, state: String = "confirmed", rev: Int = 7) throws -> S.Snapshot {
            let summary = try envelope(S.Overview.self, ["groups": 2, "clients": 50, "occupied": 50, "activeBookings": 1,
                "openTasks": 2, "pendingDocuments": 1, "nextDeparture": NSNull(), "scope": "workspace_only"], rev: rev)
            let groups = try envelope([S.Group].self, [g, o], rev: rev)
            let persons = try envelope([S.Person].self, people, rev: rev)
            let offers = try envelope([S.Offer].self, [], rev: rev)
            let books: [[String: Any]] = [
                ["id": booking, "group": group, "people": ids, "status": state, "until": now + 200, "created": now - 100,
                 "snapshot": groupBase(group, code: "001"), "documentsReady": ready],
                ["id": history, "group": other, "people": [ids[0]], "status": "completed", "until": now + 200, "created": now - 100,
                 "snapshot": groupBase(other, code: "002"), "documentsReady": true]
            ]
            return S.Snapshot.assemble(summary, groups, persons, offers, try envelope([S.Booking].self, books, rev: rev))!
        }
        func roster(_ state: String = "confirmed") -> [[String: Any]] {
            ids.enumerated().map { i, id in ["client": id, "booking": booking, "status": state, "accepted": i < 48] }
        }
        let tasks: [[String: Any]] = [
            ["id": "task-1", "title": "Check test fixture", "group": group, "due": now + 100, "done": false, "createdBy": "owner"],
            ["id": "other-task", "title": "Other group", "group": other, "due": now + 100, "done": false, "createdBy": "owner"]
        ]
        let requirement: [String: Any] = ["id": "doc-1", "label": "Synthetic PDF", "booking": booking, "client": ids[0], "status": "required"]
        let unrelated: [String: Any] = ["id": "doc-other", "label": "Other booking", "booking": history, "client": ids[0], "status": "required"]
        func snapshot(ready: Bool = false, state: String = "confirmed", docs: [[String: Any]], members: [[String: Any]]? = nil,
                      revision: Int = 7, docRevision: Int? = nil, selected: String? = nil) throws -> G.Snapshot? {
            let selected = selected ?? ids[0]
            return G.Snapshot.assemble(organizationID: "org-test", sales: try sales(ready: ready, state: state, rev: revision),
                groupID: group, roster: try envelope([G.Member].self, members ?? roster(state), rev: revision),
                tasks: try envelope([G.GroupTask].self, tasks, rev: revision), selectedClient: selected,
                documents: try envelope([G.Document].self, docs, rev: docRevision ?? revision))
        }
        let s = try snapshot(docs: [requirement, unrelated])!
        precondition(s.members.count == 50 && s.members.filter(\.accepted).count == 48)
        precondition(s.documents.count == 1 && s.document("doc-other") == nil && s.tasks.count == 1)
        precondition(s.activeBookings.count == 1 && !s.activeBookings[0].documentsReady)
        let missing = try snapshot(docs: [requirement], members: Array(roster().dropLast()))
        precondition(missing == nil)
        let stale = try snapshot(docs: [requirement], docRevision: 8)
        precondition(stale == nil)
        let dup = try snapshot(docs: [requirement, requirement])
        precondition(dup == nil)
        var wrongPerson = requirement; wrongPerson["client"] = ids[1]
        let wrong = try snapshot(docs: [wrongPerson])
        precondition(wrong == nil)
        let d = s.documents[0]
        let bytes = Data("%PDF-test%%EOF".utf8)
        let upload = G.Command.upload(document: d, bytes: bytes)
        precondition(upload.allowed(in: s, role: "operator", legal: "verified", now: now))
        precondition(!upload.allowed(in: s, role: "viewer", legal: "verified", now: now))
        let otherDoc = try decode(G.Document.self, unrelated)
        precondition(!G.Command.upload(document: otherDoc, bytes: bytes).allowed(in: s, role: "owner", legal: "verified", now: now))
        let encoded = try upload.encode(revision: 7, requestID: key)
        let replay = try upload.encode(revision: 7, requestID: key)
        precondition(encoded == replay)
        let body = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        precondition(Set(body.keys) == Set(["requestID", "revision", "id", "content"]))
        precondition(!G.base64(bytes).contains("="))
        let receipt = try decode(S.Receipt.self, ["ok": true, "id": d.id, "revision": 8, "replayed": true])
        precondition(upload.matches(receipt, revision: 7) && !upload.matches(receipt, revision: 8))
        var submitted = requirement; submitted["status"] = "submitted"; submitted["file"] = "file-v1"
        submitted["mime"] = "application/pdf"; submitted["uploadedBy"] = "owner"
        let after = try snapshot(docs: [submitted], revision: 8)!
        precondition(upload.observed(id: d.id, in: after))
        let doc = after.documents[0]
        let file = try decode(G.File.self, ["ok": true, "content": G.base64(bytes), "mime": "application/pdf", "revision": 8])
        precondition(file.verified(for: doc, revision: 8) == bytes)
        precondition(file.verified(for: doc, revision: 7) == nil)
        let review = G.Command.review(document: doc, status: .approved)
        precondition(!review.allowed(in: after, role: "operator", legal: "verified", now: now))
        precondition(review.allowed(in: after, role: "admin", legal: "verified", now: now))
        var approved = submitted; approved["status"] = "approved"
        let ready = try snapshot(ready: true, docs: [approved], revision: 9)!
        precondition(review.observed(id: doc.id, in: ready))
        let advance = G.Command.transition(booking: booking, status: .documentsReady)
        precondition(!advance.allowed(in: s, role: "owner", legal: "verified", now: now))
        precondition(advance.allowed(in: ready, role: "owner", legal: "verified", now: now))
        let prepared = try snapshot(ready: true, state: "documents_ready", docs: [approved], revision: 10)!
        let travel = G.Command.transition(booking: booking, status: .traveling)
        precondition(!travel.allowed(in: prepared, role: "owner", legal: "verified", now: now))
        precondition(travel.allowed(in: prepared, role: "owner", legal: "verified", now: now + 1000))
        precondition(!G.Command.complete("other-task").allowed(in: s, role: "owner", legal: "verified", now: now))
        precondition(G.Command.complete("task-1").allowed(in: s, role: "operator", legal: "verified", now: now))
        precondition(G.mimeOf(Data(repeating: 0, count: G.maxFile + 1)) == nil)
        precondition(G.mimeOf(Data("%PDF-test%%EOF\n".utf8)) == nil)
        precondition(G.mimeOf(Data([255,216,255,1,255,217])) == "image/jpeg")
        precondition(G.definitive(.init(status: 409, code: "DUPLICATE_DOCUMENT")))
        precondition(!G.definitive(.init(status: 429, code: "UNKNOWN")))
        precondition(!G.enabled(config: Data(#"{"agency_group_enabled":true}"#.utf8), salesEnabled: false))
        precondition(G.enabled(config: Data(#"{"agency_group_enabled":true}"#.utf8), salesEnabled: true))
        print("Agency group wire, scope, 50-person roster, CAS and file envelope checks passed")
    }
}
