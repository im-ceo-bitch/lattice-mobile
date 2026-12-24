import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

/// Staff invitation only. Not a customer enrolment QR or payment QR.
@MainActor
struct StaffInvitationSheet: View {
    let code: String
    let onClose: () -> Void
    private var qr: UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Приглашение сотрудника").font(BusinessDesign.TypeStyle.hero)
                    Text("Действует 24 часа, принимается один раз. Передавайте код только выбранному сотруднику.").foregroundStyle(BusinessDesign.muted)
                    if let qr {
                        Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                            .frame(width: 180, height: 180).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                            .frame(maxWidth: .infinity).accessibilityLabel("QR-код приглашения сотрудника")
                    }
                    Text(code).font(.body.monospaced()).textSelection(.enabled)
                        .padding(BusinessDesign.Size.controlInset).businessCard()
                    Button { UIPasteboard.general.setItems([["public.utf8-plain-text": code]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]) } label: {
                        Text("Скопировать код")
                    }.buttonStyle(BusinessActionStyle())
                    ShareLink(item: code) { Text("Поделиться кодом") }.buttonStyle(BusinessActionStyle(primary: false))
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }.background(BusinessDesign.background).privacySensitive()
                .navigationTitle("Приглашение").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово", action: onClose) } }
        }
    }
}
