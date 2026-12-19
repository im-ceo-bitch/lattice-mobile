import unittest, json, re
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
def src(name): return (ROOT / 'Sources' / name).read_text()
class BusinessRedesignContracts(unittest.TestCase):
    def test_five_native_tabs(self):
        s=src('Views/BusinessTabView.swift')
        self.assertIn('.overview, .bookings, .clients, .operations, .account',s)
        self.assertEqual(s.count('.tabItem {'),5)
        self.assertIn('case .flights: BusinessCatalogsView()',s)
        self.assertIn('BusinessSecondaryWorkspace(section: section)',s)
        self.assertIn('navigation.openFlightCatalog = true; navigation.navigate(to: .flights)',s)
    def test_removed_client_and_identity(self):
        for f in (ROOT/'Sources').rglob('*.swift'):
            self.assertNotIn('kelvin', f.read_text().lower(), str(f))
        project=(ROOT/'project.yml').read_text()
        self.assertIn('PRODUCT_BUNDLE_IDENTIFIER: com.iumrah.root',project)
        self.assertIn('INFOPLIST_KEY_CFBundleDisplayName: "iumrah Business"',project)
        icon=json.loads((ROOT/'Resources/Assets.xcassets/AppIcon.appiconset/Contents.json').read_text())
        self.assertTrue(any(i.get('filename')=='AppIcon-1024.png' for i in icon['images']))
        self.assertFalse(any('Kelvin' in i.get('filename','') for i in icon['images']))
    def test_design_contract(self):
        s=src('Core/Design.swift'); action=s.split('struct BusinessActionStyle:')[1].split('struct BusinessStageRail:')[0]
        self.assertIn('in: Capsule()',action); self.assertNotIn('glassEffect',action)
        self.assertIn('static let primary: CGFloat = 56',s)
        self.assertIn('content.glassEffect(.regular.interactive()',s)
        for name in ['OverviewView','BookingsView','ChatsView','BusinessCatalogsView','BusinessAccountHome']:
            self.assertIn('BusinessRootMasthead(',src('Views/'+name+'.swift'))
        self.assertIn('BusinessBrandLogo(width: 136)',src('Core/BusinessRootMasthead.swift'))
    def test_ignav_and_api_preserved(self):
        self.assertIn('== "ignav"',src('Core/BusinessFlightSource.swift'))
        self.assertIn('APIClient.shared.ignavUsage()',src('Views/BusinessCatalogsView.swift'))
        self.assertIn('BusinessFlightSource.isVisible($0.provider)',src('Views/FlightHubMonitorView.swift'))
        self.assertIn('BusinessFlightSource.isVisible($0.provider)',src('Views/FlightHubPriceHistoryView.swift'))
        self.assertIn('api/admin/hotels/operations/ignav-usage',src('Networking/APIClient+IgnavUsage.swift'))
    def test_cards_and_drafts(self):
        overview=src('Views/OverviewView.swift'); trips=src('Views/BookingsView.swift')
        self.assertIn('businessSummary',overview); self.assertNotIn('Служебные инструменты',overview)
        self.assertIn('UmrahBuilderView(owner:',trips)
        self.assertIn('showsTask: true',trips)
        self.assertIn('case .active: return [.bookingConfirmed, .readyToTravel, .inTrip].contains(status)',trips)
    def test_catalog_permissions(self):
        s=src('Views/BusinessCatalogsView.swift')
        for x in ['FlightCurationView','BusinessNuiteeHotelsView','BusinessTransferCatalogView','ZiyaratsView','EmployeesView(guidesOnly: true)','NavigationLink { ESIMCenterView() }']:
            self.assertIn(x,s)
        self.assertRegex(s, r"if owner \{\s*NavigationLink \{ ESIMCenterView\(\) \}")
if __name__=='__main__': unittest.main()
