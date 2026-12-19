// Executes the actual Foundation-only planning models. No provider network.
func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
var product = BusinessTourPlan()
expect(!product.issues.isEmpty, "Blank product must not appear complete")
product.name = "Safa Comfort"; product.origin = "TAS"; product.source = .mixed
product.flightPlan = "TAS–JED / MED–TAS"
product.makkahHotelPlan = "Planned hotel"; product.madinahHotelPlan = "Planned hotel"
product.transportPlan = "Bus"; product.visaPlan = "Plan"; product.guidePlan = "Plan"
product.conditions = "Revalidate availability before selling"
product.targetPrice = "1250,50"
expect(product.price == Decimal(string: "1250.50"), "Parse decimal amount")
expect(product.issues.isEmpty, "Planning validation")
for bad in ["0", "-1", "1.111", "1e5", "NaN", "1,000.50", "100000000", ""] {
    expect(BusinessPlanningRules.price(bad) == nil, "Invalid planned price: " + bad)
}
var departure = BusinessDeparturePlan(product: product)
expect(departure.maximum == 50 && departure.price == nil, "Capacity plan only; no stale product price")
let frozen = departure.product
product.name = "Changed product"; product.targetPrice = "2000"
expect(departure.product == frozen, "Existing plan retains product value snapshot")
departure.minimum = 51; departure.maximum = 50
expect(departure.issues.contains { $0.contains("Минимум") }, "Invalid capacity")
departure.minimum = 10
departure.salesDeadline = departure.startDate
expect(departure.issues.contains { $0.contains("Дедлайн") }, "Deadline before departure")
departure.salesDeadline = BusinessPlanningRules.plusDays(-7, to: departure.startDate)
departure.targetPrice = "1400"; departure.flightResource = "48 requested"; departure.hotelResource = "Plan"
departure.transferResource = "Plan"; departure.visaResource = "Plan"; departure.guideResource = "Plan"
var capacity = BusinessCapacityPlan()
capacity.makkah.twin = 25
capacity.madinah.quad = 12
capacity.flightSeats = 50; capacity.returnSeats = 50
capacity.vehicles = [BusinessVehiclePlan(count: 2, seats: 25)]
expect(capacity.gaps(target: 50, madinahIncluded: true) == ["Медина · не хватает 2 мест"], "Medina deficit")
expect(capacity.gaps(target: 50, madinahIncluded: false).isEmpty, "Makkah-only route")
capacity.madinah.twin = 1
departure.capacityPlan = capacity
expect(!departure.issues.isEmpty, "Missing responsible role")
departure.responsibleRole = "Manager"
expect(departure.issues.isEmpty, "Valid departure plan is not a live group")
let repeated = departure.duplicate()
expect(repeated.capacityPlan == nil, "Do not carry over capacity")
expect(repeated.id != departure.id && repeated.revision == 0 && repeated.flightResource.isEmpty && repeated.price == nil, "Repeat cannot copy provider availability or price")
expect(repeated.maximum == departure.maximum && repeated.product == departure.product, "Reusable product and desired capacity")
let productCopy = product.duplicate()
expect(productCopy.id != product.id && productCopy.price == nil, "Duplicate requires repricing")
let encoded = try JSONEncoder().encode(departure)
let decoded = try JSONDecoder().decode(BusinessDeparturePlan.self, from: encoded)
expect(decoded == departure, "Durable draft snapshot round trip")
expect(!decoded.archived, "Archiving is independent of sales")
var rescheduled = departure
let newStart = BusinessPlanningRules.plusDays(12, to: departure.startDate)
rescheduled.moveStart(to: newStart)
expect(rescheduled.endDate == rescheduled.plannedEnd, "Linked dates move")
expect(rescheduled.salesDeadline == BusinessPlanningRules.plusDays(-7, to: newStart), "Automatic deadline")
let custom = BusinessPlanningRules.plusDays(-12, to: newStart)
rescheduled.salesDeadline = custom
rescheduled.moveStart(to: departure.startDate)
expect(rescheduled.salesDeadline == custom, "Keep custom sales date")
var newer = product
newer.revision = 4
newer.makkahNights = 10
rescheduled.adopt(newer)
expect(rescheduled.product == newer && rescheduled.price == nil && rescheduled.capacityPlan == nil, "Replace and reset")
expect(rescheduled.endDate == rescheduled.plannedEnd && rescheduled.hotelResource.isEmpty, "Refresh dates and hotel")
expect(departure.product == frozen && departure.capacityPlan == capacity, "Original untouched")
var party = DepartureParty()
let a = DepartureParty.Member(clientID: "000101", name: "A")
var b = DepartureParty.Member(clientID: "000102", name: "B")
expect(party.add(a, limit: 2), "First adult")
expect(!party.add(DepartureParty.Member(clientID: "000101", name: "Other"), limit: 2), "Repeated identity")
expect(party.matchingName(" a "), "Detect homonym")
expect(party.add(b, limit: 2), "Second adult")
expect(!party.add(DepartureParty.Member(clientID: nil, name: "C"), limit: 2), "Limit")
expect(party.estimate(at: 1250) == 2500, "Exact planning total")
b.kind = .child
party.update(b)
expect(!party.issues.isEmpty && party.estimate(at: 1250) == nil, "Do not invent child price")
b.companion = a.id
party.update(b)
expect(party.issues.isEmpty, "Linked child")
party.remove(a.id)
expect(party.members.first?.companion == nil && !party.issues.isEmpty, "No orphaned link")
let header = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
let row = "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
expect(PassportNameReader.extract([header,row]) == "ANNA MARIA ERIKSSON", "TD3 test name")
expect(PassportNameReader.extract([header,row,row]) == nil, "Ambiguous input")
expect(PassportNameReader.extract([header,String(row.dropLast())]) == nil, "Truncated")
for index in [0,9,13,19,21,27,28,42,43] {
    var bytes = Array(row.utf8)
    bytes[index] = bytes[index] == 48 ? 49 : 48
    expect(PassportNameReader.extract([header,String(decoding: bytes, as: UTF8.self)]) == nil, "Invalid check at " + String(index))
}
var contacts = DepartureParty()
var adult = DepartureParty.Member(clientID: nil, name: "A", phone: "+998 90 123 45 67", language: "uz")
expect(adult.contactIssue == nil && contacts.add(adult, limit: 1), "Valid adult contact")
adult.reviewed = true
contacts.update(adult)
expect(contacts.members.first?.reviewed == true, "Confirmed fields")
adult.email = "invalid"
contacts.update(adult)
expect(contacts.members.first?.reviewed == false && adult.contactIssue != nil, "Changed contact requires review")
adult.email = "a@example.org"
adult.phone = ""
expect(adult.contactIssue == nil, "Email contact")
adult.phone = "++9980000000"
expect(adult.contactIssue != nil, "Malformed number")
var picks = DepartureSelections()
let key = departure.id
picks.replace(party, for: key, login: "first")
expect(picks.party(for: key, login: "first").members.count == 1, "Return to group")
expect(picks.party(for: departure.duplicate().id, login: "first").members.isEmpty, "No passengers on repeat")
expect(picks.party(for: key, login: "second").members.isEmpty, "Account isolation")
picks.replace(party, for: key, login: "second")
expect(picks.party(for: key, login: "first").members.isEmpty, "Previous scope cleared")
picks.remove(key)
expect(picks.party(for: key, login: "second").members.isEmpty, "Archive clears selection")
expect(departure.issues == departure.product.issues + departure.scheduleIssues + departure.resourceIssues + departure.salesIssues, "One validation source")
var demo = OperatorWalkthroughState()
let clock = Date(timeIntervalSince1970: 100)
expect(demo.used == 43 && demo.available == 7, "Initial load")
demo.hold(now: clock)
expect(demo.used == 45 && demo.people.count == 2 && Set(demo.people).count == 2, "Two separate participants")
demo.hold(now: clock.addingTimeInterval(40))
expect(demo.used == 45 && demo.expiresAt == clock.addingTimeInterval(120), "Retry does not extend")
demo.reviewed = true
demo.complete(now: clock.addingTimeInterval(120))
expect(demo.used == 43 && !demo.accepted, "Cannot confirm at expiry")
demo.lastSeatTaken()
demo.hold(now: clock)
expect(demo.reserved == 0 && demo.used == 50 && !demo.accepted, "Conflict")
demo = OperatorWalkthroughState()
demo.waiting = true
demo.hold(now: clock)
expect(demo.reserved == 0, "Waitlist is not a hold")
demo.waiting = false
demo.hold(now: clock)
demo.complete(now: clock)
expect(!demo.accepted, "No implicit approval")
demo.reviewed = true
demo.priceChanged = true
demo.complete(now: clock)
expect(!demo.accepted, "Changed rate")
demo.priceChanged = false
demo.complete(now: clock)
demo.unitPrice = 5000
expect(demo.accepted && demo.total == 2500 && !demo.expire(now: clock.addingTimeInterval(150)), "Confirmed demo terms")
demo.invitation.issue()
demo.invitation.respond(version: 1, personal: false)
expect(demo.invitation.phase == .issued, "Shared QR cannot join")
demo.invitation.revoke()
demo.invitation.respond(version: 1, personal: true)
expect(demo.invitation.phase == .revoked, "Revoked invitation")
demo.invitation.issue()
demo.invitation.respond(version: 1, personal: true)
expect(demo.invitation.phase == .issued, "Old personal invitation")
demo.invitation.respond(version: 2, personal: true)
expect(demo.invitation.phase == .joined, "Current personal invitation")
print("Business tour planning behavioral checks passed")
