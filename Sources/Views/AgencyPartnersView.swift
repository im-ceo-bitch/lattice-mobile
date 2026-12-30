import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// One in-memory directory per presentation. No cross-organization disk cache,
/// no polling on tab switches and no optimistic writes to contract terms.
@MainActor
final class PartnerDirectoryStore: ObservableObject {
    private struct Receipt: Decodable { let ok: Bool; let id: String; let revision: Int }
    private struct Original: Decodable { let ok: Bool; let id, partner: String; let pdf: Data }
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    private let valid: @MainActor () -> Bool
    @Published private(set) var directory: AgencyPartnerDirectory?
    @Published private(set) var writing = false
    @Published private(set) var notice: String?
    private var reading = false
    private var generation = UUID()
    private var fetchedAt: TimeInterval?

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, valid: @escaping @MainActor () -> Bool) {
        self.client = client
        self.org = org
        self.valid = valid
    }

    var authorized: Bool {
        valid() && !org.isPendingOwner && (org.role == .owner || org.role == .admin)
    }
    func invalidate() { fetchedAt = nil }
    func clear() {
        generation = UUID()
        directory = nil
        reading = false
        writing = false
        notice = nil
        fetchedAt = nil
    }
    func refresh(force: Bool) async {
        guard authorized, !writing, !reading, !Task.isCancelled else { return }
        if !force, let fetchedAt, ProcessInfo.processInfo.systemUptime - fetchedAt < 45 { return }
        reading = true
        let key = generation
        defer { if key == generation { reading = false } }
        do {
            let data: AgencyPartnerDirectory = try await client.masterRequest("GET", org: org, path: ["partners"])
            guard authorized, key == generation, !Task.isCancelled else { return }
            guard data.isValid else { throw KeplerOrganizations.Fault.unavailable }
            if directory != data { directory = data }
            fetchedAt = ProcessInfo.processInfo.systemUptime
            notice = nil
        } catch {
            guard authorized, key == generation, !Task.isCancelled else { return }
            if isDenied(error) { clear(); notice = "Доступ к партнёрам закрыт." }
            else { notice = "Не удалось обновить справочник. Проверьте соединение." }
        }
    }
    func save<T: Encodable>(_ value: T, path: [String], revision: Int) async throws {
        guard authorized, !writing, !Task.isCancelled else { throw CancellationError() }
        writing = true
        generation = UUID()
        reading = false
        let key = generation
        defer { if generation == key { writing = false } }
        do {
            let encoder = JSONEncoder()
            // Keep base64 close to its actual size, also for signed files
            // containing long runs of bytes which encode to slashes.
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let body = try encoder.encode(value)
            let receipt: Receipt = try await client.masterRequest("PUT", org: org, path: path, body: body)
            guard key == generation, authorized, !Task.isCancelled else { throw CancellationError() }
            guard receipt.ok, receipt.id == path.last, receipt.revision == revision + 1 else {
                throw KeplerOrganizations.Fault.unavailable
            }
            writing = false
            fetchedAt = nil
            await refresh(force: true)
        } catch {
            guard key == generation, authorized else { throw CancellationError() }
            if isDenied(error) { clear(); notice = "Доступ к партнёрам закрыт." }
            else {
                fetchedAt = nil
                notice = "Изменения требуют сверки. Обновите справочник."
            }
            throw error
        }
    }
    func original(_ contract: AgencyPartnerContract) async throws -> Data {
        guard authorized, !Task.isCancelled else { throw CancellationError() }
        let key = generation
        do {
            let result: Original = try await client.masterRequest("GET", org: org,
                path: ["partners",contract.partner,"contracts",contract.id,"pdf"])
            guard authorized, key == generation, !Task.isCancelled else { throw CancellationError() }
            guard result.ok, result.id == contract.id, result.partner == contract.partner,
                  (32...AgencyPartnerRules.maxPDF).contains(result.pdf.count) else {
                throw KeplerOrganizations.Fault.unavailable
            }
            return result.pdf
        } catch {
            if key == generation, isDenied(error) { clear(); notice = "Доступ к партнёрам закрыт." }
            throw error
        }
    }
    private func isDenied(_ error: Error) -> Bool {
        switch error {
        case KeplerOrganizations.Fault.login, KeplerOrganizations.Fault.denied: return true
        case let rejection as AgencySalesContract.Rejected: return rejection.status == 403
        default: return false
        }
    }
}

