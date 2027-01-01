import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

/// Staff invitation only. The buyer's trip QR and payment QR use their own flows.
@MainActor
struct StaffInvitationSheet: View {
    let invitation: StaffInvitationContent
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                StaffInvitationActions(invitation: invitation)
                    .padding(BusinessDesign.Space.page)
                    .businessAdaptiveReadableWidth()
            }
            .background(BusinessDesign.background)
            .navigationTitle("Приглашение")
            .navigationBarTitleDisplayMode(.large)
            .businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово", action: onClose)
                }
            }
        }
    }
}

@MainActor
struct StaffInvitationActions: View {
    let invitation: StaffInvitationContent
    @Environment(\.scenePhase) private var phase
    @State private var includeImage = true
    @State private var sharing = false
    @State private var showCode = false
    @State private var expired = false
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            if expired || !invitation.available(at: .now) {
                ContentUnavailableView("Приглашение недействительно", systemImage: "clock.badge.exclamationmark",
                                       description: Text("Создайте новое приглашение в разделе «Команда»."))
            } else {
                StaffInvitationCard(organization: invitation.organization)
                    .businessCard()
                VStack(alignment: .leading, spacing: BusinessDesign.Space.xs) {
                    Text("Приглашает \(invitation.inviter)").font(.headline)
                    if !invitation.duties.isEmpty {
                        Text(verbatim: invitation.dutyText).font(.body)
                    }
                    Text(invitation.expiration).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }
                Toggle("Добавить изображение", isOn: $includeImage)
                    .frame(minHeight: BusinessDesign.Size.tap)
                Button("Поделиться приглашением") {
                    guard canDisclose else { return }
                    sharing = true
                }
                .buttonStyle(BusinessActionStyle())
                .accessibilityIdentifier("business.invitation.share")
                Button(copied == "Приглашение скопировано" ? "Приглашение скопировано" : "Скопировать приглашение") {
                    copy(invitation.message, confirmation: "Приглашение скопировано")
                }
                .buttonStyle(BusinessActionStyle(primary: false))
                .accessibilityIdentifier("business.invitation.copyMessage")
                Text("Отправьте сообщение лично сотруднику. В нём есть одноразовый код и инструкция. Если мессенджер показывает только картинку, отключите открытку.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                VStack(alignment: .leading, spacing: BusinessDesign.Space.xs) {
                    DisclosureGroup("QR-код для сотрудника", isExpanded: $showCode) {
                        if showCode && phase == .active {
                            StaffInvitationQR(code: invitation.code)
                        }
                    }.font(.headline).frame(minHeight: BusinessDesign.Size.tap)
                    BusinessInlineDivider()
                    Button {
                        copy(invitation.code, confirmation: "Код скопирован")
                    } label: {
                        Label(copied == "Код скопирован" ? "Код скопирован" : "Скопировать код",
                              systemImage: copied == "Код скопирован" ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity, minHeight: BusinessDesign.Size.tap)
                    }
                    .accessibilityIdentifier("business.invitation.copyCode")
                }
                .padding(BusinessDesign.Size.controlInset)
                .businessCard()
                DisclosureGroup("Инструкция для сотрудника") {
                    Text(verbatim: invitation.instructions).font(.body).foregroundStyle(BusinessDesign.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, BusinessDesign.Space.xs)
                }.font(.headline).frame(minHeight: BusinessDesign.Size.tap)
            }
        }
        .foregroundStyle(BusinessDesign.ink)
        .privacySensitive()
        .sheet(isPresented: $sharing) {
            StaffInvitationShare(invitation: invitation, includeImage: includeImage)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { showCode = false }
            if newPhase == .background { sharing = false }
        }
        .task(id: invitation.expiresAt) {
            let delay = invitation.expiresAt.timeIntervalSinceNow
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            expired = true
            sharing = false
            showCode = false
        }
        .sensoryFeedback(.success, trigger: copied) { _, next in next != nil }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = nil
        }
    }

    private var canDisclose: Bool { phase == .active && invitation.available(at: .now) }

    private func copy(_ value: String, confirmation: String) {
        guard canDisclose else { return }
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: value]], options: [
            .localOnly: true,
            .expirationDate: min(invitation.expiresAt, Date().addingTimeInterval(120))
        ])
        copied = confirmation
        UIAccessibility.post(notification: .announcement, argument: confirmation)
    }
}

/// The card only receives the company name. It cannot include the token, QR,
/// staff roles, or either user's email when saved to a messenger's photo roll.
private struct StaffInvitationCard: View {
    let organization: String

    var body: some View {
        VStack(spacing: 8) {
            BusinessOrbit(diameter: 144, isActive: false, paletteMode: .platform, services: [])
            Text("Приглашение в команду").font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: organization).font(.title2.bold()).foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 22)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private struct StaffInvitationShare: UIViewControllerRepresentable {
    let invitation: StaffInvitationContent
    let includeImage: Bool

    func makeUIViewController(context: Context) -> UIActivityViewController {
        var items: [Any] = [invitation.message]
        if includeImage {
            let card = StaffInvitationCard(organization: invitation.organization)
                .frame(width: 400)
                .background(Color.white)
                .environment(\.colorScheme, .light)
                .environment(\.dynamicTypeSize, .large)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3
            renderer.isOpaque = true
            if let image = renderer.uiImage { items.append(image) }
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // Copy is provided in-app with a short-lived, device-local pasteboard item.
        controller.excludedActivityTypes = [.copyToPasteboard, .addToReadingList, .assignToContact,
                                            .postToFacebook, .postToTwitter, .postToWeibo, .postToTencentWeibo]
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
private struct StaffInvitationQR: View {
    let code: String
    @State private var image: UIImage?
    private static let context = CIContext()

    var body: some View {
        VStack(spacing: BusinessDesign.Space.sm) {
            if let image {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 190, maxHeight: 190)
                    .padding(24).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    .accessibilityLabel("QR-код приглашения сотрудника")
            }
            Text(verbatim: code).font(.footnote.monospaced()).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, BusinessDesign.Space.sm)
        .task(id: code) {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(code.utf8)
            filter.correctionLevel = "M"
            guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
                  let cg = Self.context.createCGImage(output, from: output.extent) else { return }
            image = UIImage(cgImage: cg)
        }
    }
}
