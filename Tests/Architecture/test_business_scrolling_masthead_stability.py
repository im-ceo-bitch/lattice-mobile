"""Source regression contracts; UIKit layout, SwiftUI navigation and live API require device tests."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
def src(name): return (ROOT/name).read_text()
class ScrollingMastheadStability(unittest.TestCase):
    def test_white_masthead_and_scrollable_native_segments(self):
        mast=src('Sources/Core/BusinessRootMasthead.swift')
        for fragment in ['ScrollViewReader', 'ScrollView(.horizontal)', 'fixedSize(horizontal: true', 'proxy.scrollTo(index', 'BusinessBrandLogo', 'sidebar.open()', 'arrow.clockwise', 'businessGlass(in: Circle(), interactive: true)', 'content.glassEffect(.regular.interactive(), in: Capsule())']:
            self.assertIn(fragment,mast)
        self.assertNotIn('IumrahWorldDotsHeaderBackground(',mast)
        self.assertNotIn('.environment(\.colorScheme, .dark)',mast)
        # Original client atlas stays untouched for other surfaces.
        self.assertIn('IumrahWorldDots',src('ClientConfigurator/Sources/Core/Components/IumrahWorldDotsMap.swift'))
    def test_five_roots_and_nested_trip_switches(self):
        for name,section in [('OverviewView','overview'),('BookingsView','bookings'),('ChatsView','chats'),('BusinessCatalogsView','flights'),('BusinessAccountHome','account')]:
            code=src(f'Sources/Views/{name}.swift')
            self.assertIn(f'BusinessRootMasthead(section: .{section}',code)
            self.assertIn('.toolbar(.hidden, for: .navigationBar)',code)
        offers=src('Sources/Views/BusinessOffersView.swift')
        self.assertEqual(offers.count('BusinessRootMasthead(section: .bookings'),2)
    def test_configurator_not_modal_and_environment_outside_stack(self):
        shell=src('Sources/Views/BusinessTabView.swift')
        overview=src('Sources/Views/OverviewView.swift')
        bridge=src('ClientConfigurator/Sources/BusinessConfiguratorBridge.swift')
        self.assertIn('if configuratorOpen, let owner',shell)
        self.assertIn('.allowsHitTesting(!configuratorOpen)',shell)
        self.assertNotIn('.sheet(isPresented: $configuring)',overview)
        for dependency in ['settings','chrome','journey','manual']:
            self.assertGreater(bridge.index(f'.environmentObject({dependency})'),bridge.index('NavigationStack {'))
        self.assertIn('context.onClose()',src('ClientConfigurator/Sources/Views/Home/HomeDashboardView.swift'))
    def test_booking_summary_and_retry(self):
        api=src('Sources/Networking/APIClient.swift')
        view=src('Sources/Views/BookingDetailView.swift')
        self.assertIn('request.timeoutInterval = 25',api)
        self.assertIn('try await Task.sleep(for: .seconds(30))',api)
        self.assertIn('group.cancelAll()',api)
        self.assertIn('initialSummary: BookingSummary?',view)
        self.assertIn('Последние данные из списка',view)
        self.assertIn('Button("Повторить")',view)
        self.assertIn('.toolbar(.hidden, for: .tabBar)',view)
        self.assertIn('guard !hasUnsavedOperations else { return }',view)
    def test_preview_driven_by_content(self):
        view=src('Sources/Views/NotificationsComposerView.swift').split('private var signalPreview:')[1].split('private var copyEditor:')[0]
        self.assertNotIn('.frame(height: 176)',view)
        self.assertIn('.fixedSize(horizontal: false, vertical: true)',view)
        self.assertIn('.background {',view)
    def test_employee_card(self):
        view=src('Sources/Views/EmployeesView.swift')
        for text in ['LazyVStack','width: 84, height: 84','member.experienceYears','member.languages','member.bioRU','businessCard()']:
            self.assertIn(text,view)
if __name__=='__main__': unittest.main()
