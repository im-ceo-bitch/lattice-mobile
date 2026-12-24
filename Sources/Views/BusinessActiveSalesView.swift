import SwiftUI
import UIKit
import PhotosUI

private func activeSaleError(_ error: Error) -> String {
    if let fault = error as? AgencySalesContract.Rejected {
        switch fault.code {
        case "SALE_CHANGED", "SALE_CHANGED_OR_CAPACITY": return "Продажа изменилась на другом устройстве или мест недостаточно. Обновите данные."
        case "GROUP_NOT_READY", "INVALID_PRICE", "CAPACITY": return "Выезд не готов к продаже. Проверьте цену, даты и ресурсы в планировании."
        case "APPROVED_QUOTE_REQUIRED": return "Для этой группы пока нет утверждённой разбивки iumrah Pay или сумма аванса не подходит."
        case "PAYMENT_PLAN_LOCKED": return "График платежей уже зафиксирован. Обновите состояние; не создавайте новую продажу."
        case "INVALID_TRAVELER": return "Проверьте имя, номер, гражданство, дату рождения и срок паспорта."
        case "PAYMENT_ATTEMPT_ACTIVE_OR_REVIEW", "PAYMENT_REVIEW_REQUIRED": return "Платёж требует проверки. Обновите статус."
        default: return "Операция не выполнена. Проверьте актуальное состояние."
        }
    }
    if let fault = error as? KeplerOrganizations.Fault {
        switch fault {
        case .denied, .login: return "Сеанс или доступ недоступен."
        case .conflict: return "Данные изменились. Обновите продажу."
        case .limited: return "Слишком много запросов. Повторите позже."
        case .invalid: return "Проверьте заполненные данные."
        case .unavailable: return "Сервис недоступен или результат пока неизвестен. Обновите состояние, прежде чем повторять."
        }
    }
    return "Связь потеряна. Данные не подтверждены; обновите состояние."
}

private func activeSaleAccessLost(_ error: Error) -> Bool {
    if let rejected = error as? AgencySalesContract.Rejected { return [401, 403, 404].contains(rejected.status) }
    guard let fault = error as? KeplerOrganizations.Fault else { return false }
    switch fault { case .login, .denied: return true; default: return false }
}

