"""Source-level checks for Operator 2.0. Native SDK and device QA remain mandatory."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
def read(name):
    return (ROOT / 'Sources' / name).read_text()

class OperatorExperienceTests(unittest.TestCase):
    def test_five_primary_routes_and_secondary_modules(self):
        tab = read('Views/BusinessTabView.swift')
        self.assertIn('.overview, .bookings, .clients, .operations, .account', tab)
        self.assertEqual(tab.count('.tabItem {'), 5)
        for label in ('Обзор', 'Туры', 'Клиенты', 'Операции', 'Компания'):
            self.assertIn(f'.tabItem {{ Label("{label}"', tab)
        self.assertIn('secondarySection = section', tab)
        self.assertIn('case .chats: ChatsView()', tab)
        self.assertIn('case .flights: BusinessCatalogsView()', tab)
        self.assertIn('!appLock.isLocked && auth.state == .signedIn', tab)
        self.assertIn('navigation.secondarySection = nil', read('Views/RootView.swift'))

    def test_email_entry_keeps_real_session_and_recovery(self):
        login = read('Views/LoginView.swift')
        for part in ('@State private var legacyLogin = false',
                     'Электронная почта', 'loginInputValid',
                     'auth.login(login: username, password: password)',
                     'APIClient.shared.startStaffRecovery(email: email)',
                     'APIClient.shared.resetStaffPassword',
                     'await auth.restore()', 'BusinessOrbit('):
            self.assertIn(part, login)
        self.assertNotIn('RoundedRectangle(cornerRadius:', login)
        self.assertIn('BusinessLaunchMark()', read('Views/RootView.swift'))

    def test_capsules_and_native_navigation_layer(self):
        design = read('Core/Design.swift')
        self.assertIn('static let primary: CGFloat = 56', design)
        self.assertIn('static let card: CGFloat = 36', design)
        self.assertIn('static let compact: CGFloat = 28', design)
        self.assertIn('style: .continuous', design)
        primary = design.split('struct BusinessActionStyle:')[1].split('struct BusinessStageRail:')[0]
        entry = design.split('func businessInputSurface()')[1].split('struct BusinessOperatorRow')[0]
        for part in [primary, entry]:
            self.assertIn('BusinessDesign.Size.primary', part)
            self.assertIn('in: Capsule()', part)
            self.assertNotIn('glassEffect', part)
        self.assertIn('shape is Circle', design)
        mast = read('Core/BusinessRootMasthead.swift')
        self.assertIn('ScrollViewReader', mast)
        self.assertIn('proxy.scrollTo(index, anchor: .center)', mast)
        self.assertIn('.fixedSize(horizontal: true, vertical: false)', mast)
        self.assertIn('accessibilityReduceMotion', mast)
        self.assertNotIn('IumrahWorldDotsHeaderBackground', mast)

    def test_real_clients_and_operations(self):
        crm = read('Views/ClientArchiveView.swift')
        self.assertIn('APIClient.shared.pilgrims(archiveOnly: archiveOnly)', crm)
        self.assertIn('PilgrimDetailView(pilgrimID: pilgrim.id)', crm)
        self.assertIn('navigation.showConfigurator()', crm)
        operations = read('Views/BusinessOperatorOperationsView.swift')
        for part in ('APIClient.shared.bookings()', 'booking.operationTasks',
                     'Требуют действий', 'В обработке', 'История',
                     'BookingDetailView(bookingID: entry.booking.id',
                     'operationTasks == nil', 'auth.user?.login == account'):
            self.assertIn(part, operations)
        self.assertNotIn('Safa Umrah', operations)
        self.assertNotIn('BookingSummary(', operations)

    def test_operator_routes_preserve_booking_details(self):
        tours = read('Views/BookingsView.swift')
        self.assertIn('archiveOnly == state.isCompleted', tours)
        self.assertIn('UmrahBuilderView(owner:', tours)
        self.assertIn('APIClient.shared.bookings()', tours)
        overview = read('Views/OverviewView.swift')
        self.assertIn('BusinessOperatorCalendarView()', overview)
        self.assertIn('navigation.navigate(to: .operations)', overview)
        detail = read('Views/BookingDetailView.swift')
        self.assertIn('BusinessHeaderPills(labels: ["Обзор", "Поездка", "Документы", "Финансы"]', detail)
        self.assertIn('updateBookingAssignment', detail)
        calendar = read('Views/BusinessOperatorCalendarView.swift')
        self.assertIn('APIClient.shared.bookings()', calendar)
        self.assertIn('Плановые даты по бронированиям', calendar)

    def test_project_automatically_includes_new_source(self):
        self.assertIn('- path: Sources', (ROOT / 'project.yml').read_text())
        for name in ['BusinessOperatorOperationsView.swift', 'BusinessOperatorCalendarView.swift']:
            self.assertTrue((ROOT/'Sources/Views'/name).is_file())

if __name__ == '__main__':
    unittest.main()
