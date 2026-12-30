"""Regression guards for the recorded cold-start and refresh defects.
These are source-level checks. The iOS-hosted lifecycle fixture is separate.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def source(name): return (ROOT / 'Sources' / name).read_text()

class BusinessWorkspaceArchitecture02(unittest.TestCase):
    def test_entry_starts_during_splash_and_waits_for_actual_route(self):
        root = source('Views/RootView.swift').split('private struct LegacyStaffRootView')[0]
        entry = source('Views/AgencyEntryView.swift')
        self.assertLess(root.index('AgencyEntryView(rootPresentation:'), root.index('if launchRevealing {'))
        self.assertIn('!minimumRevealComplete || !entryReady', root)
        self.assertIn('resolvedOrganizationSessionID == session.client.sessionID', entry)
        self.assertIn('if identity.restoreState == .retry { return true }', entry)
        self.assertIn('if awaitingCompany { BusinessWorkspaceLoadingView() }', entry)
        self.assertIn('explicitAccountPage = true; identity.closeCompany()', entry)

    def test_workspace_is_committed_only_after_parallel_reads(self):
        view = source('Views/PersonalOrganizationsView.swift')
        opening = view.split('private func open(_ org:', 1)[1].split('private func leaveWorkspace()', 1)[0]
        for part in ('brandRead', 'teamRead', 'planRead'):
            self.assertIn('async let ' + part, opening)
        commit = opening.split('let (brand, people, plans) = try await', 1)[1]
        self.assertIn('generation == key, readScopeCurrent', commit)
        self.assertLess(commit.index('branding = record'), commit.index('selected = org'))
        self.assertLess(commit.index('ownerDataReady = true'), commit.index('selected = org'))
        self.assertLess(commit.index('commitPlans(projection)'), commit.index('selected = org'))
        self.assertNotIn('await ', commit.split('selected = org', 1)[0].split('\n',1)[1])
        self.assertIn('if sessionValid && routing', view)

    def test_scope_and_permission_fail_closed(self):
        view = source('Views/PersonalOrganizationsView.swift')
        self.assertIn('case .login, .denied: throw error', view)
        self.assertIn('catch API.Fault.denied', view)
        self.assertIn('if readingDirectory { clearSelection(); organizations = []; loaded = false }', view)
        self.assertIn('selected?.isPendingOwner == item.org.isPendingOwner', view)
        self.assertIn('selected?.legal == item.org.legal', view)
        self.assertIn('selected?.role == item.org.role', view)

    def test_refresh_cannot_disable_or_cancel_unrelated_writes(self):
        view = source('Views/PersonalOrganizationsView.swift')
        self.assertIn('job != nil && (!refreshing || selected == nil)', view)
        self.assertIn('guard refreshing, !isRefresh, selected != nil else { return }', view)
        self.assertIn('generation = UUID(); job?.cancel(); job = nil', view)
        self.assertIn('run(isRefresh: true, policy: force ? .reload : .cached)', view)
        self.assertIn('await job?.value', view)
        self.assertIn('private func leaveWorkspace()', view)

    def test_expired_company_lease_renews_not_personal_login(self):
        store = source('App/AgencyIdentityStore.swift')
        entry = source('Views/AgencyEntryView.swift')
        self.assertIn('closeCompany(needsRenewal: true)', store)
        self.assertIn('_ = previous?.lease.close()', store)
        self.assertIn('companyNeedsRenewal = false', store)
        self.assertIn('identity.companyNeedsRenewal { attemptedCompany = false }', entry)
        self.assertIn('phase == .active, identity.personalSession != nil', entry)

    def test_system_interruption_does_not_discard_sensitive_editors(self):
        for file in ('AgencyPlanningView', 'AgencyPlanEditor', 'AgencySalesView', 'AgencyGroupWorkspaceView', 'AgencyCompanyDraftEditor'):
            view = source('Views/' + file + '.swift')
            self.assertNotIn('.onChange(of: active) {', view, file)
            self.assertIn('if next == .background', view, file)
            self.assertIn('.allowsHitTesting(phase == .active)', view, file)
            self.assertIn('.accessibilityHidden(phase != .active)', view, file)

    def test_sales_preserve_confirmed_data_without_enabling_stale_actions(self):
        view = source('Views/BusinessActiveSalesView.swift')
        self.assertIn('ready && sales.isEmpty && message == nil', view)
        self.assertIn('if lost { sales = []; ready = false; more = false; accessDenied = true }', view)
        self.assertIn('}.disabled(snapshotStale)', view)
        self.assertIn('if force || snapshotStale || detail?.sale.revision != status.revision', view)
        self.assertIn('guard loaded.ok, loaded.sale.id == id, loaded.sale.revision >= status.revision', view)
        self.assertIn('connectOpen = false; connectSale = nil', view)

    def test_navigation_preserves_origin_and_existing_registry(self):
        view = source('Views/PersonalOrganizationsView.swift')
        self.assertIn('openMore(.verification, org: org)', view)
        self.assertIn('let registry = registryAction(org, tab: tab, expiry: expiry)', view)
        self.assertIn('if let expiry, let registry = registryAction(', view)
        self.assertEqual(view.count('embedded: true, onOpenRegistry: registry, onDetailChange: detail, tabVisible: visible'), 2)
        self.assertIn('lifetime == workspaceLifetime && tabScope(', view)
        self.assertIn('workspaceStack(org, tab: index)', view)
        self.assertIn('TabView(selection: $workspaceSection)', view)
        self.assertIn('.toolbar(.hidden, for: .tabBar)', view)

    def test_workspace_header_card_and_swipe_scope(self):
        view = source('Views/PersonalOrganizationsView.swift')
        self.assertIn('.navigationTitle(rootTitle(tab)).navigationBarTitleDisplayMode(.large)', view)
        self.assertNotIn('Text("Управление").font(BusinessDesign.TypeStyle.hero)', view)
        self.assertNotIn('Text(clients ? "Клиенты" : "Бронирования")', view)
        self.assertIn('if tab == 4 {\n                organizationCard(org)', view)
        self.assertIn('else if tab == 0 {', view)
        self.assertIn('OverlayConfiguration(edgeSwipeEnabled: workspaceRoot,', view)
        self.assertIn('issued == nil && detailTab == nil && editProfile == nil', view)
        self.assertIn('case .payables where org.role == .owner && org.showsFinance:', view)
        self.assertIn('case .financeSettings where org.role == .owner && org.showsFinance:', view)
        self.assertNotIn('PresentationLink(', view)
        self.assertNotIn('PresentationLink(', source('Views/AgencyEntryView.swift'))

    def test_greeting_does_not_own_navigation_or_staff_credentials(self):
        preferences = source('Views/WorkspacePreferences.swift')
        self.assertIn('Добро пожаловать в iumrah Business', preferences)
        self.assertIn('guard active, !didWelcome', preferences)
        self.assertIn('accessibilityReduceMotion', preferences)
        self.assertIn('.allowsHitTesting(false)', preferences)
        for forbidden in ('ActivityKit', 'APIClient.shared', 'registerForRemoteNotifications',
                          'requestAuthorization(', 'client.sessionID', 'account.email'):
            self.assertNotIn(forbidden, preferences)

if __name__ == '__main__': unittest.main()
