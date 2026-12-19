import SwiftUI

enum BusinessTourPlanningSection: Int, CaseIterable, Hashable {
    case groups, products, archive
    static let labels = ["Группы", "Продукты", "Архив"]
}

/// An explicitly local authoring workspace, not an inventory or sales system.
@MainActor struct BusinessTourPlanningView: View {
    let owner: String
    @Binding var section: BusinessTourPlanningSection
    let openIndividual: (Bool) -> Void
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: BusinessTourPlanningStore
    @State private var search = ""
    @State private var editor: Editor?
    @State private var chooseProduct = false

    private enum Editor: Identifiable {
        case product(BusinessTourPlan, Bool), departure(BusinessDeparturePlan, Bool)
        var id: String {
            switch self {
            case let .product(value, _): return "p-" + value.id.uuidString
            case let .departure(value, _): return "d-" + value.id.uuidString
            }
        }
    }
    init(owner: String, section: Binding<BusinessTourPlanningSection>, openIndividual: @escaping (Bool) -> Void) {
        self.owner = owner; _section = section; self.openIndividual = openIndividual
        _store = StateObject(wrappedValue: BusinessTourPlanningStore(owner: owner))
    }
    private var activeProducts: [BusinessTourPlan] { store.products.filter { !$0.archived } }
    private var eligibleProducts: [BusinessTourPlan] { activeProducts.filter { $0.issues.isEmpty } }
    private func matches(_ value: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || value.localizedCaseInsensitiveContains(query)
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BusinessRootMasthead(section: .bookings, pills: AnyView(
                    BusinessHeaderPills(labels: BusinessTourPlanningSection.labels, selected: section.rawValue) { value in
                        if let next = BusinessTourPlanningSection(rawValue: value) { section = next; search = "" }
                    }
                ), onRefresh: { store.reload() })
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(BusinessDesign.muted)
                        TextField("Поиск черновиков", text: $search)
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Очистить поиск") }
                    }.businessInputSurface()
                    if let error = store.error {
                        Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
                        Button("Обновить черновики") { store.reload() }.buttonStyle(BusinessActionStyle(primary: false))
                    }
                    individualLink
                    switch section {
                    case .groups: groupContent
                    case .products: productContent
                    case .archive: archiveContent
                    }
                }
                .businessAdaptiveReadableWidth().padding(.horizontal, BusinessDesign.Space.page).padding(.bottom, 24)
            }
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { store.reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { store.reload() } }
        .onChange(of: appLock.isLocked) { _, locked in if locked { pendingProduct = nil; editor = nil; chooseProduct = false } }
        .sheet(isPresented: $chooseProduct, onDismiss: openPendingProduct) { productPicker }
        .fullScreenCover(item: $editor, onDismiss: {
            store.reload()
            if pendingProduct != nil { openPendingProduct() }
        }) { item in
            NavigationStack {
                switch item {
                case let .product(value, preview):
                    BusinessTourPlanEditor(draft: value, preview: preview, store: store) { saved in
                        pendingProduct = saved
                        section = .groups
                        search = ""
                    }
                case let .departure(value, preview):
                    BusinessDeparturePlanEditor(draft: value, preview: preview, store: store)
                }
            }
        }
    }
    private var localNotice: some View {
        Label("Черновики только на этом устройстве. Продажи и резервирование групп пока недоступны.", systemImage: "tray")
            .font(.footnote).foregroundStyle(.secondary)
    }
    private var individualLink: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { openIndividual(section == .archive) } label: {
                BusinessOperatorRow(title: section == .archive ? "Архив бронирований" : "Индивидуальные поездки", subtitle: "Бронирования, предложения и заявки", symbol: "suitcase.rolling")
            }.buttonStyle(.plain)
            if section != .archive {
                BusinessInlineDivider()
                Button { navigation.showConfigurator() } label: {
                    BusinessOperatorRow(title: "Новое бронирование", subtitle: "Индивидуальный пакет или группа", symbol: "plus.circle")
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal, 16).businessCard()
    }
    private var groupContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            localNotice
            Button {
                if activeProducts.isEmpty { section = .products; editor = .product(BusinessTourPlan(), false) }
                else if eligibleProducts.isEmpty { section = .products; search = "" }
                else { chooseProduct = true }
            } label: { Text(eligibleProducts.isEmpty ? (activeProducts.isEmpty ? "Создать первый продукт" : "Завершить продукт") : "Спланировать выезд") }.buttonStyle(BusinessActionStyle()).disabled(store.error != nil)
            let items = store.departures.filter { !$0.archived && matches($0.displayName + " " + $0.product.displayName) }
            if items.isEmpty && store.error == nil {
                ContentUnavailableView(search.isEmpty ? "Пока нет черновиков выездов" : "Ничего не найдено", systemImage: "person.3")
            }
            ForEach(items) { item in departureRow(item) }
        }
    }
    private var productContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            localNotice
            Button { editor = .product(BusinessTourPlan(), false) } label: { Text("Создать продукт") }
                .buttonStyle(BusinessActionStyle()).disabled(store.error != nil)
            let items = activeProducts.filter { matches($0.displayName + " " + $0.origin) }
            if items.isEmpty && store.error == nil { ContentUnavailableView(search.isEmpty ? "Нет продуктов" : "Ничего не найдено", systemImage: "square.stack") }
            ForEach(items) { item in productRow(item) }
        }
    }
    private var archiveContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Архив локальных черновиков").font(.title3.bold())
            let departures = store.departures.filter { $0.archived && matches($0.displayName) }
            let products = store.products.filter { $0.archived && matches($0.displayName) }
            if departures.isEmpty && products.isEmpty && store.error == nil { ContentUnavailableView("Архив пуст", systemImage: "archivebox") }
            ForEach(departures) { item in departureRow(item) }
            ForEach(products) { item in productRow(item) }
        }
    }
    private func productRow(_ item: BusinessTourPlan) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button { editor = .product(item, true) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    BusinessOperatorRow(title: item.displayName, subtitle: "\(item.category) · \(item.nights) ноч. · \(item.source.title)", symbol: "square.stack", chevron: false)
                    Text(item.issues.isEmpty ? "Заполнен · не опубликован" : "Черновик · \(item.issues.count) пунктов для проверки")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.buttonStyle(.plain)
            Menu {
                if !item.archived {
                    Button("Новый выезд") { editor = .departure(BusinessDeparturePlan(product: item), false) }
                        .disabled(!item.issues.isEmpty)
                    Button("Дублировать") { editor = .product(item.duplicate(), false) }
                }
                Button(item.archived ? "Восстановить" : "В архив") {
                    var next = item; next.archived.toggle(); _ = store.saveProduct(next)
                }
            } label: { moreControl }.accessibilityLabel("Действия с продуктом")
        }.padding(16).businessCard()
    }
    private func departureRow(_ item: BusinessDeparturePlan) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button { editor = .departure(item, true) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    BusinessOperatorRow(title: item.displayName, subtitle: BusinessPlanningRules.dateText(item.startDate) + " — " + BusinessPlanningRules.dateText(item.endDate), symbol: "person.3", chevron: false)
                    Text("План: \(item.minimum)–\(item.maximum) мест · остаток не подтверждён").font(.subheadline).foregroundStyle(.secondary)
                    let count = navigation.selections.party(for: item.id, login: owner).members.count
                    if count > 0 && !item.archived {
                        Text("В подборе · " + String(count)).font(.subheadline.weight(.medium))
                    }
                    Text(item.archived ? "В архиве" : (item.issues.isEmpty ? "План заполнен · продажи закрыты" : "Проверить · " + String(item.issues.count))).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            Menu {
                if !item.archived {
                    Button("Повторить выезд") {
                        var copy = item.duplicate()
                        if let latest = eligibleProducts.first(where: { $0.id == item.product.id }) {
                            copy.adopt(latest)
                            editor = .departure(copy, false)
                        }
                    }.disabled(!eligibleProducts.contains { $0.id == item.product.id })
                }
                Button(item.archived ? "Восстановить" : "В архив") { 
                    var next = item
                    next.archived.toggle()
                    if store.saveDeparture(next) { navigation.groupWork[item.id] = nil; navigation.selections.remove(item.id) }
                }
            } label: { moreControl }.accessibilityLabel("Действия с выездом")
        }.padding(16).businessCard()
    }
    private var moreControl: some View {
        Image(systemName: "ellipsis").font(.headline).foregroundStyle(BusinessDesign.ink)
            .frame(width: 44, height: 44).businessGlass(in: Circle(), interactive: true)
    }
    private var productPicker: some View {
        NavigationStack {
            List(eligibleProducts) { item in
                Button {
                    // Dismiss the chooser before presenting the full-screen editor.
                    pendingProduct = item
                    chooseProduct = false
                } label: { BusinessOperatorRow(title: item.displayName, subtitle: "\(item.nights) ноч. · \(item.category)", symbol: "square.stack") }
                    .buttonStyle(.plain)
            }
            .listStyle(.plain).navigationTitle("Выберите продукт").navigationBarTitleDisplayMode(.inline)
            .businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { chooseProduct = false } } }
        }
    }
    private func openPendingProduct() {
        defer { pendingProduct = nil }
        guard !appLock.isLocked, let item = pendingProduct else { return }
        store.reload()
        guard eligibleProducts.contains(item) else { section = .products; search = ""; return }
        editor = .departure(BusinessDeparturePlan(product: item), false)
    }
    @State private var pendingProduct: BusinessTourPlan?
}

