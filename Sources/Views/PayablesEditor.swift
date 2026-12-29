import SwiftUI

@MainActor
struct PayablesEditor: View {
    let session: PayablesSession
    let data: Payables
    @State private var draft: Payables.Draft
    @State private var review = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand

    init(session: PayablesSession, data: Payables, value: Payables.Draft) {
        self.session = session
        self.data = data
        _draft = State(initialValue: value)
    }

    private var channel: Payables.Channel { draft.channel }
    private var payment: Payables.Payment? { data.payment(draft.paymentID) }
    private var recipient: String {
        if channel == .kepler {
            return payment?.recipient ?? data.orders.first(where: {
                $0.supplier == draft.supplier && $0.channels.contains(.kepler)
            })?.partner?.recipient ?? ""
        }
        return data.name(draft.supplier)
    }
    private var channels: [Payables.Channel] {
        Payables.Channel.allCases.filter { route in
            data.orders.contains { row in
                row.supplier == draft.supplier && row.channels.contains(route) &&
                    (draft.orderID == nil || row.id == draft.orderID)
            }
        }
    }
    private var available: Int {
        draft.action == .allocate ? payment?.availableMinor ?? 0 :
            (draft.account == .cash ? data.cashMinor : data.bankMinor)
    }
    private var total: Int {
        if draft.advance || draft.action == .refund { return FinanceAmount.cents(draft.amount) ?? 0 }
        return draft.selected.reduce(0) { $0 + (FinanceAmount.cents(draft.amounts[$1] ?? "") ?? 0) }
    }
    private var fee: Int {
        guard draft.action == .pay else { return 0 }
        if channel == .manual { return draft.account == .bank ? FinanceAmount.cents(draft.fee) ?? 0 : 0 }
        return data.orders.first { $0.supplier == draft.supplier && $0.channels.contains(.kepler) }?.partner?.fee(total) ?? 0
    }
    private func money(_ cents: Int) -> String { FinanceAmount.display(cents, in: "USD") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(data.name(draft.supplier)).font(BusinessDesign.TypeStyle.section)
                    if channel == .kepler {
                        Label("Тестовый канал. Реальные деньги не переводятся.", systemImage: "testtube.2")
                            .font(.subheadline)
                    }
                    if !review { inputs } else { confirmation }
                    Button(review ? buttonTitle : "Проверить данные") {
                        guard review else { review = true; return }
                        Task {
                            await session.submit(draft, revision: data.revision)
                            dismiss()
                        }
                    }.buttonStyle(BusinessActionStyle(isLoading: session.busy))
                        .disabled(!session.ready || data.command(draft) == nil || phase != .active)
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BusinessDesign.background)
            .navigationTitle(review ? "Проверьте данные" : draft.title)
            .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(review ? "Изменить" : "Отмена") {
                        if review { review = false } else { dismiss() }
                    }.disabled(session.busy)
                }
            }
        }
        .interactiveDismissDisabled(session.busy)
        .privacySensitive().allowsHitTesting(phase == .active && session.current)
        .overlay { if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var buttonTitle: String {
        switch draft.action {
        case .pay: return channel == .manual ? "Записать оплату" : "Создать тестовый резерв"
        case .refund: return channel == .manual ? "Записать возврат" : "Ожидать возврат"
        case .invoice: return "Сохранить счёт"
        case .defer: return "Сохранить срок"
        case .allocate: return "Зачесть аванс"
        case .retry: return "Проверить резерв"
        case .reconcile, .reconcileRefund: return "Сверить с выпиской"
        }
    }

    @ViewBuilder private var inputs: some View {
        if draft.action == .invoice || draft.advance {
            Picker("Способ расчёта", selection: $draft.channel) {
                ForEach(channels, id: \.self) { route in Text(route.title).tag(route) }
            }.pickerStyle(.segmented).onChange(of: draft.channel) { _, _ in
                draft.selected = Set([draft.orderID].compactMap { $0 })
                draft.account = .bank
                draft.reference = ""
                draft.fee = ""
            }
        } else { Text(channel.title).foregroundStyle(BusinessDesign.muted) }
        if let invoice = data.invoice(draft.invoiceID) { Text("Счёт № " + invoice.number).font(.headline) }
        switch draft.action {
        case .invoice, .defer: billInput
        case .pay, .allocate: paymentInput
        case .refund:
            if let payment {
                let ceiling = payment.refundable(draft.orderID)
                if let id = draft.orderID { Text(data.order(id)?.label ?? id) }
                else { Text("Возврат неизрасходованного аванса") }
                VendorInput("Сумма возврата, USD", $draft.amount, keyboard: .decimalPad)
                Button("Вся сумма · " + money(ceiling)) { draft.amount = FinanceAmount.text(ceiling) }
                    .frame(minHeight: 44)
                if total > ceiling { Text("Сумма превышает остаток платежа.").font(.footnote) }
                if channel == .manual { document }
                Text("Возврат от поставщика уменьшит расходы компании. Сумма оплаты семьи сохранится.").font(.footnote)
            }
        case .reconcile, .reconcileRefund:
            if let payment {
                LabeledContent("Получатель", value: payment.recipient)
                LabeledContent("Сумма", value: money(checkAmount(payment)))
            }
            VendorInput("Идентификатор выписки", $draft.statement, hint: "UUID из Payments")
                .textInputAutocapitalization(.never)
            Text("Статус изменится только после проверки банковской записи в Payments.").font(.footnote)
        case .retry:
            Text("Будет проверен уже созданный резерв. Номер операции останется прежним.")
        }
    }

    private var document: some View {
        VStack(alignment: .leading, spacing: 5) {
            VendorInput("Номер чека или перевода", $draft.reference).textInputAutocapitalization(.never)
            Text("От 3 до 64 знаков. Латинские буквы, цифры, точка, дефис, нижнее подчёркивание и /.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private var billInput: some View {
        if draft.action == .invoice {
            VendorInput("Номер счёта", $draft.number)
            distribution
        }
        let first = draft.action == .defer ? max(data.today, (data.invoice(draft.invoiceID)?.dueDay ?? 0) + 1) : data.today
        VendorDate("Оплатить до", day: $draft.day, range: first...max(first, data.today + 3650))
        VendorInput(draft.action == .defer ? "Основание отсрочки" : "Условия договора", $draft.terms,
                    hint: draft.action == .defer ? "Согласовано с поставщиком" : "Необязательно")
        Text("Даты по времени Мекки. Для отсрочки укажите уже согласованные условия.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    @ViewBuilder private var paymentInput: some View {
        if draft.action == .pay && channel == .manual {
            Picker("Откуда оплачено", selection: $draft.account) {
                Text("Со счёта").tag(Payables.Account.bank)
                Text("Наличными").tag(Payables.Account.cash)
            }.pickerStyle(.segmented)
        }
        LabeledContent(draft.action == .allocate ? "Свободный аванс" : "Доступно", value: money(available))
        if draft.advance { VendorInput("Аванс, USD", $draft.amount, keyboard: .decimalPad) }
        else { distribution }
        if draft.action == .pay && channel == .manual {
            if draft.account == .bank {
                VendorInput("Комиссия банка, USD", $draft.fee, keyboard: .decimalPad, hint: "0,00")
            }
            document
        }
        totals
        if total + fee > available {
            Text("Не хватает " + money(total + fee - available) + ". Уменьшите сумму или проверьте остаток.")
                .font(.subheadline).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var distribution: some View {
        VendorSection(title: "Заказы") {
            Text(draft.action == .invoice ? "Можно объединить до 25 заказов в один счёт." :
                "Выберите заказы и сумму по каждому. Можно оплатить часть счёта.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            ForEach(data.choices(draft)) { row in
                BusinessInlineDivider()
                let selected = draft.selected.contains(row.id)
                Button {
                    if selected {
                        draft.selected.remove(row.id)
                    } else {
                        draft.selected.insert(row.id)
                        let cents = draft.action == .allocate ? min(max(0, available - total), row.due) : row.due
                        draft.amounts[row.id] = FinanceAmount.text(cents)
                    }
                } label: {
                    HStack(spacing: BusinessDesign.Space.sm) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? brand.tint : BusinessDesign.muted)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(row.label)
                            if let bill = data.invoice(row.invoiceID) {
                                Text("Счёт № " + bill.number).font(.footnote)
                            }
                            Text(money(row.due)).font(.subheadline.monospacedDigit())
                        }
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .disabled(!selected && draft.selected.count >= 25)
                if selected && draft.action != .invoice {
                    let input = Binding(get: { draft.amounts[row.id] ?? "" }, set: { draft.amounts[row.id] = $0 })
                    VendorInput("Сумма по заказу, USD", input, keyboard: .decimalPad)
                    if (FinanceAmount.cents(input.wrappedValue) ?? 0) > row.due {
                        Text("Доступно по заказу " + money(row.due)).font(.footnote)
                    }
                }
            }
            if draft.action == .invoice {
                LabeledContent("Итого", value: money(invoiceTotal)).font(.headline)
            }
        }
    }

    private var invoiceTotal: Int {
        data.orders.filter { draft.selected.contains($0.id) }.reduce(0) { $0 + $1.totalMinor }
    }
    private func checkAmount(_ transfer: Payables.Payment) -> Int {
        transfer.refunds.first { $0.id == draft.refundID }?.amountMinor ?? transfer.amountMinor
    }

    @ViewBuilder private var totals: some View {
        if draft.action == .allocate {
            LabeledContent("К зачёту", value: money(total)).font(.headline)
            Text("Повторного списания не будет.").font(.footnote)
        } else {
            LabeledContent("Поставщику", value: money(total))
            LabeledContent("Комиссия", value: money(fee))
            LabeledContent("Всего", value: money(total + fee)).font(.headline)
        }
    }

    @ViewBuilder private var confirmation: some View {
        VendorSection(title: draft.title) {
            Text(channel.title).font(.subheadline)
            if !recipient.isEmpty { LabeledContent("Получатель платежа", value: recipient) }
            if let payment {
                Text(payment.id).font(.caption.monospaced()).textSelection(.enabled)
            }
            if let bill = data.invoice(draft.invoiceID) { LabeledContent("Счёт", value: bill.number) }
            if let orderID = draft.orderID, draft.action == .refund, let row = data.order(orderID) { Text(row.label) }
            ForEach(data.orders.filter { draft.selected.contains($0.id) }) { row in
                BusinessInlineDivider()
                LabeledContent(row.label, value: money(draft.action == .invoice ? row.totalMinor :
                    FinanceAmount.cents(draft.amounts[row.id] ?? "") ?? 0))
            }
            BusinessInlineDivider()
            switch draft.action {
            case .invoice, .defer:
                if draft.action == .invoice {
                    LabeledContent("Счёт", value: draft.number)
                    LabeledContent("Итого", value: money(invoiceTotal))
                }
                LabeledContent("Оплатить до", value: AgencyPartnerRules.label(draft.day))
                if !draft.terms.isEmpty { Text(draft.terms) }
            case .pay, .allocate:
                if draft.action == .pay { Text(draft.account.title) }
                totals
            case .refund: LabeledContent("Возврат компании", value: money(total)).font(.headline)
            case .reconcile, .reconcileRefund, .retry:
                if let payment { LabeledContent("Сумма", value: money(checkAmount(payment))) }
                if !draft.statement.isEmpty { Text(draft.statement).font(.caption.monospaced()) }
            }
            if !draft.reference.isEmpty { LabeledContent("Документ", value: draft.reference) }
        }
        if channel == .manual && (draft.action == .pay || draft.action == .refund) {
            Text("Подтвердите, что деньги уже переданы. Business запишет операцию в журнал.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        } else if draft.action == .pay {
            Text("Резерв уменьшит доступный остаток. Оплата будет учтена после сверки.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        }
    }
}
