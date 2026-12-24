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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var versions: [ActiveSalePDFVersion] = []
    @State private var version: Int?
    @State private var data: Data?
    @State private var file: ActiveSalePDFFile?
    @State private var exporting = false
    @State private var exportConfirm = false
    @State private var message: String?
    var body: some View {
        VStack(spacing: 12) {
            if !versions.isEmpty {
                Picker("Версия PDF", selection: $version) {
                    ForEach(versions) { v in
                        Text("Версия \(v.version) · \(v.pages) стр.").tag(Optional(v.version))
                    }
                }.padding(.horizontal)
            }
            if let data, phase == .active, valid() {
                ActiveSalePDFCanvas(data: data)
            } else if let message { ContentUnavailableView("PDF недоступен", systemImage: "doc", description: Text(message)) }
            else { ProgressView("Загрузка PDF") }
        }
        .navigationTitle("Паспорт · PDF").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button { exportConfirm = true } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Экспорт PDF").disabled(data == nil || !valid())
            }
        }
        .task(id: phase) {
            guard phase == .active, valid() else { return }
            do {
                let list = try await client.salePDFVersions(org, id: saleID, slot: slot)
                guard valid(), !Task.isCancelled, phase == .active else { return }
                versions = list
                if let latest = list.first { version = latest.version } else { message = "Версии отсутствуют." }
                while !Task.isCancelled && valid() && phase == .active {
                    try await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled, phase == .active else { return }
                    let sale = try await client.activeSaleStatus(org, id: saleID)
                    guard sale.state != "cancelled", valid() else { data = nil; file = nil; exporting = false; dismiss(); return }
                }
            } catch { if !Task.isCancelled { data = nil; file = nil; exporting = false; version = nil; message = "Проверьте соединение и право доступа." } }
        }
        .task(id: version) {
            guard let version, valid(), phase == .active else { return }; data = nil
            do {
                let pdf = try await client.salePDF(org, id: saleID, slot: slot, version: version)
                guard valid(), !Task.isCancelled, phase == .active, self.version == version,
                      let document = PDFDocument(data: pdf), (1...4).contains(document.pageCount) else { return }
                data = pdf; message = nil
            } catch { if !Task.isCancelled { message = "Документ не получен." } }
        }
        .confirmationDialog("Экспортировать паспорт?", isPresented: $exportConfirm, titleVisibility: .visible) {
            Button("Выбрать место сохранения") {
                Task {
                    do {
                        let sale = try await client.activeSaleStatus(org, id: saleID)
                        guard sale.state != "cancelled", let data, valid(), phase == .active else { return }
                        file = ActiveSalePDFFile(data: data); exporting = true
                    } catch { data = nil; message = "Право доступа не подтверждено." }
                }
            }
        } message: { Text("Экспортируйте только для разрешённой цели. После экспорта файл находится вне защищённого хранилища iumrah.") }
        .fileExporter(isPresented: $exporting, document: file, contentType: .pdf, defaultFilename: "passport-\(slot)") { result in
            file = nil
            if case .failure = result { message = "Не удалось экспортировать PDF." }
        }
        .onChange(of: phase) { _, p in if p == .background { data = nil; version = nil; versions = []; file = nil; exporting = false } }
        .privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }
}
