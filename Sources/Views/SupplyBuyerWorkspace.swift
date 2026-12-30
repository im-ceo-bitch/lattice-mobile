import SwiftUI

@MainActor
struct SupplyBuyerWorkspace: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let plan: AgencyDepartureWork.Detail
    let changed: @MainActor () -> Void
    private let focus: SupplyPurchaseDraft.Focus?
    @State private var didFocus = false
    @State private var session: SupplyOrders
    @State private var selected: String?
    @State private var composing = false
    @State private var created: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, plan: AgencyDepartureWork.Detail,
         focus: SupplyPurchaseDraft.Focus? = nil, valid: @escaping @MainActor () -> Bool, changed: @escaping @MainActor () -> Void) {
        self.client = client
        self.org = org
        self.plan = plan
        self.changed = changed
        self.focus = focus
        _session = State(initialValue: SupplyOrders(client: client, org: org, valid: valid))
    }

    private var orders: [SupplyDesk.Order] {
        session.orders.filter { $0.agency == org.id && $0.spec.departure == plan.departure.id.uppercased() }
    }

    private var canOrder: Bool {
        let info = plan.departure
        return plan.canManage && (info.mode != .iumrah || (session.verified && (info.phase ?? "planned") == "planned")) &&
            info.allowsPlanChanges && !info.stale && !plan.groups.isEmpty &&
            info.endDay >= AgencyPartnerRules.day(Date(timeIntervalSince1970: Double(session.serverNow())))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text(plan.departure.title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
                Text(plan.departure.dates).foregroundStyle(BusinessDesign.muted)
                if session.current && session.loaded {
                    if canOrder {
                        Button("Новый заказ") { composing = true }.buttonStyle(BusinessActionStyle())
                            .disabled(!session.ready)
                    } else {
                        Text(plan.departure.stale ? "Обновите план выезда, чтобы оформить заказ." :
                                "Для этого выезда доступна история заказов.")
                            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    }
                    if !session.verified {
                        Text(plan.departure.mode == .iumrah ? "Для заказов через iumrah подтвердите компанию." :
                                "До проверки компании доступны ручная запись и собственные документы.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }
                if let message = session.message {
                    Text(message).font(.subheadline)
                    if session.retryable {
                        Button("Повторить отправку") {
                            Task {
                                let id = session.retryID
                                if await session.retry() { selected = id }
                            }
                        }.buttonStyle(BusinessActionStyle(primary: false))
                    }
                    if session.current {
                        Button("Обновить заказы") { Task { await session.load(force: true) } }
                            .frame(minHeight: 44).disabled(session.busy)
                    }
                }
                if session.current, session.loaded {
                    let visible = orders
                    if visible.isEmpty {
                        ContentUnavailableView(session.more ? "Загрузите предыдущие заказы" : "Заказов пока нет",
                            systemImage: "shippingbox",
                            description: Text(session.more ? "В загруженной части списка нет записей для этого выезда." :
                                    "Здесь будут резервы, ответы поставщиков и услуги, оформленные вручную."))
                    }
                    ForEach(visible) { order in
                        Button { selected = order.id } label: {
                            orderRow(order)
                        }.buttonStyle(.plain).disabled(session.busy)
                    }
                    if session.more {
                        Button("Загрузить ещё") { Task { await session.loadMore() } }
                            .buttonStyle(BusinessActionStyle(primary: false, isLoading: session.busy))
                            .disabled(!session.ready)
                    }
                } else if session.busy { ProgressView().frame(maxWidth: .infinity) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Заказы поставщикам").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .task {
            guard await session.load(), session.current, !Task.isCancelled, !didFocus, let focus else { return }
            didFocus = true
            if let id = focus.orderID {
                if !orders.contains(where: { $0.id == id }) { _ = await session.refresh(orderID: id) }
                guard !Task.isCancelled, session.current, orders.contains(where: {
                    $0.id == id && $0.spec.groupID == focus.groupID && $0.spec.component == focus.component
                }) else { return }
                selected = id
            } else if canOrder { composing = true }
        }
        .refreshable { if !composing, selected == nil { await session.load(force: true) } }
        .navigationDestination(item: $selected) { id in
            SupplyOrderDetail(session: session, orderID: id, buyer: client, company: org,
                              managed: plan.departure.mode == .iumrah, onPayment: changed)
        }
        .sheet(isPresented: $composing, onDismiss: {
            if let created, session.current, phase == .active { selected = created }
            created = nil
        }) {
            SupplyPurchase(client: client, org: org, plan: plan, session: session, focus: focus) {
                created = $0
                composing = false
            }.agencyBrand(brand)
        }
        .onChange(of: session.feedback) { _, _ in changed() }
        .onChange(of: phase) { _, next in
            if next == .background { clear() }
        }
        .onChange(of: session.current) { _, current in if !current { clear() } }
        .privacySensitive()
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func clear() {
        selected = nil
        created = nil
        composing = false
        session.clear()
    }

    private func orderRow(_ order: SupplyDesk.Order) -> some View {
        let group = plan.groups.first { $0.id == order.spec.groupID }?.name ?? "Группа из истории"
        let icon = AgencyPartner.Kind(rawValue: order.spec.component)?.symbol ?? "shippingbox"
        let interval = SupplyVendor.dayRange(order.spec.startDay, order.spec.endDay + (order.spec.component == "hotel" ? 1 : 0))
        return VStack(alignment: .leading, spacing: 8) {
            BusinessOperatorRow(title: order.quote.title, subtitle: order.supplierName + " · " + group,
                                symbol: icon, symbolColor: brand.tint)
            BusinessInlineDivider()
            Text(interval).font(.subheadline).foregroundStyle(BusinessDesign.muted)
            Text(order.statusTitle).font(.headline)
            Text(SupplyVendor.amount(order.quote.totalMinor, order.quote.currency)).font(.subheadline.monospacedDigit())
            if let expires = order.expires, ["held", "requested", "quoted", "pending"].contains(order.status) {
                let elapsed = session.serverNow() >= expires
                Label(elapsed ? "Срок истёк · обновите заказ" : "До " + SupplyVendor.deadline(expires) + " · Мекка",
                      systemImage: "clock")
                    .font(.footnote).foregroundStyle(elapsed ? Color.orange : BusinessDesign.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(BusinessDesign.Size.controlInset).businessCard().accessibilityElement(children: .combine)
    }
}
