"""Source boundaries for Business. Native runtime cases are in GroupOperationsTests.swift."""
from pathlib import Path
import unittest

root=Path(__file__).resolve().parents[2]
def load(name):
    return next((root/'Sources').rglob(name+'.swift')).read_text()
reader=load('GroupDocumentReader')
batch=load('GroupDocumentBatch')
archive=load('GroupArchive')
workspace=load('GroupOperationsWorkspace')
rooms=load('GroupOperationsDraft')
review=load('BusinessOperationsReview')
queue=load('BusinessOperatorOperationsView')
example=load('GroupOperationsExample')

class GroupUI03(unittest.TestCase):
    def test_shared_queue(self):
        self.assertIn('OperatorTaskEntry.queue(store.bookings)',load('OverviewView'))
        for key in ['OperatorTaskEntry.queue(bookings)','seen.insert($0.id)','UmrahPackageDraft.date($0.dueAt)',
                    'entry.deadline','clock = Date()', 'BusinessOperationsReview(bookings: reviewScope)']:
            self.assertIn(key,queue)

    def test_selection_is_not_silently_expanded(self):
        for token in ['ids.isSubset(of: eligible)','selected.formIntersection(available)','preview = true',
                      'response.operation?.bookingID == id','stop(); stale = true','!pending.isEmpty && !stale']:
            self.assertIn(token,review)

    def test_boundaries(self):
        for text in [reader, archive, batch, workspace, rooms, example, load('GroupDocumentReview')]:
            for key in ['UserDefaults','URLSession','APIClient','@AppStorage','write(to:', 'createManualBooking','ShareLink']:
                self.assertNotIn(key,text)
        self.assertIn('acceptsFiles: !demo',workspace)
        self.assertIn('demo: true',example)
        self.assertNotIn('navigation.selections',example)

    def test_documents(self):
        for key in ['group.uuidString', 'used.contains(item.key)', 'slots[item.slot]?.count != 1',
                    'clients.contains(item.client)','keys[item.key]?.count != 1','selection.contains(row.id)',
                    'reason == nil ? item : Candidate','row.reason == nil']:
            self.assertIn(key,batch)
        for key in ['pdf.allowsCopying','markers.count == texts.count','Set(markers).count == 1',
                    'pdf.pageCount <= pages', 'Task.checkCancellation()', 'url.stopAccessingSecurityScopedResource()',
                    'confidence >= 0.95', 'generation = UUID()']:
            self.assertIn(key,reader+load('GroupDocumentReview'))

    def test_archive(self):
        for key in ['flags & ~0x080e','names.insert(name.lowercased())', 'expanded <= min(remaining',
                    'Int(~checksum) == expected', 'count == expanded', '0xa000', 'overlaps(local..<finish)',
                    'parser.shouldResolveExternalEntities = false','!xml.contains("<!")','case "f","mergeCell"',
                    'strings.indices.contains(index)', 'name.split(separator: "/").contains("..")']:
            self.assertIn(key,archive)

    def test_rooms(self):
        for key in ['[City: Stay]','occupants.count > unit.size','companion?.kind != .adult',
                    '!stay.sharingChecked.contains', '!stay.accessible.contains', 'occupied.contains',
                    'stay.assignments[$0.id] != nil', 'guest.room != .together']:
            self.assertIn(key,rooms)
        self.assertIn('current == work.propose',workspace)

    def test_schedule(self):
        for key in ['selected.isSubset(of: known)','min(item.limit, plan.maximum)','other.id != item.id',
                    'item.start < other.end','other.start < item.end', 'visits.removeAll']:
            self.assertIn(key,rooms)
        for key in ['!lock.isLocked, issues.isEmpty', 'BusinessPlanningRules.calendar.timeZone',
                    'work.consentChecked = false', 'people.filter']:
            self.assertIn(key,workspace)

    def test_navigation(self):
        host=load('BusinessTourPlanningView')
        self.assertIn('GroupOperationsWorkspace(plan: draft',host)
        self.assertIn('store.departures.contains(draft)',host)
        self.assertIn('GroupOperationsExample(capacity: scenario.rooms)',load('OperatorPresentation'))
        self.assertIn('GroupDocumentReview(plan: plan',workspace)
        self.assertIn('GroupRoomEditor(city: city',workspace)
        self.assertNotIn('glassEffect(',workspace)
