"""Source-only checks; Swift and live gateway execution remain required."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class Logistics06(unittest.TestCase):
    def setUp(self):
        self.c = read("Sources/Models/AgencyLogisticsContract.swift")
        self.d = read("Sources/Models/AgencyLogisticsDraft.swift")
        self.s = read("Sources/App/AgencyGroupStore.swift")
        self.a = read("Sources/Networking/KeplerOrganizations.swift")
        self.v = read("Sources/Views/AgencyLogisticsView.swift")

    def test_gate_and_real_read_only_endpoint(self):
        cfg = json.loads(read("Resources/EndpointConfig.json"))
        for flag in ("agency_access_enabled", "agency_sales_enabled", "agency_group_enabled", "agency_logistics_enabled"):
            self.assertFalse(cfg[flag])
        self.assertIn("groupEnabled: agencyGroupEnabled", self.a)
        self.assertIn('groupRead(["providers", bookingID], in: org)', self.a)
        self.assertIn("snapshot.organizationID == org.id", self.a)
        self.assertIn("snapshot.booking(bookingID)?.status.occupies == true", self.a)
        self.assertIn('environment == "sandbox"', self.c)
        self.assertIn('Sales.unique(data)', self.c)
        self.assertNotIn("/internal/", self.a)
        self.assertNotIn("submitLogistics", self.a)

    def test_roster_scope_and_expiry(self):
        for token in ['state.members.filter { $0.status.confirmedSeat }', 'booking.people.contains(row.client)',
                      'Set(guests.map(\\.client)).count', 'Scope(state) == scope', 'self.terms = state.group.terms',
                      'booking.snapshot.price?.tier']:
            self.assertIn(token, self.d)
        for token in ['logistics.matches(state)', 'fresh, let state', 'logistics = nil; logisticsNotice = nil; clearProvider()',
                      'providerGeneration = UUID()', 'selectionKey == providerGeneration', 'result.matches(current)',
                      'providerStarted <= Sales.freshness']:
            self.assertIn(token, self.s)
        self.assertIn("groupRevision == snapshot.revision", self.c)

    def test_room_independence_and_atomic_move(self):
        for token in ['case makkah, madinah', 'stays[city] = s', 'members.isSubset(of: scope.ids)',
                      's.rooms[i].guests.subtract(members)', 's.rooms[i].reviewed = false',
                      'touched.contains($0.id)', '!scope.unaccompanied(room.guests).isEmpty',
                      'room.guests.count > room.capacity', 'room.accessible', 'room.guests.isEmpty']:
            self.assertIn(token, self.d)
        self.assertNotIn("func autoAssign", self.d)

    def test_transport_guide_conflict_and_capacity(self):
        for token in ['item.guests.count + item.escortSeats > item.capacity', 'scope.unaccompanied(item.guests)',
                      'item.start < other.end && other.start < item.end', 'item.kind == other.kind',
                      'item.normalizedResource == other.normalizedResource', '!item.guests.isDisjoint(with: other.guests)',
                      'Self.maximumEvents', 'candidate.reviewed = false']:
            self.assertIn(token, self.d)
        self.assertIn('Asia/Riyadh', self.v)

    def test_honest_local_preparation_and_design(self):
        for token in ['Рабочий черновик', 'Комната — условная единица', 'Старые назначения скрыты',
                      'не подтверждено Kepler', 'Статус задания не подтверждает', 'Нет связанных заданий услуг',
                      'prepareTask', 'BusinessHeaderPills', 'BusinessDesign.TypeStyle.section',
                      'BusinessActionStyle', 'businessCard()', 'businessInputSurface()', '.privacySensitive()']:
            self.assertIn(token, self.v)
        for source in (self.c, self.d, self.v):
            for token in ['UserDefaults', 'SwiftData', 'URLSession.shared', 'write(to:', 'TabView(', 'Color(hex:']:
                self.assertNotIn(token, source)

    def test_suite_wired(self):
        self.assertIn('Tests/AgencyLogistics/AgencyLogisticsChecks.swift', read('scripts/verify_business_foundation.sh'))
        native = read('Tests/AgencyLogistics/AgencyLogisticsChecks.swift')
        for token in ['seats == 48', 'seats == 50', 'scope.unaccompanied([child])', 'draft.stay(.madinah).rooms.isEmpty',
                      '!draft.saveEvent(bus)', '!draft.saveEvent(conflictingGuide)', '!projection.matches(newRevision)']:
            self.assertIn(token, native)

if __name__ == "__main__": unittest.main()
