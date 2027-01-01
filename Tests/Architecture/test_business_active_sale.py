from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT/path).read_text()
class ActiveSaleArchitecture(unittest.TestCase):
    def test_native_navigation_and_transport(self):
        view=read('Sources/Views/PersonalOrganizationsView.swift')
        flow=read('Sources/Views/BusinessActiveSalesView.swift')
        api=read('Sources/Networking/KeplerOrganizations.swift')
        shortcut = view.split('workspaceLink("Активные продажи"', 1)[1].split('}', 1)[0]
        self.assertIn('workspaceSection = 2', shortcut)
        self.assertEqual(view.count('BusinessActiveSalesView(client:'), 1)
        self.assertNotIn('activeSalesDestination(', view)
        self.assertIn('BusinessActiveSalesView(client:',view)
        self.assertIn('.navigationDestination(item: $selected)', flow)
        self.assertNotIn('navigationBarBackButtonHidden',flow)
        self.assertIn('.toolbar(.hidden, for: .tabBar)',flow)
        self.assertIn('"active-sales"',api)
        self.assertIn('URLSessionConfiguration.ephemeral',api)
        self.assertIn('refreshed == account',api)
        self.assertIn('expectedRevision: revision',api)
        self.assertIn('Task.sleep(for: .seconds(3))',flow)
        self.assertIn('detail = nil; payment = nil',flow)
        self.assertIn('edit.revision',flow)
    def test_native_scanner_and_safety(self):
        scan=read('Sources/Views/ActiveSaleDocumentScanner.swift')
        model=read('Sources/Models/BusinessActiveSale.swift')
        flow=read('Sources/Views/BusinessActiveSalesView.swift')
        for term in ['VNDocumentCameraViewController','VNRecognizeTextRequest','kCGImageSourceCreateThumbnailWithTransform','CGImageDestinationAddImage','300000','targetEnvironment(macCatalyst)']:
            self.assertIn(term,scan)
        self.assertIn('let weights = [7, 3, 1]',model)
        self.assertIn('verified: false',model)
        self.assertIn('Клиент согласен',flow)
        self.assertIn('Поля сверены',flow)
        self.assertIn('INFOPLIST_KEY_NSCameraUsageDescription',read('project.yml'))
        self.assertNotIn('UserDefaults',flow)
        self.assertNotIn('write(to:',scan)
    def test_payment_status_not_client_input(self):
        flow=read('Sources/Views/BusinessActiveSalesView.swift')
        api=read('Sources/Networking/KeplerOrganizations.swift')
        for term in ['prepareSalePayment','checkoutSalePayment','salePayment','recoverSalePayment','r.sandbox','Оплачено в sandbox','Только sandbox']:
            self.assertIn(term,flow)
        self.assertIn('struct PayPrepare: Encodable { let depositMinor: Int }',api)
        self.assertNotIn('CIFilter.qrCodeGenerator',flow)
        self.assertNotIn('creditCardNumber',flow)
if __name__=='__main__':unittest.main()
