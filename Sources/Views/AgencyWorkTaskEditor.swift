import SwiftUI

@MainActor
struct AgencyWorkTaskEditor: View {
    typealias Work = AgencyDepartureWork
    let data: Work.Detail
    let plan: Work.Plan
    let initial: Work.Item
    let apply: @MainActor (Work.Item?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var item: Work.Item
    @State private var removing = false
    @State private var discarding = false

    init(data: Work.Detail, plan: Work.Plan, initial: Work.Item,
         apply: @escaping @MainActor (Work.Item?) -> Void) {
        self.data = data
        self.plan = plan
        self.initial = initial
        self.apply = apply
        _item = State(initialValue: initial)
    }

    private var reason: String? {
        item.issue(plan: data.departure, members: data.members, groups: plan.groups) ?? item.rateIssue(in: data)
    }
    private var staff: [Work.Member] { data.members.filter { $0.canTake(item.component) } }
    private var groupName: String { plan.groups.first { $0.id == item.groupID }?.name ?? "Весь выезд" }
    private var options: [Work.Contract] { data.contracts.filter { $0.applies(item) } }
    private var existing: Bool { plan.tasks.contains { $0.id == initial.id } }
    private var first: Int { data.departure.startDay }
    private var last: Int { data.departure.endDay }
    private var service: Int { min(last, max(first, item.serviceDay)) }
    private var earliest: Int { max(0, first - 730) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    TextField("Название задачи", text: $item.title, axis: .vertical)
                        .businessInputSurface().accessibilityLabel("Название задачи")
                    assignment
                    schedule
                    if item.route == .manual && item.component != .cash && item.component != .sales { contract }
                    if let reason { Text(reason).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                    if existing {
                        Button("Удалить задачу", role: .destructive) { removing = true }.frame(minHeight: 44)
                            .confirmationDialog("Удалить задачу из плана?", isPresented: $removing, titleVisibility: .visible) {
                                Button("Удалить", role: .destructive) { apply(nil); dismiss() }
                                Button("Отмена", role: .cancel) {}
                            }
                    }
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .privacySensitive().background(BusinessDesign.background).scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing ? "Задача" : "Новая задача").navigationBarTitleDisplayMode(.inline)
            .businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { if item != initial { discarding = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        if item.title != initial.title || item.groupID != initial.groupID || item.serviceDay != initial.serviceDay ||
                            item.component != initial.component { item.status = .todo }
                        apply(item)
                        dismiss()
                    }.disabled(reason != nil || phase != .active)
                }
            }
            .confirmationDialog("Отменить изменения задачи?", isPresented: $discarding, titleVisibility: .visible) {
                Button("Отменить изменения", role: .destructive) { dismiss() }
                Button("Продолжить", role: .cancel) {}
            }
            .environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
            .environment(\.calendar, BusinessPlanningRules.calendar)
        }
        .interactiveDismissDisabled(item != initial)
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var assignment: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Услуга", selection: Binding(get: { item.component }, set: changeComponent)) {
                ForEach(Work.Component.allCases, id: \.self) { part in
                    Label(part.title, systemImage: part.symbol).tag(part)
                }
            }.pickerStyle(.menu)
            if plan.mode == .hybrid {
                Picker("Оформление", selection: Binding(get: { item.route }, set: { item.setRoute($0) })) {
                    ForEach(Work.Route.allCases, id: \.self) { route in Text(route.title).tag(route) }
                }.pickerStyle(.segmented)
            }
            Divider()
            Menu {
                ForEach(staff) { person in
                    Button(person.label + " · " + person.roleTitle) { item.assign(person) }
                }
            } label: {
                menuLabel("Ответственный", item.assignedMember(in: staff)?.label ?? "Выберите сотрудника")
            }
            Divider()
            Menu {
                Button("Весь выезд") { item.groupID = nil }
                ForEach(plan.groups) { group in Button(group.name) { item.groupID = group.id } }
            } label: { menuLabel("Группа", groupName) }
            if item.component == .guide && item.groupID == nil {
                Text("Чтобы гид видел участников и мог провести перекличку, выберите конкретную группу.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if item.component == .cash {
                Text("Для приёма оплаты нужны полномочия кассира. Их можно назначить в разделе «Команда и полномочия».")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func menuLabel(_ label: String, _ value: String, icon: String = "chevron.up.chevron.down") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.footnote).foregroundStyle(BusinessDesign.muted)
            HStack {
                Text(value).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: icon).font(.caption)
            }
        }.frame(minHeight: 44)
    }

    private func changeComponent(_ component: Work.Component) {
        guard component != item.component else { return }
        item.component = component
        item.bind(nil)
        item.status = .todo
        if item.assignedMember(in: staff) == nil {
            item.memberToken = nil
            item.assignmentValid = false
        }
    }

    private func setService(_ value: Date) {
        let day = min(last, max(first, Work.day(value)))
        if day != item.serviceDay {
            item.serviceDay = day
            item.dueDay = min(day, max(earliest, item.dueDay))
            // Let the manager explicitly replace the rate or choose no contract.
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 9) {
            DatePicker("Дата услуги", selection: Binding(get: { Work.date(service) }, set: setService),
                       in: Work.date(first)...Work.date(last), displayedComponents: .date)
            DatePicker("Срок задачи", selection: Binding(get: { Work.date(min(service, max(earliest, item.dueDay))) },
                       set: { item.dueDay = Work.day($0) }), in: Work.date(earliest)...Work.date(service), displayedComponents: .date)
            if item.serviceDay != service || item.dueDay < earliest || item.dueDay > service {
                Button("Применить даты новой программы") {
                    setService(Work.date(service))
                    item.dueDay = min(service, max(earliest, item.dueDay))
                }
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private var contract: some View {
        VStack(alignment: .leading, spacing: 9) {
            let rates = options
            NavigationLink {
                WorkRatePicker(rates: rates, selected: item.tariff) { item.bind($0) }
            } label: {
                menuLabel("Договор", item.tariff.map { $0.partnerName + " · " + $0.number } ?? "Без договора",
                          icon: "chevron.forward")
            }
            .disabled(rates.isEmpty && item.tariff == nil)
            if let rate = item.tariff {
                Text(Work.amount(rate.tariffMinor, rate.currency) + " за " + rate.unitTitle).font(.headline)
                Label(rate.provenance, systemImage: rate.editionDigest == nil ? "doc.text" : "signature")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                if !rates.contains(rate) && item.rateIssue(in: data) == nil && rate.applies(item) {
                    Text("Сохранены прежние условия для этой услуги. Новый тариф можно выбрать в списке договоров.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                if rate.kind != "price" {
                    Text((rate.kind == "guarantee" ? "Обязательный выкуп" : "Квота") + " · " + String(rate.quota))
                    Text("Снятие квоты · " + Work.dateText(item.serviceDay - rate.releaseDays))
                }
                Text("Оплата до " + Work.dateText(item.serviceDay - rate.paymentDays))
                let limit = item.serviceDay - max(rate.releaseDays, rate.paymentDays)
                if limit < item.dueDay {
                    if limit >= earliest {
                        Button("Перенести срок на " + Work.dateText(limit)) { item.dueDay = limit }
                            .frame(minHeight: 44)
                    } else {
                        Text("Срок по договору раньше доступного срока задачи. Сверьте условия с поставщиком.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }
            } else if rates.isEmpty {
                Text("На эту услугу и дату нет действующих договоров. Их можно добавить в разделе «Партнёры».")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
}

/// Search stays local to the already authorized rates for this service.
@MainActor
private struct WorkRatePicker: View {
    typealias Work = AgencyDepartureWork
    let rates: [Work.Contract]
    let selected: Work.Contract?
    let choose: @MainActor (Work.Contract?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var visible: [Work.Contract] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return rates }
        return rates.filter { $0.partnerName.localizedCaseInsensitiveContains(term) ||
            $0.number.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        List {
            Section {
                Button {
                    choose(nil)
                    dismiss()
                } label: {
                    HStack {
                        Text("Без договора")
                        Spacer()
                        if selected == nil { Image(systemName: "checkmark") }
                    }
                }
            } footer: {
                Text("В плане сохранится выбранная редакция тарифа. Заказ и платёж не создаются.")
            }
            let results = visible
            if results.isEmpty {
                Text(rates.isEmpty ? "На дату услуги нет действующих договоров." : "Договоры не найдены.")
                    .foregroundStyle(BusinessDesign.muted)
            }
            ForEach(results) { rate in
                Button {
                    choose(rate)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(rate.partnerName + " · " + rate.number).font(.headline)
                            Text(Work.amount(rate.tariffMinor, rate.currency) + " за " + rate.unitTitle)
                            Label(rate.provenance, systemImage: rate.editionDigest == nil ? "doc.text" : "signature")
                                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                            Text(Work.dateText(rate.startDay) + " — " + Work.dateText(rate.endDay))
                                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                        Spacer()
                        if selected == rate { Image(systemName: "checkmark") }
                    }
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == rate ? .isSelected : [])
            }
        }
        .privacySensitive()
        .searchable(text: $query, prompt: "Поставщик или номер договора")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Договор")
        .navigationBarTitleDisplayMode(.large)
        .businessNavigationSurface()
    }
}
