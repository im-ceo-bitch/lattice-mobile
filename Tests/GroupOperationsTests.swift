// Compiled with the original value types by run_group_operations_tests.py.
func check(_ ok: @autoclosure () -> Bool, _ name: String) {
    precondition(ok(), name)
}
let scope = UUID()
let strangers = UUID()
var people = (1...50).map { DepartureParty.Member(clientID: "C\($0)", name: "Identical") }
var batch = GroupDocumentBatch()
let batchRows = (1...50).map { n in
    GroupDocumentBatch.parse("\(n == 50 ? strangers : scope),C\(n == 49 ? 51 : n),visa,V\(n)")
}
batch.prepare(batchRows, group: scope, members: people)
check(batch.preview.filter { $0.reason == nil }.count == 48, "48 exact matches")
check(batch.preview.last?.candidate.client == "", "No foreign ID retained")
batch.confirm(Set(batch.preview.map(\.id)))
check(batch.approved.count == 48 && batch.exceptions.count == 2, "Selective confirmation")
batch.prepare(batchRows, group: scope, members: people)
check(batch.preview.allSatisfy { $0.reason != nil }, "Replay")
let duplicated = GroupDocumentBatch.parse("\(scope),C49,ticket,T1")
batch.prepare([duplicated, GroupDocumentBatch.parse("\(scope),C50,ticket,T1")], group: scope, members: people)
check(batch.preview.allSatisfy { $0.reason != nil }, "Ambiguous document")
batch.prepare([duplicated], group: scope, members: people)
batch.confirm([])
check(batch.approved.count == 48, "No silent selection")
check(GroupDocumentBatch.parse("\(scope),=123,visa,V1").error != nil, "Formula")
var local = GroupOperationsDraft()
var pair = Array(people.prefix(2))
pair[0].room = .together
let adultID = pair[0].id
let childID = pair[1].id
pair[0].companion = childID
pair[1].kind = .child
pair[1].companion = adultID
let pool = GroupOperationsDraft.units(BusinessRoomPlan(twin: 1))
let recommendation = local.propose(city: .makkah, units: pool, people: pair)
check(recommendation.count == 2, "Linked family")
local.stays[.makkah] = .init(assignments: recommendation)
check(!local.roomIssues(city: .makkah, units: pool, people: pair).isEmpty, "Explicit review")
local.stays[.makkah]?.sharingChecked = [adultID,childID]
check(local.roomIssues(city: .makkah, units: pool, people: pair).isEmpty, "Reviewed")
check(local.stays[.madinah] == nil, "Separate cities")
local.needsAccess.insert(childID)
check(!local.roomIssues(city: .makkah, units: pool, people: pair).isEmpty, "Accessibility")
local.stays[.makkah]?.assignments.removeValue(forKey: adultID)
check(local.roomIssues(city: .makkah, units: pool, people: pair).contains { $0.contains("сопровождающий") }, "Child")
check(local.propose(city: .makkah, units: pool, people: pair).isEmpty, "No overwrite")
let plan = BusinessDeparturePlan(product: BusinessTourPlan())
let start = plan.startDate
var flight = GroupOperationsDraft.Visit(service: .flight, label: "flight", start: start, end: start.addingTimeInterval(600), limit: 2, resource: "F")
check(local.visitIssues(flight, plan: plan, people: pair).isEmpty, "Valid flight")
local.apply(flight)
var bus = GroupOperationsDraft.Visit(label: "transfer", start: start, end: flight.end, limit: 2, resource: "B")
check(!local.visitIssues(bus, plan: plan, people: pair).isEmpty, "Flight overlap")
bus.start = flight.end
bus.end = bus.start.addingTimeInterval(900)
check(local.visitIssues(bus, plan: plan, people: pair).isEmpty, "Adjacent")
bus.limit = 1
check(!local.visitIssues(bus, plan: plan, people: pair).isEmpty, "Capacity")
bus.all = false
bus.participants = [childID]
check(!local.visitIssues(bus, plan: plan, people: pair).isEmpty, "Unaccompanied")
flight.resource = "R"
local.apply(flight)
check(local.visits.count == 1 && local.visits.first?.resource == "R", "Replace")
print("Group UI model checks passed")
var snapshot = GroupWorkSnapshot(owner: "alice", revision: 1, work: local)
snapshot.work.documents = batch
snapshot.work.consentChecked = true
snapshot.work.audience = [people[0].id, people[1].id]
snapshot.reconcile([people[0]])
check(snapshot.work.documents.approved.count == 1, "Remove orphaned document matches")
check(snapshot.work.audience == [people[0].id] && !snapshot.work.consentChecked, "Audience invalidation")
let columns = ["A","B","C","D"]
func sheetRow(_ index: Int, _ fields: [String]) -> String {
    let cells = fields.enumerated().map { offset, value in
        "<c r='\(columns[offset])\(index)' t='inlineStr'><is><t>\(value)</t></is></c>"
    }.joined()
    return "<row>" + cells + "</row>"
}
let labels = sheetRow(1, ["group_id","client_id","kind","document_id"])
let fields = sheetRow(2,[scope.uuidString,"001","visa","abc"])
let sheet = "<worksheet><sheetData>" + labels + fields + "</sheetData></worksheet>"
func workbook(_ contents: String) throws -> [GroupDocumentBatch.Candidate] {
    try GroupWorkbook.rows([.init(name:"xl/worksheets/sheet1.xml",data: Data(contents.utf8))])
}
let rows = try workbook(sheet)
check(rows.first?.client == "001", "Leading zeros")
check((try? workbook(sheet.replacingOccurrences(of:"<is>",with:"<f>1</f><is>"))) == nil, "No formulas")
check((try? workbook("<!DOCTYPE x>" + sheet)) == nil, "No DTD")
print("Workbook and selection checks passed")
