"""Static integration checks, not iOS gesture or visual tests."""
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
def src(path): return (ROOT/'Sources'/path).read_text()
class QuickAccessContracts(unittest.TestCase):
    def test_single_overlay_and_all_tabs(self):
        tab=src('Views/BusinessTabView.swift')
        self.assertEqual(tab.count('NavigationOverlay(isPresented:'),1)
        self.assertEqual(tab.count('.tabItem {'),5)
        for section in ['overview','bookings','clients','operations','account']:
            self.assertIn(f'.businessQuickAccessRoot(.{section})', tab)
        self.assertIn('openingAnywhere: false',tab)
        self.assertIn('BusinessWorkspaceView()',tab)
    def test_root_only_and_security(self):
        tab=src('Views/BusinessTabView.swift')
        for fragment in ['!appLock.isLocked', 'scenePhase == .active', 'sidebar.quickAccessRoots.contains(navigation.selection)', 'edgeSwipeEnabled: canOpen', '.onChange(of: appLock.isLocked)', '.onChange(of: auth.user?.login)', 'guard canOpen, auth.user != nil']:
            self.assertIn(fragment, tab)
        root=src('Views/BusinessQuickAccessMenu.swift')
        self.assertIn('setQuickAccessRoot(section, visible: true)',root)
        self.assertIn('setQuickAccessRoot(section, visible: false)',root)
    def test_existing_routes_only(self):
        menu=src('Views/BusinessQuickAccessMenu.swift')
        for fragment in ['navigation.showConfigurator()', 'navigation.showRequests()', 'navigation.openBookings(filter: "availability")', 'navigation.openBookings(filter: "payment")', 'navigation.openBookings(filter: "active")', 'navigation.openFlightCatalog = true']:
            self.assertIn(fragment,menu)
        self.assertNotIn('APIClient',menu)
        self.assertNotIn('URLSession',menu)
    def test_selection_waits_until_closed(self):
        tab=src('Views/BusinessTabView.swift')
        self.assertIn('onClosed: finishAction',tab)
        self.assertIn('if !active && !isPresented { onClosed() }',src('Core/NavigationOverlayKit/NavigationOverlay.swift'))
        self.assertIn('action.perform(using: navigation)',tab)
    def test_brand_and_cta(self):
        menu=src('Views/BusinessQuickAccessMenu.swift')
        self.assertIn('BusinessBrandLogo(width: 154)',menu)
        self.assertIn('.buttonStyle(BusinessActionStyle())',menu)
        self.assertIn('.background(BusinessDesign.secondarySurface, in: Capsule())',src('Views/BusinessTabView.swift'))
if __name__=='__main__': unittest.main()
