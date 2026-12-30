"""Release wiring. Behavioral checks live in the hosted Swift and Worker tests."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "Sources"
def read(name):
    return (ROOT / name).read_text()

class CompanyAndDepartureWorkspace(unittest.TestCase):
    def test_scoped_destinations_preserve_original_root(self):
        app = read("Views/PersonalOrganizationsView.swift")
        self.assertIn('["Главная","Пакеты","Брони","Клиенты","Управление"]', app)
        for view in ("AgencyPartnersView", "AgencyFinanceView", "AgencyDepartureCalendar"):
            route = app.split(view + "(client: client, org: org, valid:", 1)[1]
            self.assertIn("pageCurrent(page, org)", route.split("}", 1)[0])
        self.assertIn("case .partners where org.managesDepartureWork", app)
        self.assertIn("case .departures where org.seesDepartureWork", app)
        self.assertIn("case .finance where org.showsFinance && !org.isPendingOwner", app)
        self.assertIn("!org.isGuide, !(org.isCashier && org.role == .viewer)", app)
        self.assertIn("current.membershipWitness == incoming.membershipWitness", read("Core/AgencyWorkspaceReads.swift"))

    def test_plan_and_direct_shortcut_use_the_same_copy(self):
        view = read("Views/AgencyPlanningView.swift")
        self.assertEqual(view.count("BusinessDeparturePlan(product:"), 1)
        self.assertIn("startDeparture(item)", view)
        self.assertIn("startDeparture(product)", view)
        self.assertIn(".navigationDestination(item: $workID)", view)
        self.assertIn("workID == id", view)
        self.assertIn("confirmNewRevision = true", read("Views/AgencyPlanEditor.swift"))

    def test_documents_and_plans_skip_shared_cache(self):
        method = read("Networking/KeplerOrganizations.swift").split("func masterRequest", 1)[1].split("\n    }", 1)[0]
        self.assertIn('["partners", "departures", "journey", "departure-close", "suppliers", "supply"]', method)
        self.assertIn("operations: true", method)
        for source in ("Views/AgencyDepartureCalendar.swift", "Views/AgencyPartnersView.swift"):
            data = read(source)
            self.assertIn(".privacySensitive()", data)
            for term in ("Timer.publish", "Task.sleep(", "URLSession.shared", "UserDefaults.", "NavigationView {"):
                self.assertNotIn(term, data)
