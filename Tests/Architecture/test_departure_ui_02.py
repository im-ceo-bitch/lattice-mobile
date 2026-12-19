from pathlib import Path
import unittest
import re
root = Path(__file__).resolve().parents[2]
def src(path): return (root/'Sources'/(path+'.swift')).read_text()
plan = src('Models/BusinessTourPlanning')
view = src('Views/BusinessTourPlanningView')
party = src('Models/DepartureParty')
picker = src('Views/DeparturePartyView')
ocr = src('Views/PassportNameImport')
crm = src('Views/ClientArchiveView')

class DepartureUI(unittest.TestCase):
    def test_handoff(self):
        for part in ['planDeparture(saved)', 'eligibleProducts.contains(item)', 'if pendingProduct != nil', 'openPendingProduct()', 'store.saveProduct(draft)']:
            self.assertIn(part,view)
        self.assertIn('$0 == draft.product && !$0.archived',plan)
    def test_snapshot(self):
        method = plan.split('mutating func adopt(')[1].split('func duplicate')[0]
        for part in ['!archived', 'newer.id == product.id','newer.revision > product.revision','capacityPlan = nil','targetPrice = ""','endDate = plannedEnd']:
            self.assertIn(part,method)
        self.assertIn('.confirmationDialog("Заменить условия?',view)
    def test_dates(self):
        for part in ['if linkedEnd','if linkedDeadline','end < plannedEnd','responsibleRole.trimmingCharacters']:
            self.assertIn(part,plan)
    def test_no_storage_or_booking(self):
        for part in ['UserDefaults','FileManager','APIClient','URLSession','createManualBooking','requestSecret','Codable']:
            self.assertNotIn(part,party+picker+ocr)
        self.assertIn('lock.isLocked',picker)
        self.assertIn('auth.user?.login',picker)
    def test_participants(self):
        for part in ['members.count < limit', '$0.clientID == key', 'companion?.kind != .adult', 'members[j].companion = nil','members.allSatisfy({ $0.kind == .adult })']:
            self.assertIn(part,party)
        self.assertIn('excludedIDs: Set',picker)
    def test_passport_consent(self):
        self.assertIn('guard confirmed, !lock.isLocked',ocr)
        self.assertIn('VNRecognizeTextRequest()',ocr)
        self.assertIn('checked(combined, digit: row[43])',src('Models/PassportNameReader'))
    def test_td3_fixture_integrity(self):
        # Independent check on the fixture, not execution of Swift OCR.
        test=(root/'Tests/BusinessTourPlanningTests.swift').read_text()
        a,b=re.findall(r'let (?:header|row) = "(.*)"',test)
        self.assertEqual((len(a),len(b)),(44,44))
        def check(s,d):
            return sum((int(x,36) if x!='<' else 0)*(7,3,1)[i%3] for i,x in enumerate(s))%10==int(d)
        def valid(s):
            return all(check(s[i:j],s[j]) for i,j in [(0,9),(13,19),(21,27),(28,42)]) and check(s[:10]+s[13:20]+s[21:43],s[43])
        self.assertTrue(valid(b))
        for i in [0,9,13,19,21,27,28,42,43]:
            self.assertFalse(valid(b[:i]+('0' if b[i]!='0' else '1')+b[i+1:]))
    def test_scope_and_sections(self):
        for part in ['incoming.pilgrim.id == pilgrimID', 'incoming.trips.allSatisfy', 'openingSection: 2', 'openingSection: 1', 'tripFilter', 'person.phone.filter']:
            self.assertIn(part,crm)
    def test_review(self):
        review=src('Views/BusinessNativeConfiguratorView')
        self.assertIn('.fullScreenCover(item: $checkout)',review)
        self.assertIn('.id(snapshot)',review)
        self.assertIn('stage: step)',src('Views/UmrahBuilderView'))
