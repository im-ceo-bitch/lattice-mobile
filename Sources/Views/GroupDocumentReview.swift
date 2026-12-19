import SwiftUI
import UniformTypeIdentifiers

struct GroupDocumentReview: View {
    let plan: BusinessDeparturePlan
    let people: [DepartureParty.Member]
    @Binding var batch: GroupDocumentBatch
    var acceptsFiles = true
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var importing = false
    @State private var busy = false
    @State private var showConfirmation = false
    @State private var section = 0
    @State private var selected = Set<UUID>()
    @State private var error: String?
    @State private var job: Task<[GroupDocumentBatch.Candidate], Error>?
    @State private var generation = UUID()
    @State private var revoke: GroupDocumentBatch.Candidate?
    private var matches: [GroupDocumentBatch.Row] { batch.preview.filter { $0.reason == nil } }
    private var rejected: [GroupDocumentBatch.Row] { batch.preview.filter { $0.reason != nil } }
    private var types: [UTType] {
        [.pdf, .jpeg, .png, .heic, .commaSeparatedText, .zip] + [UTType(filenameExtension: "xlsx")].compactMap { $0 }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text(plan.displayName).font(.title2.bold())
                Text("Локальная сверка списка. Сравните каждый ID с оригиналом. Отметка не подтверждает визу или билет. Файлы не публикуются.").font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("Формат файлов") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ID выезда").font(.headline)
                        Text(plan.id.uuidString).textSelection(.enabled)
                        Text("CSV в UTF-8 или один лист XLSX с четырьмя текстовыми колонками")
                        Text(GroupDocumentBatch.header).textSelection(.enabled)
                        Text("Укажите ID выезда, точный ID клиента, visa или ticket и уникальный внутренний код документа. Не используйте паспортные номера.")
                        Text("Для PDF и сканов нужна строка IUMRAH, перед этими четырьмя значениями на каждой странице. Один документ на файл. Не изменяйте подписанный PDF. Для оригиналов без меток используйте отдельный реестр.")
                        Text("До 100 файлов, 16 МБ каждый, 64 МБ суммарно с распаковкой. ZIP без пароля и вложенных архивов. До 200 страниц, 50 на PDF, 1000 записей.")
                    }.font(.subheadline).padding(.vertical, 8)
                }
                if busy {
                    ProgressView("Чтение на устройстве")
                    Button("Остановить") { stop() }.buttonStyle(BusinessActionStyle(primary: false))
                } else if acceptsFiles && batch.preview.isEmpty {
                    Button("Выбрать файлы") { importing = true }.buttonStyle(BusinessActionStyle())
                        .disabled(!people.contains { $0.clientID != nil })
                    if !people.contains(where: { $0.clientID != nil }) { Text("Сначала добавьте клиента с ID.") }
                }
                if let error { Text(error).foregroundStyle(.orange) }
                BusinessHeaderPills(labels: ["Проверка", "Исключения", "История"], selected: section) { section = $0 }
                switch section {
                case 0: preview
                case 1: exceptions
                default: history
                }
            }.businessAdaptiveReadableWidth().padding(18)
        }.privacySensitive()
        .navigationTitle("Документы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .fileImporter(isPresented: $importing, allowedContentTypes: types, allowsMultipleSelection: true) { response in
            switch response {
            case .success(let urls): read(urls)
            case .failure: error = "Не удалось открыть файлы."
            }
        }
        .confirmationDialog("Отметить сверенные записи · " + String(selected.count) + "?", isPresented: $showConfirmation, titleVisibility: .visible) {
            Button(selected.isEmpty ? "Сохранить исключения" : "Отметить в подборе") {
                guard !lock.isLocked, !busy else { return }
                batch.confirm(selected)
                selected.removeAll()
                section = batch.exceptions.isEmpty ? 2 : 1
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Неотмеченные совпадения будут сброшены. Ошибки останутся в исключениях.") }
        .onDisappear { stop() }
        .onChange(of: people) { _, _ in stop(); selected.removeAll(); showConfirmation = false }
        .onChange(of: auth.user?.login) { _, _ in stop() }
        .onChange(of: lock.isLocked) { _, locked in if locked { stop() } }
    }

    @ViewBuilder private var preview: some View {
        if batch.preview.isEmpty {
            Text("Сверено в этом сеансе · " + String(batch.approved.count)).font(.headline)
        } else {
            Text("Совпадений \(matches.count) из \(batch.preview.count) · исключений \(rejected.count)").font(.headline)
            Button(selected.count == matches.count ? "Снять выбор" : "Выбрать совпадения") {
                selected = selected.count == matches.count ? [] : Set(matches.map(\.id))
            }.disabled(matches.isEmpty)
            Button(selected.isEmpty ? "Оставить исключения" : "Проверить выбор · " + String(selected.count)) { showConfirmation = true }
                .buttonStyle(BusinessActionStyle()).disabled(selected.isEmpty && rejected.isEmpty)
            Button("Сбросить импорт") { batch.preview = []; selected.removeAll() }.frame(minHeight: 44)
            ForEach(matches) { row in
                let item = row.candidate
                Button {
                    if !selected.insert(row.id).inserted { selected.remove(row.id) }
                } label: {
                    BusinessOperatorRow(title: item.title + " · " + (people.first { $0.clientID == item.client }?.name ?? ""),
                        subtitle: item.client + " · " + item.reference + (item.pages > 0 ? " · стр. " + String(item.pages) : ""),
                        symbol: selected.contains(row.id) ? "checkmark.circle.fill" : "circle", chevron: false)
                }.buttonStyle(.plain)
                BusinessInlineDivider()
            }
        }
    }
    @ViewBuilder private var exceptions: some View {
        if rejected.isEmpty && batch.exceptions.isEmpty { Text("Нет исключений") }
        ForEach(rejected + batch.exceptions) { row in
            VStack(alignment: .leading) {
                Text(row.reason ?? "Проверьте запись")
                Text("Запись в пакете · " + String(row.index)).font(.caption).foregroundStyle(.secondary)
                if batch.exceptions.contains(where: { $0.id == row.id }) {
                    Button("Снять после проверки") {
                        batch.exceptions.removeAll { $0.id == row.id }
                        batch.history.insert("Закрыто исключение · запись " + String(row.index), at: 0)
                    }.frame(minHeight: 44)
                }
            }
            BusinessInlineDivider()
        }
    }
    @ViewBuilder private var history: some View {
        ForEach(Array(batch.history.enumerated()), id: \.offset) { _, text in Text(text).font(.subheadline) }
        ForEach(batch.approved.values.sorted { $0.slot < $1.slot }) { item in
            Text(item.title + " · " + item.client + " · " + item.reference)
            Button("Снять отметку", role: .destructive) { revoke = item }
                .confirmationDialog("Снять локальную отметку?", isPresented: Binding(get: { revoke?.id == item.id }, set: { if !$0 { revoke = nil } }), titleVisibility: .visible) {
                    Button("Снять", role: .destructive) { batch.remove(item) }
                }
            BusinessInlineDivider()
        }
        if batch.history.isEmpty { Text("История сверки пуста") }
    }
    private func stop() {
        generation = UUID()
        job?.cancel()
        job = nil
        busy = false
    }
    private func read(_ urls: [URL]) {
        guard !busy, !lock.isLocked, let account = auth.user?.login else { return }
        busy = true; error = nil
        let token = UUID()
        generation = token
        let task = Task.detached(priority: .userInitiated) { try GroupDocumentReader.read(urls) }
        job = task
        Task { @MainActor in
            let result = await task.result
            guard token == generation, auth.user?.login == account, !lock.isLocked else { return }
            job = nil; busy = false; selected.removeAll()
            switch result {
            case .success(let rows):
                batch.prepare(rows, group: plan.id, members: people)
                section = matches.isEmpty ? 1 : 0
            case .failure: error = "Проверьте формат и объём файлов. Импорт отменён."
            }
        }
    }
}