private struct PlanningField: View {
    let title: String
    let placeholder: String
    @Binding var value: String
    var multiline = false
    var money = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            if multiline {
                TextField(placeholder, text: $value, axis: .vertical).lineLimit(3...6)
                    .padding(14).background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.compact, style: .continuous))
            } else {
                TextField(placeholder, text: $value).keyboardType(money ? .decimalPad : .default).businessInputSurface()
            }
        }
    }
}
private struct PlanningIssues: View {
    let issues: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(issues.isEmpty ? "Поля заполнены" : "Что осталось заполнить").font(.headline)
            ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                Label(issue, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(.secondary)
            }
            Text("Заполненный черновик не означает подтверждение поставщиков, цены или доступности.").font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).businessCard()
    }
}
private struct PlanningSummaryLine: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.isEmpty ? "Не указано" : value).font(.body)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor private struct BusinessTourPlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @ObservedObject var store: BusinessTourPlanningStore
    @State private var draft: BusinessTourPlan
    private let original: BusinessTourPlan
    @State private var step: Int
    @State private var confirmClose = false
    private let labels = ["Основное", "Услуги", "Условия", "Обзор"]
    @State private var productChanged = false
    let planDeparture: (BusinessTourPlan) -> Void
    init(draft: BusinessTourPlan, preview: Bool, store: BusinessTourPlanningStore, planDeparture: @escaping (BusinessTourPlan) -> Void) {
        self.planDeparture = planDeparture
        original = draft; _draft = State(initialValue: draft); _step = State(initialValue: preview ? 3 : 0); self.store = store
    }
    var body: some View {
        VStack(spacing: 0) {
            BusinessHeaderPills(labels: labels, selected: step) { step = $0 }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if draft.archived { Text("Архивный черновик · только просмотр").font(.subheadline).foregroundStyle(.secondary) }
                    switch step {
                    case 0: basics
                    case 1: services
                    case 2: terms
                    default: preview
                    }
                    if let error = store.error { Text(error).font(.footnote).foregroundStyle(.red) }
                }.disabled(draft.archived && step != 3).businessAdaptiveReadableWidth().padding(18)
            }.id(step).scrollDismissesKeyboard(.interactively)
            if !draft.archived {
                VStack(spacing: 8) {
                    if step < 3 { Button("Продолжить") { step += 1 }.buttonStyle(BusinessActionStyle()) }
                    if productChanged {
                        Text("Продукт изменён в другом окне. Закройте его и проверьте последнюю версию.").font(.footnote).foregroundStyle(.red)
                    }
                    if step == 3 && draft.issues.isEmpty {
                        Button(draft == original && draft.revision > 0 ? "Перейти к выезду" : "Сохранить и перейти к выезду") {
                            guard !appLock.isLocked else { return }
                            let needsSave = draft != original || draft.revision == 0
                            if needsSave {
                                guard store.saveProduct(draft) else { return }
                            } else { store.reload() }
                            guard let saved = store.products.first(where: { $0.id == draft.id && !$0.archived }),
                                  saved.issues.isEmpty, needsSave || saved == draft else {
                                productChanged = true
                                return
                            }
                            planDeparture(saved)
                            dismiss()
                        }.buttonStyle(BusinessActionStyle())
                    }
                    Button("Сохранить черновик") { if !appLock.isLocked && store.saveProduct(draft) { dismiss() } }
                        .buttonStyle(BusinessActionStyle(primary: step == 3 && !draft.issues.isEmpty))
                        .disabled(draft.displayName.isEmpty || appLock.isLocked || (draft == original && draft.revision > 0))
                }.padding(18).background(BusinessDesign.background)
            }
        }
        .background(BusinessDesign.background)
        .navigationTitle(original.revision == 0 ? "Новый продукт" : original.displayName)
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button { if draft == original { dismiss() } else { confirmClose = true } } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть") } }
        .confirmationDialog("Закрыть без сохранения?", isPresented: $confirmClose, titleVisibility: .visible) { Button("Не сохранять", role: .destructive) { dismiss() } }
        .interactiveDismissDisabled(draft != original)
        .environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
    }
    private var basics: some View {
        VStack(alignment: .leading, spacing: 16) {
            PlanningField(title: "Название", placeholder: "Например, Comfort", value: $draft.name)
            Picker("Тип пакета", selection: $draft.source) { ForEach(BusinessPlanningSource.allCases) { Text($0.title).tag($0) } }
            Picker("Категория", selection: $draft.category) { ForEach(["Economy", "Standard", "Comfort", "Luxury"], id: \.self) { Text($0).tag($0) } }
            PlanningField(title: "Город вылета", placeholder: "Город или код аэропорта", value: $draft.origin)
            Stepper("Мекка · \(draft.makkahNights) ноч.", value: $draft.makkahNights, in: 1...90)
            Stepper("Медина · \(draft.madinahNights) ноч.", value: $draft.madinahNights, in: 0...90)
            Text("Всего \(draft.nights) ночей").font(.headline)
        }
    }
    private var services: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("План услуг · без подтверждений поставщиков").font(.subheadline).foregroundStyle(.secondary)
            PlanningField(title: "Перелёт", placeholder: "Маршрут и предполагаемые условия", value: $draft.flightPlan, multiline: true)
            PlanningField(title: "Мекка", placeholder: "Отель, категории номеров, питание", value: $draft.makkahHotelPlan, multiline: true)
            if draft.madinahNights > 0 { PlanningField(title: "Медина", placeholder: "Отель, категории номеров, питание", value: $draft.madinahHotelPlan, multiline: true) }
            PlanningField(title: "Трансфер", placeholder: "Маршрут и транспорт", value: $draft.transportPlan, multiline: true)
            PlanningField(title: "Визы", placeholder: "Условия или не включено", value: $draft.visaPlan, multiline: true)
            PlanningField(title: "Гид", placeholder: "План сопровождения или не включено", value: $draft.guidePlan, multiline: true)
            PlanningField(title: "Другие услуги", placeholder: "Питание, зияраты, дополнительные услуги", value: $draft.inclusions, multiline: true)
        }
    }
    private var terms: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Валюта планирования", selection: $draft.currency) { ForEach(["USD", "SAR", "UZS", "EUR"], id: \.self) { Text($0).tag($0) } }
            PlanningField(title: "Плановая цена на человека, " + draft.currency, placeholder: "0.00", value: $draft.targetPrice, money: true)
            PlanningField(title: "Условия поездки", placeholder: "Что включено, изменение и отмена", value: $draft.conditions, multiline: true)
            Text("Не коммерческое предложение и не цена, подтверждённая Payments.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.displayName.isEmpty ? "Новый продукт" : draft.displayName).font(.largeTitle.bold())
            PlanningSummaryLine(label: "Пакет", value: draft.source.title + " · " + draft.category)
            PlanningSummaryLine(label: "Маршрут", value: draft.origin + " · \(draft.nights) ночей")
            PlanningSummaryLine(label: "Перелёт", value: draft.flightPlan)
            PlanningSummaryLine(label: "Мекка · \(draft.makkahNights) ноч.", value: draft.makkahHotelPlan)
            if draft.madinahNights > 0 { PlanningSummaryLine(label: "Медина · \(draft.madinahNights) ноч.", value: draft.madinahHotelPlan) }
            PlanningSummaryLine(label: "Трансфер", value: draft.transportPlan)
            PlanningSummaryLine(label: "Виза", value: draft.visaPlan)
            PlanningSummaryLine(label: "Гид", value: draft.guidePlan)
            PlanningSummaryLine(label: "Дополнительно", value: draft.inclusions)
            PlanningSummaryLine(label: "Плановая цена на человека", value: draft.price.map { $0.formatted(.currency(code: draft.currency)) } ?? "Не указана")
            PlanningSummaryLine(label: "Условия", value: draft.conditions)
            PlanningIssues(issues: draft.issues)
        }
    }
}

