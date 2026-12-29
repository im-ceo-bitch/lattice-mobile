import SwiftUI
import PDFKit
import PhotosUI
import UniformTypeIdentifiers

/// Keep previews in memory. The imported file never leaves the device: only
/// flattened, bounded images pass through the same pipeline as camera scans.
private enum JourneyPDFImport {
    static func capture(_ url: URL) async -> ActiveSaleScan.Capture? {
        guard url.startAccessingSecurityScopedResource() else { return nil }
        defer { url.stopAccessingSecurityScopedResource() }
        let limit = ActiveSaleScan.maxInput
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: limit + 1), data.count <= limit,
              let source = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(source), !document.isEncrypted,
              document.allowsCopying, (1...4).contains(document.numberOfPages) else { return nil }
        var images: [Data] = []
        for n in 1...document.numberOfPages {
            guard !Task.isCancelled, let page = document.page(at: n),
                  let image = autoreleasepool(invoking: { render(page) }) else { return nil }
            images.append(image)
        }
        return await ActiveSaleScan.processed(images)
    }

    private static func render(_ page: CGPDFPage) -> Data? {
        let box = page.getBoxRect(.cropBox)
        let longest = max(box.width, box.height)
        guard longest.isFinite, longest > 0, min(box.width, box.height) / longest >= 0.1 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let w = Int((rotated ? box.height : box.width) / longest * 2400)
        let h = Int((rotated ? box.width : box.height) / longest * 2400)
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(frame)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        guard let image = ctx.makeImage() else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.95)
    }
}

private struct JourneyPreview: UIViewRepresentable {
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
        if view.document !== document { view.document = document; view.autoScales = true }
    }
    static func dismantleUIView(_ view: PDFView, coordinator: Void) { view.document = nil }
}

