from pathlib import Path
import unittest
root = Path(__file__).resolve().parents[2] / 'Sources'
review = (root/'Views/BusinessOperationsReview.swift').read_text()
queue = (root/'Views/BusinessOperatorOperationsView.swift').read_text()
model = (root/'Models/BusinessCapacityPlan.swift').read_text()
class Operations03(unittest.TestCase):
    def test_read_only(self):
        self.assertEqual(review.count('APIClient.shared.'),1)
        self.assertIn('bookingDetail(id: id)',review)
        self.assertIn('response.ok && response.booking.id == id', review)
        for value in ['UserDefaults', 'passportNumber', 'passportMediaURL', 'ShareLink']:
            self.assertNotIn(value,review)
    def test_missing(self):
        self.assertIn('if let docs, !docs.isEmpty',review)
        self.assertIn('if let items, !items.isEmpty',review)
        self.assertIn('missing = incomplete',review)
    def test_retry(self):
        for value in ['selected.subtracting(results.keys)', 'failed.insert(id)', 'failed.remove(id)', 'job?.cancel()', 'generation = UUID()']:
            self.assertIn(value,review)
    def test_account(self):
        self.assertGreaterEqual(review.count('auth.user?.login == account'),3)
        self.assertIn('lock.isLocked',review)
        self.assertIn('!lock.isLocked',queue)
    def test_routes(self):
        self.assertIn('OperatorTaskRoute.section(entry.task.key)',queue)
        self.assertIn('case "documents": return 2',review)
        self.assertIn('case "receipt", "payment", "refund", "finance_close": return 3',review)
    def test_capacity(self):
        self.assertIn('if madinahIncluded', model)
        self.assertIn('twin * 2 + triple * 3 + quad * 4',model)
        self.assertIn('target - places',model)
        self.assertIn('var capacityPlan: BusinessCapacityPlan? = nil',(root/'Models/BusinessTourPlanning.swift').read_text())