private struct PartnerEditorRoute: Identifiable {
    let id = UUID()
    let partner: AgencyPartner?
    let contract: AgencyPartnerContract?
    let editsTerms: Bool
    init(_ partner: AgencyPartner? = nil, terms: Bool = false, contract: AgencyPartnerContract? = nil) {
        self.partner = partner
        self.contract = contract
        editsTerms = terms
    }
}

@MainActor
struct AgencyPartnersView: View {
    @StateObject private var store: PartnerDirectoryStore
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var searchPresented = false
    @State private var archived = false
    @State private var selected: String?
    @State private var editor: PartnerEditorRoute?

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, valid: @escaping @MainActor () -> Bool) {
        _store = StateObject(wrappedValue: PartnerDirectoryStore(client: client, org: org, valid: valid))
    }
    private var rows: [AgencyPartner] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (store.directory?.partners ?? []).filter {
            $0.archived == archived && (search.isEmpty || $0.name.localizedStandardContains(search)
                || $0.contact.localizedStandardContains(search) || $0.kind.title.localizedStandardContains(search))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        content
            .navigationTitle("Партнёры").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
            .toolbar(.hidden, for: .tabBar)
            .privacySensitive()
            .searchable(text: $query, isPresented: $searchPresented, prompt: "Название, услуга или контакт")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = PartnerEditorRoute() } label: { Image(systemName: "plus") }
                        .disabled(store.directory == nil || store.notice != nil || !store.authorized)
                        .accessibilityLabel("Добавить партнёра")
                }
            }
            .navigationDestination(item: $selected) { id in
                PartnerDetail(store: store, id: id)
            }
            .sheet(item: $editor) { route in
                PartnerEditor(store: store, route: route)
            }
            .task(id: phase == .background) { if phase != .background { await store.refresh(force: false) } }
            .onChange(of: phase) { _, next in
                if next == .background { editor = nil; searchPresented = false; query = ""; store.clear() }
            }
            .onChange(of: store.authorized) { _, allowed in
                if !allowed { editor = nil; selected = nil; searchPresented = false; query = ""; store.clear() }
            }
            .overlay { if !store.authorized || phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                VStack(spacing: 0) {
                    NavigationLink {
                        SupplierWorkspace(store: store)
                    } label: {
                        BusinessOperatorRow(title: "Переговоры и договоры", subtitle: "Приглашения, предложения и подписи",
                                            symbol: "bubble.left.and.bubble.right")
                    }
                    BusinessInlineDivider().padding(.leading, 44)
                    NavigationLink {
                        SupplyVendorWorkspace(store: store)
                    } label: {
                        BusinessOperatorRow(title: "Каталог и заказы", subtitle: "Ваши предложения и заявки агентств",
                                            symbol: "tray.full")
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                BusinessHeaderPills(labels: ["Действующие", "Архив"], selected: archived ? 1 : 0) {
                    archived = $0 == 1
                }
                if let message = store.notice { PartnerRetry(message: message, store: store) }
                if let directory = store.directory {
                    if rows.isEmpty {
                        empty
                    } else {
                        let count = Dictionary(grouping: directory.contracts.filter { !$0.archived }, by: \.partner)
                        ForEach(rows) { item in
                            Button { selected = item.id } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: item.kind.symbol).font(.title3).frame(width: 25)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.name).font(.headline).foregroundStyle(BusinessDesign.ink)
                                        Text(item.kind.title + " · Договоров " + String(count[item.id]?.count ?? 0))
                                            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                                    }
                                    Spacer(minLength: 2)
                                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(BusinessDesign.muted)
                                }.multilineTextAlignment(.leading).padding(BusinessDesign.Size.controlInset)
                                    .businessCard().contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else if store.notice == nil { ProgressView().frame(maxWidth: .infinity) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .refreshable { await store.refresh(force: true) }
    }

    @ViewBuilder private var empty: some View {
        if !query.isEmpty { ContentUnavailableView.search(text: query) }
        else if archived { ContentUnavailableView("Архив пуст", systemImage: "archivebox") }
        else {
            ContentUnavailableView("Свои поставщики", systemImage: "building.2",
                description: Text("Добавьте отель, авиакомпанию или другого партнёра, чтобы использовать договор в нескольких выездах."))
            if !searchPresented {
                Button("Добавить партнёра") { editor = PartnerEditorRoute() }
                    .buttonStyle(BusinessActionStyle()).disabled(store.notice != nil)
            }
        }
    }
}

@MainActor
private struct PartnerRetry: View {
    let message: String
    @ObservedObject var store: PartnerDirectoryStore
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message).font(.footnote).foregroundStyle(BusinessDesign.muted)
            Button("Обновить") { Task { await store.refresh(force: true) } }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(store.writing)
        }
    }
}

