import SwiftUI
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// PDF is held in memory until the manager explicitly exports it using the system file exporter.
private struct ActiveSalePDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
private struct ActiveSalePDFCanvas: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView(); view.autoScales = true; view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical; view.document = PDFDocument(data: data); return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if context.coordinator.data != data { view.document = PDFDocument(data: data); context.coordinator.data = data; view.autoScales = true }
    }
    func makeCoordinator() -> Coordinator { Coordinator(data: data) }
    final class Coordinator { var data: Data; init(data: Data) { self.data = data } }
}
struct ActiveSalePDFViewer: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let saleID: String
    let slot: Int
    let valid: () -> Bool
    let expiresAt: Int?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var versions: [ActiveSalePDFVersion] = []
    @State private var version: Int?
    private struct ReadKey: Equatable {
        let version: Int?
        let active: Bool
    }
    @State private var loadedVersion: Int?
    @State private var epoch = UUID()
    @State private var accessChecked = false
    @State private var checkingExport = false
    @State private var data: Data?
    @State private var file: ActiveSalePDFFile?
    @State private var exporting = false
    @State private var exportConfirm = false
    @State private var message: String?
    private var remaining: TimeInterval {
        guard let expiresAt else { return 0 }
        return Date(timeIntervalSince1970: TimeInterval(expiresAt)).timeIntervalSinceNow
    }
    private var mayRead: Bool { phase == .active && valid() && remaining > 0 && accessChecked }

    var body: some View {
        VStack(spacing: 12) {
            if !versions.isEmpty {
                Picker("Версия PDF", selection: $version) {
                    ForEach(versions) { v in
                        Text("Версия \(v.version) · \(v.pages) стр.").tag(Optional(v.version))
                    }
                }.padding(.horizontal)
            }
            if let data, loadedVersion == version, mayRead {
                ActiveSalePDFCanvas(data: data)
            } else if let message { ContentUnavailableView("PDF недоступен", systemImage: "doc", description: Text(message)) }
            else { ProgressView("Загрузка PDF") }
        }
        .navigationTitle("Паспорт · PDF").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button { exportConfirm = true } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Экспорт PDF").disabled(data == nil || loadedVersion != version || !mayRead || checkingExport)
            }
        }
        .task(id: expiresAt) {
            // Expire locally even if the server cannot be reached.
            while remaining > 0 {
                do { try await Task.sleep(for: .seconds(min(remaining, 86_400))) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            clearDocument()
            dismiss()
        }
        .task(id: phase) {
            guard phase == .active else { return }
            guard valid(), remaining > 0 else { clearDocument(); dismiss(); return }
            let token = epoch
            do {
                while !Task.isCancelled && phase == .active && token == epoch {
                    // An active sale can keep its state after consent has been withdrawn.
                    let list = try await client.salePDFVersions(org, id: saleID, slot: slot)
                    guard !Task.isCancelled, phase == .active, token == epoch else { return }
                    guard valid(), remaining > 0, let latest = list.first else {
                        clearDocument(); dismiss(); return
                    }
                    if versions.isEmpty {
                        versions = list
                        version = latest.version
                    } else if versions != list {
                        // Another device may have replaced the passport or shortened its lifetime.
                        clearDocument(); dismiss(); return
                    }
                    if !accessChecked { accessChecked = true }
                    try await Task.sleep(for: .seconds(8))
                }
            } catch {
                guard !Task.isCancelled, token == epoch else { return }
                clearDocument()
                message = "Проверьте соединение и право доступа."
            }
        }
        .task(id: ReadKey(version: version, active: mayRead)) {
            guard let version, mayRead else { return }
            guard loadedVersion != version || data == nil else { return }
            let token = epoch
            data = nil; loadedVersion = nil; message = nil
            do {
                let pdf = try await client.salePDF(org, id: saleID, slot: slot, version: version)
                guard mayRead, !Task.isCancelled, token == epoch, self.version == version else { return }
                guard let document = PDFDocument(data: pdf), (1...4).contains(document.pageCount),
                      versions.first(where: { $0.version == version })?.pages == document.pageCount
                else { throw CocoaError(.fileReadCorruptFile) }
                loadedVersion = version; data = pdf
            } catch {
                if !Task.isCancelled, token == epoch, self.version == version { message = "Документ не получен." }
            }
        }
        .confirmationDialog("Экспортировать паспорт?", isPresented: $exportConfirm, titleVisibility: .visible) {
            Button("Выбрать место сохранения") {
                guard let requested = version, loadedVersion == requested, mayRead, !checkingExport else { return }
                let token = epoch
                checkingExport = true
                Task {
                    defer { if token == epoch { checkingExport = false } }
                    do {
                        let sale = try await client.activeSaleStatus(org, id: saleID).sale
                        guard token == epoch, requested == version, mayRead else { return }
                        guard sale.state != "cancelled" else { clearDocument(); dismiss(); return }
                        // Verify the exact bytes again before exporting outside the app.
                        let current = try await client.salePDF(org, id: saleID, slot: slot, version: requested)
                        guard token == epoch, requested == version, loadedVersion == requested, let data, mayRead else { return }
                        guard current == data else { clearDocument(); dismiss(); return }
                        file = ActiveSalePDFFile(data: data); exporting = true
                    } catch {
                        guard token == epoch, requested == version else { return }
                        clearDocument(); message = "Право доступа не подтверждено."
                    }
                }
            }
        } message: { Text("Экспортируйте только для разрешённой цели. После экспорта файл находится вне защищённого хранилища iumrah.") }
        .fileExporter(isPresented: $exporting, document: file, contentType: .pdf, defaultFilename: "passport-\(slot)") { result in
            file = nil
            if case .failure = result { message = "Не удалось экспортировать PDF." }
        }
        .onChange(of: phase) { _, p in
            if p != .active { accessChecked = false }
            if p == .background { clearDocument() }
        }
        .onChange(of: valid()) { _, allowed in if !allowed { clearDocument(); dismiss() } }
        .onChange(of: version) { _, _ in exportConfirm = false }
        .onDisappear { clearDocument() }
        .privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }

    private func clearDocument() {
        epoch = UUID()
        accessChecked = false; checkingExport = false
        data = nil; loadedVersion = nil; version = nil; versions = []
        file = nil; exporting = false; exportConfirm = false
    }
}
