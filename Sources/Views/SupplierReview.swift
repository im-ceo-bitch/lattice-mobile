import SwiftUI
import UniformTypeIdentifiers

struct SupplierTermsSummary: View {
    let terms: SupplierProof.Terms

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("№ " + terms.number).font(.headline)
            Text(AgencyPartnerRules.label(terms.startDay) + " – " + AgencyPartnerRules.label(terms.endDay))
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            LabeledContent(AgencyPartnerContract.Unit(rawValue: terms.unit)?.title ?? terms.unit,
                           value: AgencyPartnerRules.editAmount(terms.tariffMinor) + " " + terms.currency)
            if let kind = AgencyPartnerContract.Kind(rawValue: terms.kind) {
                if kind == .price { Text(kind.title) }
                else {
                    LabeledContent(kind.title, value: String(terms.quota))
                    LabeledContent("Снятие квоты", value: deadline(terms.releaseDays))
                }
            }
            LabeledContent("Оплата", value: deadline(terms.paymentDays))
            if !terms.conditions.isEmpty { BusinessInlineDivider(); Text(terms.conditions) }
        }.textSelection(.enabled).padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func deadline(_ n: Int) -> String { n == 0 ? "В день услуги" : "За \(n) дн." }
}

/// Explicit export contains public verification material only. The exact
/// signed string is included as-is, with no reserialization of its contents.
private struct SupplierEvidence: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(_ edition: SupplierDesk.Edition) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        data = try encoder.encode(edition)
    }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

@MainActor
struct SupplierReview: View {
    @ObservedObject var store: PartnerDirectoryStore
    let session: SupplierSession
    let detail: SupplierDesk.Detail
    let edition: SupplierDesk.Edition
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var consent = false
    @State private var showingPDF = false
    @State private var inspecting = false
    @State private var pdf: Data?
    @State private var notice: String?
    @State private var exporting = false
    @State private var evidence: SupplierEvidence?

