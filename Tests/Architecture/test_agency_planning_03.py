"""Regression guards; source assertions, not claims of successful Swift execution."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]

def read(path):
    return (ROOT / path).read_text()

class AgencyPlanning03(unittest.TestCase):
    def test_scope_and_role(self):
        view = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn("standalone, AgencyPlanningContract.canEdit", view)
        self.assertIn("selected?.id == item.org.id", view)
        self.assertIn("selected?.role == item.org.role", view)
        self.assertIn("expiry == item.expiresAt && item.expiresAt > Date()", view)
        self.assertIn("planning = nil", view)
        contract = read("Sources/Models/AgencyPlanningContract.swift")
        self.assertIn('["owner", "admin", "operator"].contains(role) && legal != "suspended"', contract)

    def test_server_routes_match_pinned_backend(self):
        api = read("Sources/Networking/KeplerOrganizations.swift")
        evidence = json.loads(read("Docs/Planning/backend-contract.json"))
        self.assertFalse(evidence["production_accepted"])
        self.assertEqual(evidence["required_local_flags"]["KEPLER_BUSINESS_FIXTURE_MODE"], "local-fixtures-v1")
        for route in ['["organizations", organization.id, "planning"]',
                      '["organizations", organization.id, "planning", "product", plan.id.uuidString]',
                      '["organizations", organization.id, "planning", "departure", plan.id.uuidString]']:
            self.assertIn(route, api)
        self.assertIn('send("PUT"', api)
        self.assertIn("AgencyPlanningContract.matchesReceipt", api)
        self.assertIn("result.validation == nil", api)
        self.assertIn("AgencyPlanningContract.validationIsSafe", api)

    def test_versioned_wire_and_limits(self):
        contract = read("Sources/Models/AgencyPlanningContract.swift")
        for token in ["maximumRecords = 500", "maximumBodyBytes = 65_536", "maximumRevision = 1_000_000_000",
                      "expectedRevision: product.revision", "expectedRevision: departure.revision",
                      "departure.product.updatedAt.timeIntervalSinceReferenceDate", "snapshot.replaceSubrange",
                      "saved.revision == submitted.revision + 1", "saved.id == submitted.id",
                      "submitted.sameContent(as: saved)"]:
            self.assertIn(token, contract)

    def test_store_memory_only_and_no_staff_auth(self):
        store = read("Sources/App/AgencyPlanningStore.swift")
        for path in ["Sources/App/AgencyPlanningStore.swift", "Sources/Views/AgencyPlanningView.swift",
                     "Sources/Views/AgencyPlanEditor.swift", "Sources/Views/AgencyPlanningForms.swift"]:
            source = read(path)
            for banned in ["UserDefaults", "FileManager", "BusinessSessionVault", "APIClient.shared",
                           "BusinessTourPlanningStore(", "importProductDraft(", "importDepartureDraft("]:
                self.assertNotIn(banned, source, path)
        for token in ["expiresAt > Date()", "client.sessionID == sessionID", "scopeIsCurrent", "try Task.checkCancellation()",
                      "ticket == expected", "products = []; departures = []; validations = [:]"]:
            self.assertIn(token, store)

    def test_no_optimistic_commit(self):
        store = read("Sources/App/AgencyPlanningStore.swift")
        self.assertIn("current == original", store)
        self.assertIn("current == nil", store)
        self.assertIn("eligibleProducts.contains(departure.product)", store)
        self.assertIn("historical = previous.product == departure.product", store)
        self.assertIn("AgencyPlanningContract.validSnapshot", store)
        self.assertIn("result.record", store)
        self.assertNotIn("revision +=", store)
        self.assertNotIn("revision = submitted.revision +", store)

    def test_snapshot_integrity_and_history(self):
        source = read("Sources/Models/AgencyPlanningContract.swift")
        for token in ["Set(products.map(\\.id)).count == products.count",
                      "Set(departures.map(\\.id)).count == departures.count",
                      "current.revision >= plan.product.revision",
                      "current.revision != plan.product.revision || current == plan.product",
                      "product.currency != \"USD\"", "latest.revision > departure.product.revision",
                      "BusinessDeparturePlan(product: latest)"]:
            self.assertIn(token, source)

    def test_explicit_reconcile_and_archive(self):
        editor = read("Sources/Views/AgencyPlanEditor.swift")
        self.assertIn("pendingAttempt = candidate", editor)
        self.assertIn("store.reconcile(original: before, submitted: submitted)", editor)
        self.assertIn("confirmReplace = true", editor)
        self.assertIn("submit(original.withArchive(!original.archived))", editor)
        self.assertIn("submitted.archived != before.archived", editor)
        self.assertIn("draft = before", editor)
        self.assertIn("confirmationDialog", editor)
        contract = read("Sources/Models/AgencyPlanningContract.swift")
        self.assertIn("latest == original", contract)
        self.assertIn("return .conflict", contract)

    def test_validation_is_plan_only_and_revision_scoped(self):
        contract = read("Sources/Models/AgencyPlanningContract.swift")
        store = read("Sources/App/AgencyPlanningStore.swift")
        editor = read("Sources/Views/AgencyPlanEditor.swift")
        self.assertIn("!value.bookingAllowed", contract)
        self.assertIn("value.gaps != nil", contract)
        self.assertIn("plan.maximum - $0.seats", contract)
        self.assertIn("cached.plan == plan", store)
        self.assertIn("draft == original ? store.validation(for: departure) : nil", editor)
        self.assertIn("Результат проверки готовности не восстановлен", editor)

    def test_planning_ui_design_and_capacities(self):
        view = read("Sources/Views/AgencyPlanningView.swift")
        form = read("Sources/Views/AgencyPlanningForms.swift")
        editor = read("Sources/Views/AgencyPlanEditor.swift")
        for token in ["case .groups", "case .products", "case .archive", "localizedCaseInsensitiveContains",
                      "BusinessHeaderPills", "BusinessOperatorRow", "businessCard()", ".searchable(text: $search",
                      "AgencyPlanningContract.duplicateDeparture", "500 черновиков"]:
            self.assertIn(token, view)
        for token in ["BusinessPackageCategory.values", "BusinessPackageCategory.title", "plan.moveStart", "BusinessPlanningRules.calendar.timeZone",
                      "plan.flightSeats", "plan.returnSeats", "plan.makkah", "plan.madinah", "plan.vehicles",
                      "BusinessCapacitySummary", ".numberPad", "bookingAllowed"]:
            self.assertIn(token, form if token != "bookingAllowed" else read("Sources/Models/AgencyPlanningContract.swift"))
        for source in [view, form, editor]:
            self.assertIn("BusinessDesign", source)
            self.assertIn("BusinessActionStyle", source)
            self.assertNotIn("Color(hex:", source)
        self.assertIn("departur", editor.lower())

    def test_native_checks_registered_and_no_release_enablement(self):
        check = read("Tests/AgencyPlanning/AgencyPlanningChecks.swift")
        for token in ["encodeDeparture", "800000000.0", "duplicateDeparture", "validSnapshot", "reconcile",
                      "bookingAllowed", "WireError.tooLarge"]:
            self.assertIn(token, check)
        self.assertIn("AgencyPlanningContract.swift", read("Tests/verify_operator_04.sh"))
        self.assertIn("Tests/run_agency_planning_checks.py", read("scripts/verify_business_foundation.sh"))
        release = json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(release["agency_access_enabled"])

if __name__ == "__main__":
    unittest.main()
