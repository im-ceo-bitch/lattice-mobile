import SwiftUI

/// The preview is immutable. Editing quantity or dates always returns to a
/// fresh server assessment before a command can use a new price token.
@MainActor
struct SupplyAssessment: View {
    let session: SupplyOrders
    let review: SupplyPurchase.Review
    let groupName: String
    let supplierName: String
    let complete: @MainActor (String) -> Void
    let adjust: @MainActor (Int, Int?) -> Void
    @State private var reference = ""
    @State private var note = ""
    @State private var pending: SupplyDesk.Create?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    private var spec: SupplyDesk.Spec { review.spec }
    private var quote: SupplyDesk.Quote { review.quote }
    private var amount: String { SupplyVendor.amount(quote.totalMinor, quote.currency) }
    private var hotel: Bool { spec.component == "hotel" }
    private var shortage: [SupplyDesk.Day] { quote.days.filter { $0.deficit > 0 } }
    private var available: Int? { quote.days.compactMap(\.available).min() }
    private var memo: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var evidence: String { reference.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSubmit: Bool {
        session.ready && phase == .active && (memo.isEmpty || SupplyDesk.text(memo, max: 600, multiline: true)) &&
        (!quote.canRecord || SupplyDesk.text(evidence, max: 120))
    }
    private var interval: String { SupplyVendor.dayRange(spec.startDay, spec.endDay + (hotel ? 1 : 0)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                overview
                if !shortage.isEmpty { deficit }
                daily
                terms
                if quote.canRecord || quote.canHold || quote.canRequest { fields }
                if let message = session.message { Text(message).font(.subheadline) }
                actions
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(BusinessDesign.background)
        .navigationTitle("Проверка заказа").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .confirmationDialog("Подтвердите действие", isPresented: confirm, titleVisibility: .visible, presenting: pending) { item in
            Button(label(item.action)) { Task { await send(item) } }
            Button("Назад", role: .cancel) {}
        } message: { item in
            Text(supplierName + " · " + groupName + "\n" + interval + " · " + amount + "\n" + explanation(item.action))
        }
    }

    private var confirm: Binding<Bool> { Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }) }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(quote.title).font(BusinessDesign.TypeStyle.section)
            Text(supplierName + (quote.code.map { " · " + $0 } ?? "")).foregroundStyle(BusinessDesign.muted)
            Text(groupName + " · " + interval)
            Text("Количество · " + String(spec.quantity) + (hotel ? "   Ночей · " + String(quote.days.count) : ""))
                .font(.subheadline)
            Text(amount).font(BusinessDesign.TypeStyle.hero).monospacedDigit()
            if let contract = spec.contractRevision {
                Text("Договор · редакция " + String(contract)).font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
    }