    private var current: Bool {
        session.current && session.detail?.card.id == detail.card.id && session.detail?.card.revision == detail.card.revision
    }
    private var action: SupplierDesk.Action? {
        guard edition.version == detail.latest?.version else { return nil }
        if detail.allows(.sign) { return .sign }
        if detail.allows(.accept) { return .accept }
        return nil
    }
    private var recipient: String { detail.card.other(detail.org).name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(detail.card.title).font(BusinessDesign.TypeStyle.section)
                    Text(detail.card.component.title + " · " + (edition.proposer == detail.org ? "Ваше предложение" : recipient))
                        .foregroundStyle(BusinessDesign.muted)
                    SupplierTermsSummary(terms: edition.terms)
                    if let previous = detail.editions.first(where: { $0.version == edition.version - 1 }) {
                        DisclosureGroup("Сравнить с версией № \(previous.version)") {
                            SupplierTermsSummary(terms: previous.terms)
                        }
                    }
                    if let digest = edition.pdfSHA256 { document(digest) }
                    signer("Агентство", edition.agencySigner, edition.agencySignature)
                    signer("Поставщик", edition.supplierSigner, edition.supplierSignature)
                    if let challenge = edition.challenge { proof(challenge) }
                    if let notice { Text(notice).font(.footnote) }
                    if let message = session.message { Text(message).font(.footnote) }
                    if let action { approval(action) }
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }.background(BusinessDesign.background)
            .navigationTitle("Версия № \(edition.version)").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.disabled(session.busy)
                }
            }
            .interactiveDismissDisabled(session.busy)
            .sheet(isPresented: $showingPDF) {
                NavigationStack {
                    Group {
                        if let pdf, current, phase == .active { PartnerPDFCanvas(data: pdf) }
                    }.navigationTitle("№ " + edition.terms.number).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showingPDF = false } } }
                    .privacySensitive()
                }
            }
            .fileExporter(isPresented: $exporting, document: evidence, contentType: .json,
                          defaultFilename: "iumrah-\(detail.card.id)-v\(edition.version)") { result in
                evidence = nil
                if case .failure = result { notice = "Не удалось сохранить подтверждение." }
            }
            .privacySensitive()
            .onChange(of: session.current && session.detail != nil) { _, value in if !value { close() } }
            .onChange(of: phase) { _, value in if value == .background { close() } }
            .overlay { if phase != .active || !current { BusinessDesign.background.ignoresSafeArea() } }
        }
    }

    private func close() {
        showingPDF = false
        pdf = nil
        exporting = false
        evidence = nil
        dismiss()
    }

    private func signer(_ role: String, _ person: SupplierProof.Signer, _ signature: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(role + " · " + person.name).font(.headline)
            Text(person.slug + " · " + person.owner).font(.footnote).textSelection(.enabled)
            Label(signature == nil ? "Нет подписи" : "Подпись проверена на устройстве",
                  systemImage: signature == nil ? "clock" : "checkmark.seal")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private func proof(_ challenge: String) -> some View {
        DisclosureGroup("Данные для проверки") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Подписываемые данные · P-256 / SHA-256").font(.subheadline)
                Text(challenge).font(.caption.monospaced())
                if let signature = edition.agencySignature { Text("Агентство · " + signature) }
                if let signature = edition.supplierSignature { Text("Поставщик · " + signature) }
            }.textSelection(.enabled).font(.footnote)
        }
        if edition.agencySignature != nil || edition.supplierSignature != nil {
            Button("Сохранить подтверждение в JSON") {
                guard current, phase == .active, detail.proof(for: edition)?.matches(challenge: challenge) == true else { return }
                do {
                    evidence = try SupplierEvidence(edition)
                    exporting = true
                } catch { notice = "Не удалось подготовить файл." }
            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(session.busy)
            Text("Файл содержит условия, сведения о подписантах и открытые ключи. Храните его в защищённом месте.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private func document(_ digest: String) -> some View {
        Button(pdf == nil ? "Проверить и открыть PDF" : "Открыть проверенный PDF") {
            if pdf != nil { showingPDF = true }
            else { Task { await loadPDF() } }
        }.buttonStyle(BusinessActionStyle(primary: false, isLoading: inspecting)).disabled(inspecting || session.busy)
        Text("SHA-256 · " + digest).font(.caption.monospaced()).foregroundStyle(BusinessDesign.muted).textSelection(.enabled)
    }

    private func loadPDF() async {
        guard current, !inspecting else { return }
        inspecting = true
        notice = nil
        defer { inspecting = false }
        do {
            let path = ["suppliers", detail.card.id, "pdf", String(edition.version)]
            let result: SupplierDesk.Document = try await store.client.masterRequest("GET", org: store.org, path: path)
            let checked = try await Task.detached(priority: .userInitiated) { [edition] in
                guard result.valid(for: edition, digest: SupplierSigningKey.sha256(result.pdf)) else { return false }
                _ = try PartnerPDF.validate(result.pdf)
                return true
            }.value
            guard checked else { throw CocoaError(.fileReadCorruptFile) }
            guard current, phase == .active, !Task.isCancelled else { return }
            pdf = result.pdf
            showingPDF = true
        } catch {
            guard current else { return }
            if error is AgencySalesContract.Rejected || error is KeplerOrganizations.Fault { session.reject(error) }
            notice = "Не удалось проверить PDF. Не подтверждайте условия до сверки с оригиналом."
        }
    }

    @ViewBuilder private func approval(_ action: SupplierDesk.Action) -> some View {
        BusinessInlineDivider()
        Text(action == .sign
             ? "Подпись относится только к этой версии. Она не отправляет платёж и не создаёт бронь."
             : "Согласование фиксирует версию для подписания обеими сторонами. После изменений потребуется новое согласование.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
        Toggle(edition.pdfSHA256 == nil ? "Проверил стороны и условия" : "Сверил стороны, условия и PDF", isOn: $consent)
            .disabled(!session.ready || (edition.pdfSHA256 != nil && pdf == nil))
        if session.retryable {
            Button("Повторить отправку") {
                Task { if await session.retry() { dismiss() } }
            }.buttonStyle(BusinessActionStyle())
        } else {
            Button(action.label + " · № " + String(edition.version)) {
                guard current, phase == .active, consent else { return }
                let command = SupplierDesk.Command(action: action, revision: detail.card.revision,
                                                   version: action == .sign ? edition.version : nil)
                Task { if await session.submit(command) { dismiss() } }
            }.buttonStyle(BusinessActionStyle(isLoading: session.busy))
                .disabled(!consent || !session.ready || !current || phase != .active)
        }
    }
}
