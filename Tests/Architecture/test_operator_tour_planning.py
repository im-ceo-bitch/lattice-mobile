"""Source-level regressions for Block 02; runtime/device tests remain required."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(name):
    return (ROOT / "Sources" / name).read_text()

class TourPlanningContracts(unittest.TestCase):
    def test_scope_and_protection(self):
        model = read("Models/BusinessTourPlanning.swift")
        self.assertIn('endpoint.absoluteString + "\\n" + owner', model)
        self.assertIn("SHA256.hash", model)
        self.assertIn(".completeFileProtection", model)
        self.assertIn("isExcludedFromBackup = true", model)
        self.assertIn("OperatorPlans", model)
        self.assertIn("data.products[index].revision == draft.revision", model)
        self.assertIn("data.departures[index].revision == draft.revision", model)
        self.assertNotIn("UserDefaults", model)
        self.assertNotIn("APIClient", model)
        self.assertNotIn("passportNumber", model)

    def test_product_departure_are_distinct_versions(self):
        model = read("Models/BusinessTourPlanning.swift")
        for token in ("struct BusinessTourPlan:", "struct BusinessDeparturePlan:",
                      "var product: BusinessTourPlan", "copy.id = UUID()", "copy.targetPrice = \"\"",
                      "var copy = BusinessDeparturePlan(product: product)",
                      "minimum > maximum", "deadline >= start", "value.version == 1"):
            self.assertIn(token, model)

    def test_planning_does_not_masquerade_as_sales(self):
        ui = read("Views/BusinessTourPlanningView.swift")
        for token in ("Группы", "Продукты", "Архив", "Черновики только на этом устройстве",
                      "группа не создана на сервере", "остаток не подтверждён",
                      "BusinessHeaderPills", "businessInputSurface()", "BusinessActionStyle",
                      "store.saveProduct(draft)", "store.saveDeparture(draft)", "Повторить выезд",
                      "Восстановить", "openIndividual(section == .archive)", "appLock.isLocked"):
            self.assertIn(token, ui)
        self.assertNotIn("APIClient.shared", ui)
        self.assertNotIn("BookingSummary(", ui)
        self.assertNotIn("0/50", ui)

    def test_live_bookings_and_push_routes_retained(self):
        tours = read("Views/BookingsView.swift")
        for token in ("BusinessTourPlanningView", "showPlanning = false",
                      "BusinessOffersView", "ConciergeRequestsView", "APIClient.shared.bookings()",
                      "BookingDetailView(bookingID: booking.id", "openPendingBooking()",
                      "archiveOnly == state.isCompleted"):
            self.assertIn(token, tours)

    def test_crm_one_route_contact_not_authorization(self):
        picker = read("Views/BusinessCustomerPicker.swift")
        for token in ("APIClient.shared.pilgrims(archiveOnly: false, query:",
                      "account == auth.user?.login", "token == generation",
                      "requestSecret == nil, receipt == nil, offerReceipt == nil",
                      "sendEmail = false", "Связь с существующим ID проверяет сервер"):
            self.assertIn(token, picker)
        crm = read("Views/ClientArchiveView.swift")
        self.assertIn("navigation.showConfigurator(contact: pilgrim)", crm)
        self.assertIn("BookingDetailView(bookingID: trip.bookingID)", crm)
        self.assertIn("APIClient.shared.pilgrimDetail(id: pilgrimID)", crm)
        self.assertIn("PilgrimDetailView(pilgrimID: pilgrimID)", read("Views/BookingDetailView.swift"))
        nav = read("Views/BusinessTabView.swift")
        self.assertIn("activeContact = navigation.configuratorContact", nav)
        self.assertIn("activeContact = nil; navigation.configuratorContact = nil", nav)
        self.assertIn("navigation.configuratorContact = nil", read("Views/RootView.swift"))
        self.assertIn("initial.applyCRMContact(contact)", read("Views/BusinessNativeConfiguratorView.swift"))
        self.assertIn("store.draft.applyCRMContact(customer)", read("Views/UmrahBuilderView.swift"))
        self.assertIn("BusinessCustomerPicker", read("Views/BusinessOffersView.swift"))
        self.assertNotIn("requestSecret = ", picker)

    def test_new_sources_in_root_project(self):
        self.assertIn("- path: Sources", (ROOT / "project.yml").read_text())
        for p in ["Models/BusinessTourPlanning.swift", "Views/BusinessTourPlanningView.swift", "Views/BusinessCustomerPicker.swift"]:
            self.assertTrue((ROOT / "Sources" / p).is_file())
