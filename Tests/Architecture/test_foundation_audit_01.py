"""Source regression checks only. See Tests/verify_foundation_01.sh for native verification."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / 'Sources'

def read(name):
    return (ROOT / (name + '.swift')).read_text()

class Foundation01(unittest.TestCase):
    def test_verified_owner_only(self):
        api = read('Networking/APIClient')
        login = api.split('func login(')[1].split('func logout(')[0]
        self.assertNotIn('?? "superadmin"', login)
        self.assertEqual(login.count('try await verifiedStaffUser()'), 2)
        for part in ('verified.login == resolvedLogin', 'value.authenticated',
                     'user.role.lowercased() == "superadmin"', 'guard result.ok, result.currentSession.isCurrent'):
            self.assertIn(part, api)

    def test_late_session_response(self):
        api = read('Networking/APIClient').split('try await session.data(for: request)')[1]
        self.assertIn('sentToken != BusinessSessionVault.sessionToken', api.split('return (data, response)')[0])
        self.assertEqual(read('App/AuthStore').count('!authenticating else'), 2)

    def test_lock_and_workspace_root(self):
        root = read('Views/RootView')
        self.assertRegex(root, r'if appLock.isLocked\s*\{\s*BusinessAppUnlockView\(\)\s*\} else if let user = auth.user')
        self.assertIn('.id(user.login)', root)
        self.assertIn('BusinessTabView().environmentObject(setup)', root)
        self.assertIn('navigation.configuratorContact = nil', root)
        self.assertIn('OperatorSetupView()', read('Views/BusinessAccountHome'))

    def test_local_draft(self):
        model = read('Models/OperatorSetup')
        view = read('Views/OperatorSetupView')
        for token in ('AppConfig.apiBaseURL.absoluteString','+ owner','SHA256.hash',
                      '.completeFileProtection','.atomic','isExcludedFromBackup = true',
                      'current.versionID == candidate.versionID','try read() == original'):
            self.assertIn(token, model)
        for token in ('APIClient','UserDefaults','URLSession','sessionToken'):
            self.assertNotIn(token, model + view)
        self.assertIn('!lock.isLocked',view)
        self.assertIn('CGImageSourceCreateThumbnailAtIndex',view)

    def test_glass_rules(self):
        chat = read('Views/ChatsView')
        self.assertNotIn('.businessChatGlassSurface(',chat)
        self.assertIn('in: Capsule()',chat.split('private func composer(')[1])
        design = read('Core/Design')
        for section in (design.split('struct BusinessActionStyle:')[1].split('struct BusinessStageRail:')[0],
                        design.split('func businessInputSurface()')[1].split('struct BusinessOperatorRow')[0]):
            for token in ['Size.primary','Size.controlInset','Size.verticalInset','in: Capsule()']:
                self.assertIn(token,section)
            self.assertNotIn('glassEffect', section)

    def test_overview_deep_links(self):
        dash = read('Views/OverviewView')
        for token in ('OperatorTaskRoute.section(entry.task.key)', 'eventGeneration == request',
                      'typeSize.isAccessibilitySize', 'OperatorLoginEvents(store: store)',
                      'BusinessSessionsView()', 'dismissalID(event)', 'store.hasLoadedBookings'):
            self.assertIn(token, dash)

    def test_one_booking_subscription(self):
        for name in ('BookingsView','OperatorFinanceView','BusinessOperationsReview','BusinessOperatorOperationsView'):
            src = read('Views/'+name)
            self.assertEqual(src.count('publisher(for: .iumrahBusinessBookingChanged)'), 1)
            self.assertNotIn('iumrah.business.bookingOperationsChanged',src)

    def test_single_line_fields_have_shared_surface_nearby(self):
        # Heuristic only. Includes the HStack around compound search fields.
        import re
        for path in ROOT.rglob('*.swift'):
            lines = path.read_text().splitlines()
            for index, line in enumerate(lines):
                if not re.search(r'\b(TextField|SecureField)\(', line):
                    continue
                if 'axis: .vertical' in line or '.alert(' in lines[index - 1]:
                    continue
                self.assertIn('.businessInputSurface()', '\n'.join(lines[index:index+11]),
                              f'{path.name}:{index+1}')

    def test_editor_lifetime(self):
        root = read('Views/RootView')
        self.assertIn('OperatorSessionRoot().id(user.login)',root)
        scope = root.split('private struct OperatorSessionRoot: View')[1]
        self.assertLess(scope.index('@StateObject private var editor'),scope.index('if appLock.isLocked'))
        self.assertIn('.environmentObject(editor)',scope)
        editor = read('Models/OperatorSetup').split('final class OperatorSetupEditor')[1]
        self.assertIn('guard !dirty else { return }',editor)
        self.assertNotIn('FileManager',editor)
        view = read('Views/OperatorSetupView')
        self.assertIn('editor.begin(store.saved)',view)
        self.assertIn('editor.clear()',view)
        self.assertIn('store.save(editor.form)',view)
        self.assertIn('original.versionID != store.saved.versionID',view)