    private var deficit: some View {
        VendorSection(title: "Мест недостаточно") {
            ForEach(shortage) { row in
                Text(AgencyPartnerRules.label(row.day) + " · доступно " + String(row.available ?? 0) +
                     " из " + String(spec.quantity) + ", не хватает " + String(row.deficit))
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let available, available > 0 {
                Button("Проверить " + String(available) + " на весь период") { adjust(available, nil) }
                    .buttonStyle(BusinessActionStyle(primary: false))
            }
            if let row = shortage.first, shortage.count == 1, row.deficit < spec.quantity {
                Button("Проверить ещё " + String(row.deficit) + " на " + AgencyPartnerRules.label(row.day)) {
                    adjust(row.deficit, row.day)
                }.frame(minHeight: 44)
                Text("Оформляйте остаток отдельным заказом после резерва основной части. Можно выбрать другого поставщика.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.disabled(!session.ready)
    }

    private var daily: some View {
        VendorSection(title: hotel ? "Ночи в отеле" : "По датам") {
            Text(quote.unitTitle).font(.subheadline).foregroundStyle(BusinessDesign.muted)
            ForEach(quote.days) { row in
                LabeledContent {
                    Text(SupplyVendor.amount(row.tariffMinor, quote.currency)).monospacedDigit()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AgencyPartnerRules.label(row.day))
                        if let left = row.available {
                            Text("Доступно · " + String(left))
                                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                    }
                }.accessibilityElement(children: .combine)
            }
            if quote.days.allSatisfy({ $0.available == nil }) {
                Text("Наличие проверяется у поставщика.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }
    }

    private var terms: some View {
        VendorSection(title: "Условия") {
            if quote.commitmentMinor > 0 {
                LabeledContent("Выкуп квоты", value: SupplyVendor.amount(quote.commitmentMinor, quote.currency))
                Text("Обязательство за всю квоту сохраняется, даже если группа меньше.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if quote.depositMinor > 0 {
                LabeledContent("Депозит", value: SupplyVendor.amount(quote.depositMinor, quote.currency))
            }
            if quote.canHold {
                LabeledContent("Резерв до", value: SupplyVendor.deadline(min(quote.releaseAt, session.serverNow() + quote.holdMinutes * 60)))
            }
            if spec.source != "manual" {
                if quote.canRequest && quote.releaseAt <= session.serverNow() {
                    Text("Срок резерва по тарифу прошёл. Поставщик может предложить новые условия.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                } else {
                    LabeledContent("Снятие остатка", value: SupplyVendor.deadline(quote.releaseAt))
                }
                LabeledContent("Оплата до", value: SupplyVendor.deadline(quote.paymentAt))
            }
            LabeledContent("Отмена до", value: SupplyVendor.deadline(quote.cancelAt))
            Text("Время Мекки. При оформлении заказа деньги не списываются.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 8) {
            if quote.canRecord {
                VendorInput("Подтверждение поставщика", $reference, hint: "Номер брони или документа")
                if !evidence.isEmpty && !SupplyDesk.text(evidence, max: 120) {
                    Text("Укажите номер до 120 символов.").font(.footnote)
                }
            }
            TextField(quote.canRecord ? "Примечание" : "Сообщение поставщику", text: $note, axis: .vertical)
                .lineLimit(2...5).businessInputSurface()
            if !memo.isEmpty && !SupplyDesk.text(memo, max: 600, multiline: true) {
                Text("Оставьте до 600 символов.").font(.footnote)
            }
        }.disabled(!session.ready)
    }

    @ViewBuilder private var actions: some View {
        if session.retryable, let id = session.retryID {
            Button("Повторить отправку") { Task { if await session.retry() { complete(id) } } }
                .buttonStyle(BusinessActionStyle(isLoading: session.busy)).disabled(!session.retryable)
        } else if session.needsReload {
            Button("Сверить условия заново") { dismiss() }.buttonStyle(BusinessActionStyle(primary: false))
        } else {
            if quote.canRecord { submit("record") }
            if quote.canHold { submit("hold") }
            if quote.canRequest {
                if !quote.canHold {
                    Text("Можно запросить наличие и условия. До ответа поставщика места остаются свободными.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                if spec.source == "contract" {
                    Text("По запросу поставщик предложит отдельную цену вне договорной квоты.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                submit("request", primary: !quote.canHold)
            }
            if !quote.canRequest && !quote.canHold && !quote.canRecord {
                Text(shortage.isEmpty ? "Срок использования квоты прошёл. Выберите другие даты или поставщика." :
                        "Квоты на эти даты не хватает. Измените количество или выберите другой договор.")
                Button("Изменить заказ") { dismiss() }.buttonStyle(BusinessActionStyle(primary: false))
            }
        }
    }

    private func label(_ action: String) -> String {
        switch action {
        case "hold": "Временно зарезервировать"
        case "request": "Запросить условия"
        default: "Сохранить подтверждение"
        }
    }

    private func explanation(_ action: String) -> String {
        switch action {
        case "hold": "После резерва отправьте заказ поставщику до истечения срока."
        case "request": spec.source == "contract"
            ? "Запрос отправится вне договорной квоты. Цена может измениться. Места пока не резервируются."
            : "Поставщик увидит предварительную сумму. Места пока не резервируются."
        default: "Подтверждаю, что услуга оформлена самостоятельно."
        }
    }

    private func submit(_ action: String, primary: Bool = true) -> some View {
        Button(label(action)) {
            guard canSubmit else { return }
            pending = SupplyDesk.Create(action: action, spec: spec, note: memo.isEmpty ? nil : memo,
                                        reference: action == "record" ? evidence : nil, token: quote.token)
        }.buttonStyle(BusinessActionStyle(primary: primary, isLoading: primary && session.busy))
            .disabled(!canSubmit)
    }

    private func send(_ command: SupplyDesk.Create) async {
        guard canSubmit, command.spec == spec, command.token == quote.token else { return }
        if await session.create(command) { complete(command.id) }
    }
}