@MainActor private struct BusinessDeparturePlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @ObservedObject var store: BusinessTourPlanningStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var auth: AuthStore
    private var work: Binding<GroupOperationsDraft> {
        Binding(get: {
            guard !appLock.isLocked, auth.user?.login == store.owner,
                  let saved = navigation.groupWork[original.id], saved.revision == original.revision,
                  saved.owner == store.owner else { return GroupOperationsDraft() }
            return saved.work
        }, set: { value in
            guard !appLock.isLocked, auth.user?.login == store.owner,
                  !original.archived, store.departures.contains(original) else { return }
            navigation.groupWork[original.id] = GroupWorkSnapshot(owner: store.owner, revision: original.revision, work: value)
        })
    }
    @State private var draft: BusinessDeparturePlan
    private let original: BusinessDeparturePlan
    @State private var step: Int
    @State private var confirmClose = false
    @State private var proposedProduct: BusinessTourPlan?
    @State private var confirmUpdate = false
    private let labels = ["Выезд", "Ресурсы", "Продажи", "Обзор"]
    init(draft: BusinessDeparturePlan, preview: Bool, store: BusinessTourPlanningStore) {
        original = draft; _draft = State(initialValue: draft); _step = State(initialValue: preview ? 3 : 0); self.store = store
    }
    var body: some View {
        VStack(spacing: 0) {
            BusinessHeaderPills(labels: labels, selected: step) { step = $0 }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Локальный черновик · группа не создана на сервере").font(.footnote).foregroundStyle(.secondary)
                    if draft.archived { Text("В архиве · только просмотр").font(.subheadline).foregroundStyle(.secondary) }
                    switch step {
                    case 0: basics
                    case 1: resources
                    case 2: sales
                    default: preview
                    }
                    if let error = store.error { Text(error).font(.footnote).foregroundStyle(.red) }
                }.disabled(draft.archived && step != 3).businessAdaptiveReadableWidth().padding(18)
            }.id(step).scrollDismissesKeyboard(.interactively)
            if !draft.archived {
                VStack(spacing: 8) {
                    if step < 3 { Button("Продолжить") { step += 1 }.buttonStyle(BusinessActionStyle()) }
                    if draft != original && navigation.groupWork[draft.id] != nil {
                        Text("Новая версия плана сбросит временную сверку, комнаты и расписание.").font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Сохранить план выезда") { if !appLock.isLocked && store.saveDeparture(draft) { navigation.groupWork[draft.id] = nil; dismiss() } }
                        .buttonStyle(BusinessActionStyle(primary: step == 3)).disabled(draft.displayName.isEmpty || appLock.isLocked || (draft == original && draft.revision > 0))
                }.padding(18).background(BusinessDesign.background)
            }
        }.background(BusinessDesign.background)
        .navigationTitle(original.revision == 0 ? "Новый выезд" : original.displayName)
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button { if draft == original { dismiss() } else { confirmClose = true } } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть") } }
        .confirmationDialog("Закрыть без сохранения?", isPresented: $confirmClose, titleVisibility: .visible) { Button("Не сохранять", role: .destructive) { dismiss() } }
        .onChange(of: auth.user?.login) { _, _ in dismiss() }
        .interactiveDismissDisabled(draft != original)
        .environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
    }
    private var basics: some View {
        VStack(alignment: .leading, spacing: 16) {
            PlanningSummaryLine(label: "Версия продукта · " + String(draft.product.revision), value: draft.product.displayName + " · " + draft.product.category)
            PlanningField(title: "Название выезда", placeholder: "Название", value: $draft.name)
            DatePicker("Начало", selection: Binding(get: { draft.startDate }, set: { draft.moveStart(to: $0) }), displayedComponents: .date)
            DatePicker("Возвращение", selection: $draft.endDate, displayedComponents: .date)
            if BusinessPlanningRules.day(draft.endDate) != draft.plannedEnd {
                Button("Вернуть дату по программе · " + BusinessPlanningRules.dateText(draft.plannedEnd)) {
                    draft.endDate = draft.plannedEnd
                }
            }
            Stepper("Минимум · \(draft.minimum)", value: $draft.minimum, in: 1...1000)
            Stepper("Максимум · \(draft.maximum)", value: $draft.maximum, in: 1...1000)
            if draft.minimum > draft.maximum { Text("Минимум больше максимума").font(.footnote).foregroundStyle(.red) }
        }
    }
    private var resources: some View {
        VStack(alignment: .leading, spacing: 16) {
            BusinessCapacityEditor(plan: Binding(get: { draft.capacityPlan ?? BusinessCapacityPlan() },
                set: { draft.capacityPlan = $0 }), target: draft.maximum, medina: draft.product.madinahNights > 0)
            Text("Опишите необходимые ресурсы. Это не закупки и не резервы. Не вводите паспортные данные.").font(.footnote).foregroundStyle(.secondary)
            PlanningField(title: "Перелёт", placeholder: draft.product.flightPlan.isEmpty ? "План мест" : draft.product.flightPlan, value: $draft.flightResource, multiline: true)
            PlanningField(title: "Отели", placeholder: "План номерного фонда в двух городах", value: $draft.hotelResource, multiline: true)
            PlanningField(title: "Транспорт", placeholder: "Автобусы, вместимость", value: $draft.transferResource, multiline: true)
            PlanningField(title: "Визы", placeholder: "План или не включено", value: $draft.visaResource, multiline: true)
            PlanningField(title: "Гид", placeholder: "План или не включено", value: $draft.guideResource, multiline: true)
        }
    }
    private var sales: some View {
        VStack(alignment: .leading, spacing: 16) {
            DatePicker("Дедлайн продаж", selection: $draft.salesDeadline, displayedComponents: .date)
            PlanningField(title: "Плановая цена на человека, " + draft.product.currency, placeholder: "Новый расчёт", value: $draft.targetPrice, money: true)
            PlanningField(title: "Ответственная роль", placeholder: "Например, менеджер группы", value: $draft.responsibleRole)
            Toggle("Прямые продажи", isOn: $draft.directSales)
            Text("Здесь задаются условия плана. Продажи, оплата и удержание мест недоступны.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.displayName.isEmpty ? "Новый выезд" : draft.displayName).font(.largeTitle.bold())
            PlanningSummaryLine(label: "Продукт · версия " + String(draft.product.revision), value: draft.product.displayName + " · " + draft.product.category)
            if !draft.archived {
                if let latest = store.products.first(where: { $0.id == draft.product.id && !$0.archived }) {
                    if latest.revision > draft.product.revision {
                        Text("Продукт обновлён. В этом выезде сохранена прежняя версия.").font(.subheadline)
                        if latest.issues.isEmpty {
                            Button("Обновить условия по продукту") { proposedProduct = latest; confirmUpdate = true }
                                .buttonStyle(BusinessActionStyle(primary: false))
                                .confirmationDialog("Заменить условия?", isPresented: $confirmUpdate, titleVisibility: .visible) {
                                    Button("Обновить и сбросить ресурсы", role: .destructive) {
                                        if let proposedProduct { draft.adopt(proposedProduct); step = 0 }
                                    }
                                } message: {
                                    Text("Цена и расчёт ресурсов будут очищены. Дата возвращения изменится по программе. Для записи изменений сохраните выезд.")
                                }
                        }
                    }
                } else { Text("Исходный продукт недоступен. Сохранена версия этого выезда.").font(.footnote) }
                if draft == original && draft.revision > 0 {
                    let selected = navigation.selections.party(for: draft.id, login: auth.user?.login)
                    NavigationLink {
                        DeparturePartyView(departure: draft, store: store)
                    } label: {
                        Text(selected.members.isEmpty ? "Добавить паломника" : "Паломники · " + String(selected.members.count))
                    }.buttonStyle(BusinessActionStyle())
                    GroupOperationsWorkspace(plan: draft, people: selected.members, work: work)
                        .disabled(appLock.isLocked || store.error != nil || !store.departures.contains(draft))
                    if !selected.members.isEmpty {
                        Text("Подбор до блокировки · места не удерживаются").font(.footnote).foregroundStyle(.secondary)
                        if selected.members.count > draft.maximum {
                            Text("Состав превышает новый максимум. Уберите лишних участников.").foregroundStyle(.orange)
                        }
                    }
                } else {
                    Text("Для подбора паломников сохраните изменения выезда.").font(.footnote).foregroundStyle(.secondary)
                }
                DepartureReadiness(departure: draft) { step = $0 }
            } else {
                PlanningIssues(issues: draft.issues)
            }
            DisclosureGroup("Расписание и условия") {
                DepartureSchedule(departure: draft)
            }
            PlanningSummaryLine(label: "Даты", value: BusinessPlanningRules.dateText(draft.startDate) + " — " + BusinessPlanningRules.dateText(draft.endDate))
            PlanningSummaryLine(label: "Вместимость по плану", value: "\(draft.minimum)–\(draft.maximum) мест")
            if let plan = draft.capacityPlan {
                BusinessCapacitySummary(plan: plan, target: draft.maximum, medina: draft.product.madinahNights > 0)
            }
            PlanningSummaryLine(label: "Дедлайн", value: BusinessPlanningRules.dateText(draft.salesDeadline))
            PlanningSummaryLine(label: "Плановая цена", value: draft.price.map { $0.formatted(.currency(code: draft.product.currency)) } ?? "Не указана")
            PlanningSummaryLine(label: "Перелёт", value: draft.flightResource)
            PlanningSummaryLine(label: "Отели", value: draft.hotelResource)
            PlanningSummaryLine(label: "Транспорт", value: draft.transferResource)
            PlanningSummaryLine(label: "Визы", value: draft.visaResource)
            PlanningSummaryLine(label: "Гид", value: draft.guideResource)
            PlanningSummaryLine(label: "Ответственная роль", value: draft.responsibleRole)
            PlanningSummaryLine(label: "Канал", value: draft.directSales ? "Прямые продажи (план)" : "Не выбран")

        }
    }
}
