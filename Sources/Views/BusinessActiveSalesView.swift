import SwiftUI
import UIKit
import PhotosUI

func activeSaleError(_ error: Error) -> String {
    if let fault = error as? AgencySalesContract.Rejected {
        switch fault.code {
        case "SALE_CHANGED", "SALE_CHANGED_OR_CAPACITY": return "Продажа изменилась на другом устройстве или мест недостаточно. Обновите данные."
        case "HOLD_UNAVAILABLE": return "Места занять не удалось. Проверьте остаток мест и дату выезда."
        case "PORTAL_CHECK_REQUIRED", "PORTAL_CHECK_CONFLICT": return "Обновите продажу и сверьте документы и оплату."
        case "DUPLICATE_PASSPORT": return "Этот паспорт уже указан у другого паломника в продаже."
        case "INVALID_DOCUMENT": return "Не удалось сохранить скан. Выберите до четырёх чётких страниц."
        case "SCAN_CONSENT_REQUIRED": return "Уточните согласие и срок хранения скана."
        case "BACKUP_CONTACT_REQUIRED", "INVALID_CONTACT": return "Укажите два разных номера в международном формате."
        case "ERASE_SCAN_FIRST": return "К анкете привязан другой документ. Сначала удалите его версии в карточке паломника."
        case "SALE_CHANGED_OR_SCANS_REMOVED": return "Состав документов изменился. Обновите продажу."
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

func activeSaleAccessLost(_ error: Error) -> Bool {
    if let rejected = error as? AgencySalesContract.Rejected { return [401, 403, 404].contains(rejected.status) }
    guard let fault = error as? KeplerOrganizations.Fault else { return false }
    switch fault { case .login, .denied: return true; default: return false }
}

func activeSaleMembershipDenied(_ error: Error) -> Bool {
    if let rejected = error as? AgencySalesContract.Rejected { return rejected.status == 403 }
    if let fault = error as? KeplerOrganizations.Fault, case .denied = fault { return true }
    return false
}

@MainActor
struct BusinessActiveSalesView: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: () -> Bool
    var onAccessDenied: @MainActor () async -> Void = {}
    var embedded = false
    var onOpenRegistry: (() -> Void)? = nil
    var onDetailChange: (Bool) -> Void = { _ in }
    var tabVisible = true
    @Environment(\.scenePhase) private var phase
    @StateObject private var cadence = AgencyPollingCadence(interval: 6)
    @State private var listRevision: Int?
    @State private var sales: [ActiveSale] = []
    @State private var more = false
    @State private var ready = false
    @State private var reads = AgencyWorkspaceReads()
    @State private var accessDenied = false
    @State private var message: String?
    // A second visit to the same sale is a separate navigation lifetime.
    private struct SaleRoute: Hashable { let id = UUID(); let saleID: String }
    private struct CreationRoute: Identifiable { let id = UUID() }
    @State private var selected: SaleRoute?
    @State private var creation: CreationRoute?
    private var creating: Bool { creation != nil }
    private var listVisible: Bool { tabVisible && phase == .active && selected == nil && !creating }
    @State private var query = ""
    private var filtered: [ActiveSale] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return sales }
        return sales.filter { sale in
            sale.title.localizedStandardContains(term) || sale.stateTitle.localizedStandardContains(term) ||
                sale.sandboxMode?.exampleLabel.localizedStandardContains(term) == true
        }
    }
    var body: some View {
        List {
            if let onOpenRegistry {
                Button(action: onOpenRegistry) {
                    Label("Реестр броней", systemImage: "rectangle.stack")
                }
            }
            Section {
                Button { creation = CreationRoute() } label: { Label("Новая продажа", systemImage: "plus.circle.fill").font(.headline) }.disabled(accessDenied).accessibilityIdentifier("sale.create")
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
                if ready && !sales.isEmpty && filtered.isEmpty && message == nil {
                    ContentUnavailableView.search(text: query)
                }
                ForEach(filtered) { sale in
                    Button { selected = SaleRoute(saleID: sale.id) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: sale.state == "reserved" ? "checkmark.seal.fill" : "ticket").font(.title2).foregroundStyle(sale.state == "reserved" ? Color.green : Color.accentColor)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(sale.title).font(.headline).foregroundStyle(.primary)
                                Text("\(sale.party) чел. · \(sale.stateTitle)").font(.subheadline).foregroundStyle(.secondary)
                                if let mode = sale.sandboxMode {
                                    Text(mode.exampleLabel).font(.caption).foregroundStyle(.secondary)
                                }
                                if sale.deliveryAttention == true {
                                    Label("Проверьте доставку", systemImage: "exclamationmark.bubble")
                                        .font(.footnote.weight(.medium)).foregroundStyle(.primary)
                                }
                            }
                            Spacer()
                            Text(ActiveSale.money(sale.netTotalMinor)).font(.subheadline.monospacedDigit()).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }.padding(.vertical, 5)
                    }.buttonStyle(.plain)
                }
                if more { Text("Показаны 200 последних продаж.").font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(embedded ? "Бронирования" : "Активные продажи").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(embedded && selected == nil ? .visible : .hidden, for: .tabBar)
        .onChange(of: selected != nil) { _, open in onDetailChange(open) }
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, prompt: "Пакет, статус или оформление")
        .refreshable { await refresh(force: true) }
        .task(id: listVisible) {
            guard listVisible else { return }
            while !Task.isCancelled && valid() {
                if selected == nil && !creating { await refresh(force: false) }
                try? await Task.sleep(for: .seconds(6))
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                reads.invalidate()
                sales = []; ready = false; creation = nil; message = nil; more = false; cadence.reset()
            }
        }
        .onChange(of: listVisible) { _, visible in
            guard !visible else { return }
            reads.invalidate()
            // An interrupted first read should not leave a blank list waiting
            // for the next tick. Keep backoff and the last successful snapshot.
            if !ready && message == nil { cadence.reset() }
        }
        .sheet(item: $creation) { route in
            NavigationStack {
                ActiveSaleCreateView(client: client, org: org, valid: { valid() && creation?.id == route.id },
                                     onAccessDenied: onAccessDenied) { id in
                    guard valid(), creation?.id == route.id else { return }
                    creation = nil; selected = SaleRoute(saleID: id)
                }
            }
        }
        .navigationDestination(item: $selected) { route in
            ActiveSaleFlowView(client: client, org: org, id: route.saleID, valid: { valid() && selected == route },
                               onAccessDenied: onAccessDenied, onUpdate: { sale in
                guard valid(), selected == route, sale.id == route.saleID else { return }
                if let index = sales.firstIndex(where: { $0.id == sale.id }) {
                    var updated = sale
                    // The attention flag belongs to the versioned list, not to a passport update.
                    if sale.state == "reserved", sale.deliveryAttention == nil {
                        updated.deliveryAttention = sales[index].deliveryAttention
                    }
                    if sales[index] != updated && sales[index].revision <= sale.revision { sales[index] = updated }
                } else { sales.insert(sale, at: 0) }
            }).id(route.id)
        }
        .privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }
    @MainActor private func refresh(force: Bool) async {
        guard valid(), listVisible, !reads.inFlight,
              cadence.begin(force: force), let key = reads.begin() else { return }
        defer { reads.finish(key) }
        do {
            if !force, ready, let listRevision {
                let current = try await client.saleClock(org)
                guard valid(), !Task.isCancelled, listVisible, reads.generation == key else { return }
                if current == listRevision {
                    if message != nil { message = nil }
                    cadence.succeed()
                    return
                }
            }
            let (items, more, revision) = try await client.activeSales(org)
            guard valid(), !Task.isCancelled, phase == .active, reads.generation == key,
                  selected == nil, !creating else { return }
            listRevision = revision
            if sales != items { sales = items }
            if self.more != more { self.more = more }
            if !ready { ready = true }
            if accessDenied { accessDenied = false }
            if message != nil { message = nil }
            cadence.succeed()
        } catch {
            guard valid(), phase == .active, !Task.isCancelled, reads.generation == key,
                  selected == nil, !creating else { return }
            let lost = activeSaleAccessLost(error)
            cadence.fail(accessLost: lost)
            if lost { sales = []; ready = false; more = false; accessDenied = true }
            let nextMessage = (ready ? "Показан последний подтверждённый список. " : "") + activeSaleError(error)
            if message != nextMessage { message = nextMessage }
            if activeSaleMembershipDenied(error) { await onAccessDenied() }
        }
    }
}

