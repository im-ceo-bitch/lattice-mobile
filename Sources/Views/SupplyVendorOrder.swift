import SwiftUI

/// One detail route for both the departure plan and the supplier's inbox.
/// Fetch by ID on explicit refresh, including orders outside the first page.
@MainActor
struct SupplyOrderDetail: View {
    typealias Order = SupplyDesk.Order
    typealias Vendor = SupplyVendor

    let session: SupplyOrders
    let orderID: String
    var buyer: KeplerOrganizations? = nil
    var company: KeplerOrganizations.Organization? = nil
    var managed = false
    var fromInbox = false
    @State private var mode: AgencyDepartureWork.Mode?
    @State private var modeUnavailable = false
    var onPayment: @MainActor () -> Void = {}
    @State private var paying = false
    @Environment(\.scenePhase) private var phase
    @State private var decision: OrderDecision?

    private var order: Order? { session.orders.first { $0.id == orderID } }
    private var refreshable: Bool {
        session.current && !session.busy && (session.retryID == nil || session.retryID == orderID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let message = session.message {
                    Text(message).font(.subheadline)
                    if session.retryable && session.retryID == orderID {
                        Button("Повторить отправку") { Task { _ = await session.retry() } }
                            .buttonStyle(BusinessActionStyle())
                    }
                }
                if let order, session.current {
                    Text(order.quote.title).font(BusinessDesign.TypeStyle.section)
                    // Only recompute the buttons when a local deadline passes.
                    // The authoritative expiry check runs in the order transaction.
                    TimelineView(.explicit(checkpoints(order))) { _ in
                        status(order, now: session.serverNow())
                    }
                    if let company, buyer != nil, company.role == .owner, company.id == order.agency,
                       ["recorded", "confirmed"].contains(order.status) {
                        Button { paying = true } label: {
                            BusinessOperatorRow(title: "Расчёты с поставщиками",
                                                subtitle: "Счёт и оплата заказа", symbol: "doc.text")
                        }.buttonStyle(.plain).disabled(!session.ready)
                    }
                    conditions(order)
                    history(order)
                } else if session.busy { ProgressView().frame(maxWidth: .infinity) }
                else { Text("Заказ недоступен.") }
            }
            .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Заказ").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { _ = await session.refresh(orderID: orderID) } } label: {
                    Image(systemName: "arrow.clockwise")
                }.accessibilityLabel("Обновить заказ").disabled(!refreshable)
            }
        }
        .refreshable { if refreshable { _ = await session.refresh(orderID: orderID) } }
        .task(id: order?.revision) {
            // The catalog inbox mixes incoming and outgoing orders. Only an
            // outgoing quote without a known departure mode needs this read.
            guard fromInbox, mode == nil, let order, order.agency == session.org,
                  ["held", "quoted"].contains(order.status), let buyer, let company,
                  company.managesDepartureWork, session.current else { return }
            do {
                let value: AgencyDepartureWork.Detail = try await buyer.masterRequest("GET", org: company,
                    path: ["departures", order.spec.departure])
                guard !Task.isCancelled, session.current else { return }
                guard value.canManage, value.valid(id: order.spec.departure, uid: buyer.uid) else {
                    modeUnavailable = true
                    return
                }
                mode = value.departure.mode
            } catch {
                if !Task.isCancelled && session.current { modeUnavailable = true }
            }
        }
        .navigationDestination(isPresented: $paying) {
            if let buyer, let company {
                PayablesView(client: buyer, org: company, orderID: orderID,
                             valid: { session.current && paying }, onMutation: onPayment)
            }
        }
        .sheet(item: $decision) { choice in
            SupplyOrderDecision(session: session, review: choice)
        }
        .onChange(of: phase) { _, next in if next == .background { decision = nil } }
        .onChange(of: session.current) { _, active in if !active { decision = nil } }
        .sensoryFeedback(.success, trigger: session.feedback)
        .privacySensitive()
        .overlay { if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func checkpoints(_ order: Order) -> [Date] {
        let now = session.serverNow()
        let start = Date()
        let limits = [order.expires, order.quote.cancelAt].compactMap { $0 }.filter { $0 > now }.sorted()
        return [start] + limits.map { start.addingTimeInterval(Double($0 - now) + 0.1) }
    }

    @ViewBuilder private func status(_ order: Order, now: Int) -> some View {
        let incoming = session.org == order.supplier
        let needsMode = fromInbox && !incoming && mode == nil
        let protected = managed || mode == .iumrah || needsMode
        let steps = Vendor.actions(order, org: session.org, now: now).filter { !protected || $0 != .submit }
        let temporary = ["held", "requested", "quoted", "pending"].contains(order.status)
        let elapsed = temporary && (order.expires ?? 0) <= now
        VendorSection(title: elapsed ? "Срок решения истёк" : Vendor.status(order, org: session.org)) {
            LabeledContent(incoming ? "Агентство" : "Поставщик", value: incoming ? order.agencyName : order.supplierName)
            if let code = order.quote.code { LabeledContent("Код", value: code) }
            Text(Vendor.serviceRange(order.spec))
            LabeledContent("Количество", value: String(order.spec.quantity))
            LabeledContent(order.status == "requested" ? "Предварительно" : "Стоимость",
                           value: Vendor.amount(order.quote.totalMinor, order.quote.currency)).font(.headline)
            if Vendor.outsideQuota(order) {
                Label("Отдельная цена вне квоты договора", systemImage: "info.circle")
                    .font(.subheadline.weight(.medium))
                Text("Места выделяются дополнительно. Остаток договорной квоты не уменьшается.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if temporary, let limit = order.expires {
                Text("Решение до " + Vendor.deadline(limit) + " · Мекка")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
            if needsMode && !elapsed && ["held", "quoted"].contains(order.status) {
                if modeUnavailable {
                    Text("Откройте заказ из плана выезда, чтобы проверить условия отправки.")
                        .font(.subheadline)
                } else { ProgressView("Проверяем способ оформления") }
            } else if protected && !elapsed && ["held", "quoted"].contains(order.status) {
                Text("Отправка доступна владельцу в разделе «Оформление группы». Перед отправкой проверяются лимит, доступные средства и цена.")
                    .font(.subheadline)
            }
            if elapsed {
                Text("Обновите заказ, чтобы проверить последнее решение второй стороны.").font(.footnote)
                Button("Обновить заказ") { Task { _ = await session.refresh(orderID: orderID) } }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(!refreshable)
            } else if order.status == "requested" {
                Text("До предложения поставщика места остаются в продаже.").font(.footnote)
            } else if order.status == "confirmed" && order.revision >= 30 {
                Text("Достигнут лимит изменений. Для отмены обратитесь к поставщику.").font(.footnote)
            } else if order.status == "cancelPending" {
                Text("Места остаются занятыми до подтверждения отмены поставщиком.").font(.footnote)
            } else if !incoming && ["recorded","confirmed"].contains(order.status) && now >= order.quote.cancelAt {
                Text("Срок отмены в Business истёк. Свяжитесь с поставщиком.").font(.footnote)
            }
            if let reference = order.reference { Text(reference).textSelection(.enabled) }
            if let note = order.note { BusinessInlineDivider(); Text(note).font(.subheadline) }
        }
        ForEach(steps) { step in
            Button(step.title(for: order)) { decision = .init(action: step, order: order) }
                .buttonStyle(BusinessActionStyle(primary: steps.first == step))
                .disabled(!session.ready || phase != .active)
        }
    }

    private func conditions(_ order: Order) -> some View {
        let quote = order.quote
        return VendorSection(title: "Условия") {
            if quote.depositMinor > 0 {
                LabeledContent("Требуемый депозит", value: Vendor.amount(quote.depositMinor, quote.currency))
            }
            if quote.commitmentMinor > 0 {
                LabeledContent("Обязательный выкуп", value: Vendor.amount(quote.commitmentMinor, quote.currency))
            }
            LabeledContent("Оплата до", value: Vendor.deadline(quote.paymentAt))
            LabeledContent("Отмена до", value: Vendor.deadline(quote.cancelAt))
            if order.supplier != nil { LabeledContent("Снятие квоты", value: Vendor.deadline(quote.releaseAt)) }
            Text("Время Мекки. Оплата учитывается отдельно.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            BusinessInlineDivider()
            DisclosureGroup(quote.unitTitle + " · по датам") {
                ForEach(quote.days) { day in
                    LabeledContent(AgencyPartnerRules.label(day.day), value: Vendor.amount(day.tariffMinor, quote.currency))
                    if order.status == "requested" && day.deficit > 0 {
                        Text("На момент запроса не хватало " + String(day.deficit))
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }
            }
        }
    }

    private func history(_ order: Order) -> some View {
        VendorSection(title: "История заказа") {
            ForEach(order.events.indices.reversed(), id: \.self) { index in
                let event = order.events[index]
                VStack(alignment: .leading, spacing: 4) {
                    Text(historyTitle(event.action)).font(.subheadline.weight(.medium))
                    Text((event.org == order.agency ? order.agencyName : order.supplierName) + " · " +
                         Vendor.deadline(event.created)).font(.footnote).foregroundStyle(BusinessDesign.muted)
                    if let rate = event.tariffMinor { Text(Vendor.amount(rate, order.quote.currency)) }
                    if let ref = event.reference { Text(ref).textSelection(.enabled) }
                }
                if index > 0 { BusinessInlineDivider() }
            }
            DisclosureGroup("Идентификаторы") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Заказ · " + order.id)
                    if order.agency == session.org {
                        Text("Выезд · " + order.spec.departure)
                        Text("Группа · " + order.spec.groupID)
                    }
                    if let rev = order.spec.contractRevision { Text("Версия договора · " + String(rev)) }
                }.font(.caption).textSelection(.enabled)
            }
        }
    }

    private func historyTitle(_ action: String) -> String {
        switch action {
        case "hold": "Места в резерве"
        case "request": "Запрошены условия"
        case "record": "Внесена внешняя бронь"
        case "submit": "Заявка отправлена"
        case "confirm": "Заказ подтверждён"
        case "reject": "Заявка отклонена"
        case "quote": "Предложена цена"
        case "cancel": "Отмена со стороны агентства"
        case "approveCancel": "Отмена подтверждена"
        case "refuseCancel": "Отмена отклонена"
        default: "Состояние изменено"
        }
    }
}

private struct OrderDecision: Identifiable {
    let action: SupplyVendor.Action
    let order: SupplyDesk.Order
    var id: String { order.id + "-" + String(order.revision) + "-" + action.rawValue }
}

@MainActor
private struct SupplyOrderDecision: View {
    let session: SupplyOrders
    let review: OrderDecision
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var input = ""
    @State private var confirming = false

    private var order: SupplyDesk.Order { review.order }
    private var action: SupplyVendor.Action { review.action }
    private var title: String { action.title(for: order) }
    private var current: Bool { session.current && session.orders.contains(order) }
    private var currency: String { order.quote.currency }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(order.quote.title).font(BusinessDesign.TypeStyle.section)
                    Text(order.agency == session.org ? order.supplierName : order.agencyName)
                    Text(SupplyVendor.serviceRange(order.spec) + " · ×" + String(order.spec.quantity))
                    if (action == .quote && order.spec.source == "contract") || SupplyVendor.outsideQuota(order) {
                        Label("Цена действует отдельно от договорной квоты.", systemImage: "info.circle")
                            .font(.subheadline.weight(.medium))
                    }
                    if action == .quote {
                        VendorInput(order.quote.unitTitle + " · " + currency, $input, keyboard: .decimalPad)
                            .disabled(!session.ready)
                        if let amount = SupplyVendor.price(input) {
                            let total = amount * order.spec.quantity * order.quote.days.count
                            LabeledContent("Итого", value: SupplyVendor.amount(total, currency)).font(.headline)
                        }
                        Text("Цена применяется ко всем датам. После отправки предложения система повторно проверит наличие и удержит места до решения агентства.")
                    } else {
                        LabeledContent("Стоимость", value: SupplyVendor.amount(order.quote.totalMinor, currency))
                        if order.quote.depositMinor > 0 && (action == .submit || action == .confirm) {
                            LabeledContent("Требуемый депозит", value: SupplyVendor.amount(order.quote.depositMinor, currency))
                            Text("Платёж учитывается отдельно.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                        if let field = action.input(for: order) {
                            VendorInput(field, $input).disabled(!session.ready)
                            Text("До 120 знаков. Запись будет видна в истории заказа.")
                                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                    }
                    if let message = session.message { Text(message).font(.subheadline) }
                    if !SupplyVendor.actions(order, org: session.org, now: session.serverNow()).contains(action) && !session.retryable {
                        Text("Срок действия истёк. Закройте форму и обновите заказ.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                    if session.retryable && session.retryID == order.id {
                        Button("Повторить отправку") { Task { if await session.retry() { dismiss() } } }
                            .buttonStyle(BusinessActionStyle())
                    } else if session.needsReload {
                        Button("Сверить заказ") {
                            Task { if await session.refresh(orderID: order.id) { dismiss() } }
                        }.buttonStyle(BusinessActionStyle()).disabled(session.busy)
                    } else {
                        Button(title) { confirming = true }
                            .buttonStyle(BusinessActionStyle(isLoading: session.busy))
                            .disabled(!session.ready || command == nil || !current || phase != .active)
                    }
                }
                .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .background(BusinessDesign.background).scrollDismissesKeyboard(.interactively)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.disabled(session.busy)
                }
            }
            .confirmationDialog(title + "?", isPresented: $confirming, titleVisibility: .visible) {
                if action.destructive {
                    Button(title, role: .destructive) { send() }
                } else { Button(title) { send() } }
                Button("Назад", role: .cancel) {}
            } message: {
                Text(order.quote.title + " · " + String(order.spec.quantity) + " × " +
                     SupplyVendor.serviceRange(order.spec))
            }
        }
        .interactiveDismissDisabled(session.busy).privacySensitive()
        .onChange(of: phase) { _, next in if next == .background { dismiss() } }
        .onChange(of: current) { _, active in if !active { dismiss() } }
        .overlay { if phase != .active || !current { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var command: SupplyDesk.Change? {
        action.command(order: order, org: session.org, now: session.serverNow(), text: input)
    }

    private func send() {
        guard current, phase == .active, let command else { return }
        Task { if await session.change(order: order, command: command) { dismiss() } }
    }
}
