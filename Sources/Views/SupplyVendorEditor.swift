import SwiftUI

@MainActor
struct SupplyVendorEditor: View {
    let inventory: SupplyVendorInventory
    let initial: SupplyVendor.Draft
    let editable: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft: SupplyVendor.Draft
    @State private var submitted: SupplyVendor.Publication?
    @State private var discarding = false

    init(inventory: SupplyVendorInventory, initial: SupplyVendor.Draft, editable: Bool) {
        self.inventory = inventory
        self.initial = initial
        self.editable = editable
        _draft = State(initialValue: initial)
    }

    private var state: SupplySession<SupplyVendorInventory.Reply, SupplyVendor.Publication> { inventory.session }
    private var archived: Bool { draft.prior?.archived == true }
    private var modify: Bool { editable && inventory.mayPublish && phase == .active }
    private var label: String {
        if archived { return "Вернуть из архива" }
        return draft.prior == nil ? "Добавить услугу" : "Сохранить изменения"
    }
    private var issue: String? {
        if inventory.items.contains(where: { $0.id != draft.id && $0.code == draft.resourceCode }) {
            return "Этот код уже используется. Измените существующую позицию или выберите другой код."
        }
        return draft.issue
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Group {
                        identity
                        schedule
                        if inventory.verified { agreements }
                        deadlines
                        periods
                    }.disabled(!modify)
                    if let message = state.message {
                        Text(message).font(.subheadline)
                    }
                    if editable { actions }
                }
                .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .background(BusinessDesign.background).scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.prior == nil ? "Новая услуга" : draft.resourceCode)
            .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        if draft != initial && !state.retryable { discarding = true }
                        else { dismiss() }
                    }.disabled(state.busy)
                }
            }
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discarding, titleVisibility: .visible) {
                Button("Закрыть", role: .destructive) { dismiss() }
                Button("Продолжить", role: .cancel) {}
            }
            .confirmationDialog(submitted?.archived == true ? "Убрать услугу в архив?" : label + "?",
                                isPresented: Binding(get: { submitted != nil }, set: { if !$0 { submitted = nil } }),
                                titleVisibility: .visible, presenting: submitted) { payload in
                if payload.archived {
                    Button("В архив", role: .destructive) { send(payload) }
                } else { Button(label) { send(payload) } }
                Button("Назад", role: .cancel) {}
            } message: { payload in
                if payload.archived {
                    Text("Новые заявки станут недоступны. Уже оформленные заказы останутся в истории.")
                } else {
                    let price = SupplyVendor.amount(payload.tariffMinor, payload.currency)
                    let access = payload.published ? "В каталоге iUmrah" : "Только для партнёров по договору"
                    Text(verbatim: """
                    \(payload.title) · \(payload.code)
                    \(price) · \(SupplyDesk.unitTitle(payload.unit))
                    \(access)
                    \(payload.contractSummary)
                    """)
                }
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(state.busy || initial != draft)
        .onChange(of: phase) { _, value in if value == .background { dismiss() } }
        .onChange(of: state.current) { _, value in if !value { dismiss() } }
        .overlay { if !state.current || phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func send(_ command: SupplyVendor.Publication) {
        guard modify else { return }
        Task { if await inventory.save(command) { dismiss() } }
    }

    @ViewBuilder private var actions: some View {
        if state.retryable {
            Button("Повторить отправку") { Task { if await inventory.retry() { dismiss() } } }
                .buttonStyle(BusinessActionStyle())
        } else if state.needsReload {
            Button("Обновить каталог") { Task { await inventory.load(force: true); if state.ready { dismiss() } } }
                .buttonStyle(BusinessActionStyle()).disabled(state.busy)
        } else {
            if let issue { Text(issue).font(.footnote).foregroundStyle(BusinessDesign.muted) }
            Button(label) { submitted = draft.command() }
                .buttonStyle(BusinessActionStyle(isLoading: state.busy))
                .disabled(!modify || issue != nil || (initial == draft && !archived))
            if draft.prior != nil && !archived {
                Button("Убрать в архив", role: .destructive) { submitted = initial.command(archived: true) }
                    .frame(maxWidth: .infinity, minHeight: BusinessDesign.Size.tap)
                    .disabled(!modify || initial != draft)
            }
        }
    }

    private var identity: some View {
        VendorSection(title: "Услуга") {
            Picker("Тип", selection: $draft.component) {
                ForEach(AgencyPartner.Kind.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }.pickerStyle(.menu).disabled(!draft.canEditIdentity)
                .onChange(of: draft.component) { _, component in
                    if draft.canEditIdentity {
                        draft.unit = component == "hotel" ? "room_night" : component == "flight" ? "person" : "group"
                    }
                }
            VendorInput("Название", $draft.title, hint: titleHint)
            VendorInput("Код", $draft.code, keyboard: .asciiCapable, hint: codeHint)
                .textInputAutocapitalization(.characters).disabled(!draft.canEditIdentity)
            Text(draft.canEditIdentity
                ? "Для каждого типа номера и рейса укажите отдельный постоянный код."
                : "Код, тип услуги, валюту и единицу цены изменить нельзя.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            Picker("Доступ", selection: $draft.published) {
                Text("Каталог iUmrah").tag(true)
                Text("Только по договору").tag(false)
            }.pickerStyle(.menu)
                .onChange(of: draft.published) { _, published in
                    if !published && draft.contractScope == .none { draft.setScope(.selected) }
                }
            if archived { Text("Позиция в архиве.").font(.footnote) }
        }
    }

    private var titleHint: String {
        switch draft.component {
        case "hotel": "Отель в Мекке · двухместный номер"
        case "flight": "Ташкент — Джидда"
        default: "Название услуги для агентства"
        }
    }
    private var codeHint: String {
        switch draft.component {
        case "hotel": "MAKKAH-TWIN"
        case "flight": "HY335"
        default: "BUS-50"
        }
    }

    private var schedule: some View {
        VendorSection(title: "Наличие и цена") {
            VendorDate("Начало", day: $draft.startDay)
            VendorDate(draft.component == "hotel" ? "Последняя ночь" : "Последняя дата", day: $draft.endDay)
            VendorInput("Количество на каждую дату", $draft.capacity, keyboard: .numberPad)
            Text("Укажите общий объём. Система вычтет занятые места. Ноль закрывает продажи.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if draft.component != "hotel" && draft.component != "flight" {
                Picker("Единица", selection: $draft.unit) {
                    ForEach(AgencyPartnerContract.Unit.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }.pickerStyle(.menu).disabled(!draft.canEditIdentity)
            }
            HStack(alignment: .bottom) {
                VendorInput(SupplyDesk.unitTitle(draft.unit), $draft.amount, keyboard: .decimalPad)
                Picker("Валюта", selection: $draft.currency) {
                    ForEach(AgencyPartnerRules.currencies, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu).frame(minHeight: BusinessDesign.Size.tap)
                    .disabled(!draft.canEditIdentity)
            }
        }
    }

    private var agreements: some View {
        VendorSection(title: "Договорные тарифы") {
            Picker("Применять", selection: Binding(get: { draft.contractScope }, set: { draft.setScope($0) })) {
                if draft.published {
                    Text(SupplyVendor.ContractScope.none.rawValue).tag(SupplyVendor.ContractScope.none)
                }
                Text(SupplyVendor.ContractScope.selected.rawValue).tag(SupplyVendor.ContractScope.selected)
                Text(SupplyVendor.ContractScope.all.rawValue).tag(SupplyVendor.ContractScope.all)
            }.pickerStyle(.menu)
            switch draft.contractScope {
            case .none:
                Text("Для этой услуги действует цена каталога.").font(.footnote)
            case .all:
                Text("Подойдут текущие и будущие договоры по этой услуге, валюте, единице цены и датам. Чтобы разделить типы номеров или рейсы, выберите конкретные договоры.")
                    .font(.footnote)
            case .selected:
                NavigationLink {
                    SupplyVendorContracts(inventory: inventory, draft: $draft)
                } label: {
                    BusinessOperatorRow(title: "Выбрать договоры",
                                        subtitle: "Выбрано · " + String(draft.contractIDs?.count ?? 0),
                                        symbol: "doc.text")
                }.buttonStyle(.plain)
                Text("Договорная цена применяется только к выбранным соглашениям. Завершённые договоры не дают доступа.")
                    .font(.footnote)
            }
        }
    }

    private var deadlines: some View {
        VendorSection(title: "Сроки и депозит") {
            VendorInput("Резерв в минутах", $draft.hold, keyboard: .numberPad)
            VendorInput("Депозит, %", $draft.deposit, keyboard: .decimalPad)
            BusinessInlineDivider()
            Text("Дней до даты услуги").font(.headline)
            VendorInput("Снятие квоты", $draft.release, keyboard: .numberPad)
            VendorInput("Оплата", $draft.payment, keyboard: .numberPad)
            VendorInput("Отмена", $draft.cancellation, keyboard: .numberPad)
            Text("Ноль означает день оказания услуги. Сроки рассчитываются по времени Мекки.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    private var periods: some View {
        VendorSection(title: "Особые периоды") {
            Text("На праздники или высокий сезон задайте отдельное количество и цену. Обе даты включены.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            ForEach($draft.periods) { $period in
                BusinessInlineDivider()
                VendorDate("С", day: $period.startDay)
                VendorDate("По", day: $period.endDay)
                VendorInput("Количество", $period.capacity, keyboard: .numberPad)
                VendorInput("Цена · " + draft.currency, $period.amount, keyboard: .decimalPad)
                if editable {
                    Button("Удалить период", role: .destructive) {
                        let id = period.id
                        draft.periods.removeAll { $0.id == id }
                    }.frame(minHeight: BusinessDesign.Size.tap)
                }
            }
            if editable && draft.periods.count < 32 {
                Button("Добавить период") { draft.addPeriod() }
                    .buttonStyle(BusinessActionStyle(primary: false))
                    .disabled(!draft.canAddPeriod)
            }
        }
    }
}
