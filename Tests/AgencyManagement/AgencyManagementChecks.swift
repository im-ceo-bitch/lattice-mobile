import Foundation

/// Offline synthetic fixtures for the exact Business03 calendar/task/margin
/// shapes and operation completion. No network, real accounts or money.
@main
struct AgencyManagementChecks {
    typealias S = AgencySalesContract
    typealias G = AgencyGroupContract
    typealias M = AgencyManagementContract
    static func main() throws {
        let now = 1_800_000_000, rev = 7
        let a = "group-a", b = "group-b", traveling = "traveling-booking", completed = "completed-booking"
        let ids = (0..<50).map { "person-" + String($0) }
        func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
            try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
        }
        func env<T: Decodable>(_ type: T.Type, _ data: Any, revision: Int = 7, clock: Int = 1_800_000_000, updated: Int? = nil) throws -> S.Envelope<T> {
            try decode(S.Envelope<T>.self, ["ok": true, "revision": revision, "asOf": clock,
                "updatedAt": updated ?? now - 1, "data": data])
        }
        func group(_ id: String, occupied: Int) -> [String: Any] {
            ["id": id, "name": id, "code": id, "terms": "v1", "capacity": 60,
             "start": now - 1_000, "end": now - 100, "cutoff": now - 3_000, "occupied": occupied, "free": 60 - occupied]
        }
        let persons: [[String: Any]] = ids.map { ["id": $0, "name": "Synthetic " + $0,
            "clientKey": "key-" + $0, "guardian": "", "email": $0 + "@example.invalid", "phone": "",
            "language": "ru", "room": "", "kind": "adult"] }
        let price: [String: Any] = ["version": "business-usd-v1", "currency": "USD", "tier": "standard",
            "travelers": 1, "adults": 1, "children": 0, "infants": 0, "rooms": 1, "makkahNights": 5, "madinahNights": 0,
            "components": [["code": "visa", "policy": "visa_submission", "amount": 90_000]],
            "services": 90_000, "support9": 8_000, "payment2": 2_000, "rounding": 0, "total": 100_000, "perPerson": 100_000]
        let offer: [String: Any] = ["id": "offer-b", "group": b, "terms": "v1", "people": [ids[0]], "tier": "standard", "mode": "individual",
            "price": price, "version": 1, "rateVersion": 1, "previous": "", "created": now-4_000, "until": now-3_200,
            "state": "booked", "booking": completed]
        var frozen = group(b, occupied: 0)
        frozen["price"] = price; frozen["offer"] = "offer-b"; frozen["rateVersion"] = 1; frozen["offerVersion"] = 1; frozen["mode"] = "individual"
        func sales(done: Bool = false, revision: Int = 7, state: String = "traveling") throws -> S.Snapshot {
            let count = done ? 0 : 50
            let summary: [String: Any] = ["groups": 2, "clients": 50, "occupied": count,
                "activeBookings": done ? 0 : 1, "openTasks": 2, "pendingDocuments": 0, "scope": "workspace_only", "nextDeparture": NSNull()]
            let bookings: [[String: Any]] = [
                ["id": traveling, "group": a, "people": ids, "status": done ? "completed" : state,
                 "until": now-3_200, "created": now-4_000, "snapshot": group(a, occupied: 0), "documentsReady": false],
                ["id": completed, "group": b, "people": [ids[0]], "status": "completed",
                 "until": now-3_200, "created": now-4_000, "snapshot": frozen, "documentsReady": true]
            ]
            return S.Snapshot.assemble(try env(S.Overview.self, summary, revision: revision),
                try env([S.Group].self, [group(a, occupied: count), group(b, occupied: 0)], revision: revision),
                try env([S.Person].self, persons, revision: revision),
                try env([S.Offer].self, [offer], revision: revision),
                try env([S.Booking].self, bookings, revision: revision))!
        }
        let tasks: [[String: Any]] = [
            ["id": "task-a", "title": "Check return", "group": a, "due": now-50, "done": false, "createdBy": "owner"],
            ["id": "task-b", "title": "Check archive", "group": b, "due": now+100, "done": false, "createdBy": "owner"],
            ["id": "done-task", "title": "Done", "group": a, "due": now-50, "done": true, "createdBy": "owner"]
        ]
        var calendar: [[String: Any]] = [ ["type":"task", "id":"task-a", "at":now-50], ["type":"task", "id":"task-b", "at":now+100] ]
        for groupID in [a,b] {
            calendar += [["type":"start", "id":groupID,"at":now-1_000], ["type":"end", "id":groupID,"at":now-100],
                         ["type":"cutoff","id":groupID,"at":now-3_000]]
        }
        let current = try sales()
        func schedule(_ events: [[String: Any]], tasks rows: [[String: Any]]? = nil,
                      revision: Int = 7, clock: Int = 1_800_000_000, updated: Int? = nil) throws -> M.Schedule? {
            M.Schedule.assemble(organizationID: "org", sales: current,
                calendar: try env([M.Event].self, events, revision: revision, clock: clock, updated: updated),
                tasks: try env([G.GroupTask].self, rows ?? tasks))
        }
        let result = try schedule(calendar)!
        precondition(result.events.count == 8 && result.revision == rev)
        precondition(result.group(for: result.events.first { $0.id == "task:task-b" }!) == b)
        let duplicate = try schedule(calendar + [calendar[0]])
        precondition(duplicate == nil)
        let missing = try schedule(Array(calendar.dropLast()))
        precondition(missing == nil)
        let closedTask = try schedule(calendar + [["type":"task","id":"done-task","at":now-50]])
        precondition(closedTask == nil)
        let foreign = try schedule(calendar + [["type":"start","id":"foreign","at":now]])
        precondition(foreign == nil)
        let mixed = try schedule(calendar, revision: rev + 1)
        precondition(mixed == nil)
        let stale = try schedule(calendar, clock: now + 11)
        precondition(stale == nil)
        let updated = try schedule(calendar, updated: now - 2)
        precondition(updated == nil)
        var wrongDate = calendar; wrongDate[0]["at"] = now
        let badDate = try schedule(wrongDate)
        precondition(badDate == nil)
        var wrongTask = tasks; wrongTask[0]["group"] = "foreign"
        let badTask = try schedule(calendar, tasks: wrongTask)
        precondition(badTask == nil)

