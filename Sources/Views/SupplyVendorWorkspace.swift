import SwiftUI

@MainActor
struct SupplyVendorWorkspace: View {
    @ObservedObject var store: PartnerDirectoryStore
    @Environment(\.scenePhase) private var phase
    @State private var orders: SupplyOrders
    @State private var inventory: SupplyVendorInventory
    @State private var page = 0
    @State private var filter = Filter.all
    @State private var archived = false
    @State private var search = ""
    @State private var selected: String?
    @State private var editor: SupplyVendor.Draft?

    private enum Filter: String, CaseIterable {
        case all = "Все заказы", waiting = "Нужен ответ", incoming = "От агентств", outgoing = "Поставщикам"
    }

    init(store: PartnerDirectoryStore) {
        self.store = store
        _orders = State(initialValue: SupplyOrders(client: store.client, org: store.org, valid: { store.authorized }))
        _inventory = State(initialValue: SupplyVendorInventory(store: store))
    }

    private var current: Bool { store.authorized && orders.current && inventory.session.current }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canPublish: Bool { store.org.role == .owner && inventory.verified }
    private var stocks: [SupplyDesk.Stock] {
        inventory.items.filter { item in
            item.archived == archived && (query.isEmpty ||
                [item.title, item.code, item.componentTitle].contains { $0.localizedStandardContains(query) })
        }
    }

