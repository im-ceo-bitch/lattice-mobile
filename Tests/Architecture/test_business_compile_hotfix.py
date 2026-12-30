"""Source regressions for the TestFlight archive failure in build 7-1.

These source checks do not replace the Xcode compiler.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]

def read(name):
    return (ROOT / "Sources" / "Views" / name).read_text()

class BusinessCompileHotfix(unittest.TestCase):
    def test_hotel_failure_state_not_implicit_catch_error(self):
        source = read("AgencyPlanningCatalogPicker.swift").split("struct AgencyFlightCatalogPicker", 1)[0]
        self.assertIn("@State private var loadFailed = false", source)
        self.assertIn("else if loadFailed", source)
        self.assertIn("loading = true; loadFailed = false", source)
        self.assertIn("catch { if !Task.isCancelled { loadFailed = true } }", source)
        self.assertNotRegex(source, r"\bcatch\s*\{\s*if[^{}]*\{\s*error\s*=")

    def test_root_uses_independent_opaque_views_and_native_routes(self):
        source = read("PersonalOrganizationsView.swift")
        body = source.split("var body: some View {", 1)[1].split("private var workspaceContent:", 1)[0]
        self.assertIn("confirmationLayer.agencyBrand(activeBrand)", body)
        self.assertNotIn(".navigationDestination(", body)
        for method in ("workspaceContent", "navigationChrome", "sessionLifecycle", "profileSheetLayer",
                       "presentationLayer",
                       "leaseLayer", "confirmationLayer"):
            self.assertIn("private var " + method + ": some View", source)
        for method in ("planningPresented", "activeSalesPresented", "confirmationPresented", "issuedAtRoot"):
            self.assertIn("private var " + method + ": Binding<Bool>", source)
        self.assertIn("private var morePagePresented: Binding<MorePage?>", source)
        for fragment in ("private func workspaceStack(", "private func workspaceRootView(",
                         "private func commercialRoot(", "NavigationStack {",
                         ".navigationDestination(isPresented: route(planningPresented, at: tab, fallback: false))",
                         ".navigationDestination(isPresented: route(activeSalesPresented, at: tab, fallback: false))",
                         ".navigationDestination(item: route(morePagePresented, at: tab, fallback: nil))",
                         "workspaceSection == tab ? source.wrappedValue : fallback",
                         "if workspaceSection == tab { source.wrappedValue = next }",
                         "if !standalone { reset() }", ".task(id: expiry)",
                         "expiry == item.expiresAt", "NavigationOverlay(isPresented: $sidebarOpen"):
            self.assertIn(fragment, source)

    def test_sales_and_connect_have_independent_views(self):
        sales = read("BusinessActiveSalesView.swift")
        for term in ("private var saleList: some View", "private var lifecycleLayer: some View",
                     "private var navigationLayer: some View", "private var sheetsLayer: some View",
                     "private func editorSheet", "private func documentSheet", "private func travelerRow",
                     "return HStack", ".navigationDestination(isPresented: $connectOpen)"):
            self.assertIn(term, sales)
        connect = read("ActiveSaleConnectView.swift")
        for term in ("private var screenContent: some View", "private var successHeader: some View",
                     "private var paymentCard: some View", "private var invitationCard: some View",
                     "private func notificationCard", "private func channelRow", ".task(id: phase)",
                     "qrImage = nil; payment = nil"):
            self.assertIn(term, connect)

if __name__ == "__main__":
    unittest.main()
