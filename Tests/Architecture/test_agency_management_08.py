"""Block 08 source architecture checks; native semantic fixtures run on Swift host."""
import json
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]

def read(name):
    return (ROOT / name).read_text()

class AgencyManagement08(unittest.TestCase):
    def setUp(self):
        self.contract = read("Sources/Models/AgencyManagementContract.swift")
        self.api = read("Sources/Networking/KeplerOrganizations.swift")
        self.store = read("Sources/App/AgencySalesStore.swift")
        self.group = read("Sources/Models/AgencyGroupContract.swift")
        self.groupstore = read("Sources/App/AgencyGroupStore.swift")
        self.ui = read("Sources/Views/AgencyManagementView.swift")
        self.sales = read("Sources/Views/AgencySalesView.swift")
        self.workspace = read("Sources/Views/AgencyGroupWorkspaceView.swift")

    def test_closed_release_and_roles(self):
        cfg = json.loads(read("Resources/EndpointConfig.json"))
        for name, value in cfg.items():
            if name.startswith("agency_") and name.endswith("_enabled") and name != "agency_access_enabled":
                self.assertIs(value, False)
        self.assertIn("agency_management_enabled", cfg)
        self.assertIn("groupEnabled: agencyGroupEnabled", self.api)
        self.assertIn("Sales.canWrite(role: org.role.rawValue, legal: org.legal)", self.api)
        self.assertIn("Sales.manager(org.role.rawValue)", self.api)
        self.assertIn("!sales.overviewOnly", self.contract)

    def test_calendar_exact_revisions_and_server_derived_rows(self):
        for token in ["calendar.revision == sales.revision", "tasks.revision == sales.revision",
                      "calendar.updatedAt == sales.updatedAt", "tasks.updatedAt == sales.updatedAt",
                      "latest - earliest <= 10", "Set(calendar.data) == Set(groupEvents + taskEvents)",
                      "open.count == sales.overview.openTasks", "sales.group($0.group) != nil",
                      "case cutoff, start, end, task"]:
            self.assertIn(token, self.contract)
        self.assertIn('groupRead(["calendar"], in: org)', self.api)
        self.assertIn('groupRead(["tasks"], in: org)', self.api)
        self.assertIn("schedule.organizationID == organization.id", self.store)
        self.assertIn("TimeZone.current.identifier", self.ui)
        self.assertIn("openTask(task.group, task.id)", self.ui)
        self.assertIn("focusTaskID: workspace.taskID", self.sales)
        self.assertIn("s.tasks.contains(where: { $0.id == focusTaskID })", self.workspace)

    def test_operational_completion_only_via_cas(self):
        for token in ["if case .transition(_, .completed)", "state == .traveling || state == .completed",
                      "if state == .completed { return book.status == .traveling && now >= book.snapshot.end }",
                      'body["id"] = id; body["status"] = state.rawValue',
                      "case .transition(_, let state): return s.booking(id)?.status == state"]:
            self.assertIn(token, self.group)
        self.assertIn("!command.isCompletion || Self.agencyManagementEnabled", self.api)
        self.assertIn("!command.isCompletion || managementEnabled", self.groupstore)
        self.assertIn("!original.command.isCompletion || managementEnabled", self.groupstore)
        self.assertIn('propose(cmd, in: s, "Подтвердить операционное завершение?"', self.workspace)
        self.assertIn("active.isEmpty && !completed.isEmpty && group.end <= asOf", self.contract)
        self.assertIn("Это не финансовое закрытие", self.workspace)

    def test_margin_is_server_estimate_not_settlement(self):
        for token in ['groupRead(["margin", offer.id], in: org)', "reply.verified(offer: offer, sales: sales, role: org.role.rawValue)"]:
            self.assertIn(token, self.api)
        for token in ["Sales.manager(role)", "sales.offer(offer.id) == offer", "revision == sales.revision",
                      "abs(asOf - sales.asOf) <= 10", "data.matches(offer.price)"]:
            self.assertIn(token, self.contract)
        for token in ["data.estimatedMargin", "data.supplier", "Не ноль", "Не полученная выручка",
                      "store.managementEnabled && store.isManager", "Финансовое закрытие"]:
            self.assertIn(token, self.ui)
        for forbidden in ["UserDefaults", "UIPasteboard", "ShareLink", "URLSession", "write(to:", "POST"]:
            self.assertNotIn(forbidden, self.ui + self.contract)
        for fake in ['groupRead(["settlements"', 'groupRead(["financial-close"', '["ops", "payout"]']:
            self.assertNotIn(fake, self.api)

    def test_lifecycle_fences_and_rollback_rejection(self):
        for token in ["managementGeneration = UUID()", "readKey == managementGeneration", "snapshot?.revision == s.revision",
                      "result.revision >= highestRevision", "scopeIsCurrent", "clearManagementReads()",
                      "reply.verified(offer: offer, sales: snapshot", "marginOfferID == offer.id"]:
            self.assertIn(token, self.store)
        self.assertIn(".onDisappear { store.clearManagementReads() }", self.ui)
        self.assertIn(".onDisappear { store.clearMargin() }", self.ui)
        self.assertIn("store.needsResolution", self.ui)

    def test_crm_reuses_existing_identity_and_new_offer(self):
        for token in ["$0.id + \" \" + $0.clientKey", "$0.guardian == p.id", ".newForClient(p.id)",
                      "initialPeople: [person]", "previousID: nil", "Старые документы, цены, места и подтверждения не копируются"]:
            self.assertIn(token, self.sales)
        self.assertIn("initialPeople.filter { store.snapshot?.person($0) != nil }", read("Sources/Views/AgencySalesForms.swift"))
        self.assertIn("startsManagement: true", read("Sources/Views/PersonalOrganizationsView.swift"))

    def test_client_boundary_and_brand_reuse(self):
        for forbidden in ("Backend", "Cargo.toml", "wrangler.toml", "package.json"):
            self.assertFalse((ROOT / forbidden).exists())
        for path in ROOT.rglob("*"):
            if path.is_file():
                self.assertNotIn(path.suffix.lower(), (".rs", ".sql", ".js", ".ts", ".pyc"), str(path))
        for token in ["BusinessHeaderPills", "BusinessActionStyle", "BusinessOperatorRow",
                      "BusinessDesign.TypeStyle", "businessCard()", "businessInputSurface()"]:
            self.assertIn(token, self.ui)
        self.assertNotIn("TabView(", self.ui)
        self.assertIn("Tests/AgencyManagement/AgencyManagementChecks.swift", read("scripts/verify_business_foundation.sh"))

if __name__ == "__main__":
    unittest.main()
