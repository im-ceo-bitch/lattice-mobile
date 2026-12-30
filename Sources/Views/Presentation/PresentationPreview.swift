import SwiftUI
import PDFKit

enum PresentationDocument: String, Identifiable, CaseIterable {
    case ticket, voucher, visa, traveler
    static let travel: [Self] = [.ticket, .voucher, .visa]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .traveler: return "Анкета клиента"
        case .ticket: return "Авиабилет"
        case .voucher: return "Ваучер"
        case .visa: return "Виза"
        }
    }
    var symbol: String {
        switch self {
        case .traveler: return "person.text.rectangle"
        case .ticket: return "airplane"
        case .voucher: return "bed.double"
        case .visa: return "doc.text"
        }
    }
}

@MainActor
struct PresentationPreview: View {
    @ObservedObject var store: PresentationStore
    let mode: DemoMode
    let file: PresentationDocument
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: PDFDocument?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: BusinessDesign.Space.xs) {
                Text("Демонстрация · Учебный документ")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(BusinessDesign.muted)
                    .padding(.horizontal, BusinessDesign.Space.page)
                if let loaded {
                    PresentationPDFView(document: loaded)
                        .accessibilityLabel(file.title + " · Aziz Karimov")
                } else if failed {
                    ContentUnavailableView {
                        Label("Не удалось открыть документ", systemImage: "doc.badge.ellipsis")
                    } description: {
                        Text("Проверьте подключение и попробуйте ещё раз.")
                    } actions: {
                        Button("Повторить") { attempt += 1 }
                            .buttonStyle(BusinessActionStyle(primary: false))
                    }
                } else {
                    ProgressView("Открываем PDF")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(BusinessDesign.background)
            .navigationTitle(file.title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .task(id: attempt) { await load() }
        }
    }

    private func load() async {
        failed = false
        do {
            let bytes = try await store.document(mode, kind: file.rawValue)
            guard !Task.isCancelled else { return }
            guard bytes.count <= 8_388_608, let pdf = PDFDocument(data: bytes), !pdf.isLocked,
                  (1...4).contains(pdf.pageCount), pdf.page(at: 0) != nil else {
                failed = true
                return
            }
            loaded = pdf
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// Never writes the PDF to a device file or a share/export session.
private struct PresentationPDFView: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = document
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
            view.autoScales = true
        }
    }
    static func dismantleUIView(_ view: PDFView, coordinator: Void) {
        view.document = nil
    }
}
