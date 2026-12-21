import Foundation

/// Offline logic-only checks, using the production Codable models and exact
/// Rust CONTRACT_03/04 wire shapes. All people and prices are synthetic.
@main
struct AgencySalesChecks {
    typealias S = AgencySalesContract
    static func main() throws {
        let now = 1_800_000_000
        let start = now + 10_800, end = start + 864_000, cutoff = now + 7200
        let groupID = "group-test"
        let offerID = "offer-test"
        let bookingID = "booking-test"
        let legacyID = "existing-reserve"
        let all = (0..<45).map { "person-" + String($0) }
        let existing = Array(all.prefix(43)), party = Array(all.suffix(2))
        func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(type, from: data)
        }
        func envelope<T: Decodable>(_ payload: Any, _ type: T.Type, rev: Int = 7, at: Int? = nil) throws -> S.Envelope<T> {
            try decode(S.Envelope<T>.self, ["ok": true, "revision": rev, "asOf": at ?? now, "updatedAt": now - 1, "data": payload])
        }
        let groupBase: [String: Any] = ["id": groupID, "name": "Safa Comfort", "code": "0021", "terms": "terms-v1",
                                       "capacity": 50, "start": start, "end": end, "cutoff": cutoff]
        func group(_ occupied: Int) -> [String: Any] {
            var value = groupBase; value["occupied"] = occupied; value["free"] = 50 - occupied
            return value
        }
        let people: [[String: Any]] = all.enumerated().map { index, id in
            ["id": id, "name": "Test " + String(index), "clientKey": "key-" + String(index),
             "kind": "adult", "guardian": "", "email": id + "@example.invalid", "phone": "", "language": "ru", "room": "unspecified"]
        }
        let price: [String: Any] = [
            "version": "business-usd-v1", "tier": "comfort", "currency": "USD", "travelers": 2,
            "adults": 2, "children": 0, "infants": 0, "rooms": 1, "makkahNights": 7, "madinahNights": 3,
            "components": [
                ["code": "flight_roundtrip", "amount": 100000, "policy": "supplier_tariff"],
                ["code": "makkah_hotel", "amount": 50000, "policy": "supplier_tariff"],
                ["code": "madinah_hotel", "amount": 29817, "policy": "supplier_tariff"]
            ],
            "services": 179817, "support9": 16183, "payment2": 4000, "rounding": 0,
            "total": 200000, "perPerson": 100000
        ]
        let priceModel = try decode(S.Price.self, price)
        precondition(priceModel.valid && S.dollars(priceModel.total) == Decimal(2000))
        var invalidPrice = price; invalidPrice["total"] = 200001
        let badPrice = try decode(S.Price.self, invalidPrice)
        precondition(!badPrice.valid)
        invalidPrice = price; invalidPrice["currency"] = "SAR"
        let currencyPrice = try decode(S.Price.self, invalidPrice)
        precondition(!currencyPrice.valid)
        let offer: [String: Any] = ["id": offerID, "group": groupID, "people": party, "terms": "terms-v1",
                                   "tier": "comfort", "mode": "individual", "price": price, "version": 1,
                                   "previous": "", "rateVersion": 1, "state": "open", "created": now - 100, "until": now + 500]
        let legacy: [String: Any] = ["id": legacyID, "group": groupID, "people": existing,
                                    "status": "held", "until": now + 500, "created": now - 100,
                                    "snapshot": groupBase, "documentsReady": false]
        func overview(_ occupied: Int, _ active: Int) -> [String: Any] {
            ["groups": 1, "clients": people.count, "occupied": occupied, "activeBookings": active,
             "openTasks": 0, "pendingDocuments": 0, "revenue": NSNull(), "scope": "workspace_only",
             "nextDeparture": ["type": "start", "id": groupID, "at": start]]
        }
        func snapshot(occupied: Int, active: Int, offers: [[String: Any]], bookings: [[String: Any]],
                      revision: Int = 7, groupsRevision: Int? = nil, groupsAt: Int? = nil) throws -> S.Snapshot? {
            let summary = try envelope(overview(occupied, active), S.Overview.self, rev: revision)
            let groups = try envelope([group(occupied)], [S.Group].self, rev: groupsRevision ?? revision, at: groupsAt)
            let persons = try envelope(people, [S.Person].self, rev: revision)
            let offers = try envelope(offers, [S.Offer].self, rev: revision)
            let bookings = try envelope(bookings, [S.Booking].self, rev: revision)
            return S.Snapshot.assemble(summary, groups, persons, offers, bookings)
        }
        guard let before = try snapshot(occupied: 43, active: 1, offers: [offer], bookings: [legacy]) else {
            preconditionFailure("Valid server snapshot")
        }
        guard let groupModel = before.group(groupID), let seatCount = before.seats(groupModel) else { preconditionFailure("Seats") }
        precondition(seatCount == .init(confirmed: 0, held: 43, free: 7))
        precondition(S.canRead(role: "viewer", legal: "verified"))
        precondition(!S.canWrite(role: "viewer", legal: "verified"))
        precondition(!S.canRead(role: "owner", legal: "suspended"))
        precondition(!S.enabled(config: Data(#"{"agency_sales_enabled":false}"#.utf8), identityEnabled: true))
        precondition(!S.enabled(config: Data(#"{"agency_sales_enabled":true}"#.utf8), identityEnabled: false))
        precondition(S.enabled(config: Data(#"{"agency_sales_enabled":true}"#.utf8), identityEnabled: true))
        precondition(!S.enabled(config: Data(#"{}"#.utf8), identityEnabled: true))

        let query = S.Command.offer(.init(group: groupID, people: party, tier: .comfort, rooms: 1, mode: .individual, previous: nil))
        precondition(query.allowed(in: before, role: "operator", legal: "unverified", now: now))
        let wrongPeople = S.Command.offer(.init(group: groupID, people: [party[0], party[0]], tier: .comfort, rooms: 1, mode: .group, previous: nil))
        precondition(!wrongPeople.allowed(in: before, role: "owner", legal: "verified", now: now))
        let alreadyHeld = S.Command.offer(.init(group: groupID, people: [existing[0], party[0]], tier: .comfort, rooms: 1, mode: .individual, previous: nil))
        precondition(!alreadyHeld.allowed(in: before, role: "operator", legal: "verified", now: now))
        let invalidRooms = S.Command.offer(.init(group: groupID, people: party, tier: .comfort, rooms: 3, mode: .individual, previous: nil))
        precondition(!invalidRooms.allowed(in: before, role: "operator", legal: "verified", now: now))
        let key = "01234567-0123-4567-ABCD-012345678901"
        let queryData = try query.encode(revision: 7, requestID: key)
        let body = try JSONSerialization.jsonObject(with: queryData) as! [String: Any]
        precondition(Set(body.keys) == Set(["requestID", "revision", "group", "people", "tier", "rooms", "mode"]))
        precondition(body["people"] as? [String] == party)
        let repeated = try query.encode(revision: 7, requestID: key)
        precondition(queryData == repeated)
        let reserve = S.Command.reserve(.init(group: groupID, people: party, offer: offerID))
        precondition(reserve.allowed(in: before, role: "operator", legal: "unverified", now: now))
        precondition(!reserve.allowed(in: before, role: "viewer", legal: "verified", now: now))
        precondition(!reserve.allowed(in: before, role: "operator", legal: "verified", now: now + 600))
        let wrongOffer = S.Command.reserve(.init(group: groupID, people: party.reversed().map { $0 }, offer: offerID))
        precondition(!wrongOffer.allowed(in: before, role: "operator", legal: "verified", now: now))
        let reserveData = try reserve.encode(revision: 7, requestID: key)
        let reserveBody = try JSONSerialization.jsonObject(with: reserveData) as! [String: Any]
        precondition(Set(reserveBody.keys) == Set(["requestID", "revision", "group", "people", "offer"]))
        let receipt = try decode(S.Receipt.self, ["ok": true, "id": bookingID, "revision": 8, "replayed": true])
        precondition(receipt.matches(revision: 7, command: reserve))
        precondition(!receipt.matches(revision: 8, command: reserve))
        precondition(!receipt.matches(revision: 7, command: .cancel(legacyID)))
        precondition(S.Rejected(status: 409, code: "STALE_REVISION").definitive)
        precondition(!S.Rejected(status: 409, code: "IDEMPOTENCY_CONFLICT").definitive)
        precondition(!S.Rejected(status: 429, code: "UNKNOWN_EDGE_ERROR").definitive)

        var bookedOffer = offer; bookedOffer["state"] = "booked"; bookedOffer["booking"] = bookingID
        var frozen = groupBase
        frozen["price"] = price; frozen["offer"] = offerID; frozen["mode"] = "individual"
        frozen["offerVersion"] = 1; frozen["rateVersion"] = 1
        var createdBooking: [String: Any] = ["id": bookingID, "group": groupID, "people": party,
            "status": "held", "until": now + 500, "created": now - 10, "snapshot": frozen, "documentsReady": false]
        guard let after = try snapshot(occupied: 45, active: 2, offers: [bookedOffer], bookings: [legacy, createdBooking], revision: 8),
              let afterGroup = after.group(groupID) else { preconditionFailure("Server read-back") }
        precondition(after.seats(afterGroup) == S.Snapshot.SeatBreakdown(confirmed: 0, held: 45, free: 5))
        precondition(reserve.observed(id: receipt.id, in: after))
        precondition(!reserve.allowed(in: after, role: "operator", legal: "verified", now: now))
        let confirm = S.Command.confirm(bookingID)
        precondition(confirm.allowed(in: after, role: "owner", legal: "verified", now: now))
        precondition(!confirm.allowed(in: after, role: "owner", legal: "unverified", now: now))
        precondition(!confirm.allowed(in: after, role: "operator", legal: "verified", now: now))
        precondition(!S.Command.confirm(legacyID).allowed(in: after, role: "owner", legal: "verified", now: now))
        let confirmBody = try JSONSerialization.jsonObject(with: confirm.encode(revision: 8, requestID: key)) as! [String: Any]
        precondition(Set(confirmBody.keys) == Set(["requestID", "revision", "id", "status"]))
        precondition(confirmBody["status"] as? String == "confirmed")
        createdBooking["status"] = "confirmed"
        guard let confirmed = try snapshot(occupied: 45, active: 2, offers: [bookedOffer], bookings: [legacy, createdBooking], revision: 9),
              let confirmedGroup = confirmed.group(groupID) else { preconditionFailure("Confirmation snapshot") }
        precondition(confirmed.seats(confirmedGroup) == S.Snapshot.SeatBreakdown(confirmed: 2, held: 43, free: 5))
        precondition(confirm.observed(id: bookingID, in: confirmed))
        precondition(!S.Command.cancel(bookingID).allowed(in: confirmed, role: "owner", legal: "verified", now: now))
        // Alternative branch: a held reservation is cancelled, not refunded.
        createdBooking["status"] = "cancelled"
        guard let cancelled = try snapshot(occupied: 43, active: 1, offers: [bookedOffer], bookings: [legacy, createdBooking], revision: 9),
              let cancelledGroup = cancelled.group(groupID) else { preconditionFailure("Cancellation snapshot") }
        precondition(cancelled.seats(cancelledGroup)?.free == 7)
        precondition(S.Command.cancel(bookingID).observed(id: bookingID, in: cancelled))

        let mixedRev = try snapshot(occupied: 43, active: 1, offers: [offer], bookings: [legacy], groupsRevision: 8)
        precondition(mixedRev == nil)
        let badCounts = try snapshot(occupied: 42, active: 1, offers: [offer], bookings: [legacy])
        precondition(badCounts == nil)
        let mixedClock = try snapshot(occupied: 43, active: 1, offers: [offer], bookings: [legacy], groupsAt: now + 20)
        precondition(mixedClock == nil)
        var expired = legacy; expired["until"] = now - 1
        let staleHold = try snapshot(occupied: 43, active: 1, offers: [offer], bookings: [expired])
        precondition(staleHold == nil)
        var duplicate = legacy; duplicate["id"] = "duplicate-hold"
        let doubleBooked = try snapshot(occupied: 43, active: 2, offers: [offer], bookings: [legacy, duplicate])
        precondition(doubleBooked == nil)
        let viewerReply = try envelope(overview(43, 1), S.Overview.self)
        guard let viewer = S.Snapshot.viewerSnapshot(viewerReply) else { preconditionFailure("Viewer") }
        precondition(viewer.overviewOnly && viewer.people.isEmpty && viewer.bookings.isEmpty && viewer.offers.isEmpty)
        precondition(!reserve.allowed(in: viewer, role: "owner", legal: "verified", now: now))
        let client = S.Command.client(.init(name: "Synthetic", clientKey: UUID().uuidString, guardian: "",
            email: "test@example.invalid", phone: "", language: "ru", room: "unspecified", kind: .adult, reviewed: true))
        precondition(client.allowed(in: before, role: "operator", legal: "unverified", now: now))
        let child = S.Command.client(.init(name: "Synthetic child", clientKey: UUID().uuidString, guardian: "",
            email: "", phone: "", language: "ru", room: "together", kind: .child, reviewed: true))
        precondition(!child.allowed(in: before, role: "operator", legal: "unverified", now: now))
        let groupCommand = S.Command.group(.init(name: "Next", code: "0022", terms: "terms-v2",
                                                start: start, end: end, cutoff: cutoff, capacity: 20))
        precondition(groupCommand.allowed(in: before, role: "admin", legal: "unverified", now: now))
        precondition(!groupCommand.allowed(in: before, role: "operator", legal: "verified", now: now))
        print("Agency sales native value checks passed: 43 → 45 → confirmed/cancelled, wire and revision fences")
    }
}
