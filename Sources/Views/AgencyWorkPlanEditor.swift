import SwiftUI

@MainActor
struct AgencyWorkPlanEditor: View {
    typealias Work = AgencyDepartureWork
    let data: Work.Detail
    let session: AgencyWorkSession<Work.Detail>
    let save: @MainActor (Work.Plan) async -> Bool
    @State private var original: Work.Plan
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand
    @State private var draft: Work.Plan
    @State private var budget: String
    @State private var editing: Work.Item?
    @State private var nextMode: Work.Mode?
    @State private var confirmDiscard = false
    @State private var confirmRemove: String?

    init(data: Work.Detail, plan: Work.Plan, session: AgencyWorkSession<Work.Detail>,
         initialTask: Work.Item? = nil, save: @escaping @MainActor (Work.Plan) async -> Bool) {
        self.data = data
        self.session = session
        self.save = save
        _editing = State(initialValue: initialTask)
        _original = State(initialValue: plan)
        _draft = State(initialValue: plan)
        _budget = State(initialValue: Work.amountText(plan.budgetMinor))
    }

    private var changed: Bool { draft != original || Work.parseBudget(budget) != original.budgetMinor }
    private var issue: String? {
        guard Work.parseBudget(budget) != nil else { return "Введите бюджет цифрами, до двух знаков после запятой." }
        return draft.issue(for: data)
    }
    private var canSubmit: Bool {
        !session.busy && !session.needsReload && phase == .active && issue == nil &&
        (changed || data.departure.stale || draft.expectedRevision == 0)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(data.departure.title).font(BusinessDesign.TypeStyle.section)
                    Text(data.departure.dates).foregroundStyle(BusinessDesign.muted)
                    Text("Перед переходом в другое приложение сохраните план. При уходе в фон несохранённые изменения очищаются.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    if data.repairOnly {
                        replacements
                    } else {
                        general
                        groups
                        tasks
                    }
                    if let issue { Text(issue).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                }
                .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                .disabled(session.busy || session.needsReload)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BusinessDesign.background).privacySensitive()
            .navigationTitle("План выезда").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { if changed { confirmDiscard = true } else { dismiss() } }.disabled(session.busy)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let message = session.message { Text(message).font(.footnote) }
                    if session.needsReload {
                        Text("Закройте редактор и обновите план. Локальные изменения будут потеряны.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    } else {
                        Button("Сохранить план") {
                            guard canSubmit, let amount = Work.parseBudget(budget) else { return }
                            draft.budgetMinor = amount
                            Task { if await save(draft) { dismiss() } }
                        }
                        .buttonStyle(BusinessActionStyle(isLoading: session.busy)).disabled(!canSubmit)
                    }
                }.padding(.horizontal, BusinessDesign.Space.page).padding(.vertical, 8)
                    .background(BusinessDesign.background)
            }
            .confirmationDialog("Сбросить изменения плана?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Сбросить", role: .destructive) { dismiss() }
                Button("Продолжить редактирование", role: .cancel) {}
            }
            .sheet(item: $editing) { item in
                AgencyWorkTaskEditor(data: data, plan: draft, initial: item) { update in
                    if let index = draft.tasks.firstIndex(where: { $0.id == item.id }) {
                        if let update { draft.tasks[index] = update } else { draft.tasks.remove(at: index) }
                    } else if let update { draft.tasks.append(update) }
                }.agencyBrand(brand)
            }
        }
        .interactiveDismissDisabled(session.busy || changed)
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 10) {
            if data.departure.allowsModeChange {
                Picker("Оформление услуг", selection: Binding(get: { draft.mode }, set: requestMode)) {
                    ForEach(Work.Mode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabeledContent("Оформление услуг", value: draft.mode.title)
                Text(data.departure.phase == "gathering" ? "Способ оформления зафиксирован с начала сбора."
                    : "Чтобы изменить способ оформления, урегулируйте открытые обращения.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            Text(draft.mode.explanation).font(.subheadline).foregroundStyle(BusinessDesign.muted)
            if draft.mode == .iumrah {
                Text("Подготовьте заказы через каталог или договор с поставщиком. Владелец проверит условия и задаст лимит в разделе «Оформление группы». Для каждой группы назначьте гида.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                if draft.currency != "USD" {
                    Text("Сейчас расчёты доступны в USD. При смене валюты введите бюджет заново.")
                        .font(.footnote)
                }
            }
            if draft.mode == .hybrid {
                Text("Заказы и платежи автоматически не создаются.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            Divider()
            Text("Бюджет выезда").font(.headline)
            HStack {
                TextField("Сумма", text: $budget).keyboardType(.decimalPad)
                    .businessInputSurface().accessibilityLabel("Бюджет выезда")
                Picker("Валюта", selection: $draft.currency) {
                    ForEach(Work.currencies, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().accessibilityLabel("Валюта")
            }
        }
        .padding(BusinessDesign.Size.controlInset).businessCard()
        .confirmationDialog("Изменить способ оформления?", isPresented: Binding(
            get: { nextMode != nil }, set: { if !$0 { nextMode = nil } }), titleVisibility: .visible, presenting: nextMode) { next in
                Button("Изменить", role: .destructive) { draft.switchMode(next) }
                Button("Отмена", role: .cancel) {}
            } message: { _ in
                Text("Задачи с новым способом оформления вернутся в список «К выполнению». Для услуг через iumrah привязки к своим договорам будут сняты.")
            }
    }

    @ViewBuilder private var replacements: some View {
        Text("Замените недоступных сотрудников. Состав групп, услуги и статусы задач сохранятся.")
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        ForEach(data.tasks.filter { !$0.assignmentValid }) { task in
            let member = draft.tasks.first { $0.id == task.id }?.assignedMember(in: data.members)
            let group = data.groups.first { $0.id == task.groupID }?.name ?? "Весь выезд"
            Menu {
                ForEach(data.members.filter { $0.canTake(task.component) }) { candidate in
                    Button(candidate.label + " · " + candidate.roleTitle) {
                        draft.replaceInactive(task.id, with: candidate, in: data)
                    }
                }
            } label: {
                BusinessOperatorRow(title: task.title, subtitle: group + " · " + (member?.label ?? "Выберите сотрудника"),
                    symbol: "person.crop.circle", symbolColor: brand.tint, chevron: false)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }
        }
    }

    private func requestMode(_ mode: Work.Mode) {
        guard data.departure.allowsModeChange else { return }
        var candidate = draft
        candidate.switchMode(mode)
        if zip(draft.tasks, candidate.tasks).contains(where: { before, after in
            before.tariff != after.tariff || before.status != after.status
        }) { nextMode = mode } else { draft = candidate }
    }

    @ViewBuilder private var groups: some View {
        let capacity = data.departure.capacity
        LabeledContent("Группы", value: "\(draft.allocated) из \(capacity)").font(BusinessDesign.TypeStyle.section)
        ForEach($draft.groups) { $group in
            VStack(alignment: .leading) {
                TextField("Название группы", text: $group.name).businessInputSurface().font(.headline).accessibilityLabel("Название группы")
                Stepper("Мест · \(group.seats)", value: $group.seats, in: 1...max(capacity, group.seats))
                if draft.groups.count > 1 {
                    if draft.tasks.contains(where: { $0.groupID == group.id }) {
                        Text("Для удаления переназначьте задачи этой группы.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                    } else {
                        Button("Удалить группу", role: .destructive) { confirmRemove = group.id }.frame(minHeight: 44)
                    }
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        if draft.groups.count < min(capacity, 50) && (draft.canAddGroup || draft.allocated < capacity) {
            Button(draft.allocated < capacity ? "Добавить группу" : "Разделить крупнейшую группу") {
                draft.split(capacity: capacity)
            }.buttonStyle(BusinessActionStyle(primary: false))
        }
        Text("Распределяются места этого выезда. Бронирования клиентов не меняются.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
            .confirmationDialog("Удалить группу и передать свободные места первой группе?", isPresented: Binding(
                get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), titleVisibility: .visible, presenting: confirmRemove) { id in
                    Button("Удалить", role: .destructive) { draft.removeGroup(id: id, capacity: capacity) }
                    Button("Отмена", role: .cancel) {}
                }
    }

    @ViewBuilder private var tasks: some View {
        Text("Задачи").font(BusinessDesign.TypeStyle.section)
        ForEach(draft.tasks) { item in
            let person = item.assignedMember(in: data.members)?.label ?? "Нужно назначение"
            let problem = item.issue(plan: data.departure, members: data.members, groups: draft.groups) ?? item.rateIssue(in: data)
            Button { editing = item } label: {
                BusinessOperatorRow(title: item.title, subtitle: problem ?? (person + " · " + Work.dateText(item.dueDay) + "\n" + item.route.title),
                    symbol: problem == nil ? item.component.symbol : "exclamationmark.circle", symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
        Button("Добавить задачу") {
            guard let member = data.members.first(where: { $0.id == data.actor }) else { return }
            let day = data.departure.startDay
            editing = Work.Item(title: "", component: .other, route: draft.mode == .iumrah ? .iumrah : .manual,
                dueDay: day, serviceDay: day, assigneeID: member.id, memberToken: member.token)
        }.buttonStyle(BusinessActionStyle(primary: false)).disabled(draft.tasks.count >= 100)
    }
}
