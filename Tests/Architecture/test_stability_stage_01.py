"""Source regressions, not a substitute for native XCTest or on-device validation."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
def read(path):
    return (ROOT / path).read_text()

class StabilityStageOne(unittest.TestCase):
    def test_public_launch_and_navigation_are_separate(self):
        root = read("Sources/Views/RootView.swift").split("private struct LegacyStaffRootView")[0]
        self.assertIn("if launchRevealing {", root)
        self.assertIn("AgencyEntryView(rootPresentation: true, onLaunchResolved:", root)
        self.assertLess(root.index("AgencyEntryView(rootPresentation:"), root.index("if launchRevealing {"))
        self.assertIn("!minimumRevealComplete || !entryReady", root)
        self.assertNotIn(".overlay {", root)
        entry = read("Sources/Views/AgencyEntryView.swift")
        self.assertIn("} else if rootPresentation {\n                entryContent", entry)
        self.assertIn(".id(session.client.sessionID)", entry)
        self.assertNotIn('.navigationTitle(identity.session', entry)
        self.assertIn('business.public.entry.title', entry)
        self.assertNotIn("BusinessTabView(", entry)

    def test_lifecycle_drops_stale_interactive_work(self):
        store = read("Sources/App/AgencyIdentityStore.swift")
        entry = read("Sources/Views/AgencyEntryView.swift")
        self.assertIn("identity.suspendInteractiveAuthentication()", entry)
        self.assertIn("identity.validateForegroundSession(recheckRemote: returnedFromBackground)", entry)
        self.assertIn("!Task.isCancelled, identity.challenge?.challengeID == challenge.challengeID", entry)
        cancel = store.split("func suspendInteractiveAuthentication()", 1)[1].split("func validateForegroundSession", 1)[0]
        self.assertIn("activeOperation != .registerStart", cancel)
        self.assertIn("generation = UUID()", cancel)
        self.assertIn("job?.cancel()", cancel)
        self.assertIn("session.expiry <= now", store)

    def test_bounded_stream_and_isolated_identity(self):
        transport = read("Sources/Networking/AgencyIdentityTransport.swift")
        org = read("Sources/Networking/KeplerOrganizations.swift")
        self.assertIn("maximumBytes: 128 * 1024", transport)
        self.assertIn("maximumBytes: 2 * 1024 * 1024", org)
        self.assertIn("expectedLength <= Int64(maximumBytes)", transport)
        self.assertIn("guard data.count < maximumBytes", transport)
        self.assertIn("for try await byte in bytes", transport)
        self.assertIn("guard refreshed == account", org)
        for s in [transport, org]:
            self.assertIn("session.invalidateAndCancel()", s)
            self.assertNotIn("session.data(for:", s)

    def test_invalid_financial_values_fail_closed(self):
        model = read("Sources/Models/OperationsModels.swift")
        editor = read("Sources/Views/BookingPricingEditorSheet.swift")
        detail = read("Sources/Views/BookingDetailView.swift")
        self.assertIn("uniqueNonEmptyIDs(components.map(\\.code))", model)
        self.assertIn("if report.hasEditablePricingSnapshot", editor)
        self.assertIn("guard !saving, let components = parsedComponents", editor)
        self.assertIn("if !report.hasValidPricingSnapshot", detail)
        self.assertNotIn("String(Int(value))", editor)
        self.assertNotIn("Int((report.totals.", detail)
        self.assertIn("addingReportingOverflow", read("Sources/Core/BusinessStabilityValidation.swift"))

    def test_batch_revalidates_generation_and_id_after_await(self):
        src = read("Sources/Views/FlightCurationView.swift")
        method = src.split("private func executeBatch(ids:", 1)[1].split("private func parseBatchJSON", 1)[0]
        tail = method.split("try await api.searchFlightsForCuration(request)", 1)[1]
        self.assertNotIn("batchSearches[index]", tail)
        self.assertIn("batchGeneration == generation", tail)
        self.assertIn("firstIndex(where: { $0.id == id })", tail)
        self.assertIn("batchTask?.cancel()", src)
        self.assertNotIn("indices.last!", method)

    def test_hotel_and_itinerary_and_airport_cache_boundary(self):
        hotel = read("Sources/Networking/APIClient+HotelSync.swift")
        api = read("Sources/Networking/APIClient.swift")
        airport = read("ClientConfigurator/Sources/Services/AirportMapDiscoveryStore.swift")
        self.assertIn("uniqueNonEmptyIDs(currentHotels.map(\\.id))", hotel)
        self.assertEqual(hotel.count("uniqueNonEmptyIDs(document.hotels.map(\\.hotelID))"), 2)
        self.assertEqual(api.count("return try validatedItinerary(decoder.decode"), 3)
        self.assertIn("items.allSatisfy({ $0.bookingID == bookingID })", api)
        self.assertIn("Set(decoded.map(\\.id)).count == decoded.count", airport)
        self.assertIn("removeObject(forKey: Self.cacheKey)", airport)
        self.assertIn("requestGeneration == generation", airport)

    def test_production_flags_not_enabled(self):
        config = json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(config["agency_access_enabled"])
        self.assertFalse(any(v for k, v in config.items() if k.startswith("agency_") and k.endswith("_enabled") and k != "agency_access_enabled"))
        self.assertIn("AuthStore(staffEnabled: false)", read("Sources/App/IumrahBusinessApp.swift"))

if __name__ == "__main__":
    unittest.main()