@MainActor
struct BusinessActiveSalesView: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: () -> Bool
    @Environment(\.scenePhase) private var phase
    @StateObject private var cadence = AgencyPollingCadence(interval: 15)
    @State private var sales: [ActiveSale] = []
    @State private var more = false
    @State private var ready = false
    @State private var refreshing = false
    @State private var accessDenied = false
    @State private var message: String?
    @State private var selected: String?
    @State private var creating = false
    @State private var query = ""
    private var filtered: [ActiveSale] {
        sales.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.stateTitle.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        List {
            Section {
                Button { creating = true } label: { Label("Новая продажа", systemImage: "plus.circle.fill").font(.headline) }.disabled(accessDenied)
            }
            if let message {
                Section {
                    Text(message).foregroundStyle(.secondary).font(.footnote)
                    Button("Обновить") { Task { await refresh(force: true) } }
                }
            }
            Section("Мои продажи") {
                if !ready && message == nil { ProgressView() }
                else if ready && sales.isEmpty && message == nil { ContentUnavailableView("Нет продаж", systemImage: "ticket", description: Text("Создайте продажу на основании группового выезда.")) }
                ForEach(filtered) { sale in
                    Button { selected = sale.id } label: {
                        HStack(spacing: 14) {
                            Image(systemName: sale.state == "reserved" ? "checkmark.seal.fill" : "ticket").font(.title2).foregroundStyle(sale.state == "reserved" ? Color.green : Color.accentColor)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(sale.title).font(.headline).foregroundStyle(.primary)
                                Text("\(sale.party) чел. · \(sale.stateTitle)").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(ActiveSale.money(sale.totalMinor)).font(.subheadline.monospacedDigit()).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }.padding(.vertical, 5)
                    }.buttonStyle(.plain)
                }
                if more { Text("Показаны 200 последних продаж.").font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Активные продажи").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $query, prompt: "Пакет или статус")
        .refreshable { await refresh(force: true) }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled && valid() {
                if selected == nil && !creating { await refresh(force: false) }
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onChange(of: phase) { _, next in if next == .background { sales = []; ready = false; creating = false; message = nil; more = false; cadence.reset() } }
        .sheet(isPresented: $creating) {
            NavigationStack {
                ActiveSaleCreateView(client: client, org: org, valid: valid) { id in
                    creating = false; selected = id
                }
            }
        }
        .navigationDestination(item: $selected) { id in
            ActiveSaleFlowView(client: client, org: org, id: id, valid: valid, onUpdate: { sale in
                if let index = sales.firstIndex(where: { $0.id == sale.id }) {
                    if sales[index] != sale && sales[index].revision <= sale.revision { sales[index] = sale }
                } else { sales.insert(sale, at: 0) }
            })
        }
        .privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }
    @MainActor private func refresh(force: Bool) async {
        guard valid(), phase == .active, !refreshing, cadence.begin(force: force) else { return }
        refreshing = true; defer { refreshing = false }
        do {
            let (items, more) = try await client.activeSales(org)
            guard valid(), !Task.isCancelled, phase == .active else { return }
            if sales != items { sales = items }
            if self.more != more { self.more = more }
            if !ready { ready = true }
            if accessDenied { accessDenied = false }
            if message != nil { message = nil }
            cadence.succeed()
        } catch {
            guard valid(), phase == .active, !Task.isCancelled else { return }
            let lost = activeSaleAccessLost(error)
            cadence.fail(accessLost: lost)
            if lost { sales = []; ready = false; more = false; accessDenied = true }
            let nextMessage = (ready ? "Показан последний подтверждённый список. " : "") + activeSaleError(error)
            if message != nextMessage { message = nextMessage }
        }
    }
}

private struct ActiveSaleCreateView: View {
    let client: KeplerOrganizations; let org: KeplerOrganizations.Organization; let valid: () -> Bool
    let opened: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [BusinessDeparturePlan] = []
    @State private var groupID: UUID?
    @State private var party = 1
    @State private var requestID = UUID()
    @State private var search = ""
    @State private var message: String?
    @State private var busy = false
    @State private var loading = true
    @State private var attempted = false
    private var group: BusinessDeparturePlan? { groups.first { $0.id == groupID } }
    var body: some View {
        Form {
            Section("Пакет и дата") {
                TextField("Поиск пакета", text: $search).disabled(attempted).businessInputSurface()
                if loading { ProgressView() }
                ForEach(groups.filter { search.isEmpty || $0.displayName.localizedCaseInsensitiveContains(search) || BusinessPackageCategory.title($0.product.category).localizedCaseInsensitiveContains(search) || BusinessPlanningRules.dateText($0.startDate).contains(search) }) { g in
                    Button {
                        groupID = g.id; party = min(party, max(1, min(g.maximum, 20)))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(g.displayName).font(.headline).foregroundStyle(.primary)
                                Text(BusinessPackageCategory.title(g.product.category) + " · " + BusinessPlanningRules.dateText(g.startDate)).font(.subheadline).foregroundStyle(.secondary)
                                Text("$" + g.targetPrice + " / чел.").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if groupID == g.id { Image(systemName: "checkmark.circle.fill") }
                        }
                    }.disabled(attempted)
                }
                if !loading && groups.isEmpty && message == nil { Text("Нет готовых групповых выездов.").foregroundStyle(.secondary) }
            }
            if let group {
                Section("Клиенты") { Stepper("\(party) человек", value: $party, in: 1...max(1,min(20,group.maximum))).disabled(attempted) }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            Section {
                Button { Task { await create() } } label: {
                    if busy { ProgressView() } else { Text(attempted ? "Проверить / повторить создание" : "Начать продажу").frame(maxWidth: .infinity) }
                }.disabled(group == nil || busy)
                if attempted { Text("Повтор использует тот же идентификатор и не создаёт дубликат.").font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Новая продажа").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(busy) } }
        .interactiveDismissDisabled(busy)
        .task {
            guard valid() else { return }
            do {
                let r = try await client.remotePlans(in: org)
                guard valid(), !Task.isCancelled else { return }
                groups = r.departures.filter { !$0.archived && $0.directSales && $0.revision > 0 && $0.price != nil && $0.salesDeadline >= Calendar.current.startOfDay(for: Date()) && $0.issues.isEmpty }.sorted { $0.startDate < $1.startDate }
            } catch { message = activeSaleError(error) }
            loading = false
        }
    }
    @MainActor private func create() async {
        guard let group, valid(), !busy else { return }
        busy = true; attempted = true; defer { busy = false }
        do {
            let result = try await client.createSale(org, id: requestID, group: group, party: party)
            guard result.ok, result.sale.id.lowercased() == requestID.uuidString.lowercased(), valid() else { throw KeplerOrganizations.Fault.unavailable }
            opened(result.sale.id)
        } catch { message = activeSaleError(error) }
    }
}

@MainActor
private struct ActiveSaleFlowView: View {
    let client: KeplerOrganizations; let org: KeplerOrganizations.Organization; let id: String; let valid: () -> Bool
    var onUpdate: (ActiveSale) -> Void = { _ in }
    @StateObject private var cadence = AgencyPollingCadence(interval: 3)
    @Environment(\.scenePhase) private var phase
    @State private var detail: ActiveSaleDetail?
    @State private var payment: ActiveSalePayment?
    @State private var paymentMessage: String?
    @State private var message: String?
    @State private var lastSync: Date?
    @State private var refreshing = false
    @State private var snapshotStale = false
    @State private var busy = false
    @State private var editor: Edit?
    @State private var cancel = false
    @State private var reserve = false
    @State private var deposit = ""
    @State private var mode = 0
    @State private var attemptedDeposit: Int?
    @State private var payBusy = false
    @State private var payRefreshAt: Date?
    @State private var viewDocument: Document?
    @State private var connectOpen = false
    @State private var connectSale: ActiveSale?
    struct Edit: Identifiable {
        let slot, revision: Int
        let contact: ActiveSaleContact?
        let traveler: ActiveSaleTraveler?
        var id: Int { slot }
    }
    struct Document: Identifiable { let id = UUID(); let slot: Int; let image: UIImage? }

    var body: some View {
        dialogsLayer
            .privacySensitive()
            .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }

    private var saleList: some View {
        List {
            if let detail {
                Group {
                    saleSummary(detail)
                    if detail.sale.state != "cancelled" {
                        contactSection(detail)
                        passportsSection(detail)
                    }
                    reservationSection(detail)
                }.disabled(snapshotStale)
            } else if message == nil { ProgressView() }
            if let message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("Обновить") { Task { await refresh(force: true) } }
                }
            }
        }
        .navigationTitle("Продажа").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
    }

    private var lifecycleLayer: some View {
        saleList
        .refreshable { await refresh(force: true) }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled && valid() {
                if !busy && editor == nil && viewDocument == nil && !connectOpen { await refresh(force: false) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background { editor = nil; viewDocument = nil; detail = nil; payment = nil; lastSync = nil; message = nil; snapshotStale = false; cadence.reset() }
        }
    }

    private var navigationLayer: some View {
        lifecycleLayer
        .navigationDestination(isPresented: $connectOpen) {
            if let sale = connectSale, sale.state == "reserved" {
                ActiveSaleConnectView(client: client, org: org, sale: sale, valid: valid)
            } else {
                // Keep reservation navigation safe after backgrounding; the parent reloads on resume.
                ProgressView("Открытие бронирования…")
                    .toolbar(.hidden, for: .tabBar)
            }
        }
    }

    private var sheetsLayer: some View {
        navigationLayer
        .sheet(item: $editor) { edit in editorSheet(edit) }
        .sheet(item: $viewDocument) { document in documentSheet(document) }
    }

    private func editorSheet(_ edit: Edit) -> some View {
        NavigationStack {
            if edit.slot == 0 {
                ActiveSaleContactEditor(initial: edit.contact ?? ActiveSaleContact()) { value in
                    try await save { try await client.saveSaleContact(org, id: id, revision: edit.revision, contact: value.cleaned) }
                }
            } else {
                ActiveSaleTravelerEditor(initial: edit.traveler?.fields ?? ActiveSalePassport(), slot: edit.slot, existingPDF: edit.traveler?.pdfVersion != nil) { fields, pages in
                    try await save { try await client.saveSaleTraveler(org, id: id, revision: edit.revision, slot: edit.slot, fields: fields, pages: pages) }
                }
            }
        }
    }

    private func documentSheet(_ document: Document) -> some View {
        NavigationStack {
            if let image = document.image {
                ScrollView { Image(uiImage: image).resizable().scaledToFit().padding() }
                    .navigationTitle("Паспорт · старый скан").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { viewDocument = nil } } }.privacySensitive()
            } else {
                ActiveSalePDFViewer(client: client, org: org, saleID: id, slot: document.slot, valid: valid)
            }
        }
    }

    private var dialogsLayer: some View {
        sheetsLayer
        .confirmationDialog("Отменить продажу?", isPresented: $cancel, titleVisibility: .visible) {
            Button("Удалить данные черновика", role: .destructive) { Task { await change(false) } }
        } message: { Text("Сохранённые данные и документы черновика будут удалены из активного хранилища.") }
        .confirmationDialog("Зарезервировать места?", isPresented: $reserve, titleVisibility: .visible) {
            Button("Зарезервировать") { Task { await change(true) } }
        } message: { Text("Система проверит места и версию группы. Данные брони после этого фиксируются.") }
    }

    private func saleSummary(_ detail: ActiveSaleDetail) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 9) {
                Text(detail.sale.title).font(.title2.bold())
                Text("\(detail.sale.party) чел. · " + BusinessPackageCategory.title(detail.sale.category)).foregroundStyle(.secondary)
                Text(ActiveSale.money(detail.sale.totalMinor)).font(.largeTitle.weight(.semibold).monospacedDigit())
                Label(detail.sale.stateTitle, systemImage: detail.sale.state == "reserved" ? "checkmark.seal.fill" : "circle.dotted").font(.subheadline)
            }.padding(.vertical, 8)
            if let lastSync {
                Label("Обновлено " + lastSync.formatted(date: .omitted, time: .standard), systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func contactSection(_ detail: ActiveSaleDetail) -> some View {
        Section("Контакт") {
            if detail.sale.state == "draft" {
                Button { editor = Edit(slot: 0, revision: detail.sale.revision, contact: detail.contact, traveler: nil) } label: {
                    HStack { Label(detail.contact?.name ?? "Добавить контакт", systemImage: "person.crop.circle"); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
                }.disabled(busy)
            } else if let c = detail.contact { Text(c.name); Text(c.phone).foregroundStyle(.secondary) }
        }
    }

    private func passportsSection(_ detail: ActiveSaleDetail) -> some View {
        Section("Паспорта · \(detail.travelers.count)/\(detail.sale.party)") {
            ForEach(1...detail.sale.party, id: \.self) { slot in
                travelerRow(detail, slot: slot)
            }
        }
    }

    private func travelerRow(_ detail: ActiveSaleDetail, slot: Int) -> some View {
        let traveler = detail.travelers.first { $0.slot == slot }
        return HStack {
            Button {
                editor = Edit(slot: slot, revision: detail.sale.revision, contact: nil, traveler: traveler)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Label(traveler.map { $0.fields.firstName + " " + $0.fields.lastName } ?? "Паломник \(slot)", systemImage: traveler == nil ? "person.text.rectangle" : "checkmark.circle")
                    Text(traveler?.pdfVersion != nil ? "PDF сохранён" : (traveler?.hasDocument == true ? "Скан сохранён" : (traveler == nil ? "Сканирование или ручной ввод" : "Данные проверены вручную"))).font(.caption).foregroundStyle(.secondary)
                }
            }.buttonStyle(.borderless).disabled(detail.sale.state != "draft" || busy)
            Spacer()
            if traveler?.hasDocument == true {
                Button { Task { await document(slot) } } label: { Image(systemName: "doc.viewfinder").font(.title3) }.buttonStyle(.borderless).accessibilityLabel("Просмотреть документ \(slot)")
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func reservationSection(_ detail: ActiveSaleDetail) -> some View {
        if detail.sale.state == "draft" {
            Section("Бронирование") {
                Button { reserve = true } label: { Label("Зарезервировать места", systemImage: "checkmark.seal") }
                    .disabled(detail.contact == nil || detail.travelers.count != detail.sale.party || busy)
                Text("Резервирует места в группе компании. Не подтверждает отель, авиабилет или визу.").font(.footnote).foregroundStyle(.secondary)
                Button("Отменить черновик", role: .destructive) { cancel = true }.disabled(busy)
            }
        } else if detail.sale.state == "reserved" {
            paymentSection(detail)
            Section("Подключение клиента") {
                Button { connectSale = detail.sale; connectOpen = true } label: { Label("Завершить и открыть QR", systemImage: "qrcode") }.disabled(busy || payBusy)
                Text("Можно завершить с неоплаченной или частично оплаченной бронью. Статус оплаты остаётся отдельным.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func paymentSection(_ detail: ActiveSaleDetail) -> some View {
        Section {
            Label("Внутреннее бронирование создано", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
            Text("Подтверждение поставщиков и платежа — отдельные статусы.").font(.footnote).foregroundStyle(.secondary)
        }
        Section("iumrah Pay · Sandbox") {
            if let payment {
                Text(payment.title).font(.headline)
                LabeledContent("Оплачено в sandbox", value: ActiveSale.money(payment.paidMinor))
                LabeledContent("Остаток", value: ActiveSale.money(payment.dueMinor))
                if payment.state == "not_started" {
                    Picker("График", selection: $mode) { Text("Полностью").tag(0); Text("Аванс").tag(1); Text("Позже").tag(2) }.pickerStyle(.segmented).disabled(attemptedDeposit != nil)
                    if mode == 1 { TextField("Аванс, USD", text: $deposit).keyboardType(.decimalPad).disabled(attemptedDeposit != nil).businessInputSurface() }
                    Button(attemptedDeposit == nil ? "Подготовить график оплаты" : "Повторить подготовку") { Task { await prepare(detail.sale.totalMinor) } }.disabled(payBusy)
                }
                ForEach(payment.installments) { installment in
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Платёж", value: ActiveSale.money(installment.amountMinor))
                        LabeledContent("Остаток", value: ActiveSale.money(installment.dueMinor))
                        if installment.overdue { Text("Срок оплаты истёк").font(.caption).foregroundStyle(.orange) }
                        if installment.dueMinor == installment.amountMinor && payment.state != "review" {
                            Button(installment.active ? "Проверить тестовую сессию" : "Создать тестовую сессию") { Task { await checkout(installment.id) } }.disabled(payBusy)
                        }
                    }
                }
                if let session = payment.sessionID { Text("Сессия: " + session).font(.caption.monospaced()).textSelection(.enabled) }
            } else {
                Text("Статус платежа не подтверждён.").foregroundStyle(.secondary)
                Button("Восстановить ранее созданный график") { Task { await recoverPayment() } }.disabled(payBusy)
            }
            if let paymentMessage { Text(paymentMessage).font(.footnote).foregroundStyle(.secondary) }
            Button("Обновить статус из iumrah Pay") { Task { await refreshPayment() } }.disabled(payBusy)
            Text("Только sandbox. Сессия не списывает деньги. Платёжная ссылка и банковский шлюз Travel пока не подключены.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    @MainActor private func refresh(force: Bool) async {
        guard valid(), phase == .active, !busy, !refreshing, cadence.begin(force: force) else { return }
        refreshing = true; defer { refreshing = false }
        do {
            let status = try await client.activeSaleStatus(org, id: id)
            guard valid(), phase == .active, !Task.isCancelled, !busy, editor == nil else { return }
            guard status.id == id, status.revision >= (detail?.sale.revision ?? 0) else { throw KeplerOrganizations.Fault.unavailable }
            if force || snapshotStale || detail?.sale.revision != status.revision {
                let loaded = try await client.activeSale(org, id: id)
                guard valid(), phase == .active, !Task.isCancelled, !busy, editor == nil else { return }
                guard loaded.ok, loaded.sale.id == id, loaded.sale.revision >= status.revision,
                      loaded.sale.revision >= (detail?.sale.revision ?? 0) else { throw KeplerOrganizations.Fault.unavailable }
                if detail != loaded {
                    detail = loaded
                    onUpdate(loaded.sale)
                    lastSync = Date()
                }
            }
            if lastSync == nil || force || snapshotStale { lastSync = Date() }
            if snapshotStale { snapshotStale = false }
            if message != nil { message = nil }
            cadence.succeed()
            if status.state == "reserved" && !payBusy && (force || payRefreshAt == nil || Date().timeIntervalSince(payRefreshAt ?? .distantPast) >= 15) { await refreshPayment() }
        } catch {
            guard valid(), phase == .active, !Task.isCancelled, !busy, editor == nil else { return }
            let lost = activeSaleAccessLost(error)
            cadence.fail(accessLost: lost)
            if lost {
                detail = nil; payment = nil; viewDocument = nil; lastSync = nil
                connectOpen = false; connectSale = nil
            } else { payment = nil }
            let stale = detail != nil
            if snapshotStale != stale { snapshotStale = stale }
            let nextMessage = (stale ? "Показаны последние подтверждённые данные. Действия доступны после обновления. " : "") + activeSaleError(error)
            if message != nextMessage { message = nextMessage }
        }
    }
    @MainActor private func save(_ operation: () async throws -> ActiveSaleDetail) async throws {
        guard valid(), phase == .active, !busy, !snapshotStale else { throw KeplerOrganizations.Fault.denied }
        busy = true; defer { busy = false }
        let result = try await operation()
        guard valid(), phase != .background, !Task.isCancelled, result.ok, result.sale.id == id else { throw KeplerOrganizations.Fault.unavailable }
        detail = result; onUpdate(result.sale); lastSync = Date(); snapshotStale = false; editor = nil
    }
    @MainActor private func change(_ reserve: Bool) async {
        guard let detail else { return }
        do { try await save { try await client.changeSale(org, id: id, revision: detail.sale.revision, reserve: reserve) } }
        catch { message = activeSaleError(error) }
        if reserve { await refreshPayment() }
    }
    @MainActor private func document(_ slot: Int) async {
        guard valid(), phase == .active, !snapshotStale else { return }
        if detail?.travelers.first(where: { $0.slot == slot })?.pdfVersion != nil {
            viewDocument = Document(slot: slot, image: nil); return
        }
        do {
            let data = try await client.saleDocument(org, id: id, slot: slot)
            guard valid(), phase == .active, !Task.isCancelled, let image = UIImage(data: data) else { throw KeplerOrganizations.Fault.unavailable }
            viewDocument = Document(slot: slot, image: image)
        } catch { message = activeSaleError(error) }
    }
    @MainActor private func refreshPayment() async {
        guard valid(), phase == .active, !payBusy, !snapshotStale else { return }; payBusy = true; defer { payBusy = false; payRefreshAt = Date() }
        do { let r = try await client.salePayment(org, id: id); guard valid(), phase == .active, !Task.isCancelled, r.ok, r.sandbox else { return }; if payment != r { payment = r }; if paymentMessage != nil { paymentMessage = nil }; payRefreshAt = Date() }
        catch { if !Task.isCancelled { payment = nil; paymentMessage = activeSaleError(error) } }
    }
    @MainActor private func prepare(_ total: Int) async {
        guard valid(), phase == .active, !payBusy, !snapshotStale else { return }
        let n: Int
        if let attemptedDeposit { n = attemptedDeposit }
        else if mode == 0 { n = total }
        else if mode == 2 { n = 0 }
        else {
            guard let decimal = BusinessPlanningRules.price(deposit), decimal * 100 < Decimal(total) else { paymentMessage = "Введите аванс меньше общей суммы."; return }
            n = NSDecimalNumber(decimal: decimal * 100).intValue
        }
        attemptedDeposit = n; payBusy = true; defer { payBusy = false }
        do { let r = try await client.prepareSalePayment(org, id: id, deposit: n); guard valid(), phase == .active, r.ok, r.sandbox else { return }; if payment != r { payment = r }; if paymentMessage != nil { paymentMessage = nil }; payRefreshAt = Date() }
        catch { paymentMessage = activeSaleError(error) }
    }
    @MainActor private func recoverPayment() async {
        guard valid(), phase == .active, !payBusy, !snapshotStale else { return }
        payBusy = true; defer { payBusy = false }
        do {
            let r = try await client.recoverSalePayment(org, id: id)
            guard valid(), phase == .active, r.ok, r.sandbox else { return }
            if payment != r { payment = r }; if paymentMessage != nil { paymentMessage = nil }
        } catch { paymentMessage = activeSaleError(error) }
    }
    @MainActor private func checkout(_ installment: String) async {
        guard valid(), phase == .active, !payBusy, !snapshotStale else { return }; payBusy = true; defer { payBusy = false }
        do { let r = try await client.checkoutSalePayment(org, id: id, installment: installment); guard valid(), phase == .active, r.ok, r.sandbox else { return }; if payment != r { payment = r }; if paymentMessage != nil { paymentMessage = nil }; payRefreshAt = Date() }
        catch { paymentMessage = activeSaleError(error) }
    }
}

private struct ActiveSaleContactEditor: View {
    @State var initial: ActiveSaleContact
    let save: (ActiveSaleContact) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        Form {
            Section("Данные для связи") {
                TextField("Имя", text: $initial.name).textContentType(.name).businessInputSurface()
                TextField("Основной (+998…)", text: $initial.phone).keyboardType(.phonePad).textContentType(.telephoneNumber).businessInputSurface()
                TextField("Резервный телефон (+998…)", text: $initial.backupPhone).keyboardType(.phonePad).businessInputSurface()
                TextField("Email (необязательно)", text: $initial.email).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).businessInputSurface()
            }
            Section("Куда отправить приглашение?") {
                ForEach(["sms","email","whatsapp"], id: \.self) { channel in
                    Toggle(channel == "sms" ? "SMS" : channel == "email" ? "Email" : "WhatsApp", isOn: Binding(get: { initial.channels.contains(channel) }, set: { on in
                        initial.channels.removeAll { $0 == channel }; if on { initial.channels.append(channel) }
                        initial.notificationConsent = false
                    }))
                }
                Toggle("Клиент согласен получить уведомления", isOn: $initial.notificationConsent).disabled(initial.channels.isEmpty)
                Text("Можно оставить каналы выключенными и показать клиенту только QR.").font(.footnote).foregroundStyle(.secondary)
                Text("Резервный телефон не получает приглашение и не даёт доступ к бронированию.").font(.footnote).foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
        }
        .onChange(of: initial.phone) { _, _ in initial.notificationConsent = false }
        .onChange(of: initial.email) { _, _ in initial.notificationConsent = false }
        .onChange(of: initial.backupPhone) { _, _ in initial.notificationConsent = false }
        .navigationTitle("Контакт").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { Task { busy = true; defer { busy = false }; do { try await save(initial) } catch { self.error = activeSaleError(error) } } }.disabled(!initial.ready || busy)
            }
        }.interactiveDismissDisabled(busy).privacySensitive()
    }
}

private struct ActiveSaleTravelerEditor: View {
    @State var initial: ActiveSalePassport
    let slot: Int
    let existingPDF: Bool
    let save: (ActiveSalePassport, [String]?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var camera = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var pages: [Data] = []
    @State private var consent = false
    @State private var processing = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        Form {
            Section("Документ") {
                Toggle("Клиент согласен на обработку паспорта", isOn: $consent)
                if ActiveSaleScan.cameraAvailable {
                    Button { camera = true } label: { Label("Сканировать паспорт", systemImage: "doc.viewfinder") }.disabled(!consent || processing || busy)
                }
                PhotosPicker(selection: $photos, maxSelectionCount: 4, matching: .images) { Label("Выбрать страницы паспорта", systemImage: "photo.on.rectangle.angled") }.disabled(!consent || processing || busy)
                if processing { ProgressView("Распознавание…") }
                if !pages.isEmpty {
                    Label("PDF · \(pages.count) стр. после сохранения", systemImage: "doc.text").font(.subheadline)
                    ForEach(pages.indices, id: \.self) { index in
                        if let image = UIImage(data: pages[index]) { Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12)) }
                    }
                } else if existingPDF { Label("Ранее сохранённый PDF", systemImage: "doc.badge.checkmark").font(.subheadline) }
                Text("Сканируйте 1–4 страницы, включая фото и MRZ. PDF формируется сервером. Без скана анкета сохраняется как ручная; документ потребуется для визы. Проверьте каждое поле.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Паспортные данные") {
                TextField("Имя латиницей", text: $initial.firstName).businessInputSurface()
                TextField("Фамилия латиницей", text: $initial.lastName).businessInputSurface()
                TextField("Номер паспорта", text: $initial.passport).textInputAutocapitalization(.characters).autocorrectionDisabled().businessInputSurface()
                TextField("Гражданство (UZB)", text: $initial.nationality).textInputAutocapitalization(.characters).autocorrectionDisabled().businessInputSurface()
                Picker("Пол", selection: $initial.sex) { Text("M").tag("M"); Text("F").tag("F"); Text("X").tag("X") }
                TextField("Дата рождения · ГГГГ-ММ-ДД", text: $initial.birth).keyboardType(.numbersAndPunctuation).businessInputSurface()
                TextField("Срок действия · ГГГГ-ММ-ДД", text: $initial.expiry).keyboardType(.numbersAndPunctuation).businessInputSurface()
                TextField("Страна выдачи (необязательно)", text: Binding(get: { initial.issuingCountry ?? "" }, set: { initial.issuingCountry = $0 })).textInputAutocapitalization(.characters).businessInputSurface()
                TextField("Дата выдачи · ГГГГ-ММ-ДД", text: Binding(get: { initial.issueDate ?? "" }, set: { initial.issueDate = $0 })).businessInputSurface()
                TextField("Место рождения (необязательно)", text: Binding(get: { initial.placeOfBirth ?? "" }, set: { initial.placeOfBirth = $0 })).businessInputSurface()
                Toggle("Поля сверены с паспортом", isOn: $initial.verified)
            }.disabled(!consent || processing || busy)
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Паломник \(slot)").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { Task {
                    busy = true; defer { busy = false }
                    do { try await save(initial, pages.isEmpty ? nil : pages.map { $0.base64EncodedString() }) } catch { message = activeSaleError(error) }
                } }.disabled(!consent || !initial.ready || busy || processing)
            }
        }
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $camera) {
            ActiveSaleCamera { data in
                camera = false
                if let data { Task { await scan(data) } } else { message = "Сканирование отменено. Выберите не более четырёх страниц или введите данные вручную." }
            }.ignoresSafeArea()
        }
        #endif
        .task(id: photos) {
            guard !photos.isEmpty, consent else { return }
            do {
                var data: [Data] = []
                for photo in photos {
                    guard let item = try await photo.loadTransferable(type: Data.self) else { throw KeplerOrganizations.Fault.invalid }
                    data.append(item)
                }
                await scan(data)
            } catch { message = "Не удалось открыть страницы."; }
        }
        .onChange(of: initial) { before, after in
            var old = before; var new = after; old.verified = false; new.verified = false
            if old != new && initial.verified { initial.verified = false }
        }
        .onChange(of: phase) { _, next in if next == .background { pages = []; initial = ActiveSalePassport(); consent = false; photos = []; camera = false } }
        .interactiveDismissDisabled(busy).privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }
    @MainActor private func scan(_ data: [Data]) async {
        guard consent, !processing else { return }; processing = true; defer { processing = false }
        guard let result = await ActiveSaleScan.processed(data), !Task.isCancelled, consent, phase != .background else { message = "Не удалось обработать страницу. Повторите снимок."; return }
        pages = result.pages
        if let parsed = result.passport { initial = parsed; message = "MRZ распознана. Проверьте данные по оригиналу." }
        else { initial.verified = false; message = "MRZ не распознана надёжно. Заполните данные вручную." }
    }
}
