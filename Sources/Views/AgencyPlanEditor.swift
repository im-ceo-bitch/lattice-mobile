import SwiftUI

/// Editor operates on a copy until a canonical Rust receipt is accepted.
@MainActor
struct AgencyPlanEditor: View {
    @ObservedObject var store: AgencyPlanningStore
    let onOpenWork: @MainActor (String) -> Void
    let onStartDeparture: @MainActor (BusinessTourPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var original: AgencyPlanningRecord
    @State private var draft: AgencyPlanningRecord
    @State private var step: Int
    @State private var notice: String?
    @State private var pendingAttempt: AgencyPlanningRecord?
    @State private var conflictLatest: AgencyPlanningRecord?
    private enum LoadingAction: Equatable { case save, validate, archive, reconcile, refresh }
    @State private var loadingAction: LoadingAction?
    @State private var job: Task<Void, Never>?
    @State private var ticket = UUID()
    @State private var confirmClose = false
    @State private var confirmArchive = false
    @State private var confirmNewRevision = false
    @State private var confirmReplace = false
    @State private var proposedProduct: BusinessTourPlan?
    @State private var confirmAdopt = false

    init(store: AgencyPlanningStore, initial: AgencyPlanningRecord,
         onOpenWork: @escaping @MainActor (String) -> Void,
         onStartDeparture: @escaping @MainActor (BusinessTourPlan) -> Void) {
        self.onOpenWork = onOpenWork
        self.store = store; self.onStartDeparture = onStartDeparture
        _original = State(initialValue: initial); _draft = State(initialValue: initial)
        _step = State(initialValue: initial.revision > 0 ? 3 : 0)
    }

    private var isProduct: Bool { if case .product = draft { return true }; return false }
    private var labels: [String] { isProduct ? ["Основное", "Услуги", "Условия", "Обзор"] : ["Даты", "Ресурсы", "Условия", "Обзор"] }
    private var active: Bool { phase == .active && store.scopeIsCurrent }
    private var working: Bool { job != nil || store.busy }
    private var dirty: Bool { draft != original || draft.revision == 0 }
    private var canEdit: Bool { active && store.canWrite && !working && pendingAttempt == nil && !original.archived }
    private var canSave: Bool {
        canEdit && dirty && AgencyPlanningContract.validForWrite(draft)
    }
    var body: some View {
        NavigationStack {
            let editorContent = VStack(spacing: 0) {
                BusinessHeaderPills(labels: labels, selected: step) { step = $0 }.disabled(working)
                ScrollView {
                    VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                        if store.scopeIsCurrent {
                            Text(store.organization.name).font(.caption.weight(.semibold)).foregroundStyle(BusinessDesign.muted)
                            if original.archived {
                                Label("Архивный черновик · только просмотр", systemImage: "archivebox").font(.subheadline)
                            }
                            form
                            if let notice { Text(notice).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                            if let pendingAttempt {
                                recoveryControls(pendingAttempt)
                            } else if store.status == .refreshRequired || loadingAction == .refresh {
                                Button("Обновить данные", action: refreshWithoutAttempt)
                                    .buttonStyle(BusinessActionStyle(primary: false, isLoading: loadingAction == .refresh)).disabled(working)
                            }
                        } else { ContentUnavailableView("Доступ закрыт", systemImage: "lock.shield") }
                    }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                }.scrollDismissesKeyboard(.interactively).id(step)
                if store.scopeIsCurrent { actions.padding(.horizontal, BusinessDesign.Space.page).padding(.bottom, 12) }
            }
            .background(BusinessDesign.background).privacySensitive()
            .navigationTitle(isProduct ? "Продукт" : "Выезд")
            .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        if dirty || pendingAttempt != nil { confirmClose = true } else { finish() }
                    }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { submit(draft) }.disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(dirty || working || pendingAttempt != nil)

            editorContent
            .confirmationDialog("Закрыть редактор?", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("Закрыть без сохранения", role: .destructive, action: finish)
            } message: {
                Text("Несохранённые изменения будут удалены из памяти. Если сервер не подтвердил запись, проверьте список после выхода.")
            }
            .confirmationDialog(original.archived ? "Восстановить черновик?" : "Перенести в архив?",
                                isPresented: $confirmArchive, titleVisibility: .visible) {
                Button(original.archived ? "Восстановить" : "В архив", role: original.archived ? nil : .destructive) {
                    guard store.canWrite, !dirty, pendingAttempt == nil else { return }
                    submit(original.withArchive(!original.archived))
                }
            } message: {
                Text(isProduct ? "Сохранится новая версия записи. Группы, места и платежи не изменяются." : "В архиве задачи скрыты от команды. После восстановления выезда нужно заново подтвердить план работ.")
            }
            .confirmationDialog("Сохранить новую версию выезда?", isPresented: $confirmNewRevision, titleVisibility: .visible) {
                Button("Сохранить версию") { submit(draft, confirmed: true) }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Даже повторная проверка создаёт новую версию. Если для выезда есть задачи, они снова появятся у команды после подтверждения плана владельцем или администратором.")
            }
            .confirmationDialog("Открыть актуальную версию?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Заменить мой черновик", role: .destructive) {
                    guard let latest = conflictLatest, active, !working, store.record(latest.id) == latest else { return }
                    original = latest; draft = latest; pendingAttempt = nil; conflictLatest = nil
                    notice = "Открыта версия с сервера."; step = 3
                }
            } message: {
                Text("Ваши несохранённые поля будут заменены. Автоматического объединения нет.")
            }
            .confirmationDialog("Перейти на новую версию продукта?", isPresented: $confirmAdopt, titleVisibility: .visible) {
                Button("Обновить и сбросить ресурсы", role: .destructive) {
                    guard canEdit, let product = proposedProduct,
                          case .departure(var departure) = draft,
                          store.eligibleProducts.contains(product),
                          AgencyPlanningContract.canAdopt(product, into: departure) else { return }
                    departure.adopt(product); draft = .departure(departure); step = 0; proposedProduct = nil
                }
            } message: {
                Text("Плановая цена, ресурсы и расчёт вместимости будут очищены. Дата возвращения изменится по новой программе.")
            }
            .onChange(of: store.scopeIsCurrent) { _, current in if !current { finish() } }
            .onChange(of: phase) { _, next in if next == .background { finish() } }
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
            .onChange(of: store.status) { _, status in
                if status == .closed || status == .denied { finish() }
            }
            .onDisappear { cancel() }
        }
    }

    @ViewBuilder private var form: some View {
        switch draft {
        case .product(let product):
            AgencyProductPlanForm(plan: Binding(get: {
                if case .product(let value) = draft { return value }; return product
            }, set: { draft = .product($0) }), step: step)
                .disabled(!canEdit && step != 3)
        case .departure(let departure):
            AgencyDeparturePlanForm(plan: Binding(get: {
                if case .departure(let value) = draft { return value }; return departure
            }, set: { draft = .departure($0) }), step: step, validation: draft == original ? store.validation(for: departure) : nil)
                .disabled(!canEdit && step != 3)
            if step == 3, !departure.archived,
               let latest = store.products.first(where: { $0.id == departure.product.id }),
               latest.revision > departure.product.revision {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Есть новая версия продукта · " + String(latest.revision)).font(.headline)
                    Text("Выезд сохраняет выбранную историческую программу. Изменения не применяются автоматически.")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    Button("Обновить программу") {
                        proposedProduct = latest; confirmAdopt = true
                    }.buttonStyle(BusinessActionStyle(primary: false))
                        .disabled(!canEdit || !AgencyPlanningContract.canAdopt(latest, into: departure))
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            if !original.archived && pendingAttempt == nil {
                if step < 3 {
                    Button("Продолжить") { step += 1 }.buttonStyle(BusinessActionStyle())
                        .disabled(!canEdit)
                }
                if step == 3, dirty, case .product(let product) = draft, AgencyPlanningContract.productHints(product).isEmpty {
                    Button("Сохранить и создать группу") { submit(draft, startDeparture: true) }
                        .buttonStyle(BusinessActionStyle(isLoading: loadingAction == .save)).disabled(!canSave || !store.hasRoom)
                }
                if dirty {
                    Button("Сохранить черновик") { submit(draft) }.buttonStyle(BusinessActionStyle(primary: step == 3, isLoading: loadingAction == .save))
                        .disabled(!canSave)
                }
                if step == 3, draft == original, original.revision > 0 {
                    if case .departure(let saved) = draft, !saved.archived, store.organization.managesDepartureWork {
                        Button("Команда и план работ") {
                            onOpenWork(saved.id.uuidString)
                            finish()
                        }.buttonStyle(BusinessActionStyle()).disabled(!store.canWrite || working)
                    }
                    if case .product(let product) = draft, AgencyPlanningContract.canStartDeparture(product) {
                        Button("Спланировать выезд") {
                            guard store.canWrite, store.hasRoom, store.eligibleProducts.contains(product) else { return }
                            onStartDeparture(product); finish()
                        }.buttonStyle(BusinessActionStyle()).disabled(!store.canWrite || !store.hasRoom || working)
                    } else if case .departure(let departure) = draft, store.validation(for: departure) == nil {
                        Button("Проверить на сервере") { submit(draft) }.buttonStyle(BusinessActionStyle(isLoading: loadingAction == .validate))
                            .disabled(!store.canWrite || working)
                        Text("Проверка сохраняет новую версию этого же черновика. Она не резервирует места.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }
            }
            if !dirty && original.revision > 0 && pendingAttempt == nil {
                Button(original.archived ? "Восстановить" : "Перенести в архив") { confirmArchive = true }
                    .buttonStyle(BusinessActionStyle(primary: false, isLoading: loadingAction == .archive)).disabled(!store.canWrite || working)
            }
        }
    }
    private func recoveryControls(_ attempt: AgencyPlanningRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Сохранение не подтверждено", systemImage: "exclamationmark.circle").font(.headline)
            Text("Черновик «" + attempt.name + "» остаётся на этом экране. Сначала проверьте сервер, затем решите, что делать.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            Button("Проверить запись на сервере", action: reconcile).buttonStyle(BusinessActionStyle(primary: false, isLoading: loadingAction == .reconcile))
                .disabled(working || !active)
            if let latest = conflictLatest {
                Text("На сервере версия " + String(latest.revision) + " · " + latest.name)
                    .font(.subheadline)
                Button("Открыть актуальную версию") { confirmReplace = true }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(working || !store.canWrite)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func submit(_ candidate: AgencyPlanningRecord, startDeparture: Bool = false, confirmed: Bool = false) {
        guard active, store.canWrite, !working, pendingAttempt == nil,
              AgencyPlanningContract.validForWrite(candidate) else { return }
        if !confirmed, case .departure = candidate, original.revision > 0, candidate.archived == original.archived {
            confirmNewRevision = true
            return
        }
        let before = original
        loadingAction = candidate.archived != before.archived ? .archive : (candidate != before || candidate.revision == 0 ? .save : .validate)
        if candidate.archived == before.archived { draft = candidate }
        perform {
            do {
                let receipt = try await store.save(candidate, original: before)
                try Task.checkCancellation()
                guard store.scopeIsCurrent, phase != .background else { return }
                original = receipt.record; draft = receipt.record
                notice = "Черновик сохранён · версия " + String(receipt.record.revision)
                step = 3; pendingAttempt = nil; conflictLatest = nil
                if startDeparture, case .product(let product) = receipt.record, store.hasRoom, AgencyPlanningContract.canStartDeparture(product) {
                    onStartDeparture(product); finish()
                }
            } catch {
                guard store.scopeIsCurrent, phase != .background, !Task.isCancelled else { return }
                notice = AgencyPlanningStore.message(error)
                if store.status == .refreshRequired || (error as? AgencyPlanningStore.Problem) == .stale {
                    pendingAttempt = candidate; conflictLatest = nil; step = 3
                } else if candidate.archived != before.archived {
                    draft = before
                }
            }
        }
    }
    private func reconcile() {
        guard let submitted = pendingAttempt, active, !working else { return }
        let before = original
        loadingAction = .reconcile
        perform {
            do {
                let outcome = try await store.reconcile(original: before, submitted: submitted)
                try Task.checkCancellation()
                guard store.scopeIsCurrent, phase != .background else { return }
                switch outcome {
                case .committed:
                    guard let canonical = store.record(submitted.id) else { return }
                    original = canonical; draft = canonical; pendingAttempt = nil; conflictLatest = nil
                    notice = "Запись подтверждена чтением с сервера. Результат проверки готовности не восстановлен."
                    step = 3
                case .unchanged:
                    pendingAttempt = nil; conflictLatest = nil
                    if submitted.archived != before.archived {
                        // Archive/restore always requires its own explicit confirmation.
                        draft = before
                        notice = "Состояние архива не изменилось. При необходимости повторите действие вручную."
                    } else {
                        notice = "Исходная версия не изменилась. При необходимости сохраните вручную."
                    }
                case .conflict:
                    conflictLatest = store.record(submitted.id)
                    notice = "Обнаружено расхождение. Ваши поля не перезаписаны. Откройте актуальную запись только после явного подтверждения."
                }
            } catch {
                if store.scopeIsCurrent && phase != .background && !Task.isCancelled { notice = AgencyPlanningStore.message(error) }
            }
        }
    }
    private func refreshWithoutAttempt() {
        guard active, !working else { return }
        loadingAction = .refresh
        perform {
            do { try await store.refresh(); notice = nil }
            catch { if store.scopeIsCurrent && phase != .background && !Task.isCancelled { notice = AgencyPlanningStore.message(error) } }
        }
    }
    private func perform(_ operation: @escaping @MainActor () async -> Void) {
        guard active, job == nil else { return }
        let key = ticket
        job = Task { @MainActor in
            defer { if ticket == key { job = nil; loadingAction = nil } }
            await operation()
        }
    }
    private func cancel() { ticket = UUID(); job?.cancel(); job = nil; loadingAction = nil }
    private func finish() { cancel(); pendingAttempt = nil; conflictLatest = nil; proposedProduct = nil; dismiss() }
}