@MainActor
struct ActiveSaleClientDestination: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let id: String
    let valid: () -> Bool
    let onAccessDenied: @MainActor () async -> Void
    let focus: ActiveSaleClientPage.Row
    var body: some View {
        ActiveSaleFlowView(client: client, org: org, id: id, valid: valid, onAccessDenied: onAccessDenied, focus: focus)
    }
}

@MainActor
private struct ActiveSaleFlowView: View {
    let client: KeplerOrganizations; let org: KeplerOrganizations.Organization; let id: String; let valid: () -> Bool
    let onAccessDenied: @MainActor () async -> Void
    var onUpdate: (ActiveSale) -> Void = { _ in }
    var focus: ActiveSaleClientPage.Row? = nil
    @State private var focused = false
    @State private var changedNotice = false
    @State private var card: ActiveSaleTraveler?
    @State private var portalOpen = false
    @State private var journeyOpen = false
    @State private var departureOpen = false
    @State private var sampleApproval: SampleApproval?
    @State private var sampleDocument: SampleReceipt?
    @State private var pendingCommand: SaleSandbox.Command?
    @State private var financeOpen = false
    @State private var collectionOpen = false
    @State private var seats: ActiveSaleInventory?
    @State private var measuredAt = ContinuousClock.now
    @State private var erasure: Erasure?
    private struct Erasure { let slot, revision: Int }
    @StateObject private var cadence = AgencyPollingCadence(interval: 3)
    @Environment(\.scenePhase) private var phase
    @State private var detail: ActiveSaleDetail?
    @State private var payment: ActiveSalePayment?
    @State private var paymentMessage: String?
    @State private var message: String?
    @State private var lastSync: Date?
    @State private var reads = AgencyWorkspaceReads()
    @State private var snapshotStale = false
    @State private var busy = false
    @State private var editor: Edit?
    @State private var cancel = false
    @State private var reserve = false
    @State private var deposit = ""
    @State private var mode = 0
    @State private var attemptedDeposit: Int?
    @State private var payBusy = false
    @StateObject private var payCadence = AgencyPollingCadence(interval: 15, maximum: 120)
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
                    if changedNotice {
                        Text("Продажа изменилась с момента открытия списка. Выберите актуальную анкету.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let ledger = detail.sandbox {
                        SaleFulfillmentSections(detail: detail, ledger: ledger,
                            busy: busy || pendingCommand != nil,
                            approval: $sampleApproval, document: $sampleDocument) { command in
                                Task { await sendSample(command) }
                            }
                        if pendingCommand != nil && !busy {
                            Section {
                                Button("Проверить и повторить") {
                                    if let command = pendingCommand { Task { await sendSample(command) } }
                                }
                                Text("Повтор использует номер предыдущего запроса.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    } else if detail.sale.sandboxMode == nil {
                        regularSections(detail)
                    }
                }.disabled(snapshotStale)
            } else if message == nil { ProgressView() }
            if let message {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("Обновить") { Task { await refresh(force: true) } }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: detail?.sale.revision) { _, _ in sampleApproval = nil }
        .navigationTitle("Продажа").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
    }

    @ViewBuilder private func regularSections(_ detail: ActiveSaleDetail) -> some View {
        if detail.sale.state != "cancelled" {
            contactSection(detail)
            passportsSection(detail)
            ActiveSalePortalSection(detail: detail, busy: busy || payBusy, editing: $portalOpen) { command in
                try await save { try await client.saveSalePortal(org, id: id, command: command) }
            }
        }
        reservationSection(detail)
    }

    private func sendSample(_ command: SaleSandbox.Command) async {
        guard let snapshot = detail, let ledger = snapshot.sandbox,
              ledger.allowed.contains(command.action), snapshot.sale.revision == command.expectedRevision,
              pendingCommand == nil || pendingCommand == command, !busy, valid(), phase == .active else { return }
        pendingCommand = command
        do {
            try await save { try await client.advanceSampleSale(org, sale: snapshot.sale, command: command) }
            pendingCommand = nil
        } catch {
            guard valid(), !Task.isCancelled, phase == .active else { return }
            if let rejection = error as? AgencySalesContract.Rejected, [400,409,422].contains(rejection.status) {
                pendingCommand = nil
                await refresh(force: true)
                if !snapshotStale {
                    message = rejection.status == 409 ? "Продажа изменилась. Проверьте обновлённые данные." : "Проверьте сумму и доступное действие."
                }
            } else if !activeSaleAccessLost(error) {
                message = "Сервер не подтвердил действие. Проверьте журнал перед повтором."
            }
        }
    }

    private var lifecycleLayer: some View {
        saleList
        .sheet(item: $sampleDocument) { SampleReceiptPreview(receipt: $0) }
        .confirmationDialog(sampleApproval?.title ?? "Подтверждение",
            isPresented: Binding(get: { sampleApproval != nil }, set: { if !$0 { sampleApproval = nil } }),
            titleVisibility: .visible, presenting: sampleApproval) { approval in
            Button(approval.title, role: approval.command.action == .cancel ? .destructive : nil) {
                Task { await sendSample(approval.command) }
            }.accessibilityIdentifier("sale.approve")
            Button("Отмена", role: .cancel) {}
        } message: { approval in
            Text(approval.message)
        }
        .refreshable { await refresh(force: true) }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled && valid() {
                if !busy && editor == nil && viewDocument == nil && !connectOpen && !portalOpen && !financeOpen && !collectionOpen && !journeyOpen && !departureOpen && sampleApproval == nil && sampleDocument == nil && erasure == nil && !reserve && !cancel { await refresh(force: false) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                reads.invalidate()
                editor = nil; viewDocument = nil; detail = nil; payment = nil; lastSync = nil
                message = nil; snapshotStale = false; paymentMessage = nil; payCadence.reset()
                reserve = false; cancel = false; cadence.reset()
                portalOpen = false; journeyOpen = false; departureOpen = false; sampleDocument = nil; sampleApproval = nil; erasure = nil; card = nil; seats = nil; changedNotice = false
                connectOpen = false; connectSale = nil
            }
        }
    }

    private var navigationLayer: some View {
        lifecycleLayer
        .navigationDestination(isPresented: $departureOpen) {
            if let sale = detail?.sale, sale.sandboxMode == nil, sale.state == "reserved", org.managesDepartureWork {
                AgencyDepartureWorkView(client: client, org: org, id: sale.groupID.uppercased(),
                                        valid: { valid() && departureOpen }).toolbar(.hidden, for: .tabBar)
            }
        }
        .onChange(of: departureOpen) { _, open in
            reads.invalidate()
            if !open { Task { await refresh(force: true) } }
        }
        .navigationDestination(isPresented: $journeyOpen) {
            if let sale = detail?.sale, sale.state == "reserved" {
                JourneyWorkView(client: client, org: org, id: sale.groupID.uppercased(), saleID: sale.id,
                                valid: { valid() && journeyOpen }).toolbar(.hidden, for: .tabBar)
            }
        }
        .onChange(of: journeyOpen) { _, open in
            reads.invalidate()
            if !open { Task { await refresh(force: true) } }
        }
        .navigationDestination(isPresented: $collectionOpen) {
            PayCollectionView(client: client, org: org, saleID: id, valid: { valid() && collectionOpen })
        }
        .onChange(of: collectionOpen) { _, open in
            reads.invalidate()
            if !open { Task { await refresh(force: true) } }
        }
        .navigationDestination(isPresented: $financeOpen) {
            AgencyFinanceView(client: client, org: org, valid: { valid() && financeOpen }, saleID: id)
        }
        .onChange(of: financeOpen) { _, open in
            reads.invalidate()
            if !open { Task { await refresh(force: true) } }
        }
        .navigationDestination(isPresented: $connectOpen) {
            if let sale = connectSale, sale.state == "reserved" {
                ActiveSaleConnectView(client: client, org: org, sale: sale, valid: { valid() && connectOpen })
            } else {
                // Keep reservation navigation safe after backgrounding; the parent reloads on resume.
                ProgressView("Открытие бронирования…")
                    .toolbar(.hidden, for: .tabBar)
            }
        }
    }

    private var sheetsLayer: some View {
        navigationLayer
        .sheet(item: $card) { selected in
            NavigationStack {
                if let detail, let person = detail.travelers.first(where: { $0.slot == selected.slot }),
                   person.fields == selected.fields, !snapshotStale {
                    ActiveSalePersonCard(person: person, detail: detail)
                } else {
                    ContentUnavailableView("Анкета изменилась", systemImage: "person.crop.circle.badge.exclamationmark",
                        description: Text("Закройте карточку и откройте её заново из продажи."))
                }
            }.privacySensitive().overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
        }
        .sheet(item: $editor) { edit in editorSheet(edit) }
        .sheet(item: $viewDocument) { document in documentSheet(document) }
    }

    private func editorSheet(_ edit: Edit) -> some View {
        NavigationStack {
            if edit.slot == 0 {
                ActiveSaleContactEditor(initial: edit.contact ?? ActiveSaleContact()) { value, retryRevision in
                    try await saveEditor(edit) {
                        try await client.saveSaleContact(org, id: id, revision: retryRevision ?? edit.revision, contact: value.cleaned)
                    }
                }
            } else {
                ActiveSaleTravelerEditor(initial: edit.traveler?.fields ?? ActiveSalePassport(), slot: edit.slot,
                    existingPDF: edit.traveler?.pdfVersion != nil, startDay: detail?.sale.startDay ?? 0) { fields, pages, consent, scanConsent, days, retryRevision in
                    try await saveEditor(edit) { try await client.saveSaleTraveler(org, id: id, revision: retryRevision ?? edit.revision, slot: edit.slot,
                        fields: fields, pages: pages, consent: consent, scanConsent: scanConsent, retentionDays: days) }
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
                    .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
                    .task {
                        guard let record = detail?.travelers.first(where: { $0.slot == document.slot }),
                              let until = record.scansExpireAt else { viewDocument = nil; return }
                        while !Task.isCancelled && viewDocument?.id == document.id && valid() {
                            let left = Double(until) - Date().timeIntervalSince1970
                            if left <= 0 { break }
                            do {
                                try await Task.sleep(for: .seconds(min(left, 8)))
                                let latest = try await client.activeSaleStatus(org, id: id).sale
                                guard latest.revision == detail?.sale.revision && latest.state != "cancelled" else { break }
                            } catch { break }
                        }
                        if viewDocument?.id == document.id { viewDocument = nil }
                    }
            } else {
                ActiveSalePDFViewer(client: client, org: org, saleID: id, slot: document.slot,
                    valid: { valid() && viewDocument?.id == document.id },
                    expiresAt: detail?.travelers.first(where: { $0.slot == document.slot })?.scansExpireAt)
            }
        }
    }

    private var dialogsLayer: some View {
        sheetsLayer
        .confirmationDialog("Удалить все версии скана?", isPresented: Binding(
            get: { erasure != nil }, set: { if !$0 { erasure = nil } }), titleVisibility: .visible, presenting: erasure) { action in
                Button("Удалить все версии", role: .destructive) {
                    Task { await removeScans(action) }
                }
        } message: { _ in
            Text("Скан станет недоступен на всех устройствах. Анкета и оплата сохранятся. Уже выгруженные копии останутся у получателей.")
        }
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
                Text(ActiveSale.money(detail.sale.netTotalMinor)).font(.largeTitle.weight(.semibold).monospacedDigit())
                if let reduction = detail.sale.reductionMinor, reduction > 0 {
                    LabeledContent("Изначально", value: ActiveSale.money(detail.sale.totalMinor))
                    LabeledContent("Снижение стоимости", value: ActiveSale.money(reduction))
                }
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
            } else if let c = detail.contact {
                Text(c.name)
                LabeledContent("Основной", value: c.phone)
                if !c.backupPhone.isEmpty { LabeledContent("Резервный", value: c.backupPhone) }
                if !c.email.isEmpty { LabeledContent("Почта", value: c.email) }
            }
            if detail.sale.state == "draft", detail.contact != nil, detail.contact?.ready != true {
                Text("Проверьте основной и резервный номера.").font(.footnote).foregroundStyle(.secondary)
            }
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
        let draft = detail.sale.state == "draft"
        let verified = traveler?.verifiedAt != nil && traveler?.fields.verified == true
        let name = traveler.map { $0.fields.firstName + " " + $0.fields.lastName } ?? "Паломник \(slot)"
        return HStack(spacing: 14) {
            Button {
                if let traveler { card = traveler }
                else if draft { editor = Edit(slot: slot, revision: detail.sale.revision, contact: nil, traveler: nil) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(name, systemImage: verified ? "checkmark.circle" : "person.text.rectangle")
                    Text(traveler == nil ? "Сканирование или ручной ввод" : verified ? "Проверено" : "Нужна сверка")
                        .font(.caption).foregroundStyle(.secondary)
                    if traveler?.scansQuarantined == true {
                        Text("Старый скан закрыт. Удалите его перед заменой.").font(.caption).foregroundStyle(.secondary)
                    } else if let until = traveler?.scansExpireAt, traveler?.hasDocument == true {
                        Text("Скан до " + Date(timeIntervalSince1970: Double(until)).formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.borderless).disabled(!draft && traveler == nil)
            if let traveler {
                if traveler.hasDocument {
                    Button { Task { await document(slot) } } label: { Image(systemName: "doc.viewfinder").font(.title3).frame(minWidth: 38,minHeight: 44) }
                        .buttonStyle(.borderless).accessibilityLabel("Просмотреть документ \(slot)")
                }
                if draft || traveler.needsErasure {
                    Menu {
                        if draft {
                            Button {
                                editor = Edit(slot: slot, revision: detail.sale.revision, contact: nil, traveler: traveler)
                            } label: { Label("Редактировать анкету", systemImage: "pencil") }
                        }
                        if traveler.needsErasure {
                            Button(role: .destructive) { erasure = Erasure(slot: slot, revision: detail.sale.revision) }
                                label: { Label("Удалить сканы", systemImage: "trash") }
                        }
                    } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 38,minHeight: 44) }
                    .accessibilityLabel("Действия с анкетой " + name)
                }
            }
        }.padding(.vertical, 4).disabled(busy || payBusy)
    }

    @ViewBuilder private func reservationSection(_ detail: ActiveSaleDetail) -> some View {
        if detail.sale.state == "draft" {
            Section("Бронирование") {
                ActiveSaleHoldControls(inventory: seats, measuredAt: measuredAt, party: detail.sale.party,
                    ready: detail.formsReady && detail.portal?.canReserve == true, busy: busy,
                    renew: { Task { await renew(detail.sale.revision) } }, reserve: { reserve = true })
                Text("Резервирует места в группе компании. Не подтверждает отель, авиабилет или визу.").font(.footnote).foregroundStyle(.secondary)
                Button("Отменить черновик", role: .destructive) { cancel = true }.disabled(busy)
            }
        } else if detail.sale.state == "reserved" {
            if org.managesDepartureWork {
                Section {
                    Button { departureOpen = true } label: {
                        Label("Управление выездом", systemImage: "calendar")
                    }.disabled(payBusy || busy || snapshotStale)
                }
            }
            JourneySaleLink(client: client, org: org, sale: detail.sale, valid: valid, isOpen: $journeyOpen)
                .disabled(payBusy || busy || snapshotStale)
            Section("Расчёты с клиентом") {
                if let paid = detail.sale.cashPaidMinor, let due = detail.sale.cashDueMinor {
                    LabeledContent("Принято", value: ActiveSale.money(paid))
                    LabeledContent("К оплате", value: ActiveSale.money(due))
                }
                if org.showsFinance && !org.isPendingOwner {
                    Button { collectionOpen = true } label: { Label("iumrah Pay", systemImage: "qrcode") }
                        .disabled(payBusy || busy)
                    Button { financeOpen = true } label: { Label("Касса и журнал", systemImage: "banknote") }
                        .disabled(payBusy || busy)
                }
            }
            if ActiveSalePayment.legacyDiagnostics { paymentSection(detail) }
            Section("Подключение клиента") {
                Button { connectSale = detail.sale; connectOpen = true } label: { Label("Завершить и открыть QR", systemImage: "qrcode") }.disabled(busy || payBusy || detail.portal?.canFinish != true)
                Text("Можно завершить с неоплаченной или частично оплаченной бронью. Статус оплаты остаётся отдельным.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func paymentSection(_ detail: ActiveSaleDetail) -> some View {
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
            Text("Только sandbox. Старый тестовый график не изменяет баланс брони.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private func canReceive(_ key: UUID) -> Bool {
        reads.generation == key && valid() && phase == .active && !Task.isCancelled &&
            !busy && editor == nil && viewDocument == nil && !connectOpen && !portalOpen && !financeOpen && !collectionOpen && !journeyOpen && !departureOpen && sampleApproval == nil && sampleDocument == nil && erasure == nil && !reserve && !cancel
    }

    @MainActor private func refresh(force: Bool) async {
        guard canReceive(reads.generation), !payBusy, !reads.inFlight,
              cadence.begin(force: force), let key = reads.begin() else { return }
        defer { reads.finish(key) }
        do {
            // The detail endpoint already includes the revision. A cold open
            // needs only one GET. Later checks use the small status response.
            let response: ActiveSaleDetail?
            if detail != nil {
                let info = try await client.activeSaleStatus(org, id: id)
                let status = info.sale
                guard canReceive(key) else { return }
                guard status.id == id, status.revision >= (detail?.sale.revision ?? 0) else { throw KeplerOrganizations.Fault.unavailable }
                let now = info.inventory?.now ?? Int(Date().timeIntervalSince1970)
                let expired = detail?.travelers.contains { $0.hasDocument && ($0.scansExpireAt ?? 0) <= now } == true
                // Cash postings can move the balance independently of a sale edit.
                let moneyChanged = detail?.sale.cashPaidMinor != status.cashPaidMinor ||
                    detail?.sale.cashDueMinor != status.cashDueMinor ||
                    detail?.sale.cashRequestedMinor != status.cashRequestedMinor ||
                    detail?.sale.reductionMinor != status.reductionMinor
                if force || snapshotStale || detail?.sale.revision != status.revision || moneyChanged || expired {
                    let loaded = try await client.activeSale(org, id: id)
                    guard canReceive(key) else { return }
                    guard loaded.ok, loaded.sale.id == id, loaded.sale.revision >= status.revision else {
                        throw KeplerOrganizations.Fault.unavailable
                    }
                    response = loaded
                } else {
                    if status.state == "draft" { updateSeats(info.inventory) }
                    response = nil
                }
            } else {
                response = try await client.activeSale(org, id: id)
                guard canReceive(key) else { return }
            }
            if let loaded = response {
                guard loaded.ok, loaded.sale.id == id, loaded.sale.revision >= (detail?.sale.revision ?? 0) else {
                    throw KeplerOrganizations.Fault.unavailable
                }
                if detail != loaded {
                    updateSeats(loaded.inventory)
                    detail = loaded
                    if let pendingCommand, pendingCommand.expectedRevision < loaded.sale.revision {
                        self.pendingCommand = nil
                    }
                    if let focus, !focused {
                        focused = true
                        if focus.saleID == loaded.sale.id, focus.revision == loaded.sale.revision {
                            card = loaded.travelers.first(where: { $0.slot == focus.slot })
                        } else {
                            changedNotice = true
                        }
                    }
                    onUpdate(loaded.sale)
                    lastSync = Date()
                }
            }
            if lastSync == nil || force || snapshotStale { lastSync = Date() }
            if snapshotStale { snapshotStale = false }
            if message != nil { message = nil }
            cadence.succeed()
            if ActiveSalePayment.legacyDiagnostics, detail?.sale.state == "reserved", detail?.sandbox == nil, !payBusy, payCadence.begin(force: force) {
                await refreshPayment(silent: true)
            }
        } catch {
            guard canReceive(key) else { return }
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
            if activeSaleMembershipDenied(error) { await onAccessDenied() }
        }
    }
    @MainActor private func saveEditor(_ input: Edit, _ operation: () async throws -> ActiveSaleDetail) async throws {
        guard let base = detail, editor?.slot == input.slot else { throw CancellationError() }
        try await save {
            do { return try await operation() }
            catch let failure as AgencySalesContract.Rejected where failure.code == "SALE_CHANGED" {
                let key = reads.generation
                let latest = try await client.activeSale(org, id: id)
                guard valid(), phase == .active, !Task.isCancelled, reads.generation == key,
                      editor?.slot == input.slot, latest.sale.id == id, latest.sale.revision > base.sale.revision
                else { throw failure }
                let change = ActiveSaleEditConflict(base: base, latest: latest, editing: input.slot)
                detail = latest; updateSeats(latest.inventory); lastSync = Date(); onUpdate(latest.sale)
                throw change
            }
        }
    }
    @MainActor private func save(_ operation: () async throws -> ActiveSaleDetail) async throws {
        guard valid(), phase == .active, !busy, !snapshotStale else { throw KeplerOrganizations.Fault.denied }
        // A status request started before this write cannot replace its result.
        reads.invalidate()
        let key = reads.generation
        busy = true; defer { busy = false }
        do {
            let result = try await operation()
            guard valid(), phase != .background, !Task.isCancelled, reads.generation == key else { throw CancellationError() }
            guard result.ok, result.sale.id == id, result.sale.revision >= (detail?.sale.revision ?? 0) else {
                throw KeplerOrganizations.Fault.unavailable
            }
            updateSeats(result.inventory)
            message = nil
            detail = result; onUpdate(result.sale); lastSync = Date(); snapshotStale = false; editor = nil
        } catch {
            if reads.generation == key, valid(), !Task.isCancelled, activeSaleAccessLost(error) {
                editor = nil; detail = nil; payment = nil; lastSync = nil
                message = activeSaleError(error)
                cadence.fail(accessLost: true)
                if activeSaleMembershipDenied(error) { await onAccessDenied() }
            }
            throw error
        }
    }
    private func updateSeats(_ value: ActiveSaleInventory?) {
        if let value, let seats, value.unchanged(since: seats) { return }
        if seats == nil && value == nil { return }
        seats = value; measuredAt = .now
    }
    private func renew(_ revision: Int) async {
        do { try await save { try await client.renewSaleHold(org, id: id, revision: revision) } }
        catch { if valid(), phase == .active, !(error is CancellationError) { message = activeSaleError(error) } }
    }
    private func removeScans(_ action: Erasure) async {
        do {
            try await save { try await client.eraseSaleScans(org, id: id, revision: action.revision, slot: action.slot) }
        } catch { if valid(), phase == .active, !(error is CancellationError) { message = activeSaleError(error) } }
    }
    @MainActor private func change(_ reserve: Bool) async {
        guard let detail else { return }
        do {
            try await save { try await client.changeSale(org, id: id, revision: detail.sale.revision, reserve: reserve) }
            if reserve && ActiveSalePayment.legacyDiagnostics { await refreshPayment() }
        } catch {
            if valid(), phase == .active, !Task.isCancelled, !(error is CancellationError) { message = activeSaleError(error) }
        }
    }
    @MainActor private func document(_ slot: Int) async {
        let key = reads.generation
        guard canReceive(key), !snapshotStale, let revision = detail?.sale.revision else { return }
        if detail?.travelers.first(where: { $0.slot == slot })?.pdfVersion != nil {
            viewDocument = Document(slot: slot, image: nil); return
        }
        do {
            let data = try await client.saleDocument(org, id: id, slot: slot)
            guard canReceive(key), detail?.sale.revision == revision, !snapshotStale else { return }
            guard let image = UIImage(data: data) else { throw KeplerOrganizations.Fault.unavailable }
            viewDocument = Document(slot: slot, image: image)
        } catch {
            guard canReceive(key) else { return }
            message = activeSaleError(error)
            if activeSaleMembershipDenied(error) { await onAccessDenied() }
        }
    }

    @MainActor private func updatePayment(silent: Bool = false, writing: Bool = false,
                                          _ operation: () async throws -> ActiveSalePayment) async {
        guard canReceive(reads.generation), !payBusy, !snapshotStale, detail?.sale.state == "reserved" else { return }
        // Polls already own the detail read. User actions take precedence over
        // older reads, but no action can preempt an in-flight payment write.
        if !silent { reads.invalidate(); payBusy = true }
        let key = reads.generation
        defer { if !silent { payBusy = false } }
        do {
            let r = try await operation()
            guard canReceive(key), !snapshotStale, detail?.sale.state == "reserved" else { return }
            guard r.ok, r.sandbox else { throw KeplerOrganizations.Fault.unavailable }
            if payment != r { payment = r }
            if paymentMessage != nil { paymentMessage = nil }
            payCadence.succeed()
        } catch {
            guard canReceive(key), !snapshotStale else { return }
            let lost = activeSaleAccessLost(error)
            if (!writing || lost) && payment != nil { payment = nil }
            let nextMessage = activeSaleError(error)
            if paymentMessage != nextMessage { paymentMessage = nextMessage }
            payCadence.fail(accessLost: lost)
            if activeSaleMembershipDenied(error) { await onAccessDenied() }
        }
    }

    @MainActor private func refreshPayment(silent: Bool = false) async {
        await updatePayment(silent: silent) { try await client.salePayment(org, id: id) }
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
        attemptedDeposit = n
        await updatePayment(writing: true) { try await client.prepareSalePayment(org, id: id, deposit: n) }
    }
    @MainActor private func recoverPayment() async {
        await updatePayment(writing: true) { try await client.recoverSalePayment(org, id: id) }
    }
    @MainActor private func checkout(_ installment: String) async {
        await updatePayment(writing: true) { try await client.checkoutSalePayment(org, id: id, installment: installment) }
    }
}

private struct SaleConflictNotice: View {
    let conflict: ActiveSaleEditConflict
    let accept: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Section("Продажа изменена на другом устройстве") {
            Text(conflict.changes.joined(separator: "\n")).font(.subheadline)
            if conflict.retryRevision != nil {
                Text("Эта анкета не изменилась. Ваши правки остались в форме, проверьте их перед сохранением.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Продолжить редактирование", action: accept)
            } else {
                Text("Ваши правки не отправлены. При закрытии формы они будут сброшены.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Открыть актуальную продажу") { dismiss() }
            }
        }
    }
}

private struct ActiveSaleContactEditor: View {
    @State var initial: ActiveSaleContact
    let save: (ActiveSaleContact, Int?) async throws -> Void
    @State private var conflict: ActiveSaleEditConflict?
    @State private var retryRevision: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        ScrollViewReader { proxy in
            Form {
                if let issue = conflict {
                    SaleConflictNotice(conflict: issue) { retryRevision = issue.retryRevision; conflict = nil }
                        .id("changes")
                }
                Section("Данные для связи") {
                    TextField("Имя", text: $initial.name).textContentType(.name).businessInputSurface()
                    TextField("Основной (+998…)", text: $initial.phone).keyboardType(.phonePad).textContentType(.telephoneNumber).businessInputSurface()
                    TextField("Резервный телефон (+998…)", text: $initial.backupPhone).keyboardType(.phonePad).businessInputSurface()
                    if !initial.backupPhone.isEmpty && initial.cleaned.backupPhone == initial.cleaned.phone {
                        Text("Укажите другой резервный номер.").font(.footnote).foregroundStyle(.secondary)
                    }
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
                    if initial.channels.contains("whatsapp") {
                        Text("В WhatsApp на основной номер придут ссылка на поездку и уведомления о документах.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if initial.channels.isEmpty {
                        Text("Можно показать клиенту только QR.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Резервный телефон не получает приглашение и не даёт доступ к бронированию.").font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            }
            .onChange(of: initial.name) { _, _ in initial.notificationConsent = false }
            .onChange(of: initial.phone) { _, _ in initial.notificationConsent = false }
            .onChange(of: initial.email) { _, _ in initial.notificationConsent = false }
            .onChange(of: initial.backupPhone) { _, _ in initial.notificationConsent = false }
            .onChange(of: conflict) { _, issue in
                if issue != nil { proxy.scrollTo("changes", anchor: .top) }
            }
        }
        .navigationTitle("Контакт").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    Task {
                        busy = true; error = nil; defer { busy = false }
                        do { try await save(initial, retryRevision) }
                        catch let issue as ActiveSaleEditConflict { conflict = issue }
                        catch { self.error = activeSaleError(error) }
                    }
                }.disabled(!initial.ready || busy || conflict != nil)
            }
        }.interactiveDismissDisabled(busy).privacySensitive()
    }
}

private struct ActiveSaleTravelerEditor: View {
    @State var initial: ActiveSalePassport
    let slot: Int
    let existingPDF: Bool
    let startDay: Int
    let save: (ActiveSalePassport, [String]?, Bool, Bool, Int?, Int?) async throws -> Void
    @State private var conflict: ActiveSaleEditConflict?
    @State private var retryRevision: Int?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var camera = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var pages: [Data] = []
    @State private var consent = false
    @State private var processing = false
    @State private var scanConsent = false
    @State private var retentionDays = 30
    @State private var scanTask: Task<Void, Never>?
    @State private var captureID = UUID()
    @State private var hasOpened = false
    @State private var busy = false
    @State private var message: String?
    private var canScan: Bool { consent && scanConsent && !processing && !busy }
    private var canSave: Bool {
        conflict == nil && consent && !busy && !processing && (pages.isEmpty || scanConsent) && initial.ready(on: startDay)
    }
    @ViewBuilder private var documentControls: some View {
        Section("Документ") {
            Toggle("Клиент согласен на обработку паспорта", isOn: $consent).disabled(busy)
            if consent {
                Toggle("Клиент разрешает сохранить скан", isOn: $scanConsent).disabled(busy)
                if scanConsent {
                    Picker("Хранить до", selection: $retentionDays) {
                        ForEach([7,30,90], id: \.self) { days in Text("\(days) дней").tag(days) }
                    }.disabled(processing || busy)
                    if ActiveSaleScan.cameraAvailable {
                        Button { camera = true } label: { Label("Сканировать паспорт", systemImage: "doc.viewfinder") }.disabled(!canScan)
                    }
                    PhotosPicker(selection: $photos, maxSelectionCount: 4, matching: .images) {
                        Label("Выбрать страницы паспорта", systemImage: "photo.on.rectangle.angled")
                    }.disabled(!canScan)
                    if processing { ProgressView("Распознавание…") }
                    if !pages.isEmpty {
                        Label("PDF · \(pages.count) стр. после сохранения", systemImage: "doc.text").font(.subheadline)
                        ForEach(pages.indices, id: \.self) { index in
                            if let image = UIImage(data: pages[index]) {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .accessibilityLabel("Страница \(index + 1)")
                            }
                        }
                    }
                    Text("Добавьте от одной до четырёх страниц одного паспорта, включая разворот с фото. Проверьте распознанные поля по оригиналу.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Можно заполнить анкету вручную без загрузки документа.").font(.footnote).foregroundStyle(.secondary)
                }
                if existingPDF {
                    Text("PDF уже сохранён. Для всех версий действует самый ранний срок хранения. Удалить их можно в меню анкеты.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
    var body: some View {
        ScrollViewReader { proxy in
            Form {
                if let issue = conflict {
                    SaleConflictNotice(conflict: issue) { retryRevision = issue.retryRevision; conflict = nil }
                        .id("changes")
                }
                documentControls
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
                    if initial.verified && !initial.ready(on: startDay) {
                        Text("Проверьте поля и даты. Паспорт должен действовать на дату выезда.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.disabled(!consent || processing || busy)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .onChange(of: conflict) { _, issue in
                if issue != nil { proxy.scrollTo("changes", anchor: .top) }
            }
        }
        .navigationTitle("Паломник \(slot)").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { Task {
                    busy = true; defer { busy = false }
                    do {
                        try await save(initial.cleaned, pages.isEmpty ? nil : pages.map { $0.base64EncodedString() },
                                       consent, scanConsent && !pages.isEmpty, pages.isEmpty ? nil : retentionDays, retryRevision)
                    } catch let issue as ActiveSaleEditConflict {
                        conflict = issue; initial.verified = false
                    } catch { message = activeSaleError(error) }
                } }.disabled(!canSave)
            }
        }
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $camera) {
            ActiveSaleCamera { data in
                camera = false
                if let data { scanTask = Task { await scan { await ActiveSaleScan.processed(data) } } } else { message = "Сканирование отменено. Выберите не более четырёх страниц или введите данные вручную." }
            }.ignoresSafeArea()
        }
        #endif
        .task(id: photos) {
            let input = photos
            guard !input.isEmpty, canScan else { return }
            await scan { await ActiveSaleScan.processedPhotos(input) }
            if !Task.isCancelled && input == photos { photos = [] }
        }
        .onAppear {
            if !hasOpened { hasOpened = true; initial.verified = false }
        }
        .onChange(of: consent) { _, allowed in
            if !allowed { scanConsent = false; discardScan(); initial = ActiveSalePassport() }
        }
        .onChange(of: scanConsent) { _, allowed in
            if !allowed { discardScan() }
        }
        .onChange(of: initial) { before, after in
            var old = before; var new = after; old.verified = false; new.verified = false
            if old != new && initial.verified { initial.verified = false }
        }
        .onChange(of: phase) { _, next in
            if next == .background { discardScan(); initial = ActiveSalePassport(); consent = false }
        }
        .onDisappear { if !camera { scanTask?.cancel() } }
        .interactiveDismissDisabled(busy).privacySensitive()
        .overlay { if phase != .active { Rectangle().fill(.background).ignoresSafeArea() } }
    }
    private func discardScan() {
        captureID = UUID()
        scanTask?.cancel(); scanTask = nil; photos = []; pages = []; processing = false
        camera = false; initial.verified = false; message = nil
    }
    @MainActor private func scan(_ operation: () async -> ActiveSaleScan.Capture?) async {
        guard canScan, !Task.isCancelled else { return }
        let generation = UUID()
        captureID = generation
        processing = true; pages = []; initial = ActiveSalePassport(); message = nil
        defer { if generation == captureID { processing = false } }
        let result = await operation()
        guard captureID == generation, !Task.isCancelled, consent, scanConsent, phase != .background else { return }
        guard let result else { message = "Не удалось обработать страницы. Повторите съёмку или введите данные вручную."; return }
        if result.multiplePassports {
            message = "На снимках разные паспорта. Добавьте страницы одного паломника."
            return
        }
        pages = result.pages
        if let parsed = result.passport {
            initial = parsed
            message = "Данные распознаны. Сверьте каждое поле с оригиналом."
        } else {
            message = "Машиночитаемая зона не распознана. Заполните поля вручную или переснимите разворот."
        }
    }
}
