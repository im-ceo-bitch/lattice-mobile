"""View wiring checks. Runtime decisions and invalidation live in Master01WorkspaceTests."""
from pathlib import Path
import unittest

VIEWS = Path(__file__).resolve().parents[2] / 'Sources' / 'Views'
WORKSPACE = (VIEWS / 'PersonalOrganizationsView.swift').read_text()
SALES = (VIEWS / 'BusinessActiveSalesView.swift').read_text()


class Master01Workspace(unittest.TestCase):
    def test_membership_probe_is_silent_and_does_not_fetch_projections(self):
        probe = WORKSPACE.split('private func verifyMembership(', 1)[1].split('private var profileSheetLayer', 1)[0]
        self.assertIn('membershipCadence.begin(force: force)', probe)
        self.assertIn('client.organizations(policy: .reload)', probe)
        self.assertEqual(probe.count('generation == key, valid, selected?.id == watched?.id'), 2)
        self.assertLess(probe.index('organizations = directory'), probe.index('guard let org = watched'))
        self.assertIn('case .unchanged: return', probe)
        self.assertIn('case .denied:', probe)
        self.assertIn('membershipCadence.fail(accessLost: false)', probe)
        for token in ('readBrand(', 'readTeam(', 'readPlans(', 'workspaceSection', 'refreshing = true'):
            self.assertNotIn(token, probe)
        clear = WORKSPACE.split('private func clearSelection()', 1)[1].split('private func reset()', 1)[0]
        for name in ('issued', 'planning', 'sales', 'detailTab', 'editProfile', 'confirm', 'remote'):
            self.assertIn(f'{name} = nil', clear)

    def test_dismissed_routes_and_changed_employee_cannot_commit(self):
        for token in ('current?.uid == client.uid', 'current?.sessionID == client.sessionID',
                      'planning?.id == item.id', 'sales?.id == item.id', 'lifetime == workspaceLifetime && tabScope(',
                      'editProfile?.id == item.id', 'guard destinationScope(item) else { return }'):
            self.assertIn(token, WORKSPACE)
        self.assertIn('creation?.id == route.id', SALES)
        self.assertIn('selected == route, sale.id == route.saleID', SALES)
        self.assertIn('sales[index].revision <= sale.revision', SALES)

    def test_first_sale_read_does_not_preflight_status(self):
        detail = SALES.split('private struct ActiveSaleFlowView', 1)[1]
        refresh = detail.split('private func refresh(force:', 1)[1].split('private func save(', 1)[0]
        self.assertLess(refresh.index('if detail != nil'), refresh.index('client.activeSaleStatus('))
        cold = refresh.split('response = loaded', 1)[1].split('if let loaded = response', 1)[0]
        self.assertEqual(cold.count('client.activeSale('), 1)
        self.assertNotIn('client.activeSaleStatus(', cold)
        self.assertIn('guard canReceive(key)', cold)
        self.assertIn('defer { reads.finish(key) }', refresh)

    def test_late_payment_and_document_results_are_guarded(self):
        save = SALES.split('private func save(_ operation:', 1)[1].split('private func change(', 1)[0]
        self.assertLess(save.index('reads.invalidate()'), save.index('try await operation()'))
        self.assertLess(save.index('reads.generation == key'), save.index('detail = result'))
        self.assertIn('guard canReceive(key), detail?.sale.revision == revision', SALES)
        payment = SALES.split('private func updatePayment(', 1)[1].split('private func refreshPayment(', 1)[0]
        self.assertIn('if !silent { reads.invalidate(); payBusy = true }', payment)
        tail = payment.split('try await operation()', 1)[1]
        self.assertLess(tail.index('guard canReceive(key)'), tail.index('payment = r'))
        self.assertIn('payCadence.fail(accessLost: lost)', tail)
        self.assertIn('await refreshPayment(silent: true)', SALES)


if __name__ == '__main__':
    unittest.main()
