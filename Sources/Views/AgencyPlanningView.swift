import SwiftUI

/// The agency workspace is reached only from the currently selected company.
/// The existing staff Tours tab and its local drafts remain independent.
@MainActor
struct AgencyPlanningView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var store: AgencyPlanningStore
    @State private var section = BusinessTourPlanningSection.groups
    @State private var search = ""
    @State private var editor: AgencyPlanningRecord?
    @State private var chooseProduct = false
    @State private var retrying = false
    @State private var workID: String?
    @State private var pendingWork: String?
    @State private var pendingProduct: BusinessTourPlan?
    @State private var initialCreate = false
    @State private var category: String?
    private let embedded: Bool

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, expiresAt: Date,
         initialSection: BusinessTourPlanningSection = .groups, initialCreate: Bool = false, initialCategory: String? = nil, embedded: Bool = false, valid: @escaping @MainActor () -> Bool,
         onSnapshot: @escaping @MainActor ([BusinessTourPlan], [BusinessDeparturePlan]) -> Void = { _, _ in },
         onMutationStarted: @escaping @MainActor () -> Void = {}) {
        self.embedded = embedded
        _category = State(initialValue: initialCategory)
        _section = State(initialValue: initialSection)
        _initialCreate = State(initialValue: initialCreate)
        _store = StateObject(wrappedValue: AgencyPlanningStore(client: client, organization: org,
                                                              expiresAt: expiresAt, valid: valid, onSnapshot: onSnapshot, onMutationStarted: onMutationStarted))
    }
    private var active: Bool { phase == .active && store.scopeIsCurrent }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
    private var content: some View {
            VStack(spacing: 0) {
                BusinessHeaderPills(labels: BusinessTourPlanningSection.labels, selected: section.rawValue) {
                    if let next = BusinessTourPlanningSection(rawValue: $0) { section = next; search = ""; category = nil }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                        companyHeader
                        if !store.scopeIsCurrent || store.status == .closed {
                            ContentUnavailableView("Доступ закрыт", systemImage: "lock.shield")
                        } else if (store.status == .loading || store.status == .idle) && !retrying {
                            VStack(alignment: .leading, spacing: 12) {
                                RoundedRectangle(cornerRadius: 12).fill(BusinessDesign.secondarySurface).frame(width: 128, height: 20)
                                RoundedRectangle(cornerRadius: 12).fill(BusinessDesign.secondarySurface).frame(height: 68)
                            }.padding(BusinessDesign.Size.controlInset).businessCard()
                                .accessibilityLabel("Загружаем планы")
                        } else if store.status != .ready {
                            VStack(alignment: .leading, spacing: 12) {
                                Label(store.status == .denied ? "Нет доступа к планам" : "Не удалось загрузить планы",
                                      systemImage: "exclamationmark.circle").font(.headline)
                                if let notice = store.notice { Text(notice).font(.subheadline).foregroundStyle(BusinessDesign.muted) }
                                Button("Обновить") { reload(fromCTA: true) }.buttonStyle(BusinessActionStyle(primary: false, isLoading: retrying))
                                    .disabled(store.busy)
                            }.padding(BusinessDesign.Size.controlInset).businessCard()
                        } else {
                            searchField
                            switch section {
                            case .groups: groupContent
                            case .products: productContent
                            case .archive: archiveContent
                            }
                        }
                    }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                }
                .scrollBounceBehavior(.always)
                .refreshable { if active && editor == nil && !store.busy { try? await store.refresh() } }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(BusinessDesign.background).privacySensitive()
            .navigationTitle("Туры и выезды").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Закрыть", action: close) } }
                ToolbarItem(placement: .primaryAction) {
                    Button { reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Обновить планы")
                        .disabled(store.busy || !active || editor != nil)
                }
            }
            .interactiveDismissDisabled(editor != nil || store.busy)
            .task {
                if active, store.status == .idle { try? await store.refresh(policy: .cached) }
                if initialCreate, active, store.status == .ready, store.canWrite, store.hasRoom {
                    initialCreate = false
                    editor = .product(newProduct())
                }
            }
            .task(id: store.expiresAt) {
                do {
                    try await Task.sleep(for: .seconds(max(0, store.expiresAt.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    close()
                } catch {}
            }
            .onChange(of: store.scopeIsCurrent) { _, current in if !current { close() } }
            .onChange(of: phase) { _, next in if next == .background { close() } }
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
            .navigationDestination(item: $workID) { id in
                AgencyDepartureWorkView(client: store.client, org: store.organization, id: id,
                    valid: { store.scopeIsCurrent && workID == id })
                    .toolbar(.hidden, for: .tabBar)
            }
            .onDisappear { if workID == nil { store.close() } }
            .sheet(isPresented: $chooseProduct, onDismiss: openPendingProduct) { picker }
            .sheet(item: $editor, onDismiss: openPendingProduct) { record in
                AgencyPlanEditor(store: store, initial: record, onOpenWork: { pendingWork = $0 }) { product in
                    pendingProduct = product
                }
                .id(record.id)
            }
    }

    private func newProduct() -> BusinessTourPlan {
        var plan = BusinessTourPlan(); plan.category = category ?? "Standard"
        plan.flightPlan = "Рейс выбирается при создании выезда"
        plan.transportPlan = "Групповой автобус"
        return plan
    }

    private var companyHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.organization.name).font(.subheadline.weight(.semibold)).foregroundStyle(BusinessDesign.muted)
            Text(section == .groups ? "Выезды" : section == .products ? (category.map(BusinessPackageCategory.title) ?? "Продукты") : "Архив")
                .font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            Text("Планы организации. Бронирования, остатки, публикация и оплата здесь не активируются.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(BusinessDesign.muted)
            TextField("Поиск по названию и городу", text: $search)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
            }
        }.businessInputSurface()
    }

    private func matches(_ name: String) -> Bool { query.isEmpty || name.localizedCaseInsensitiveContains(query) }

    private var groupContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                if store.eligibleProducts.isEmpty {
                    section = .products; search = ""
                    if store.products.filter({ !$0.archived }).isEmpty && store.hasRoom { editor = .product(newProduct()) }
                } else { chooseProduct = true }
            } label: {
                Text(store.eligibleProducts.isEmpty ? "Подготовить продукт" : "Спланировать выезд")
            }.buttonStyle(BusinessActionStyle()).disabled(!store.canWrite || !store.hasRoom)
            if !store.hasRoom { quotaNotice }
            let list = store.departures.filter { !$0.archived && matches($0.displayName + " " + $0.product.displayName + " " + $0.product.origin) }
            if list.isEmpty {
                ContentUnavailableView(query.isEmpty ? "Нет планов выезда" : "Ничего не найдено",
                                       systemImage: "calendar")
            }
            ForEach(list) { item in departureRow(item) }
        }
    }
    private var productContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if category != nil { Button("Все категории") { category = nil }.buttonStyle(BusinessActionStyle(primary: false)) }
            Button("Создать продукт") { editor = .product(newProduct()) }
                .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite || !store.hasRoom)
            if !store.hasRoom { quotaNotice }
            let list = store.products.filter { !$0.archived && (category == nil || $0.category == category) && matches($0.displayName + " " + $0.origin + " " + $0.category) }
            if list.isEmpty {
                ContentUnavailableView(query.isEmpty ? "Нет продуктов" : "Ничего не найдено", systemImage: "square.stack")
            }
            ForEach(list) { item in productRow(item) }
        }
    }

    private var archiveContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            let products = store.products.filter { $0.archived && matches($0.displayName + " " + $0.origin) }
            let departures = store.departures.filter { $0.archived && matches($0.displayName + " " + $0.product.displayName) }
            if products.isEmpty && departures.isEmpty {
                ContentUnavailableView(query.isEmpty ? "Архив пуст" : "Ничего не найдено", systemImage: "archivebox")
            }
            ForEach(departures) { item in departureRow(item) }
            ForEach(products) { item in productRow(item) }
        }
    }
    private var quotaNotice: some View {
        Text("Достигнут предел 500 черновиков, включая архив. Архивирование не освобождает место.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    private func productRow(_ item: BusinessTourPlan) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button { editor = .product(item) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    BusinessOperatorRow(title: item.displayName, subtitle: BusinessPackageCategory.title(item.category) + " · " + String(item.nights) + " ноч. · " + item.source.title,
                                        symbol: "square.stack", chevron: false)
                    if let price = item.price, item.currency == "USD" {
                        Text("План на человека " + price.formatted(.currency(code: "USD"))).font(.subheadline)
                            .foregroundStyle(BusinessDesign.ink)
                    }
                    let departures = store.departures.filter { $0.product.id == item.id && !$0.archived }.count
                    Text("Выездов по плану: " + String(departures)).font(.caption).foregroundStyle(BusinessDesign.muted)
                    Text(item.archived ? "В архиве" : AgencyPlanningContract.canStartDeparture(item) ? "Поля заполнены · не опубликован" : "Черновик · требуется заполнение")
                        .font(.caption).foregroundStyle(BusinessDesign.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            if !item.archived {
                Menu {
                    Button("Новый выезд") {
                        startDeparture(item)
                    }.disabled(!AgencyPlanningContract.canStartDeparture(item) || !store.hasRoom)
                    Button("Дублировать продукт") { editor = .product(item.duplicate()) }
                        .disabled(!store.hasRoom)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }.accessibilityLabel("Действия с продуктом").disabled(!store.canWrite)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func departureRow(_ item: BusinessDeparturePlan) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button { editor = .departure(item) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    BusinessOperatorRow(title: item.displayName, subtitle: BusinessPlanningRules.dateText(item.startDate) + " — " + BusinessPlanningRules.dateText(item.endDate),
                                        symbol: "person.3", chevron: false)
                    Text(item.product.displayName + " · версия " + String(item.product.revision)).font(.subheadline)
                    Text("План: " + String(item.minimum) + "–" + String(item.maximum) + " мест").font(.subheadline.weight(.medium))
                    Text(departureLabel(item)).font(.caption).foregroundStyle(BusinessDesign.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            if !item.archived {
                Menu {
                    if store.organization.managesDepartureWork {
                        Button("Команда и план работ") { workID = item.id.uuidString }
                    }
                    Button("Повторить выезд") {
                        if let current = store.eligibleProducts.first(where: { $0.id == item.product.id }),
                           let copy = AgencyPlanningContract.duplicateDeparture(item, latest: current), store.hasRoom {
                            editor = .departure(copy)
                        }
                    }.disabled(!store.eligibleProducts.contains { $0.id == item.product.id } || !store.hasRoom)
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                    .accessibilityLabel("Действия с выездом").disabled(!store.canWrite)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func departureLabel(_ item: BusinessDeparturePlan) -> String {
        if item.archived { return "В архиве" }
        if let validation = store.validation(for: item) {
            return validation.readyForReview ? "План проверен · продажи закрыты" : "Требуется проверка условий"
        }
        return "Готовность не подтверждена · продажи закрыты"
    }
    private var picker: some View {
        NavigationStack {
            List(store.eligibleProducts) { item in
                Button {
                    pendingProduct = item; chooseProduct = false
                } label: {
                    BusinessOperatorRow(title: item.displayName, subtitle: BusinessPackageCategory.title(item.category) + " · " + String(item.nights) + " ноч.", symbol: "square.stack")
                }.buttonStyle(.plain)
            }
            .listStyle(.plain)
            .navigationTitle("Выберите продукт").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { chooseProduct = false } } }
        }
        .privacySensitive()
    }
    private func openPendingProduct() {
        if let id = pendingWork {
            pendingWork = nil
            if active && store.organization.managesDepartureWork { workID = id }
            return
        }
        guard let product = pendingProduct else { return }
        pendingProduct = nil
        startDeparture(product)
    }
    private func startDeparture(_ product: BusinessTourPlan) {
        guard store.scopeIsCurrent, phase != .background, store.canWrite, store.hasRoom, store.eligibleProducts.contains(product) else {
            section = .products; return
        }
        section = .groups; search = ""
        var departure = BusinessDeparturePlan(product: product)
        departure.hotelResource = [product.makkahHotelPlan, product.madinahNights > 0 ? product.madinahHotelPlan : ""].filter { !$0.isEmpty }.joined(separator: " / ")
        departure.transferResource = product.transportPlan
        departure.visaResource = product.visaPlan; departure.guideResource = product.guidePlan
        departure.responsibleRole = "Менеджер группы"
        editor = .departure(departure)
    }
    private func reload(fromCTA: Bool = false) {
        guard active, !store.busy, editor == nil else { return }
        retrying = fromCTA
        Task {
            defer { retrying = false }
            try? await store.refresh()
        }
    }
    private func close() {
        pendingProduct = nil; editor = nil; chooseProduct = false; search = ""
        store.close(); dismiss()
    }
}
