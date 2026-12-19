"""Source contracts for the Business-only configurator presentation."""
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
def src(name): return (ROOT / name).read_text()
class Redesign02(unittest.TestCase):
    def test_business_home_no_overlapping_search(self):
        view = src('ClientConfigurator/Sources/Views/Home/HomeDashboardView.swift')
        body = view.split('private func businessHome(')[1].split('private var marketingHome:')[0]
        self.assertIn('context.homeActions()', body)
        self.assertIn('publishedFlightSection', body)
        self.assertIn('Image("Logo")', body)
        self.assertIn('context.onClose()', body)
        self.assertIn('businessContext == nil ? -40 : 0', view)
        self.assertNotIn('searchCardOverlap', body)
    def test_manual_hotel_picker_separate(self):
        view = src('Sources/Views/UmrahBuilderView.swift').split('private struct UmrahStayEditor:')[1].split('private struct UmrahRemoteImage:')[0]
        self.assertIn('.sheet(isPresented: $picker)', view)
        self.assertNotIn('inline: true', view)
        self.assertIn('BusinessNuiteeRatePanel', view)
        self.assertIn('.onChange(of: stay.rooms)', view)
    def test_review_and_live_prices(self):
        view = src('Sources/Views/UmrahBuilderView.swift')
        final = view.split('private var finalReview:')[1].split('private var pickupText:')[0]
        self.assertIn('quoteTotal', final)
        self.assertIn('reviewRow("Перелёт туда"', final)
        self.assertIn('reviewRow("Перелёт обратно"', final)
        self.assertIn('.sheet(isPresented: $showFinancialBreakdown)', final)
        self.assertNotIn('UmrahPanel', final)
        self.assertIn('BusinessConfiguratorPricePreview(draft: store.draft', view)
        self.assertIn('guard !submitting', view)
    def test_automatic_review_guard_and_actions(self):
        view = src('Sources/Views/BusinessNativeConfiguratorView.swift')
        for snippet in ['.sheet(isPresented: $expanded)', 'verified && issue == nil', 'guard ready else', 'installIndependentSnapshot', 'saveIndependentSnapshot', 'startAtCheckout: true', 'verified = false']:
            self.assertIn(snippet, view)
    def test_native_glass_and_capsule(self):
        style = src('Sources/Core/Design.swift').split('struct BusinessActionStyle:')[1].split('struct BusinessStageRail:')[0]
        self.assertIn('in: Capsule()', style)
        self.assertNotIn('glassEffect', style)
        view = src('ClientConfigurator/Sources/Core/Components/IumrahSignatureChrome.swift')
        self.assertIn('iumrahGlass(in: Capsule(), interactive: true, chrome: true)', view)
    def test_booking_and_itinerary(self):
        booking = src('Sources/Views/BookingDetailView.swift')
        self.assertIn('Управление бронированием', booking)
        self.assertIn('BusinessHeaderPills(labels: ["Обзор", "Поездка", "Документы", "Финансы"]', booking)
        self.assertIn('BookingCheckoutAdminCard', booking)
        itinerary = src('Sources/Views/BookingItineraryEditor.swift')
        self.assertIn('.sheet(item: $draft)', itinerary)
        self.assertIn('await load()', itinerary)
if __name__ == '__main__': unittest.main()