    private func visibleOrders(now: Int) -> [SupplyDesk.Order] {
        orders.orders.filter { order in
            switch filter {
            case .all: break
            case .incoming: guard order.supplier == orders.org else { return false }
            case .outgoing: guard order.agency == orders.org else { return false }
            case .waiting:
                guard let action = SupplyVendor.actions(order, org: orders.org, now: now).first,
                      action != .cancel else { return false }
            }
            return query.isEmpty ||
                [order.quote.title, order.quote.code ?? "", order.agencyName, order.supplierName,
                 order.reference ?? "", order.id].contains { $0.localizedStandardContains(query) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessHeaderPills(labels: ["Заказы", "Мои услуги"], selected: page) { newPage in
                if newPage != page { search = ""; page = newPage }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    if !current {
                        Text("Доступ к заказам закрыт.")
                    } else if page == 0 { inbox }
                    else { catalog }
                }
                .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .refreshable { await load(force: true) }
        }
        .background(BusinessDesign.background)
        .navigationTitle("Каталог и заказы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $search, prompt: page == 0 ? "Компания, заказ или код" : "Название или код услуги")
        .navigationDestination(item: $selected) { id in
            SupplyOrderDetail(session: orders, orderID: id, buyer: store.client, company: store.org, fromInbox: true)
        }
        .sheet(item: $editor) { draft in
            SupplyVendorEditor(inventory: inventory, initial: draft, editable: canPublish)
        }
        .task(id: phase == .background ? -1 : page) {
            if phase != .background && selected == nil { await load(force: false) }
        }
        .onChange(of: phase) { _, value in
            if value == .background { clear() }
        }
        .onChange(of: current) { _, allowed in if !allowed { clear() } }
        .sensoryFeedback(.success, trigger: inventory.session.feedback)
        .privacySensitive()
        .overlay { if phase != .active || !store.authorized { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func clear() {
        selected = nil
        editor = nil
        search = ""
        orders.clear()
        inventory.clear()
    }

    private func load(force: Bool) async {
        guard current else { return }
        if page == 0 { _ = await orders.load(force: force) }
        else { await inventory.load(force: force) }
    }

    @ViewBuilder private var inbox: some View {
        if let message = orders.message {
            feedback(message, busy: orders.busy, retry: orders.retryable) { _ = await orders.retry() }
        }
        if orders.loaded {
            Picker("Заказы", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            let now = orders.serverNow()
            let rows = visibleOrders(now: now)
            if rows.isEmpty && !orders.busy && orders.message == nil {
                ContentUnavailableView(filter == .waiting ? "Нет заявок для ответа" : "Заказов пока нет",
                    systemImage: "tray", description: Text(orders.more || !query.isEmpty || filter != .all
                        ? "Проверьте фильтр и поиск. Поиск охватывает загруженные заказы."
                        : "Заказ поставщику можно оформить в плане выезда. Здесь же появятся заявки агентств на ваши услуги."))
            }
            ForEach(rows) { order in
                Button { selected = order.id } label: { orderRow(order, now: now) }
                    .buttonStyle(.plain).disabled(orders.busy)
            }
        }
        if orders.busy { ProgressView().frame(maxWidth: .infinity) }
        else if orders.more && orders.ready {
            Button("Показать ещё") { Task { _ = await orders.loadMore() } }
                .buttonStyle(BusinessActionStyle(primary: false))
        }
    }

    private func orderRow(_ order: SupplyDesk.Order, now: Int) -> some View {
        let inbound = order.supplier == orders.org
        let party = inbound ? order.agencyName : order.supplierName
        let expired = ["held", "pending", "requested", "quoted"].contains(order.status) && (order.expires ?? 0) <= now
        let status = expired ? "Срок истёк · обновите заказ" : SupplyVendor.status(order, org: orders.org)
        return VStack(alignment: .leading, spacing: 8) {
            BusinessOperatorRow(title: order.quote.title, subtitle: (inbound ? "От " : "") + party,
                                symbol: inbound ? "arrow.down.left" : "arrow.up.right")
            Text(status).font(.subheadline.weight(.medium))
            Text(SupplyVendor.serviceRange(order.spec) + " · ×" + String(order.spec.quantity))
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            if ["held", "pending", "requested", "quoted"].contains(order.status),
               let limit = order.expires, !expired {
                Text("Решение до " + SupplyVendor.deadline(limit) + " · Мекка")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
        .padding(.horizontal, BusinessDesign.Size.controlInset).padding(.bottom, BusinessDesign.Size.controlInset)
        .businessCard().contentShape(Rectangle()).multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var catalog: some View {
        let state = inventory.session
        if let message = state.message {
            feedback(message, busy: state.busy, retry: state.retryable) { _ = await inventory.retry() }
        }
        if inventory.loaded {
            if canPublish {
                Button("Добавить услугу") { editor = SupplyVendor.Draft() }
                    .buttonStyle(BusinessActionStyle()).disabled(!inventory.mayPublish)
            } else {
                Text(inventory.verified ? "Управлять услугами может владелец компании."
                                        : "Публикация услуг доступна после проверки компании.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
            Picker("Услуги", selection: $archived) {
                Text("Действующие").tag(false)
                Text("Архив").tag(true)
            }.pickerStyle(.segmented)
            if stocks.isEmpty && !state.busy && state.message == nil {
                ContentUnavailableView(archived ? "Архив пуст" : "Нет услуг",
                    systemImage: "shippingbox", description: Text(inventory.more || !query.isEmpty
                        ? "Проверьте поиск или загрузите следующие позиции."
                        : "Для каждого типа номера и каждого рейса используется свой код."))
            }
            ForEach(stocks) { stock in
                NavigationLink {
                    SupplyVendorCalendar(store: store, inventory: inventory, id: stock.id)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        BusinessOperatorRow(title: stock.title, subtitle: stock.code + " · " + stock.componentTitle,
                                            symbol: stock.symbol)
                        Text(SupplyVendor.amount(stock.tariffMinor, stock.currency) + " · " + stock.unitTitle)
                            .font(.subheadline.weight(.medium))
                        Text(SupplyVendor.dayRange(stock.startDay, stock.endDay))
                        Text(stock.archived ? "В архиве" : stock.published ? "В каталоге iUmrah" : "Только по договору")
                    }.font(.footnote).foregroundStyle(BusinessDesign.muted)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).padding(.bottom, BusinessDesign.Size.controlInset)
                    .businessCard().contentShape(Rectangle()).multilineTextAlignment(.leading)
                }.buttonStyle(.plain).disabled(!state.ready)
            }
        }
        if state.busy { ProgressView().frame(maxWidth: .infinity) }
        else if state.ready && inventory.more {
            Button("Показать ещё") { Task { await inventory.load(next: true) } }
                .buttonStyle(BusinessActionStyle(primary: false))
        }
    }

    @ViewBuilder private func feedback(_ message: String, busy: Bool, retry: Bool,
                                       action: @escaping @MainActor () async -> Void) -> some View {
        Text(message).font(.subheadline)
        if retry {
            Button("Повторить отправку") { Task { await action() } }
                .buttonStyle(BusinessActionStyle()).disabled(busy)
        }
        Button("Обновить") { Task { await load(force: true) } }
            .buttonStyle(BusinessActionStyle(primary: false)).disabled(busy)
    }
}
