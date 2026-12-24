import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import UIKit
import ImageIO

/// Internal group workspace. Reuses the existing header capsules, cards,
/// typography, controls and navigation surface; no Root or tab-bar changes.
@MainActor
struct AgencyGroupWorkspaceView: View {
    typealias Ops = AgencyGroupContract
    typealias Sales = AgencySalesContract
    @ObservedObject var store: AgencyGroupStore
    let abortSales: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var section: Int
    let focusTaskID: String?
    @State private var connectSection = 0
    @State private var search = ""
    @State private var taskTitle = ""
    @State private var due = Date()
    @State private var label = ""
    @State private var booking = ""
    @State private var candidateID: UUID?
    @State private var target = ""
    @State private var matched = false
    @State private var inspected = false
    @State private var importer = false
    @State private var allRemotePages = false
    @State private var allLocalPages = false
    @State private var confirmExit = false
    @State private var retryingRead = false
    @State private var replaying = false
    @State private var importNotice: String?
    @State private var review: Review?
    private struct Review {
        let command: Ops.Command
        let revision: Int
        let title, description: String
        var candidate: UUID? = nil
    }
    init(store: AgencyGroupStore, abortSales: @escaping @MainActor () -> Void, initialSection: Int = 0, focusTaskID: String? = nil) {
        self.store = store; self.abortSales = abortSales; self.focusTaskID = focusTaskID
        _section = State(initialValue: initialSection)
    }
    private var active: Bool { phase == .active && store.current }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                BusinessHeaderPills(labels: ["Обзор", "Участники", "Документы", "Задачи", "Календарь"] + (store.logisticsEnabled ? ["Логистика"] : []) + (store.connectEnabled ? ["Connect"] : []), selected: section) {
                    clearSelection(); section = $0
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                        statusCard
                        if store.current, let s = store.state {
                            header(s)
                            switch section {
                            case 0: overview(s)
                            case 1: participants(s)
                            case 2: documents(s)
                            case 3: tasks(s)
                            case 4: calendar(s)
                            case 5 where store.logisticsEnabled:
                                AgencyLogisticsView(store: store, snapshot: s, prepareTask: { title in
                                    clearSelection(); taskTitle = title; section = 3
                                })
                            case 5, 6:
                                if store.connectEnabled {
                                    AgencyConnectView(store: store, snapshot: s, review: { command, title, detail in
                                        propose(command, in: s, title, detail)
                                    }, prepareTask: { title in
                                        clearSelection(); taskTitle = title; section = 3
                                    }, section: $connectSection)
                                }
                            default: calendar(s)
                            }
                        } else if !store.busy && active && !store.pending {
                            ContentUnavailableView("Нет подтверждённого снимка", systemImage: "arrow.clockwise")
                        }
                    }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.always)
                .refreshable { if active && !store.busy && !importer { clearSelection(); await store.refresh() } }
            }
            .background(BusinessDesign.background)
            .navigationTitle("Группа").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.pending ? "Выйти" : "Закрыть") {
                        if store.pending { confirmExit = true } else { finish() }
                    }.disabled(store.busy || importer)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        clearSelection()
                        Task { await store.refresh() }
                    } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Обновить группу").disabled(!active || store.busy || importer)
                }
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(store.busy || store.pending || importer)
        .fileImporter(isPresented: $importer, allowedContentTypes: [.pdf, .jpeg], allowsMultipleSelection: true) { result in
            guard store.current, phase != .background else { return }
            switch result {
            case .success(let urls):
                importNotice = nil
                Task { await store.stage(urls) }
            case .failure:
                importNotice = "Файлы не выбраны или недоступны."
            }
        }
        .confirmationDialog(review?.title ?? "Подтвердить действие?", isPresented: Binding(
            get: { review != nil }, set: { if !$0 { review = nil } }), titleVisibility: .visible, presenting: review) { item in
                Button("Подтвердить") {
                    review = nil; matched = false; inspected = false
                    Task { await store.submit(item.command, revision: item.revision, candidateID: item.candidate) }
                }
                Button("Отмена", role: .cancel) {}
            } message: { item in
                Text(item.description + "\nВерсия реестра: " + String(item.revision))
            }
        .alert("Выйти из операционного контура?", isPresented: $confirmExit) {
            Button("Не выходить", role: .cancel) {}
            Button("Выйти", role: .destructive) { abortSales(); finish() }
        } message: {
            Text("Незавершённый ключ хранится только в этой сессии. Сверьте его с Kepler перед новыми записями.")
        }
        .task { if active { await store.refresh() } }
        .task(id: phase) {
            while !Task.isCancelled && active {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                if active { store.tick() }
            }
        }
        .task(id: store.expiresAt) {
            do {
                try await Task.sleep(for: .seconds(max(0, store.expiresAt.timeIntervalSinceNow)))
                if !Task.isCancelled { finish() }
            } catch {}
        }
        .onChange(of: store.current) { _, current in if !current { abortSales(); finish() } }
            .onChange(of: phase) { _, next in if next == .background { abortSales(); finish() } }
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
        .onChange(of: store.status) { _, value in
            if value != .ready { matched = false; inspected = false; target = ""; review = nil }
        }
        .onDisappear { store.close() }
    }

    private func finish() {
        clearSelection(); candidateID = nil; search = ""; label = ""; taskTitle = ""; booking = ""
        store.close(); dismiss()
    }
    private func clearSelection() {
        review = nil; inspected = false; matched = false; target = ""; allLocalPages = false; allRemotePages = false; store.clearPreview(); store.clearProvider(); store.clearInvitation()
    }
    private func propose(_ command: Ops.Command, in s: Ops.Snapshot, _ title: String, _ detail: String, candidate: UUID? = nil) {
        guard active, store.permits(command, revision: s.revision) else { return }
        review = Review(command: command, revision: s.revision, title: title, description: detail, candidate: candidate)
    }
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Тестовый контур Kepler", systemImage: "shield.lefthalf.filled").font(.subheadline.weight(.semibold))
            Text("Только синтетические участники и файлы. Реальные паспорта и билеты не загружайте.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if store.busy && !retryingRead && !replaying && store.state == nil { Text("Получаем данные…").font(.footnote).foregroundStyle(BusinessDesign.muted) }
            if let s = store.state {
                Text("Версия " + String(s.revision) + " · " + AgencySalesPresentation.moment(s.asOf))
                    .font(.caption.monospacedDigit()).foregroundStyle(BusinessDesign.muted)
                if !store.fresh && !store.busy {
                    Text("Обновите перед записью. Данные могли измениться.").font(.footnote.weight(.medium))
                }
            }
            if let msg = store.message { Text(msg).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
            if store.pending {
                Label(store.status == .accepted ? "Запись принята, нужна сверка" :
                        store.status == .blocked ? "Конфликт операции" : "Результат неизвестен", systemImage: "exclamationmark.circle")
                    .font(.headline)
                if let key = store.requestReference {
                    Text("Ключ операции: " + key).font(.caption.monospaced()).textSelection(.enabled)
                }
                if store.mayReplay || replaying {
                    Button("Повторить исходный запрос") {
                        replaying = true
                        Task { defer { replaying = false }; await store.replay() }
                    }.buttonStyle(BusinessActionStyle(primary: false, isLoading: replaying))
                        .disabled(store.busy || replaying)
                }
                if store.status == .blocked {
                    Text("Записи заблокированы до сверки с сервером. Сохраните ключ для технической поддержки.")
                        .font(.footnote)
                }
            }
            if active && (retryingRead || (!store.fresh && !store.busy)) {
                Button("Обновить данные") {
                    clearSelection(); retryingRead = true
                    Task { defer { retryingRead = false }; await store.refresh() }
                }.buttonStyle(BusinessActionStyle(primary: false, isLoading: retryingRead))
                    .disabled(store.busy || retryingRead)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func header(_ s: Ops.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(s.group.name).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            Text(s.group.code + " · " + AgencySalesPresentation.day(s.group.start) + " — " + AgencySalesPresentation.day(s.group.end))
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            Text(store.organization.name).font(.caption).foregroundStyle(BusinessDesign.muted)
        }
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(BusinessDesign.muted).fixedSize(horizontal: false, vertical: true)
    }
    private func name(_ id: String, in s: Ops.Snapshot) -> String { s.sales.person(id)?.name ?? id }
    private func bookingLabel(_ b: Sales.Booking) -> String {
        b.status.title + " · " + String(b.people.count) + " чел. · " + b.id
    }
    @ViewBuilder private func overview(_ s: Ops.Snapshot) -> some View {
        AgencySeatsCard(group: s.group, breakdown: s.sales.seats(s.group), compact: false)
        let active = s.activeBookings
        VStack(alignment: .leading, spacing: 10) {
            heading("Готовность к выезду")
            LabeledContent("Активные участники", value: String(s.members.count))
            LabeledContent("Брони с готовыми документами", value: String(active.filter(\.documentsReady).count) + " / " + String(active.count))
            LabeledContent("Открытые задачи", value: String(s.tasks.filter { !$0.done }.count))
            LabeledContent("Приняли приглашение", value: String(s.members.filter(\.accepted).count) + " / " + String(s.members.count))
            hint("Готовность документов — только результат Kepler по каждой брони. Приглашения и задачи информативны; это не общая готовность поездки или подтверждение отправки документов.")
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        if store.logisticsEnabled {
            Button("Логистика группы") { clearSelection(); section = 5 }
                .buttonStyle(BusinessActionStyle(primary: false))
            hint("Размещение, транспорт и гиды: рабочий черновик и чтение тестовых заданий Kepler. Подтверждение услуг здесь не выполняется.")
        }
        if store.connectEnabled {
            Button("Group Connect и сопровождение") { clearSelection(); connectSection = 0; section = store.logisticsEnabled ? 6 : 5 }
                .buttonStyle(BusinessActionStyle(primary: false))
            hint("Персональные тестовые приглашения и авторитетные статусы броней. Объявления пока остаются черновиками.")
        }
        if store.managementEnabled {
            let completed = s.bookings.filter { $0.status == .completed }
            VStack(alignment: .leading, spacing: 8) {
                heading("Итоги поездки")
                LabeledContent("Завершённые брони", value: String(completed.count))
                LabeledContent("Участия в завершённых бронях", value: String(completed.reduce(0) { $0 + $1.people.count }))
                LabeledContent("Активные брони", value: String(s.activeBookings.count))
                if store.manager { hint("Финансовое закрытие: нет подтверждения Payments.") }
                hint("Завершение фиксируется для каждой брони отдельно. Дата окончания не завершает поездку автоматически.")
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        heading("Бронирования")
        if s.bookings.isEmpty { ContentUnavailableView("Нет бронирований", systemImage: "ticket") }
        ForEach(s.bookings.sorted { $0.created > $1.created }) { b in
            VStack(alignment: .leading, spacing: 10) {
                BusinessOperatorRow(title: b.status.title, subtitle: b.people.map { name($0, in: s) }.joined(separator: ", "), symbol: "ticket", chevron: false)
                LabeledContent("Документы", value: b.documentsReady ? "Готовы по Kepler" : "Не готовы")
                hint(b.id)
                if store.manager && b.status == .confirmed {
                    let cmd = Ops.Command.transition(booking: b.id, status: .documentsReady)
                    Button("Отметить готовность документов") {
                        propose(cmd, in: s, "Запросить готовность?", "Kepler повторно проверит все требования этой брони. Это не отправка участникам.")
                    }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(cmd, revision: s.revision))
                }
                if store.managementEnabled && store.manager && b.status == .traveling {
                    let cmd = Ops.Command.transition(booking: b.id, status: .completed)
                    Button("Завершить поездку по брони") {
                        propose(cmd, in: s, "Подтвердить операционное завершение?",
                            "Бронь " + b.id + " · " + String(b.people.count) + " участ. Kepler проверит текущий статус и дату окончания. Это не финансовое закрытие, не выплата и не возврат.")
                    }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(cmd, revision: s.revision))
                    if b.snapshot.end > (store.now ?? 0) { hint("Доступно после плановой даты окончания.") }
                }
                if store.manager && b.status == .documentsReady {
                    let cmd = Ops.Command.transition(booking: b.id, status: .traveling)
                    Button("Начать поездку") {
                        propose(cmd, in: s, "Перевести бронь в поездку?", "Kepler проверит дату начала и готовность документов выбранной брони.")
                    }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(cmd, revision: s.revision))
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
    }

    @ViewBuilder private func participants(_ s: Ops.Snapshot) -> some View {
        TextField("Найти участника", text: $search).businessInputSurface()
        heading("Реестр группы")
        let rows = s.members.filter { search.isEmpty || name($0.client, in: s).localizedCaseInsensitiveContains(search) }
            .sorted { name($0.client, in: s).localizedCaseInsensitiveCompare(name($1.client, in: s)) == .orderedAscending }
        if rows.isEmpty { ContentUnavailableView("Нет активных участников", systemImage: "person.3") }
        ForEach(rows) { row in
            Button {
                section = 2; clearSelection(); candidateID = nil; booking = ""; label = ""
                Task { await store.select(row.client) }
            } label: {
                BusinessOperatorRow(title: name(row.client, in: s), subtitle: row.status.title +
                    (row.accepted ? " · Вход принят" : " · Вход не подтверждён"), symbol: "person.crop.circle")
                    .padding(BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(store.busy || store.pending)
        }
        heading("История этой группы")
        let closed = s.bookings.filter { !$0.status.occupies }.sorted { $0.created > $1.created }
        if closed.isEmpty { hint("Завершённых или закрытых записей нет.") }
        ForEach(closed) { b in
            VStack(alignment: .leading, spacing: 6) {
                Text(b.status.title).font(.headline)
                hint(AgencySalesPresentation.moment(b.created))
                ForEach(b.people, id: \.self) { id in
                    Button {
                        section = 2; clearSelection(); candidateID = nil; booking = ""; label = ""
                        Task { await store.select(id) }
                    } label: { BusinessOperatorRow(title: name(id, in: s), symbol: "doc.text") }
                        .buttonStyle(.plain).disabled(store.busy || store.pending)
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
    }
    @ViewBuilder private func documents(_ s: Ops.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Документы участника")
            Picker("Участник", selection: Binding(get: { store.person ?? "" }, set: { id in
                clearSelection(); candidateID = nil; booking = ""; label = ""
                Task { await store.select(id.isEmpty ? nil : id) }
            })) {
                Text("Выбрать участника").tag("")
                ForEach(s.personIDs, id: \.self) { id in Text(name(id, in: s) + " · " + id).tag(id) }
            }.pickerStyle(.menu).disabled(store.busy || store.pending)
            hint("Показываются требования только к этому участнику и бронированиям выбранной группы. История других выездов не раскрывается здесь.")
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        if let person = s.selectedClient {
            if s.documents.isEmpty { hint("Для этого участника в группе требований пока нет.") }
            ForEach(s.documents.sorted { $0.label < $1.label }) { doc in
                VStack(alignment: .leading, spacing: 8) {
                    BusinessOperatorRow(title: doc.label, subtitle: doc.status.title, symbol: "doc.text", chevron: false)
                    hint("Бронь " + doc.booking + " · " + doc.id)
                    if doc.file != nil {
                        hint("Только текущая версия файла; архив заменённых версий не предоставляется.")
                        Button("Просмотреть файл") {
                            clearSelection(); Task { await store.open(doc) }
                        }.buttonStyle(BusinessActionStyle(primary: false))
                            .disabled(!store.fresh || store.busy || store.pending)
                    }
                    if let preview = store.preview, preview.document == doc {
                        AgencyGroupFilePreview(bytes: preview.bytes, allPages: $allRemotePages).id(preview.document.file ?? doc.id)
                        if store.manager && doc.status == .submitted {
                            Toggle("Я просмотрел весь файл и сверил участника", isOn: $inspected)
                                .font(.subheadline)
                            ForEach([Ops.DocumentStatus.approved, .rejected], id: \.rawValue) { state in
                                let cmd = Ops.Command.review(document: doc, status: state)
                                Button(state == .approved ? "Одобрить документ" : "Отклонить документ") {
                                    propose(cmd, in: s, "Подтвердить проверку?", doc.label + " · " + name(doc.client, in: s) +
                                        " · " + state.title + ". Только тестовое решение, не публикация клиенту.")
                                }.buttonStyle(BusinessActionStyle(primary: state == .approved))
                                    .disabled(!allRemotePages || !inspected || !store.permits(cmd, revision: preview.revision))
                            }
                        }
                        Button("Закрыть просмотр") { store.clearPreview(); inspected = false }
                            .buttonStyle(BusinessActionStyle(primary: false))
                    }
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }
            requirementForm(s, person: person)
        }
        batch(s)
        hint("Публикация в iUmrah Client, OCR и автоматическое сопоставление паспорта недоступны в этом контракте. Одобрение не означает доставку.")
    }
    private func requirementForm(_ s: Ops.Snapshot, person: String) -> some View {
        let editable = s.activeBookings.filter { $0.people.contains(person) && ($0.status == .held || $0.status == .confirmed) }
        return VStack(alignment: .leading, spacing: 10) {
            heading("Добавить требование")
            if editable.isEmpty { hint("Для закрытых или уже подготовленных броней требования не изменяются.") }
            else {
                Picker("Бронирование", selection: $booking) {
                    Text("Выбрать").tag("")
                    ForEach(editable) { b in Text(bookingLabel(b)).tag(b.id) }
                }.pickerStyle(.menu)
                TextField("Название тестового документа", text: $label).businessInputSurface()
                let cmd = Ops.Command.require(booking: booking, client: person, label: label.trimmingCharacters(in: .whitespacesAndNewlines))
                Button("Создать требование") {
                    propose(cmd, in: s, "Добавить требование?", label + " · " + name(person, in: s) + " · бронь " + booking)
                }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(cmd, revision: s.revision))
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    @ViewBuilder private func batch(_ s: Ops.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Пакет документов")
            hint("До 50 PDF/JPEG по 192 КБ. Файлы остаются в памяти до явного назначения. ZIP, OCR и автоматическая привязка не поддерживаются.")
            if let importNotice { hint(importNotice) }
            if store.candidates.isEmpty {
                if store.imported > 0 { Text("Сверено с Kepler: " + String(store.imported)).font(.subheadline.weight(.semibold)) }
                Button("Выбрать файлы") { clearSelection(); candidateID = nil; importer = true }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(store.busy || store.pending)
            } else {
                LabeledContent("К назначению", value: String(store.candidates.filter { $0.bytes != nil }.count))
                LabeledContent("Исключения", value: String(store.candidates.filter { $0.issue != nil }.count))
                LabeledContent("Сверено с Kepler", value: String(store.imported))
                ForEach(store.candidates) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        BusinessOperatorRow(title: item.name, subtitle: item.issue ?? "Требуется назначение", symbol: item.issue == nil ? "doc" : "exclamationmark.circle", chevron: false)
                        if let bytes = item.bytes {
                            Button(candidateID == item.id ? "Скрыть назначение" : "Назначить документ") {
                                clearSelection(); candidateID = candidateID == item.id ? nil : item.id
                            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(store.busy || store.pending)
                            if candidateID == item.id { assignment(item, bytes: bytes, in: s) }
                        }
                        Button("Убрать из пакета") { if candidateID == item.id { clearSelection(); candidateID = nil }; store.discard(item.id) }
                            .font(.footnote.weight(.medium)).disabled(store.busy || store.pending)
                    }
                    Divider()
                }
                Button("Очистить пакет") { clearSelection(); candidateID = nil; store.clearBatch() }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(store.busy || store.pending)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    @ViewBuilder private func assignment(_ item: AgencyDocumentImport.Candidate, bytes: Data, in s: Ops.Snapshot) -> some View {
        AgencyGroupFilePreview(bytes: bytes, allPages: $allLocalPages).id(item.id)
        if let person = s.selectedClient {
            Text("Назначение: " + name(person, in: s)).font(.subheadline.weight(.semibold))
            let docs = s.documents.filter { doc in
                let cmd = Ops.Command.upload(document: doc, bytes: bytes)
                return cmd.allowed(in: s, role: store.organization.role.rawValue, legal: store.organization.legal, now: store.now ?? Int.max)
            }
            Picker("Точное требование", selection: $target) {
                Text("Выбрать требование").tag("")
                ForEach(docs) { doc in Text(doc.label + " · бронь " + doc.booking + " · " + doc.id).tag(doc.id) }
            }.pickerStyle(.menu).onChange(of: target) { _, _ in matched = false }
            if let doc = docs.first(where: { $0.id == target }) {
                Toggle("Я сверил файл, участника и точную бронь", isOn: $matched).font(.subheadline)
                let command = Ops.Command.upload(document: doc, bytes: bytes)
                Button("Загрузить назначенный файл") {
                    propose(command, in: s, "Загрузить тестовый файл?", item.name + " · участник " + name(person, in: s) +
                        " · " + doc.label + " · бронь " + doc.booking, candidate: item.id)
                }.buttonStyle(BusinessActionStyle()).disabled(!allLocalPages || !matched || !store.permits(command, revision: s.revision))
            } else { hint("Выберите существующее требование в состоянии «Ожидается файл» или «Отклонён».") }
        } else { hint("Сначала выберите участника вверху экрана.") }
    }

    @ViewBuilder private func tasks(_ s: Ops.Snapshot) -> some View {
        if let focusTaskID {
            if let task = s.tasks.first(where: { $0.id == focusTaskID }) {
                heading("Выбранная задача")
                taskCard(task, in: s)
            } else if !s.tasks.contains(where: { $0.id == focusTaskID }) {
                hint("Выбранная задача больше не найдена в актуальном снимке группы.")
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            heading("Новая задача")
            TextField("Название задачи", text: $taskTitle).businessInputSurface()
            DatePicker("Срок", selection: $due)
            let cmd = Ops.Command.task(group: s.group.id, title: taskTitle.trimmingCharacters(in: .whitespacesAndNewlines), due: Sales.timestamp(due) ?? 0)
            Button("Создать задачу") {
                propose(cmd, in: s, "Создать задачу?", taskTitle + " · " + AgencySalesPresentation.moment(Sales.timestamp(due) ?? 0))
            }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(cmd, revision: s.revision))
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        heading("Задачи группы")
        if s.tasks.isEmpty { ContentUnavailableView("Нет задач", systemImage: "checklist") }
        ForEach(s.tasks.filter { $0.id != focusTaskID }.sorted { ($0.done ? 1 : 0, $0.due, $0.id) < ($1.done ? 1 : 0, $1.due, $1.id) }) { task in
            taskCard(task, in: s)
        }
    }
    private func taskCard(_ task: Ops.GroupTask, in s: Ops.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BusinessOperatorRow(title: task.title, subtitle: AgencySalesPresentation.moment(task.due), symbol: task.done ? "checkmark.circle" : "circle", chevron: false)
            if !task.done {
                if task.due < (store.now ?? 0) { hint("Срок истёк") }
                let cmd = Ops.Command.complete(task.id)
                Button("Завершить задачу") {
                    propose(cmd, in: s, "Завершить задачу?", task.title)
                }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.permits(cmd, revision: s.revision))
            } else { hint("Завершена по Kepler") }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private struct Event: Identifiable {
        let id, title, symbol: String
        let at: Int
    }
    @ViewBuilder private func calendar(_ s: Ops.Snapshot) -> some View {
        heading("Расписание группы")
        let events = [
            Event(id: "cutoff", title: "Закрытие продаж", symbol: "calendar.badge.clock", at: s.group.cutoff),
            Event(id: "start", title: "Начало выезда", symbol: "airplane.departure", at: s.group.start),
            Event(id: "end", title: "Окончание выезда", symbol: "airplane.arrival", at: s.group.end)
        ] + s.tasks.map { Event(id: "task:" + $0.id, title: $0.title, symbol: $0.done ? "checkmark.circle" : "checklist", at: $0.due) }
        ForEach(events.sorted { $0.at < $1.at }) { event in
            BusinessOperatorRow(title: event.title, subtitle: AgencySalesPresentation.moment(event.at), symbol: event.symbol, chevron: false)
                .padding(BusinessDesign.Size.controlInset).businessCard()
        }
        hint("Даты выезда и сроки задач из Kepler. Это не подтверждённое расписание рейсов, трансферов или гида.")
        if store.logisticsEnabled, let draft = store.logistics, draft.matches(s) {
            AgencyLogisticsSchedule(draft: draft)
        }
    }
}

/// Render only a static bounded page thumbnail, never an interactive PDF web
/// view, external link, attachment, share sheet or temporary file.
private struct AgencyGroupFilePreview: View {
    let bytes: Data
    @Binding var allPages: Bool
    @State private var viewed = Set<Int>()
    @State private var page = 0
    @State private var image: UIImage?
    @State private var count = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 410)
                    .accessibilityLabel("Предпросмотр тестового документа")
            } else { Text("Предпросмотр недоступен").font(.footnote) }
            if count > 1 {
                HStack {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0).accessibilityLabel("Предыдущая страница")
                    Spacer()
                    Text("Страница " + String(page + 1) + " из " + String(count)).font(.subheadline.monospacedDigit())
                    Spacer()
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(page + 1 >= count).accessibilityLabel("Следующая страница")
                }
            }
        }.privacySensitive()
            .task(id: page) {
                image = nil
                guard AgencyDocumentImport.safePreview(bytes) else { allPages = false; return }
                if AgencyGroupContract.mimeOf(bytes) == "application/pdf", let pdf = PDFDocument(data: bytes) {
                    count = pdf.pageCount
                    image = pdf.page(at: page)?.thumbnail(of: CGSize(width: 1100, height: 1400), for: .mediaBox)
                } else {
                    count = 1
                    if let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                       let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
                            kCGImageSourceCreateThumbnailWithTransform as String: true,
                            kCGImageSourceThumbnailMaxPixelSize as String: 1400
                       ] as CFDictionary) {
                        image = UIImage(cgImage: thumbnail)
                    }
                }
                if image != nil { viewed.insert(page) }
                allPages = image != nil && viewed.count == count
            }
            .onDisappear { image = nil; viewed = []; allPages = false }
    }
}
