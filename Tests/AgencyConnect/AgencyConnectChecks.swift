import Foundation

/// Synthetic Connect wire fixtures; no live request or secret.
@main
struct AgencyConnectChecks {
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
            let child = id == ids[1], noEmail = id == ids[2]
            return ["id": id, "name": "Synthetic " + id, "clientKey": "key-" + id,
                    "guardian": child ? ids[0] : "", "email": (child || noEmail) ? "" : id + "@example.invalid",
                    "phone": noEmail ? "+99800000000" : "", "language": "ru", "room": "", "kind": child ? "child" : "adult"]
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
            ids.enumerated().map { i, id in ["client": id, "booking": booking, "status": state, "accepted": i >= 3 && i < 48] }
        }
        let tasks: [[String: Any]] = [
            ["id": "task-1", "title": "Check test fixture", "group": group, "due": now + 100, "done": false, "createdBy": "owner"],
            ["id": "other-task", "title": "Other group", "group": other, "due": now + 100, "done": false, "createdBy": "owner"]
        ]
        let requirement: [String: Any] = ["id": "doc-1", "label": "Synthetic PDF", "booking": booking, "client": ids[0], "status": "required"]
        let unrelated: [String: Any] = ["id": "doc-other", "label": "Other booking", "booking": history, "client": ids[0], "status": "required"]
        func snapshot(ready: Bool = false, state: String = "confirmed", docs: [[String: Any]], members: [[String: Any]]? = nil,
                      revision: Int = 7, docRevision: Int? = nil, selected: String? = nil, activity: [[String: Any]]? = nil, activityRevision: Int? = nil) throws -> G.Snapshot? {
            let selected = selected ?? ids[0]
            return G.Snapshot.assemble(organizationID: "org-test", sales: try sales(ready: ready, state: state, rev: revision),
                groupID: group, roster: try envelope([G.Member].self, members ?? roster(state), rev: revision),
                tasks: try envelope([G.GroupTask].self, tasks, rev: revision), selectedClient: selected,
                documents: try envelope([G.Document].self, docs, rev: docRevision ?? revision),
                activity: try activity.map { try envelope([AgencyConnectContract.Activity].self, $0, rev: activityRevision ?? revision) })
        }

        typealias C = AgencyConnectContract
        let activity: [[String: Any]] = [
            ["id": "event-group", "action": "groups", "target": group, "at": now-1, "read": false],
            ["id": "event-invite", "action": "invite", "target": booking, "at": now-1, "read": false],
            ["id": "event-other", "action": "participate", "target": history, "at": now-1, "read": false],
            ["id": "event-doc", "action": "documents", "target": "doc-1", "at": now-1, "read": false],
            ["id": "event-task", "action": "tasks", "target": "task-1", "at": now-1, "read": false],
            ["id": "event-other-task", "action": "tasks", "target": "other-task", "at": now-1, "read": false]
        ]
        let s = try snapshot(docs: [requirement], activity: activity)!
        let activityIDs = Set(s.activity!.map(\.id))
        precondition(activityIDs == Set(["event-group", "event-invite", "event-task"]))
        let mixed = try snapshot(docs: [requirement], activity: activity, activityRevision: 8)
        precondition(mixed == nil)
        let duplicated = try snapshot(docs: [requirement], activity: activity + [activity[0]])
        precondition(duplicated == nil)
        func member(_ i: Int, in state: G.Snapshot) -> G.Member { state.members.first { $0.client == ids[i] }! }
        let adult = member(0, in: s), child = member(1, in: s), noEmail = member(2, in: s), accepted = member(4, in: s)
        let invite = G.Command.invite(adult)
        precondition(invite.allowed(in: s, role: "operator", legal: "verified", now: now))
        precondition(!invite.allowed(in: s, role: "viewer", legal: "verified", now: now))
        precondition(!G.Command.invite(child).allowed(in: s, role: "owner", legal: "verified", now: now))
        precondition(!G.Command.invite(noEmail).allowed(in: s, role: "owner", legal: "verified", now: now))
        precondition(!G.Command.withdraw(accepted).allowed(in: s, role: "owner", legal: "verified", now: now))
        let held = try snapshot(state: "held", docs: [requirement])!
        precondition(!C.eligible(member(0, in: held), in: held, now: now + 200))
        let traveling = try snapshot(state: "traveling", docs: [requirement])!
        precondition(!C.eligible(member(0, in: traveling), in: traveling, now: now))
        let body = try invite.encode(revision: 7, requestID: key)
        let repeatBody = try invite.encode(revision: 7, requestID: key)
        precondition(body == repeatBody)
        let encoded = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        precondition(Set(encoded.keys) == Set(["requestID", "revision", "booking", "client"]))
        // Synthetic all-zero bytes are a fixture only; real token comes from Rust.
        let token = G.base64(Data(repeating: 0, count: 32))
        precondition(C.validToken(token) && !C.validToken(String(token.dropLast()) + "B") && !C.validToken("test"))
        let first = try decode(G.WriteReply.self, ["ok": true, "id": booking, "revision": 8, "replayed": false, "token": token])
        let replay = try decode(G.WriteReply.self, ["ok": true, "id": booking, "revision": 8, "replayed": true])
        let malformed = try decode(G.WriteReply.self, ["ok": true, "id": booking, "revision": 8, "replayed": false])
        let replayWithSecret = try decode(G.WriteReply.self, ["ok": true, "id": booking, "revision": 8, "replayed": true, "token": token])
        precondition(first.valid(for: invite, revision: 7) && replay.valid(for: invite, revision: 7))
        precondition(!malformed.valid(for: invite, revision: 7) && !replayWithSecret.valid(for: invite, revision: 7))
        let after = try snapshot(docs: [requirement], revision: 8, activity: activity)!
        let qr = C.initialPayload(command: invite, receipt: first, submittedRevision: 7, beforeOrgID: "org-test", groupID: group, after: after, now: now)!
        let payload = try JSONSerialization.jsonObject(with: qr.encode()) as! [String: String]
        precondition(Set(payload.keys) == Set(["org", "booking", "client", "token"]))
        precondition(C.initialPayload(command: invite, receipt: replay, submittedRevision: 7, beforeOrgID: "org-test", groupID: group, after: after, now: now) == nil)
        precondition(C.initialPayload(command: invite, receipt: first, submittedRevision: 7, beforeOrgID: "other-org", groupID: group, after: after, now: now) == nil)
        let advanced = try snapshot(docs: [requirement], revision: 9)!
        precondition(C.initialPayload(command: invite, receipt: first, submittedRevision: 7, beforeOrgID: "org-test", groupID: group, after: advanced, now: now) == nil)
        var changedRoster = roster(); changedRoster[0]["accepted"] = true
        let alreadyAccepted = try snapshot(docs: [requirement], members: changedRoster, revision: 8)!
        precondition(C.initialPayload(command: invite, receipt: first, submittedRevision: 7, beforeOrgID: "org-test", groupID: group, after: alreadyAccepted, now: now) == nil)
        let event = s.activity!.first { $0.id == "event-invite" }!
        let read = G.Command.readActivity(event)
        precondition(read.allowed(in: s, role: "operator", legal: "verified", now: now))
        let unrelatedEvent = try decode(C.Activity.self, activity[2])
        precondition(!G.Command.readActivity(unrelatedEvent).allowed(in: s, role: "operator", legal: "verified", now: now))
        var readEvents = activity; readEvents[1]["read"] = true
        let readBack = try snapshot(docs: [requirement], revision: 8, activity: readEvents)!
        precondition(read.observed(id: event.id, in: readBack))
        var draft = C.AnnouncementDraft(s)
        draft.title = "Test notice"; draft.text = "Test group message"; draft.audience = [adult.id, accepted.id]
        precondition(draft.valid && draft.acceptedAudienceCount == 1)
        precondition(!draft.matches(alreadyAccepted))
        draft.audience = ["unrelated:person"]
        precondition(!draft.valid)
        precondition(!C.enabled(config: Data(#"{"agency_connect_enabled":true}"#.utf8), groupEnabled: false))
        print("Agency Connect checks: scoped personal QR, replay without token, role and recipient fences, event read-back, local announcement")
    }
}
