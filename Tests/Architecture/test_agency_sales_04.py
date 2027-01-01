"""Offline architecture assertions for the exact pinned Kepler ops contract.
These do not substitute for compiling Swift or exercising a live backend.
"""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class AgencySales04(unittest.TestCase):
    def setUp(self):
        self.contract = read("Sources/Models/AgencySalesContract.swift")
        self.api = read("Sources/Networking/KeplerOrganizations.swift")
        self.store = read("Sources/App/AgencySalesStore.swift")
        self.view = read("Sources/Views/AgencySalesView.swift")
        self.forms = read("Sources/Views/AgencySalesForms.swift")
        self.presentation = read("Sources/Views/AgencySalesPresentation.swift")

    def test_separate_release_gate_closed(self):
        cfg = json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(cfg["agency_access_enabled"])
        self.assertFalse(cfg["agency_sales_enabled"])
        self.assertIn("guard identityEnabled, let config", self.contract)
        self.assertIn("Sales.enabled(config: config, identityEnabled: AgencyIdentityPolicy.isEnabled)", self.api)
        self.assertGreaterEqual(self.api.count("guard Self.agencySalesEnabled"), 3)
        self.assertIn("API.agencySalesEnabled && expiresAt > Date()", self.store)
        page = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn("static let registryEnabled = API.agencySalesEnabled", page)
        self.assertIn("standalone, Self.registryEnabled, org.canSell || org.registryOnly", page)
        self.assertIn("AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal)", page)

    def test_exact_existing_rust_api_not_invented_routes(self):
        evidence = json.loads(read("Docs/Sales/backend-contract.json"))
        self.assertFalse(evidence["production_accepted"])
        self.assertEqual(evidence["workspace_prefix"], "/api/business/v1/organizations/{org}/ops/")
        self.assertEqual(set(evidence["reads"]), {"overview", "groups", "clients", "offers", "bookings"})
        self.assertEqual(set(evidence["writes"]), {"groups", "clients", "offers", "bookings", "void-offer", "transition"})
        self.assertIn('["organizations", org.id, "ops", kind.rawValue]', self.api)
        self.assertIn('["organizations", org.id, "ops", command.action.rawValue]', self.api)
        self.assertIn("private enum SalesRead: String { case overview, groups, clients, offers, bookings }", self.api)
        self.assertIn('voidOffer = "void-offer"', self.contract)
        for route in ['"waitlist"', '"channels"', '"payment"', '"rate-import"']:
            self.assertNotIn('case ' + route, self.api)

    def test_viewer_overview_no_roster_or_writes(self):
        self.assertIn("org.role != .viewer || kind == .overview", self.api)
        self.assertIn("if org.role == .viewer", self.api)
        self.assertIn("Sales.Snapshot.viewerSnapshot(summary)", self.api)
        self.assertIn("groups: [], people: [], offers: [], bookings: [], overviewOnly: true", self.contract)
        self.assertIn("guard !s.overviewOnly", self.contract)
        self.assertIn("!data.overviewOnly", self.view)

    def test_scope_and_session_clear(self):
        page = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn("static let registryEnabled = API.agencySalesEnabled", page)
        self.assertIn("standalone, Self.registryEnabled, org.canSell || org.registryOnly", page)
        self.assertIn("AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal)", page)
        self.assertIn('client.sessionID.uuidString + ":sales:" + item.org.id', read("Sources/Views/PersonalOrganizationsView.swift"))
        self.assertIn("sales = nil", read("Sources/Views/PersonalOrganizationsView.swift"))
        for token in ["client.sessionID == sessionID", "expiresAt > Date()", "key == generation",
                      "Task.checkCancellation()", "snapshot = nil; plans = []; attempt = nil; outcome = nil"]:
            self.assertIn(token, self.store)
        self.assertIn(".onDisappear { store.close() }", self.view)
        self.assertIn("phase == .active && store.scopeIsCurrent", self.view)
        self.assertIn(".privacySensitive()", self.view)

    def test_transport_preserves_identity_and_status_safety(self):
        for token in ["origin == KeplerEndpointPolicy.productionOrigin", "request.httpShouldHandleCookies = false",
                      "config.httpCookieStorage = nil", "refreshed == account", "request.url",
                      "operations: true", "JSONDecoder().decode(OpsFailure.self", "throw Fault.unavailable"]:
            self.assertIn(token, self.api)
        self.assertIn("catch let error as Sales.Rejected where error.status == 403", self.api)
        self.assertNotIn("URLSession.shared", self.api)
        self.assertIn('case .login, .denied: return true', self.store)

    def test_coherent_server_snapshot_no_local_increments(self):
        for token in ["groups.revision, people.revision, offers.revision, bookings.revision",
                      "groups.updatedAt, people.updatedAt, offers.updatedAt, bookings.updatedAt",
                      "newest - oldest <= 10", "b.status == .held && b.until <= newest",
                      "summary.data.occupied == occupied.values.reduce(0, +)",
                      "$0.occupied == occupied[$0.id, default: 0]", "ids.isDisjoint(with: b.people)",
                      "free == capacity - occupied", "offer.people == b.people", "offer.price == b.snapshot.price"]:
            self.assertIn(token, self.contract)
        self.assertIn("Sales.Snapshot.assemble", self.api)
        self.assertIn("snapshot = result", self.store)
        self.assertNotIn("free -=", self.store)
        self.assertNotIn("occupied +=", self.store)
        self.assertNotIn("revision +=", self.store)

    def test_price_presentation_only_and_no_financial_control(self):
        for token in ['version == "business-usd-v1"', 'currency == "USD"', "components.reduce(0)",
                      "services + support9 + payment2 + rounding == total", "perPerson * travelers == total",
                      "Decimal(cents) / Decimal(100)"]:
            self.assertIn(token, self.contract)
        self.assertIn("AgencySalesPresentation.money(o.price.total)", self.view)
        self.assertIn("AgencyPriceCard(price: o.price)", self.view)
        self.assertIn("AgencyPriceCard(price: price)", self.view)
        self.assertNotIn("targetPrice", self.forms)
        self.assertNotIn("markupPercent", self.presentation)
        self.assertNotIn("payment = true", self.store)
        # Only the envelope, participant IDs and configuration are encoded.
        wire = self.contract.split("func encode(revision: Int, requestID: String)", 1)[1].split("func observed", 1)[0]
        for forbidden in ['"price":', '"total":', '"amount":', '"currency":', '"paid":', '"supplier":', '"cost":']:
            self.assertNotIn(forbidden, wire)

    def test_idempotency_and_exact_replay(self):
        for token in ["let requestID = UUID().uuidString", "let body = try command.encode",
                      "body: original.body", "requestID: original.requestID", "revision: original.revision",
                      "guard mayReplay", "attempt?.receipt = receipt", "status = .accepted", "await load(key)",
                      "pending.command.observed(id: receipt.id, in: result)", "attempt = nil; status = .ready"]:
            self.assertIn(token, self.store)
        self.assertIn("revision == submitted + 1", self.contract)
        self.assertIn("(try command.encode(revision: revision, requestID: requestID)) == body", self.api)
        self.assertIn("IDEMPOTENCY_CONFLICT", self.store)
        self.assertIn("else if rejected.definitive", self.store)
        self.assertIn("if attempt?.receipt != nil { failedRead(error); return }", self.store)
        self.assertIn("Повторить исходный запрос", self.view)

    def test_fresh_review_and_no_automatic_sales(self):
        self.assertIn("ProcessInfo.processInfo.systemUptime - readStarted <= Sales.freshness", self.store)
        self.assertIn("current.revision == revision", self.store)
        self.assertIn("reviewedRevision: item.revision", self.view)
        self.assertIn("review = Review(command: command, revision: state.revision", self.view)
        self.assertIn("guard maySubmit(command, revision: reviewedRevision)", self.store)
        self.assertIn(".confirmationDialog", self.view)
        self.assertNotIn("await store.submit", self.forms)
        self.assertIn("func refresh() async", self.store)
        self.assertIn("try await load(key)", self.store)
        self.assertNotIn("replaySameRequest()", self.view.split(".task {", 1)[1].split(".onChange", 1)[0])

    def test_priced_offer_and_hold_authoritative_transitions(self):
        self.assertIn("offer.group == v.group, offer.people == v.people", self.contract)
        self.assertIn("offer.until > now, offer.state == .open", self.contract)
        self.assertIn("v.people.count <= group.free", self.contract)
        self.assertIn('"group": v.group, "people": v.people, "offer": v.offer', self.contract)
        self.assertIn("legal == \"verified\"", self.contract)
        self.assertIn("$0.snapshot.offer != nil && $0.snapshot.price?.valid == true", self.contract)
        self.assertIn('"confirmed" : "cancelled"', self.contract)
        self.assertIn("Проверить и подтвердить", self.view)
        self.assertIn("Никаких ручных отметок об оплате", self.view)
        self.assertIn("Это не возврат оплаты", self.view)

    def test_group_preparation_explicit_terms_and_server_dates(self):
        for token in ["store.loadPlans()", "plan.issues.isEmpty", "p.revision", "ID версии условий из Kepler",
                      "BusinessPlanningRules.day(start)", "AgencySalesFormContract.timestamp(start)",
                      "Код, условия, даты", "Я сверил план и тестовый тариф"]:
            self.assertIn(token, self.forms)
        self.assertIn("AgencySalesContract.manager(role) && v.valid", self.contract)
        self.assertIn("client.remotePlans(in: organization)", self.store)
        self.assertNotIn("saveDeparturePlan", self.store)

    def test_party_registration_guardians_stable_ids(self):
        self.assertIn("@State private var key = UUID().uuidString", self.forms)
        self.assertIn("@State private var selected: [String]", self.forms)
        self.assertIn("selected.append(person.id)", self.forms)
        self.assertIn("selected.removeAll", self.forms)
        self.assertIn("v.people.contains($0.guardian)", self.contract)
        self.assertIn('kind == .adult ? "" : guardian', self.forms)
        self.assertIn('"reviewed": v.reviewed', self.contract)
        self.assertIn("Я проверил данные", self.forms)
        self.assertIn("path.append(.newClient)", self.view)
        self.assertIn("История бронирований", self.view)

    def test_brand_and_unsupported_channels_are_honest(self):
        for token in ["BusinessHeaderPills", "BusinessOperatorRow", "BusinessActionStyle", "BusinessDesign",
                      "businessNavigationSurface()", "businessAdaptiveReadableWidth()", "businessInputSurface()"]:
            self.assertIn(token, self.view + self.forms + self.presentation)
        for source in [self.view, self.forms, self.presentation]:
            self.assertNotIn("Color(hex:", source)
            self.assertNotIn("TabView(", source)
        self.assertIn("Лист ожидания пока не подключён", self.view)
        for channel in ["Сайт агентства", "Marketplace", "Посредники", "Не подключён"]:
            self.assertIn(channel, self.presentation)
        self.assertNotIn("Toggle", self.presentation)
        self.assertIn("Тестовый операционный контур", self.view)

    def test_memory_and_repository_boundary(self):
        for source in [self.store, self.forms, self.view, self.presentation, self.contract]:
            for forbidden in ["UserDefaults", "FileManager", "APIClient.shared", "BusinessSessionVault", "SwiftData",
                              "URLSession.shared", "importProductDraft(", "importDepartureDraft("]:
                self.assertNotIn(forbidden, source)
        self.assertIn("struct AgencySalesView: View", self.view)
        self.assertIn("struct AgencyQuoteForm: View", self.forms)

    def test_native_regression_registered(self):
        native = read("Tests/AgencySales/AgencySalesChecks.swift")
        for token in ["occupied: 43", "occupied: 45", "confirmed: 2", "mixedRev", "mixedClock", "badCounts",
                      "doubleBooked", "staleHold", "receipt.matches", "reserve.observed", "wrongOffer", "confirmBody",
                      "viewer.overviewOnly", "UNKNOWN_EDGE_ERROR"]:
            self.assertIn(token, native)
        self.assertIn("Tests/AgencySales/AgencySalesChecks.swift", read("scripts/verify_business_foundation.sh"))
        self.assertIn("Sources/Models/AgencySalesContract.swift", read("Tests/verify_operator_04.sh"))

if __name__ == "__main__": unittest.main()
