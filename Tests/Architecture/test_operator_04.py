from pathlib import Path
import unittest
root = Path(__file__).resolve().parents[2]/'Sources/Views'
finance=(root/'OperatorFinanceView.swift').read_text()
demo=(root/'OperatorPresentation.swift').read_text().split('struct OperatorWalkthroughState')[1]
diagnostics=(root/'OperatorDiagnostics.swift').read_text()
class Operator04(unittest.TestCase):
    def test_demo_isolation(self):
        for key in ('APIClient','URLSession','AppStorage','UserDefaults','BookingDetailView','AuthStore'):
            self.assertNotIn(key,demo)
    def test_capacity_rules(self):
        for key in ('party <= available','reserved == 0','reserved = 0','BusinessCapacitySummary','[49, 50]'):
            self.assertIn(key,demo)
    def test_finance_source(self):
        self.assertNotIn('totalUsd',finance)
        self.assertIn('close?.netCents',finance)
        self.assertIn('historicalUnverified',finance)
        self.assertIn('Set(receipts).count > 1',finance)
        self.assertIn('amounts.isEmpty ? "—"',finance)
    def test_finance_read_only(self):
        self.assertEqual(finance.count('APIClient.shared.'),2)
        for key in ('superadmin','detail.booking.id == id','auth.user?.login','selection.subtracting(lines.keys)','!lock.isLocked','seen.insert'):
            self.assertIn(key,finance)
    def test_environment(self):
        for key in ('result.sandbox','nuiteeCatalogCoverage(refresh: false)','v1/public/status','pushStatus()'):
            self.assertIn(key,diagnostics)
        self.assertNotIn('POST', diagnostics)
    def test_routes(self):
        page=(root/'BusinessAccountHome.swift').read_text()
        self.assertNotIn('OperatorWalkthrough()',page)
        self.assertNotIn('Демонстрация',page)
        for key in ('OperatorFinanceView()', 'OperatorDiagnostics()', 'OperatorBrandSettings(', 'PaymentsView()'):
            self.assertIn(key,page)
