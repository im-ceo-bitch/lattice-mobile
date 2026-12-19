"""Source-level checks only. Run Tests/verify_operator_02.sh on macOS too."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
VIEWS = ROOT / 'Sources/Views'
def view(name):
    return (VIEWS / (name + '.swift')).read_text()

class OperatorWorkspace(unittest.TestCase):
    def test_style_fallback(self):
        for path, names in {
            'Sources/Core/Design.swift': ['BusinessActionStyle'],
            'ClientConfigurator/Sources/Core/DesignSystem.swift': ['IumrahPrimaryButtonStyle', 'IumrahSecondaryButtonStyle'],
            'ClientConfigurator/Sources/Views/Package/FinalPackageView.swift': ['TripReviewCapsuleStyle'],
            'ClientConfigurator/Sources/Views/Hotels/HotelDetailView.swift': ['RoomSelectButtonStyle'],
        }.items():
            for name in names:
                style = (ROOT/path).read_text().split('struct '+name+': ButtonStyle')[1].split('\n}')[0]
                self.assertIn('.labelStyle(.titleOnly)', style)
                self.assertIn('Capsule()', style)
                self.assertNotIn('Glass(', style)

    def test_cta_labels(self):
        # Guard explicit label closures as well as the style fallback. Circle
        # toolbar actions and row navigation are deliberately outside this rule.
        styles = r'BusinessActionStyle|Iumrah(?:Primary|Secondary)ButtonStyle|TripReviewCapsuleStyle|RoomSelectButtonStyle'
        count = 0
        for folder in ['Sources','ClientConfigurator/Sources']:
            for path in (ROOT/folder).rglob('*.swift'):
                data = path.read_text()
                for match in re.finditer(r'\.buttonStyle\((?:'+styles+r')\(', data):
                    count += 1
                    previous = data[max(0,match.start()-900):match.start()]
                    label = re.split(r'\} label: \{|\bButton\(action: [^\n]+?\) \{|\bButton\("|\bShareLink\([^\n]+?\) \{|\.buttonStyle\(', previous)[-1]
                    if len(label) < 820:
                        self.assertNotRegex(label,r'\b(?:Image|Label|ProgressView)\(|systemImage:|[→➜›]',str(path))
        self.assertGreater(count,100)

    def test_session(self):
        party = view('DeparturePartyView')
        for rule in ['auth.user?.login == store.owner', 'store.departures.contains(departure)',
                     'navigation.selections.replace', 'PilgrimDetailView(pilgrimID: id)', 'confirmClear']:
            self.assertIn(rule,party)
        self.assertGreaterEqual(view('RootView').count('navigation.selections = DepartureSelections()'),2)
        self.assertIn('navigation.selections.remove(item.id)',view('BusinessTourPlanningView'))
        self.assertNotIn('DepartureSelections', (ROOT/'Sources/Models/BusinessTourPlanning.swift').read_text())

    def test_entry_points(self):
        self.assertIn('DepartureChooser(owner: owner, contact: contact)',view('BusinessNativeConfiguratorView'))
        self.assertIn('DeparturePartyView(departure: plan, store: store, contact: contact)',view('DepartureChooser'))
        self.assertIn('DeparturePartyView(departure: draft, store: store)',view('BusinessTourPlanningView'))
        self.assertIn('!plan.archived',view('DepartureChooser'))
        self.assertIn('suggestedContact: contact',view('BusinessNativeConfiguratorView'))
        self.assertIn('replaceContact = true',view('UmrahBuilderView'))

    def test_presentation_isolation(self):
        demo = view('OperatorPresentation').split('struct OperatorWalkthroughState')[1]
        for token in ['!expire(now: now)', 'now >= deadline', 'version == revision', 'guard personal',
                      'acceptedPrice = unitPrice', '!priceChanged', 'guard reserved == 0']:
            self.assertIn(token,demo)
        for token in ['APIClient','URLSession','UserDefaults','navigation.selections','createManualBooking']:
            self.assertNotIn(token,demo)
        self.assertNotIn('OperatorWalkthroughState',view('DeparturePartyView')+view('DepartureChooser'))

    def test_existing_status_contract(self):
        text=(ROOT/'Sources/Models/OperationsModels.swift').read_text().split('enum TripStatus:')[1].split('var id:')[0]
        self.assertEqual(re.findall(r'case (\w+)',text), ['availabilityCheck','paymentPending','bookingConfirmed',
            'readyToTravel','inTrip','completed','cancelled'])