@MainActor
struct JourneyDocumentView: View {
    let session: JourneySession
    let roster: JourneyWork.Roster
    let person: JourneyWork.Person
    let kind: JourneyWork.Kind
    @Environment(\.scenePhase) private var phase
    @State private var preview: PDFDocument?
    @State private var camera = false
    @State private var files = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var pages: [Data] = []
    @State private var name = ""
    @State private var verified = false
    @State private var message: String?
    @State private var confirmRevoke = false
    @State private var pending: Import?
    private struct Import: Identifiable {
        enum Source { case camera([Data]), file(URL), photos([PhotosPickerItem]) }
        let id = UUID()
        let source: Source
    }
    private var document: JourneyWork.Document? { person.document(kind) }
    private var matches: Bool { JourneyWork.sameName(name, person.name) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text(person.display).font(BusinessDesign.TypeStyle.section)
                if let document {
                    let date = Date(timeIntervalSince1970: Double(document.issuedAt))
                    Text("Выдан \(date.formatted(date: .abbreviated, time: .shortened)) · версия \(document.version)")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                } else if roster.canEdit && person.allowsIssue(kind) { sources }
                if let message { Text(message).font(.subheadline) }
                if let preview, session.current && !session.needsReload {
                    JourneyPreview(document: preview).frame(height: 420)
                        .clipShape(RoundedRectangle(cornerRadius: BusinessDesign.Radius.compact))
                        .accessibilityLabel("Документ, страниц \(preview.pageCount)")
                } else if pending != nil || (document != nil && message == nil && !session.needsReload) {
                    ProgressView("Подготовка документа").frame(maxWidth: .infinity)
                }
                if let document { revoke(document) }
                else if roster.canEdit && person.allowsIssue(kind) && !pages.isEmpty && pending == nil { publish }
            }
            .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth().disabled(session.writing)
        }
        .navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .background(BusinessDesign.background).privacySensitive().scrollDismissesKeyboard(.interactively)
        .task(id: pending?.id) {
            if let input = pending { await prepare(input) }
            else if let document, preview == nil {
                let data = await session.pdf(for: person, document: document)
                guard session.current, !Task.isCancelled else { return }
                if let data, let file = PDFDocument(data: data), file.pageCount == document.pages {
                    preview = file
                } else { message = "Не удалось открыть PDF. Обновите список и повторите." }
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result { pending = Import(source: .file(url)) }
            else { message = "Не удалось открыть файл." }
        }
        .onChange(of: photos) { _, items in
            if !items.isEmpty { pending = Import(source: .photos(items)); photos = [] }
        }
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $camera) {
            ActiveSaleCamera { data in
                camera = false
                if let data, !data.isEmpty { pending = Import(source: .camera(data)) }
                else if data == nil { message = "Не удалось отсканировать документ." }
            }.ignoresSafeArea()
        }
        #endif
        .onChange(of: phase) { _, state in
            if state == .background { reset(); pending = nil; photos = []; camera = false; files = false }
        }
    }

    @ViewBuilder private var sources: some View {
        Text("До четырёх страниц одного документа. Проверьте имя, даты поездки и читаемость всех страниц.")
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        VStack(spacing: 8) {
            if ActiveSaleScan.cameraAvailable {
                Button("Сканировать") { camera = true }.buttonStyle(BusinessActionStyle(primary: false))
            }
            PhotosPicker(selection: $photos, maxSelectionCount: 4, selectionBehavior: .ordered, matching: .images) {
                Text("Выбрать из фото")
            }.buttonStyle(BusinessActionStyle(primary: false))
            Button("Загрузить PDF") { files = true }.buttonStyle(BusinessActionStyle(primary: false))
        }.disabled(pending != nil || !session.ready)
    }

    @ViewBuilder private var publish: some View {
        Text("Имя и фамилия как в документе").font(.headline)
        TextField("Имя и фамилия", text: $name).textInputAutocapitalization(.words)
            .autocorrectionDisabled().businessInputSurface()
            .onChange(of: name) { _, _ in verified = false }
        if !name.isEmpty && !matches {
            Text("Имя не совпадает с подтверждённой анкетой. Не выдавайте документ до исправления.")
                .font(.subheadline)
        }
        Toggle("Сверил все страницы и разрешаю доступ этому участнику", isOn: $verified).disabled(!matches)
        Text("После выдачи участник сможет открыть PDF в поездке. Уведомление будет отправлено по разрешённым каналам.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
        JourneySave(session: session, title: "Выдать документ", enabled: matches && verified) {
            try .issue(person, kind: kind, name: name, verified: verified, pages: pages, in: roster)
        }
    }

    @ViewBuilder private func revoke(_ doc: JourneyWork.Document) -> some View {
        if let error = session.message { Text(error).font(.subheadline) }
        Button("Отозвать документ", role: .destructive) { confirmRevoke = true }
            .frame(minHeight: 44).disabled(!session.ready)
            .confirmationDialog("Отозвать документ?", isPresented: $confirmRevoke, titleVisibility: .visible) {
                Button("Отозвать", role: .destructive) {
                    guard let change = try? JourneyWork.Change.revoke(person, document: doc, in: roster) else { return }
                    Task { _ = await session.save(change) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Участник потеряет доступ к этой версии. Ранее сохранённые копии останутся у него.")
            }
    }

    private func reset() {
        preview = nil; pages = []; name = ""; verified = false; message = nil
    }

    private func prepare(_ input: Import) async {
        reset()
        let capture: ActiveSaleScan.Capture?
        switch input.source {
        case .photos(let items): capture = await ActiveSaleScan.processedPhotos(items)
        case .camera(let images): capture = await ActiveSaleScan.processed(images)
        case .file(let url): capture = await JourneyPDFImport.capture(url)
        }
        guard input.id == pending?.id, session.current, !Task.isCancelled else { return }
        defer { pending = nil }
        guard let capture else {
            message = "Проверьте качество и количество страниц. Выберите PDF без пароля до 30 МБ или сделайте новый скан."
            return
        }
        guard capture.passport == nil, !capture.multiplePassports else {
            message = "Обнаружен паспорт. Его нужно сохранять только в анкете продажи."
            return
        }
        let file = PDFDocument()
        for data in capture.pages {
            guard let image = UIImage(data: data), let page = PDFPage(image: image) else {
                message = "Не удалось открыть страницу."
                return
            }
            file.insert(page, at: file.pageCount)
        }
        pages = capture.pages
        preview = file
    }
}