@MainActor
private struct PartnerDetail: View {
    @ObservedObject var store: PartnerDirectoryStore
    let id: String
    @Environment(\.scenePhase) private var phase
    @State private var editor: PartnerEditorRoute?
    @State private var original: AgencyPartnerContract?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let message = store.notice { PartnerRetry(message: message, store: store) }
                if let data = store.directory, let partner = data.partners.first(where: { $0.id == id }) {
                    summary(partner)
                    Text("Договоры и тарифы").font(BusinessDesign.TypeStyle.section)
                    if !partner.archived {
                        Button("Импортировать договор") { editor = PartnerEditorRoute(partner, terms: true) }
                            .buttonStyle(BusinessActionStyle()).disabled(store.notice != nil)
                    }
                    let items = data.contracts.filter { $0.partner == id }.sorted {
                        if $0.archived != $1.archived { return !$0.archived }
                        return $0.endDay > $1.endDay
                    }
                    if items.isEmpty {
                        Text("Договоров пока нет.").foregroundStyle(BusinessDesign.muted)
                    }
                    ForEach(items) { contract in rate(contract, partner) }
                } else if store.notice == nil {
                    if store.directory == nil { ProgressView().frame(maxWidth: .infinity) }
                    else { ContentUnavailableView("Партнёр недоступен", systemImage: "lock") }
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .refreshable { await store.refresh(force: true) }
        .navigationTitle("Партнёр").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .privacySensitive()
        .sheet(item: $editor) { PartnerEditor(store: store, route: $0) }
        .sheet(item: $original) { PartnerOriginal(store: store, contract: $0) }
        .task(id: phase == .background) { if phase != .background { await store.refresh(force: false) } }
        .onChange(of: phase) { _, next in
            if next == .background { editor = nil; original = nil; store.clear() }
        }
        .onChange(of: store.directory == nil) { _, missing in
            if missing { editor = nil; original = nil }
        }
        .overlay { if !store.authorized || phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func summary(_ partner: AgencyPartner) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(partner.name).font(BusinessDesign.TypeStyle.section)
            Label(partner.kind.title, systemImage: partner.kind.symbol)
            if !partner.contact.isEmpty { Text(partner.contact).textSelection(.enabled) }
            if partner.archived { Text("В архиве").foregroundStyle(BusinessDesign.muted) }
            Button("Изменить партнёра") { editor = PartnerEditorRoute(partner) }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(store.notice != nil)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func rate(_ item: AgencyPartnerContract, _ partner: AgencyPartner) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("№ " + item.number).font(.headline)
            Text(item.status(on: AgencyPartnerRules.day(.now))).font(.footnote.weight(.medium))
            Text(AgencyPartnerRules.label(item.startDay) + " – " + AgencyPartnerRules.label(item.endDay))
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            LabeledContent(item.unit.title, value: item.amount)
            if item.kind == .price { Text(item.kind.title) }
            else {
                LabeledContent(item.kind.title, value: String(item.quota))
                LabeledContent("Снятие квоты", value: deadline(item.releaseDays))
            }
            LabeledContent("Оплата", value: deadline(item.paymentDays))
            BusinessInlineDivider()
            Text(item.confirmation).font(.footnote).foregroundStyle(BusinessDesign.muted)
            if let agreement = item.agreementID, AgencyPartnerRules.identifier(agreement) {
                NavigationLink("Открыть переговоры") {
                    SupplierThread(store: store, id: agreement)
                }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            } else if !item.archived && !partner.archived && store.org.role == .owner {
                NavigationLink("Передать на согласование") {
                    SupplierWorkspace(store: store, preferred: item.id)
                }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            DisclosureGroup("История записи") {
                Text("Добавил сотрудник " + item.author).textSelection(.enabled)
                Text(Date(timeIntervalSince1970: Double(item.created)).formatted())
                if item.revision > 1 {
                    Text("Последнее изменение · " + item.editor).textSelection(.enabled)
                    Text(Date(timeIntervalSince1970: Double(item.changed)).formatted())
                }
            }.font(.footnote).foregroundStyle(BusinessDesign.muted)
            Button("Открыть PDF") { original = item }.buttonStyle(BusinessActionStyle(primary: false))
            if item.importShared == true {
                Text("Изменения здесь не влияют на подписанные версии. Для самостоятельного тарифа после подписания добавьте отдельный договор.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if !partner.archived {
                Button("Изменить условия") { editor = PartnerEditorRoute(partner, terms: true, contract: item) }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44).disabled(store.notice != nil)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func deadline(_ days: Int) -> String { days == 0 ? "В день услуги" : "За \(days) дн." }
}

@MainActor
private struct PartnerEditor: View {
    @ObservedObject var store: PartnerDirectoryStore
    let route: PartnerEditorRoute
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var partner: AgencyPartnerWrite
    @State private var terms: AgencyContractWrite
    @State private var amount: String
    @State private var quota: String
    @State private var release: String
    @State private var payment: String
    @State private var importing = false
    @State private var pages = 0
    @State private var busy = false
    @State private var discard = false
    @State private var changeArchive = false
    @State private var message: String?
    @State private var job: Task<Void, Never>?
    @State private var generation = UUID()

    init(store: PartnerDirectoryStore, route: PartnerEditorRoute) {
        self.store = store
        self.route = route
        _partner = State(initialValue: AgencyPartnerWrite(route.partner))
        var initial = AgencyContractWrite(route.contract, partnerRevision: route.partner?.revision ?? 0)
        if route.contract == nil && route.partner?.kind == .hotel { initial.unit = .roomNight }
        _terms = State(initialValue: initial)
        _amount = State(initialValue: initial.tariffMinor == 0 ? "" : AgencyPartnerRules.editAmount(initial.tariffMinor))
        _quota = State(initialValue: initial.quota == 0 ? "" : String(initial.quota))
        _release = State(initialValue: String(initial.releaseDays))
        _payment = State(initialValue: String(initial.paymentDays))
    }
    private var editing: Bool { route.editsTerms ? route.contract != nil : route.partner != nil }
    private var archived: Bool { route.editsTerms ? terms.archived : partner.archived }
    private var title: String {
        if route.editsTerms { return editing ? "Условия договора" : "Импорт договора" }
        return editing ? "Партнёр" : "Новый партнёр"
    }
    private var writable: Bool {
        store.authorized && !busy && !store.writing && phase == .active && store.notice == nil
    }
    private var partnerCommand: AgencyPartnerWrite {
        var result = partner
        result.name = result.name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.contact = result.contact.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }
    private var contractCommand: AgencyContractWrite {
        var result = terms
        result.number = result.number.trimmingCharacters(in: .whitespacesAndNewlines)
        result.tariffMinor = AgencyPartnerRules.minor(amount) ?? 0
        result.quota = result.kind == .price ? 0 : integer(quota)
        result.releaseDays = result.kind == .price ? 0 : integer(release)
        result.paymentDays = integer(payment)
        return result
    }
    private func integer(_ text: String) -> Int {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return -1 }
        return Int(text) ?? -1
    }
    private var dirty: Bool {
        if !route.editsTerms { return partner != AgencyPartnerWrite(route.partner) }
        if !editing { return true }
        return contractCommand != AgencyContractWrite(route.contract, partnerRevision: terms.partnerRevision)
    }
    private var allowed: Bool {
        writable && dirty && (route.editsTerms ? contractCommand.valid : partnerCommand.valid)
    }
    var body: some View {
        NavigationStack {
            editorContent
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { if dirty { discard = true } else { dismiss() } }.disabled(busy)
                    }
                }
                .interactiveDismissDisabled(dirty || busy)
                .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                    Button("Закрыть", role: .destructive) { dismiss() }
                }
                .confirmationDialog(archived ? "Вернуть из архива?" : "Переместить в архив?",
                                    isPresented: $changeArchive, titleVisibility: .visible) {
                    Button(archived ? "Восстановить" : "В архив") { save(archive: true) }
                } message: {
                    Text("Сохранённые выезды останутся прежними. Архивные записи недоступны для новых назначений.")
                }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                    switch result {
                    case .success(let url): loadFile(url)
                    case .failure: message = "Не удалось открыть файл."
                    }
                }
                .privacySensitive()
                .onChange(of: phase) { _, next in if next == .background { cancel(); dismiss() } }
                .onChange(of: store.authorized) { _, active in if !active { cancel(); dismiss() } }
                .onDisappear { cancel() }
                .overlay { if !store.authorized || phase != .active { BusinessDesign.background.ignoresSafeArea() } }
        }
    }

    private var editorContent: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(route.editsTerms ? route.partner?.name ?? store.org.name : store.org.name)
                        .font(BusinessDesign.TypeStyle.title)
                    if route.editsTerms { contractFields } else { partnerFields }
                    if editing {
                        Button(archived ? "Вернуть из архива" : "Переместить в архив") { changeArchive = true }
                            .buttonStyle(BusinessActionStyle(primary: false))
                            .disabled(!writable || dirty)
                        if dirty {
                            Text("Перед изменением статуса сохраните правки.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                    }
                }.disabled(busy).padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }.scrollDismissesKeyboard(.interactively)
            if let message { Text(message).font(.footnote).foregroundStyle(BusinessDesign.muted).padding(.horizontal, 18) }
            Button("Сохранить") { save(archive: false) }
                .buttonStyle(BusinessActionStyle(isLoading: busy))
                .disabled(!allowed)
                .padding(.horizontal, BusinessDesign.Space.page).padding(.bottom, 12)
        }.background(BusinessDesign.background)
    }

    private var partnerFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Юридическое название", $partner.name)
            Picker("Услуга", selection: $partner.kind) {
                ForEach(AgencyPartner.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.menu)
            field("Контакт для связи", $partner.contact)
            if !partnerCommand.valid && !partnerCommand.name.isEmpty {
                Text("Сократите название или контакт.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
    }

    @ViewBuilder private var contractFields: some View {
        if !editing {
            Button { importing = true } label: {
                Text(pages > 0 ? "Заменить PDF · \(pages) стр." : "Выбрать PDF")
            }.buttonStyle(BusinessActionStyle(primary: false))
            Text("Выберите подписанный PDF без пароля, до 1,25 МБ и 100 страниц. Для замены сохранённого оригинала добавьте новый договор.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        field("Номер договора", $terms.number)
        VStack(spacing: 8) {
            calendar("Начало", $terms.startDay)
            calendar("Окончание", $terms.endDay)
        }
        if terms.endDay < terms.startDay {
            Text("Окончание не может быть раньше начала.").font(.footnote)
        }
        Picker("Условия", selection: $terms.kind) {
            ForEach(AgencyPartnerContract.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.menu)
        Picker("Единица тарифа", selection: $terms.unit) {
            ForEach(AgencyPartnerContract.Unit.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.menu)
        HStack(alignment: .bottom) {
            field("Тариф", $amount, keyboard: .decimalPad)
            Picker("Валюта", selection: $terms.currency) {
                ForEach(AgencyPartnerRules.currencies, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu).frame(minHeight: 48)
        }
        if !amount.isEmpty && AgencyPartnerRules.minor(amount) == nil {
            Text("Введите сумму от 0,01 до 10 млрд с точностью до сотых.").font(.footnote)
        }
        if terms.kind != .price {
            field("Количество единиц", $quota, keyboard: .numberPad)
            field("Снятие квоты за сколько дней", $release, keyboard: .numberPad)
        }
        field("Оплата за сколько дней", $payment, keyboard: .numberPad)
        Text("Сроки считаются до дня услуги. Ноль означает тот же день. Сведения вносит ваша компания. Загрузка договора не создаёт бронь и не отправляет платёж.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    private func calendar(_ label: String, _ day: Binding<Int>) -> some View {
        let range = AgencyPartnerRules.dateRange
        let date = Binding<Date>(get: { AgencyPartnerRules.date(day.wrappedValue) },
                                 set: { day.wrappedValue = AgencyPartnerRules.day($0) })
        return DatePicker(label, selection: date,
                   in: AgencyPartnerRules.date(range.lowerBound)...AgencyPartnerRules.date(range.upperBound),
                   displayedComponents: .date)
            .environment(\.timeZone, AgencyPartnerRules.timeZone)
            .environment(\.calendar, Calendar(identifier: .gregorian))
    }

    private func field(_ title: String, _ value: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(title, text: value).keyboardType(keyboard).autocorrectionDisabled()
                .businessInputSurface().accessibilityLabel(title)
        }
    }
    private func cancel() {
        generation = UUID()
        job?.cancel(); job = nil; terms.pdf = nil; busy = false
    }
    private func loadFile(_ url: URL) {
        guard !busy, store.authorized, phase != .background else { return }
        let key = generation
        busy = true; message = nil
        job = Task { @MainActor in
            defer { if key == generation { busy = false; job = nil } }
            do {
                let worker = Task.detached(priority: .userInitiated) { try PartnerPDF.read(url) }
                let result = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                   onCancel: { worker.cancel() })
                guard store.authorized, key == generation, !Task.isCancelled, phase != .background else { return }
                terms.pdf = result.data; pages = result.pages
            } catch {
                guard key == generation, !Task.isCancelled else { return }
                terms.pdf = nil; pages = 0
                message = "Проверьте формат PDF, размер файла и отсутствие пароля."
            }
        }
    }
    private func save(archive: Bool) {
        guard writable && (archive ? editing && !dirty : allowed) else { return }
        let key = generation
        busy = true; message = nil
        job = Task { @MainActor in
            defer { if key == generation { busy = false; job = nil } }
            guard key == generation, !Task.isCancelled, store.authorized, phase == .active else { return }
            do {
                if route.editsTerms {
                    guard let item = route.partner else { throw KeplerOrganizations.Fault.invalid }
                    let id = route.contract?.id ?? route.id.uuidString.lowercased()
                    var command = contractCommand
                    if archive { command.archived.toggle() }
                    guard command.valid else { throw KeplerOrganizations.Fault.invalid }
                    try await store.save(command, path: ["partners",item.id,"contracts",id], revision: command.revision)
                } else {
                    let id = route.partner?.id ?? route.id.uuidString.lowercased()
                    var command = partnerCommand
                    if archive { command.archived.toggle() }
                    guard command.valid else { throw KeplerOrganizations.Fault.invalid }
                    try await store.save(command, path: ["partners",id], revision: command.revision)
                }
                if key == generation && !Task.isCancelled { dismiss() }
            } catch {
                guard key == generation, !Task.isCancelled else { return }
                if let rejection = error as? AgencySalesContract.Rejected, rejection.status == 409 {
                    message = "Данные изменились или достигнут лимит справочника. Закройте форму и обновите список."
                } else {
                    message = "Сохранение не подтверждено. Закройте форму и проверьте список перед повтором."
                }
            }
        }
    }
}

enum PartnerPDF {
    static func read(_ url: URL) throws -> (data: Data, pages: Int) {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              (32...AgencyPartnerRules.maxPDF).contains(size) else { throw CocoaError(.fileReadTooLarge) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: size + 1), data.count == size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        let pages = try validate(data)
        return (data, pages)
    }
    static func validate(_ data: Data) throws -> Int {
        guard data.starts(with: "%PDF-".utf8), let pdf = PDFDocument(data: data),
              !pdf.isEncrypted, !pdf.isLocked, (1...100).contains(pdf.pageCount),
              pdf.page(at: 0) != nil else { throw CocoaError(.fileReadCorruptFile) }
        return pdf.pageCount
    }
}

@MainActor
struct PartnerOriginal: View {
    @ObservedObject var store: PartnerDirectoryStore
    let contract: AgencyPartnerContract
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if let data, phase == .active, store.authorized { PartnerPDFCanvas(data: data) }
                else if failed { ContentUnavailableView("Не удалось открыть договор", systemImage: "doc") }
                else { ProgressView("Загрузка PDF") }
            }
            .navigationTitle("№ " + contract.number).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .task(id: phase) {
                guard phase == .active, data == nil, store.authorized else { return }
                do {
                    let contents = try await store.original(contract)
                    _ = try await Task.detached(priority: .userInitiated) { try PartnerPDF.validate(contents) }.value
                    guard phase == .active, store.authorized, !Task.isCancelled else { return }
                    data = contents
                } catch { if !Task.isCancelled { failed = true } }
            }
            .privacySensitive()
            .onDisappear { data = nil }
            .onChange(of: phase) { _, next in if next == .background { data = nil; dismiss() } }
            .onChange(of: store.authorized) { _, eligible in if !eligible { data = nil; dismiss() } }
            .overlay { if !store.authorized || phase != .active { BusinessDesign.background.ignoresSafeArea() } }
        }
    }
}

/// Never persist a decrypted PDF to a temporary URL or hand off external links.
struct PartnerPDFCanvas: UIViewRepresentable {
    let data: Data
    final class Coordinator: NSObject, PDFViewDelegate {
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.delegate = context.coordinator
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data: data)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) { view.document = nil }
}
