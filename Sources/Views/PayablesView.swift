import SwiftUI

/// Shared by the owner’s cash desk and buyer order history. The scope is
/// local so a single snapshot can cover several trips under one agreement.
@MainActor
struct PayablesView: View {
    private let company: String
    private let departureID, orderID: String?
    private let onMutation: @MainActor () -> Void
    @State private var session: PayablesSession
    @State private var draft: Payables.Draft?
    @State private var supplier: String?
    @State private var showAll = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, departureID: String? = nil,
         orderID: String? = nil, valid: @escaping @MainActor () -> Bool,
         onMutation: @escaping @MainActor () -> Void = {}) {
        company = org.name
        self.departureID = departureID
        self.orderID = orderID
        self.onMutation = onMutation
        _session = State(initialValue: PayablesSession(client: client, org: org, valid: valid))
    }

    private var active: Bool { session.current && phase == .active }
    private func inScope(_ row: Payables.Order) -> Bool {
        showAll || ((departureID == nil || departureID?.uppercased() == row.departure.uppercased()) &&
                    (orderID == nil || orderID == row.id))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if !session.current {
                    ContentUnavailableView("Только для владельца", systemImage: "lock")
                } else {
                    Text(company).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    if let message = session.message {
                        Text(message).font(.subheadline)
                        if let key = session.retryID {
                            Text(key).textSelection(.enabled).font(.caption.monospaced())
                            Button("Повторить запрос") { Task { await session.retry() } }
                                .buttonStyle(BusinessActionStyle(primary: false))
                        }
                        Button("Сверить данные") { Task { await session.load(force: true) } }
                            .buttonStyle(BusinessActionStyle(primary: false)).disabled(session.busy)
                    }
                    if let data = session.data {
                        content(data).disabled(!session.ready)
                    } else if session.busy { ProgressView("Проверяем расчёты").frame(maxWidth: .infinity) }
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Расчёты с поставщиками").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await session.load(force: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Обновить расчёты").disabled(!active || session.busy)
            }
        }
        .task(id: active) { if active { await session.load() } }
        .refreshable { if active && draft == nil { await session.load(force: true) } }
        .sheet(item: $draft) { value in
            if let data = session.data {
                PayablesEditor(session: session, data: data, value: value).agencyBrand(brand)
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background { draft = nil; session.clear(background: true) }
        }
        .onChange(of: session.current) { _, current in
            if !current { draft = nil; session.clear() }
        }
        .onChange(of: session.mutation) { _, _ in onMutation() }
        .sensoryFeedback(.success, trigger: session.feedback)
        .onDisappear { if draft == nil { session.clear() } }
        .privacySensitive().allowsHitTesting(active).accessibilityHidden(!active)
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    @ViewBuilder private func content(_ data: Payables) -> some View {
        let rows = data.orders.filter(inScope)
        let suppliers = Array(Set(rows.map(\.supplier))).sorted { data.name($0) < data.name($1) }
        let focus = supplier.flatMap { suppliers.contains($0) ? $0 : nil }
        let selected = rows.filter { focus == nil || $0.supplier == focus }
        let ids = Set(selected.map(\.id))
        if departureID != nil || orderID != nil {
            Toggle("Все выезды компании", isOn: $showAll).tint(brand.tint)
                .onChange(of: showAll) { _, _ in supplier = nil }
        }
        if suppliers.count > 1 {
            Picker("Поставщик", selection: $supplier) {
                Text("Все поставщики").tag(String?.none)
                ForEach(suppliers, id: \.self) { key in Text(data.name(key)).tag(Optional(key)) }
            }.pickerStyle(.menu)
        }
        let all = showAll || (departureID == nil && orderID == nil)
        let visible = Set(selected.map(\.supplier))
        let payments = data.payments.filter { item in
            (all && focus == nil) || visible.contains(item.supplier)
        }.sorted { $0.created > $1.created }
        if selected.isEmpty && payments.isEmpty {
            ContentUnavailableView("Нет заказов для расчёта", systemImage: "doc.text",
                description: Text("Подтвердите заказ поставщика или запишите услугу вручную."))
        } else {
            let usd = selected.filter { $0.currency == "USD" }
            let owing = usd.filter { $0.invoiceID != nil }.reduce(0) { $0 + $1.due }
            VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                Text("К оплате по счетам").font(.subheadline.weight(.medium))
                Text(money(owing)).font(BusinessDesign.TypeStyle.hero).monospacedDigit().minimumScaleFactor(0.75)
                let held = usd.reduce(0) { $0 + $1.heldMinor }
                if held > 0 { LabeledContent("Ожидает сверки", value: money(held)) }
                let pending = usd.filter { $0.invoiceID == nil && !$0.cancelled }.reduce(0) { $0 + $1.due }
                if pending > 0 { LabeledContent("Без счёта", value: money(pending)) }
                Text("Суммы в USD. Сводные счета и авансы ниже показаны целиком.")
                    .foregroundStyle(BusinessDesign.muted).font(.footnote)
            }.frame(maxWidth: .infinity, alignment: .leading)
            forSupplier(data, rows: selected)
            let bills = data.invoices.filter { !ids.isDisjoint(with: $0.orderIDs) }.sorted { $0.dueDay < $1.dueDay }
            let awaiting = payments.filter { $0.status != .paid || $0.awaitingRefund || $0.availableMinor > 0 }
            if !awaiting.isEmpty {
                heading("Переводы и авансы")
                ForEach(awaiting) {
                    transfer($0, data)
                }
            }
            if !bills.isEmpty {
                heading("Счета")
                ForEach(bills) { bill in invoice(bill, data) }
            }
            let history = payments.filter { $0.status == .paid && !$0.awaitingRefund && $0.availableMinor == 0 }
            if !history.isEmpty {
                DisclosureGroup("История переводов · " + String(history.count)) {
                    ForEach(history) { transfer($0, data) }
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
    }
    private func money(_ n: Int) -> String { FinanceAmount.display(n, in: "USD") }
    private func act(_ title: String, _ value: Payables.Draft) -> some View {
        Button(title) { draft = value }.buttonStyle(BusinessActionStyle(primary: false))
    }

    @ViewBuilder private func forSupplier(_ data: Payables, rows: [Payables.Order]) -> some View {
        let names = Array(Set(rows.map(\.supplier))).sorted { data.name($0) < data.name($1) }
        ForEach(names, id: \.self) { key in
            let own = rows.filter { $0.supplier == key }
            let open = own.filter { $0.invoiceID == nil }
            let channels = Payables.Channel.allCases.filter { channel in own.contains { $0.channels.contains(channel) } }
            if !open.isEmpty || !channels.isEmpty {
                VendorSection(title: data.name(key)) {
                    ForEach(open) { row in
                        BusinessInlineDivider()
                        Text(row.label).font(.subheadline)
                        LabeledContent("Без счёта", value: FinanceAmount.display(row.totalMinor, in: row.currency))
                        if row.currency != "USD" {
                            Text("Для этой валюты платёжный канал пока не подключён.").font(.footnote)
                        } else if row.blocked {
                            Text(row.closed ? "Выезд закрыт" : "Проверьте статус заказа").font(.footnote)
                        } else if row.channels.isEmpty {
                            Text("Нужен подключённый канал поставщика.").font(.footnote)
                        } else if let channel = row.channels.first {
                            act("Добавить в счёт", .init(action: .invoice, supplier: key, channel: channel,
                                orderID: row.id, selected: [row.id], day: data.today))
                        }
                    }
                    if let channel = channels.first {
                        act("Аванс поставщику", .init(action: .pay, supplier: key, channel: channel, advance: true))
                    }
                }
            }
        }
    }

    @ViewBuilder private func invoice(_ bill: Payables.Invoice, _ data: Payables) -> some View {
        let lines = bill.orderIDs.compactMap { data.order($0) }
        VendorSection(title: "Счёт № " + bill.number) {
            Text(data.name(bill.supplier) + " · " + bill.channel.title).font(.subheadline)
            LabeledContent(bill.dueDay < data.today && bill.due > 0 ? "Просрочен" : "Срок оплаты",
                          value: AgencyPartnerRules.label(bill.dueDay))
            if let terms = bill.terms { Text(terms).font(.footnote).foregroundStyle(BusinessDesign.muted) }
            LabeledContent("Всего", value: money(bill.totalMinor))
            if bill.paidMinor > 0 { LabeledContent("Оплачено", value: money(bill.paidMinor)) }
            if bill.heldMinor > 0 { LabeledContent("На проверке", value: money(bill.heldMinor)) }
            if bill.refundedMinor > 0 { LabeledContent("Поставщик вернул", value: money(bill.refundedMinor)) }
            LabeledContent("К оплате", value: money(bill.due)).font(.headline)
            ForEach(lines) { line in
                BusinessInlineDivider()
                Text(line.label).font(.subheadline)
                if line.cancelled {
                    LabeledContent("Отменено · к возврату", value: money(line.paidMinor - line.refundedMinor))
                } else {
                    LabeledContent("Остаток", value: money(line.due))
                    if line.depositDue > 0 { LabeledContent("Из него депозит", value: money(line.depositDue)) }
                }
            }
            let owing = lines.filter { inScope($0) && $0.due > 0 && $0.channels.contains(bill.channel) }
            if !owing.isEmpty {
                if owing.contains(where: { $0.depositDue > 0 }) {
                    act("Внести депозит", paymentDraft(bill, owing, deposit: true))
                }
                act("Оплата по счёту", paymentDraft(bill, owing, deposit: false))
            }
            if data.canDefer(bill) {
                act("Перенести срок", .init(action: .defer, supplier: bill.supplier, channel: bill.channel,
                    invoiceID: bill.id, day: max(data.today, bill.dueDay + 1)))
            }
        }
    }

    private func paymentDraft(_ bill: Payables.Invoice, _ lines: [Payables.Order], deposit: Bool) -> Payables.Draft {
        let selected = lines.filter { !deposit || $0.depositDue > 0 }
        var value = Payables.Draft(action: .pay, supplier: bill.supplier, channel: bill.channel, invoiceID: bill.id)
        for order in selected {
            value.selected.insert(order.id)
            value.amounts[order.id] = FinanceAmount.text(deposit ? order.depositDue : order.due)
        }
        return value
    }

    @ViewBuilder private func transfer(_ p: Payables.Payment, _ data: Payables) -> some View {
        VendorSection(title: data.orders.first(where: { $0.supplier == p.supplier })?.supplierName ?? p.recipient) {
            let label = p.status == .paid ? "Учтено" : p.status == .reserved ? "В резерве" : "Проверяем резерв"
            LabeledContent(label, value: money(p.amountMinor)).font(.headline)
            Text(p.channel.title + " · " + p.account.title).font(.subheadline)
            Text(SupplyVendor.deadline(p.created) + " · Мекка").font(.footnote)
            if p.feeMinor > 0 { LabeledContent("Комиссия", value: money(p.feeMinor)) }
            if p.refundedMinor > 0 { LabeledContent("Возвращено", value: money(p.refundedMinor)) }
            if p.channel == .kepler { LabeledContent("Получатель", value: p.recipient) }
            if let ref = p.reference { LabeledContent("Документ", value: ref).textSelection(.enabled) }
            Text(p.id).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(BusinessDesign.muted)
            if p.status != .paid {
                Text("Зачисление поставщику пока не подтверждено. Не повторяйте перевод.").font(.footnote)
                if p.status == .preparing {
                    act("Проверить резерв", .init(action: .retry, supplier: p.supplier, channel: p.channel, paymentID: p.id))
                } else {
                    act("Сверить перевод", .init(action: .reconcile, supplier: p.supplier, channel: p.channel, paymentID: p.id))
                }
            } else if p.availableMinor > 0 {
                LabeledContent("Свободный аванс", value: money(p.availableMinor))
                if !p.awaitingRefund {
                    let value = Payables.Draft(action: .allocate, supplier: p.supplier, channel: p.channel, paymentID: p.id)
                    if !data.choices(value).isEmpty { act("Зачесть аванс", value) }
                    else { Text("Чтобы зачесть аванс, добавьте заказ в счёт этого поставщика.").font(.footnote) }
                    act("Возврат аванса", .init(action: .refund, supplier: p.supplier, channel: p.channel, paymentID: p.id))
                }
            }
            ForEach(p.refunds) { r in
                BusinessInlineDivider()
                LabeledContent(r.status == .received ? "Возврат получен" : "Ожидаем возврат", value: money(r.amountMinor))
                if let order = r.orderID, let row = data.order(order) { Text(row.label).font(.footnote) }
                if let ref = r.reference { Text(ref).font(.caption.monospaced()).textSelection(.enabled) }
                if r.status == .pending {
                    Text(r.id).font(.caption.monospaced()).textSelection(.enabled)
                    act("Сверить возврат", .init(action: .reconcileRefund, supplier: p.supplier,
                                            channel: p.channel, paymentID: p.id, refundID: r.id))
                }
            }
            if !p.allocations.isEmpty {
                DisclosureGroup("Распределение по заказам") {
                    ForEach(p.allocations) { line in
                        if let order = data.order(line.orderID) {
                            Text(order.label).font(.subheadline)
                            LabeledContent("Учтено по заказу", value: money(line.amountMinor))
                            if line.refundedMinor > 0 { LabeledContent("Возвращено", value: money(line.refundedMinor)) }
                            if p.refundable(order.id) > 0 && !order.closed {
                                act("Возврат от поставщика", .init(action: .refund, supplier: p.supplier,
                                    channel: p.channel, paymentID: p.id, orderID: order.id))
                            }
                        }
                    }
                }
            }
        }
    }
}
