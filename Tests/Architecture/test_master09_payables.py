from pathlib import Path
import unittest

S = Path(__file__).resolve().parents[2] / "Sources"


class PayablesArchitecture(unittest.TestCase):
    def test_owner_access_and_uncached_transport(self):
        api = (S / "Networking/KeplerOrganizations.swift").read_text()
        method = api.split("func payables(", 1)[1].split("\n    }", 1)[0]
        self.assertIn('["organizations", org.id, "payables"]', method)
        self.assertIn("org.role == .owner", method)
        self.assertIn("operations: true", method)
        desk = (S / "Views/PayablesView.swift").read_text()
        session = (S / "Views/PayablesSession.swift").read_text()
        editor = (S / "Views/PayablesEditor.swift").read_text()
        for forbidden in ("UserDefaults", "URLSession", "Timer.", "Task.sleep", "UIPasteboard", "print("):
            self.assertNotIn(forbidden, desk + session + editor)
        self.assertIn("guard next.valid(", session)
        self.assertIn("return await perform(pending.bytes)", session)
        self.assertIn("session.clear(background: true)", desk)
        self.assertIn("guard review else", editor)
        self.assertIn("session.submit(draft, revision: data.revision)", editor)
        self.assertNotIn("session.submit(", desk)

    def test_separate_supplier_and_client_flows(self):
        for path in ("AgencyFinanceView", "SupplyVendorOrder"):
            view = (S / ("Views/" + path + ".swift")).read_text()
            self.assertIn("PayablesView(client:", view)
        model = (S / "Models/Payables.swift").read_text()
        command = model.split("struct Command:", 1)[1].split("struct Draft:", 1)[0]
        for field in ("saleID", "status", "bankMinor", "availableMinor", "token"):
            self.assertNotIn(field, command)

    def test_hybrid_reaches_existing_close_and_separates_refund_totals(self):
        calendar = (S / "Views/AgencyDepartureCalendar.swift").read_text()
        finance = (S / "Views/AgencyFinanceView.swift").read_text()
        self.assertIn("info.mode == .hybrid", calendar)
        self.assertIn("row.hybrid == true", finance)
        self.assertIn('case "supplierRefund"', finance)
        self.assertIn("row.supplierRefundMinor ?? 0", finance)
