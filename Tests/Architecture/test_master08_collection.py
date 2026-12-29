from pathlib import Path
import unittest

SRC = Path(__file__).resolve().parents[2] / "Sources"


class CollectionWorkspace(unittest.TestCase):
    def test_lookup_is_an_uncached_personal_request(self):
        api = (SRC / "Networking/KeplerOrganizations.swift").read_text()
        collection = api.split("func collection(", 1)[1].split("\n    }", 1)[0]
        self.assertIn('["organizations", org.id, "collections", saleID]', collection)
        self.assertIn("operations: true", collection)
        self.assertIn("org.showsFinance, !org.isPendingOwner", collection)

    def test_screen_does_not_start_a_charge_or_share_session_secrets(self):
        screen = (SRC / "Views/PayCollectionView.swift").read_text()
        session = (SRC / "Views/PayCollectionSession.swift").read_text()
        for token in ("URLSession", "UIPasteboard", "UserDefaults", "print(", "Task.sleep(", "Timer.", "creditCardNumber"):
            self.assertNotIn(token, screen + session)
        self.assertIn("item.paymentLink(at: now)", screen)
        self.assertIn("session.submit(command)", screen)
        self.assertIn("session.clear(background:", screen)
        self.assertIn("return await perform(pending.bytes)", session)
        self.assertIn("guard next.valid(", session)

    def test_sales_and_finance_routes_do_not_poll_the_old_schedule_by_default(self):
        sales = (SRC / "Views/BusinessActiveSalesView.swift").read_text()
        finance = (SRC / "Views/AgencyFinanceView.swift").read_text()
        connect = (SRC / "Views/ActiveSaleConnectView.swift").read_text()
        for screen in (sales, finance):
            self.assertIn("PayCollectionView(client: client, org: org", screen)
            self.assertIn("valid() && collectionOpen", screen)
        self.assertIn("!financeOpen && !collectionOpen", sales)
        self.assertIn("if ActiveSalePayment.legacyDiagnostics, detail?.sale.state", sales)
        self.assertIn("if reserve && ActiveSalePayment.legacyDiagnostics", sales)
        self.assertIn("guard ActiveSalePayment.legacyDiagnostics, sandboxCadence", connect)
