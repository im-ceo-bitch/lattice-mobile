from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[2]
def read(p): return (ROOT/p).read_text()
class BusinessConnect(unittest.TestCase):
    def test_server_only_qr_and_channel_truth(self):
        v=read('Sources/Views/ActiveSaleConnectView.swift')
        m=read('Sources/Models/BusinessActiveSale.swift')
        a=read('Sources/Networking/KeplerOrganizations.swift')
        for term in ['CIFilter.qrCodeGenerator','finishSaleConnect','sendPending','snapshot.ready','Реальное поступление денег не подтверждено','Отозвать QR','qrImage = nil']:
            self.assertIn(term,v)
        self.assertIn('parts.host == "iumrah.app"',m)
        self.assertIn('Принято провайдером',m)
        self.assertIn('Доставлено',m)
        self.assertIn('func changeSaleConnect',a)
    def test_documents_and_consent(self):
        v=read('Sources/Views/ActiveSalePDFViewer.swift')
        m=read('Sources/Models/BusinessActiveSale.swift')
        a=read('Sources/Views/BusinessActiveSalesView.swift')
        for term in ['PDFDocument(data:', 'salePDFVersions','fileExporter','activeSaleStatus','data = nil']:
            self.assertIn(term,v)
        for term in ['backupPhone','notificationConsent','decodeIfPresent','normalizedPhone']:
            self.assertIn(term,m)
        self.assertIn('Поля сверены',a)
        self.assertIn('initial.notificationConsent = false',a)
        self.assertIn('Завершить и открыть QR',a)
if __name__=='__main__':unittest.main()