        let groups = M.outcomes(in: current)
        precondition(groups.first { $0.id == a }?.needsCompletionReview == true)
        precondition(groups.first { $0.id == a }?.isHistorical == false)
        precondition(groups.first { $0.id == b }?.isHistorical == true)
        let after = try sales(done: true, revision: rev + 1)
        precondition(M.outcomes(in: after).first { $0.id == a }?.completedParticipants == 50)
        func scope(_ s: S.Snapshot, done: Bool = false, state: String = "traveling") throws -> G.Snapshot {
            let roster: [[String: Any]] = done ? [] : ids.map { ["client":$0,"booking":traveling,"status":state,"accepted":false] }
            return G.Snapshot.assemble(organizationID: "org", sales: s, groupID: a,
                roster: try env([G.Member].self, roster, revision: s.revision), tasks: try env([G.GroupTask].self, tasks, revision: s.revision),
                selectedClient: nil, documents: nil)!
        }
        let before = try scope(current)
        let ended = G.Command.transition(booking: traveling, status: .completed)
        precondition(ended.isCompletion && ended.allowed(in: before, role: "owner", legal: "verified", now: now))
        precondition(!ended.allowed(in: before, role: "operator", legal: "verified", now: now))
        precondition(!ended.allowed(in: before, role: "owner", legal: "suspended", now: now))
        precondition(!ended.allowed(in: before, role: "admin", legal: "verified", now: now-101))
        let notTraveling = try scope(sales(state: "confirmed"), state: "confirmed")
        precondition(!ended.allowed(in: notTraveling, role: "admin", legal: "verified", now: now))
        let final = try scope(after, done: true)
        precondition(ended.observed(id: traveling, in: final) && !ended.allowed(in: final, role: "owner", legal: "verified", now: now))
        let command = try ended.encode(revision: rev, requestID: "01234567-0123-4567-ABCD-012345678901")
        let body = try JSONSerialization.jsonObject(with: command) as! [String: Any]
        precondition(Set(body.keys) == Set(["id", "status", "revision", "requestID"]) && body["status"] as? String == "completed")
        var quote: [String: Any] = ["supplier":70_000,"markupPercent":40,"markup":28_000,"calculated":100_000,"priceAdjustment":0,
            "componentMargin":20_000,"estimatedMargin":28_000,"components":[["code":"visa","cost":70_000,"retail":90_000,"margin":20_000]]]
        func margin(_ data: [String: Any], revision: Int = 7) throws -> M.MarginReply {
            try decode(M.MarginReply.self, ["ok":true,"revision":revision,"asOf":now,"data":data])
        }
        let savedOffer = current.offer("offer-b")!
        let good = try margin(quote)
        precondition(good.verified(offer: savedOffer, sales: current, role: "owner"))
        precondition(!good.verified(offer: savedOffer, sales: current, role: "operator"))
        precondition(!good.verified(offer: savedOffer, sales: current, role: "viewer"))
        precondition(!good.verified(offer: savedOffer, sales: after, role: "owner"))
        quote["estimatedMargin"] = 999_999
        let falseMargin = try margin(quote)
        precondition(!falseMargin.verified(offer: savedOffer, sales: current, role: "owner"))
        precondition(!M.enabled(config: Data(#"{"agency_management_enabled":true}"#.utf8), groupEnabled: false))
        precondition(!M.enabled(config: Data(#"{}"#.utf8), groupEnabled: true))
        precondition(M.enabled(config: Data(#"{"agency_management_enabled":true}"#.utf8), groupEnabled: true))
        print("Agency Management checks: 50-participant completion, history, exact schedule, manager-only quote projection")
    }
}
