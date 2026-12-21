import Foundation

/// Synthetic scope and logistics worksheet checks; no network.
@main
struct AgencyLogisticsChecks {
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
            let child = id == ids[1]
            return ["id": id, "name": "Synthetic " + id, "clientKey": "key-" + id,
                    "guardian": child ? ids[0] : "", "email": child ? "" : id + "@example.invalid",
                    "phone": "", "language": "ru", "room": "", "kind": child ? "child" : "adult"]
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

        let state = try snapshot(docs: [requirement, unrelated])!
        typealias L = AgencyLogisticsDraft
        let scope = L.Scope(state)!
        precondition(scope.guests.count == 50)
        let adult = booking + ":" + ids[0], child = booking + ":" + ids[1]
        let pair: Set<String> = [adult, child]
        precondition(scope.unaccompanied([child]).count == 1)
        precondition(scope.unaccompanied(pair).isEmpty)
        var draft = L(scope: scope)
        precondition(draft.matches(state))
        let held = try snapshot(state: "held", docs: [requirement])!
        precondition(L.Scope(held)?.guests.isEmpty == true && !draft.matches(held))
        precondition(draft.configure(.makkah, coverage: .included, hotel: "Test Makkah", start: scope.start, end: scope.start + 500))
        precondition(draft.configure(.madinah, coverage: .included, hotel: "Test Madinah", start: scope.start + 500, end: scope.end))
        precondition(draft.addRooms(.makkah, count: 12, capacity: 4, accessible: false))
        precondition(draft.stay(.makkah).seats == 48)
        precondition(draft.stayIssues(.makkah, draft.stay(.makkah)).contains("Недостаточно мест в введённом номерном фонде."))
        precondition(draft.addRooms(.makkah, count: 1, capacity: 2, accessible: true))
        precondition(draft.stay(.makkah).seats == 50 && draft.stay(.madinah).rooms.isEmpty)
        precondition(draft.addRooms(.madinah, count: 12, capacity: 4, accessible: false))
        precondition(draft.addRooms(.madinah, count: 1, capacity: 2, accessible: true))
        let a = draft.stay(.makkah).rooms[0].id, b = draft.stay(.makkah).rooms[12].id
        let med = draft.stay(.madinah).rooms[12].id
        precondition(!draft.move(.makkah, members: [child], to: a))
        precondition(draft.move(.makkah, members: pair, to: a))
        precondition(!draft.move(.makkah, members: [adult], to: nil)) // can't strand child
        precondition(!draft.reviewRoom(.makkah, id: a, checked: true))
        precondition(draft.categorize(.makkah, id: a, category: .family))
        precondition(draft.reviewRoom(.makkah, id: a, checked: true))
        precondition(draft.move(.makkah, members: pair, to: b))
        precondition(!draft.stay(.makkah).rooms[12].reviewed)
        precondition(draft.move(.madinah, members: pair, to: med))
        precondition(draft.stay(.makkah).assigned == pair && draft.stay(.madinah).assigned == pair)
        precondition(draft.setAccessibility(.makkah, guests: [adult]))
        precondition(!draft.move(.makkah, members: pair, to: a))
        precondition(!draft.move(.makkah, members: pair.union([booking + ":" + ids[2]]), to: b))
        precondition(!draft.removeRoom(.makkah, id: b))
        precondition(!draft.move(.makkah, members: ["other-booking:person-1"], to: a))
        let rest = scope.guests.filter { !pair.contains($0.id) }.map(\.id)
        for i in 0..<12 {
            let room = draft.stay(.makkah).rooms[i].id
            precondition(draft.move(.makkah, members: Set(rest[(i*4)..<(i*4+4)]), to: room))
        }
        precondition(draft.stay(.makkah).assigned.count == 50)
        var bus = L.Event(kind: .transfer, start: scope.start, end: scope.start + 200)
        bus.title = "Test Jeddah Makkah"; bus.resource = "bus_1"; bus.contactLabel = "Test provider"
        bus.from = "Jeddah"; bus.to = "Makkah"; bus.meeting = "Test point"; bus.guests = scope.ids
        bus.capacity = 50; bus.escortSeats = 1
        precondition(!draft.saveEvent(bus))
        bus.capacity = 51
        precondition(draft.saveEvent(bus))
        var overlap = bus; overlap.id = UUID(); overlap.resource = "bus_2"
        precondition(!draft.saveEvent(overlap)) // same passengers at same time
        overlap.guests = pair; overlap.resource = "BUS_1"
        precondition(!draft.saveEvent(overlap))
        overlap.start = bus.end; overlap.end = bus.end + 100
        precondition(draft.saveEvent(overlap))
        var guide = L.Event(kind: .guide, start: scope.start, end: scope.start + 100)
        guide.title = "Test guide"; guide.resource = "guide_1"; guide.contactLabel = "Test Guide"
        guide.meeting = "Test point"; guide.languages = "ru, uz"; guide.guests = scope.ids
        precondition(draft.saveEvent(guide)) // guide may accompany a transfer
        var conflictingGuide = guide; conflictingGuide.id = UUID(); conflictingGuide.guests = pair
        precondition(!draft.saveEvent(conflictingGuide))
        typealias P = AgencyLogisticsContract
        let job: [String: Any] = ["service": "transfer", "provider": "transfer_fixture", "state": "ok", "attempt": 1, "valid_until": now + 100]
        let reply = try decode(P.Reply.self, ["ok": true, "environment": "sandbox", "data": [job]])
        precondition(reply.valid)
        let wrong = try decode(P.Reply.self, ["ok": true, "environment": "production", "data": [job]])
        precondition(!wrong.valid)
        let duplicate = try decode(P.Reply.self, ["ok": true, "environment": "sandbox", "data": [job, job]])
        precondition(!duplicate.valid)
        let projection = P.ProviderRead(organizationID: state.organizationID, groupID: group, bookingID: booking,
                                        groupRevision: state.revision, jobs: reply.data, receivedAt: Date())
        precondition(projection.matches(state))
        let newRevision = try snapshot(docs: [requirement], revision: 8)!
        precondition(!projection.matches(newRevision) && draft.matches(newRevision))
        print("Agency logistics checks: 48 → 50 seats, independent stays, guardian, capacity, overlaps, scoped sandbox projection")
    }
}
