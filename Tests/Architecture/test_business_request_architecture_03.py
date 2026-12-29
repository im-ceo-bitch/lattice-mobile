"""Source-level guards for request architecture; runtime actor fixtures are XCTest."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def src(path): return (ROOT / 'Sources' / path).read_text()

class BusinessRequestArchitecture03(unittest.TestCase):
    def test_tabs_are_presentation_only(self):
        view = src('Views/PersonalOrganizationsView.swift')
        tabs = view.split('private func workspaceTabs(', 1)[1].split('private var navigationChrome', 1)[0]
        self.assertIn('TabView(selection: $workspaceSection)', tabs)
        for term in ('reload(', 'client.', '.task', '.onAppear', '.onChange(of: workspaceSection'):
            self.assertNotIn(term, tabs)
        boot = view.split('private func bootstrapWorkspace()', 1)[1].split('private func refreshOnForegroundIfNeeded()', 1)[0]
        self.assertIn('guard !initialRouteResolved, job == nil', boot)
        self.assertNotIn('.task(id: valid)', view)

    def test_route_dismissal_does_not_reload_workspace(self):
        view = src('Views/PersonalOrganizationsView.swift')
        binding = view.split('private var planningPresented', 1)[1].split('private var morePagePresented', 1)[0]
        self.assertIn('refreshPlanningIfDirty()', binding)
        self.assertNotIn('reload(', binding)
        self.assertNotIn('.sheet(item: $sales, onDismiss: reload)', view)
        self.assertIn('guard planningDirty, let org = selected, valid', view)
        self.assertIn('onSnapshot: { products, departures in', view)
        self.assertIn('commitPlans(projectPlans(products, departures))', view)
        self.assertIn('onMutationStarted()', src('App/AgencyPlanningStore.swift'))

    def test_actual_background_only_and_minimum_age(self):
        view = src('Views/PersonalOrganizationsView.swift')
        self.assertIn('if resume { refreshOnForegroundIfNeeded() }', view)
        self.assertIn('needsForegroundRefresh || age >= 30', view)
        entry = src('Views/AgencyEntryView.swift')
        self.assertIn('identity.validateForegroundSession(recheckRemote: returnedFromBackground)', entry)
        self.assertIn('returnedFromBackground = true', entry)

    def test_read_whitelist_and_monotonic_bounded_cache(self):
        repo = src('Networking/AgencyReadRepository.swift')
        for term in ('actor AgencyReadRepository', 'ProcessInfo.processInfo.systemUptime',
                     'maximumBytes = 8 * 1024 * 1024', 'maximumEntries = 24',
                     'now - entry.storedAt < ttl', 'if let existing = flights[path]',
                     'revisions[path] == flight.generation', 'entries[path] = nil',
                     'writes[path, default: 0] == 0'):
            self.assertIn(term, repo)
        whitelist = repo.split('static func lifetime', 1)[1].split('static func affected', 1)[0]
        for term in ('"organizations"', '"branding"', '"team"', '"draft"', '"planning"'):
            self.assertIn(term, whitelist)
        for term in ('"active-sales"', '"payment"', '"passport"', '"invites"', '"ops"'):
            self.assertNotIn(term, whitelist)

    def test_shared_connections_and_lease_boundary(self):
        api = src('Networking/KeplerOrganizations.swift')
        self.assertIn('private let transport: LeaseTransport', api)
        self.assertIn('let session = transport.session', api)
        self.assertIn('transport.reads.read(path, policy: policy)', api)
        self.assertIn('try validate?(decoded)', api)
        self.assertIn('guard refreshed == account else { throw Fault.login }', api)
        self.assertIn('guard refreshed == account, response.url == request.url', api)
        self.assertIn('deinit { session.invalidateAndCancel() }', api)
        self.assertIn('previous?.client.closeTransport()', src('App/AgencyIdentityStore.swift'))
        self.assertIn('await reads.close()', api)

    def test_mutation_never_cached_never_replayed(self):
        api = src('Networking/KeplerOrganizations.swift')
        self.assertIn('if method == "GET", !operations, body == nil', api)
        self.assertIn('await transport.reads.beginMutation(affected)', api)
        self.assertEqual(api.count('await transport.reads.endMutation(affected)'), 2)
        repo = src('Networking/AgencyReadRepository.swift')
        self.assertIn('case "planning": return [prefix + ["planning"]]', repo)
        self.assertIn('flights.removeValue(forKey: path)?.task.cancel()', repo)
        self.assertIn('invalidateOrganizationReads(org.id)', src('Views/PersonalOrganizationsView.swift'))

    def test_manual_and_reconciliation_paths_read_fresh(self):
        view = src('Views/PersonalOrganizationsView.swift')
        self.assertIn('policy: force ? .reload : .cached', view)
        store = src('App/AgencyPlanningStore.swift')
        self.assertIn('func refresh(policy: AgencyReadPolicy = .reload)', store)
        self.assertIn('store.refresh(policy: .cached)', src('Views/AgencyPlanningView.swift'))
        self.assertIn('client.draft(org, policy: .reload)', src('Views/AgencyCompanyDraftEditor.swift'))

    def test_unchanged_data_does_not_publish_or_animate(self):
        view = src('Views/PersonalOrganizationsView.swift')
        for term in ('if selected != org', 'branding != record', 'if members != team.members',
                     'if planCounts != projection.counts', 'transaction.disablesAnimations = true'):
            self.assertIn(term, view)
        logo = src('Views/AgencyBrandFields.swift')
        self.assertIn('NSCache<NSString, Entry>', logo)
        self.assertIn('if let cached = cache.object(forKey: key)', logo)
        self.assertIn('kCGImageSourceShouldCacheImmediately: true', logo)

    def test_live_sale_only_polls_visible_path_and_backs_off(self):
        view = src('Views/BusinessActiveSalesView.swift')
        # Master 03 checks only a scoped watermark during idle periods.
        self.assertIn('AgencyPollingCadence(interval: 6)', view)
        self.assertIn('AgencyPollingCadence(interval: 15, maximum: 120)', view)
        self.assertLess(view.index('client.saleClock(org)'),view.index('client.activeSales(org)'))
        self.assertIn('if current == listRevision', view)
        unchanged = view.split('if current == listRevision',1)[1].split('client.activeSales(org)',1)[0]
        self.assertIn('return', unchanged)
        self.assertIn('AgencyPollingCadence(interval: 3)', view)
        self.assertIn('if selected == nil && !creating', view)
        self.assertIn('viewDocument == nil && !connectOpen', view)
        self.assertIn('if sales != items', view)
        self.assertIn('if detail != loaded', view)
        self.assertIn('onUpdate(result.sale)', view)
        cadence = src('Networking/AgencyPollingCadence.swift')
        self.assertIn('paused = accessLost', cadence)
        self.assertIn('min(maximum, interval * pow(2, Double(failures)))', cadence)
        self.assertNotIn('@Published var', cadence)

if __name__ == '__main__': unittest.main()
