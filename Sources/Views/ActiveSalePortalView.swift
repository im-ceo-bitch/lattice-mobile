import SwiftUI

@MainActor
struct ActiveSalePortalSection: View {
    let detail: ActiveSaleDetail
    let busy: Bool
    @Binding var editing: Bool
    let save: @MainActor (ActiveSalePortal.Command) async throws -> Void

    var body: some View {
        if let state = detail.portal, state.region != .other, detail.sale.state != "cancelled" {
            Section {
                if let docs = state.documents {
                    LabeledContent("Договор", value: docs.contract)
                    LabeledContent("Инвойс", value: docs.invoice)
                    LabeledContent("Регистрация", value: docs.registration)
                    LabeledContent("По документу", value: ActiveSale.money(docs.amountMinor))
                    if let payment = state.payment {
                        LabeledContent("Подтверждение", value: payment.receipt)
                        LabeledContent("Сверено с кассой", value: ActiveSale.money(payment.amountMinor))
                    }
                }
                if state.canReserve, !state.needsReceipt {
                    Label(state.scope == .other ? "Другой порядок оформления" : "Сверено сотрудником",
                          systemImage: "checkmark.circle")
                    if let date = state.paymentChecked ?? state.checked {
                        Text(Date(timeIntervalSince1970: Double(date)).formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }
                if !state.canReserve || state.needsReceipt || detail.sale.state == "draft" {
                    Button { editing = true } label: {
                        HStack {
                            Text(actionTitle(state))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }.disabled(busy || !complete)
                }
            } header: {
                Text(state.region == .unknown ? "Порядок оформления" : "Портал Узбекистана")
            } footer: {
                Text(hint(state))
            }
            .privacySensitive()
            .sheet(isPresented: $editing) {
                ActiveSalePortalEditor(state: state, sale: detail.sale, save: save)
            }
        }
    }

    private var complete: Bool {
        detail.sale.state == "reserved" || detail.formsReady
    }

    private func actionTitle(_ state: ActiveSalePortal) -> String {
        if state.needsReceipt { return "Сверить оплату" }
        if state.canReserve { return "Изменить сведения" }
        if state.documents != nil { return "Сверить документы заново" }
        return state.region == .unknown ? "Уточнить страну оформления" : "Сверить документы"
    }

    private func hint(_ state: ActiveSalePortal) -> String {
        if !complete { return "Сначала заполните контакт и проверьте анкеты всех путешественников." }
        if state.needsReceipt { return "В кассе изменена сумма оплаты. Сверьте её с документом перед подключением клиента." }
        if !state.canReserve && state.documents != nil { return "Данные продажи изменились. Нужна повторная сверка с оригиналами." }
        if state.region == .unknown { return "По профилю компании нельзя однозначно определить страну. Уточните её для этой продажи." }
        return "Здесь сохраняется результат ручной сверки. Передачи сведений на портал из приложения нет."
    }
}

@MainActor
private struct ActiveSalePortalEditor: View {
    let state: ActiveSalePortal
    let sale: ActiveSale
    let save: @MainActor (ActiveSalePortal.Command) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var fields: ActiveSalePortal.Draft
    @State private var busy = false
    @State private var message: String?
    @State private var needsRefresh = false
    @State private var discard = false

    init(state: ActiveSalePortal, sale: ActiveSale,
         save: @escaping @MainActor (ActiveSalePortal.Command) async throws -> Void) {
        self.state = state
        self.sale = sale
        self.save = save
        _fields = State(initialValue: ActiveSalePortal.Draft(state))
    }

    private var target: Int { state.needsReceipt ? state.paidMinor : sale.totalMinor }
    private var command: ActiveSalePortal.Command? {
        fields.command(state: state, revision: sale.revision, total: sale.totalMinor)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(sale.title).font(BusinessDesign.TypeStyle.section)
                    if state.region == .unknown {
                        Picker("Страна", selection: $fields.choice) {
                            Text("Выберите").tag(ActiveSalePortal.Scope.unknown)
                            Text("Узбекистан").tag(ActiveSalePortal.Scope.uz)
                            Text("Другая").tag(ActiveSalePortal.Scope.other)
                        }.pickerStyle(.segmented)
                    }
                    if fields.choice == .uz { references }
                    if fields.choice != .unknown {
                        Toggle(fields.choice == .other ? "Подтверждаю, что продажа оформляется вне Узбекистана" :
                               "Сверил данные с официальным документом", isOn: $fields.confirmed)
                        Text("Запись привязана к вашей учётной записи. Подтверждение не подписывает документ и не проводит оплату.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                    .disabled(busy || needsRefresh)
            }
            .background(BusinessDesign.background).scrollDismissesKeyboard(.interactively)
            .navigationTitle(state.needsReceipt ? "Сверка оплаты" : "Оформление")
            .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { if changed { discard = true } else { dismiss() } }.disabled(busy)
                }
            }
            .confirmationDialog("Закрыть без сохранения?", isPresented: $discard, titleVisibility: .visible) {
                Button("Закрыть", role: .destructive) { dismiss() }
                Button("Продолжить", role: .cancel) {}
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let message { Text(message).font(.subheadline) }
                    if needsRefresh {
                        Button("Вернуться к продаже") { dismiss() }.buttonStyle(BusinessActionStyle(primary: false))
                    } else {
                        Button("Сохранить сверку") { submit() }
                            .buttonStyle(BusinessActionStyle(isLoading: busy)).disabled(command == nil || busy || phase != .active)
                    }
                }.padding(BusinessDesign.Space.page).background(BusinessDesign.background)
            }
            .onChange(of: fields) { previous, current in
                var old = previous
                old.confirmed = current.confirmed
                if old != current { fields.confirmed = false; message = nil }
            }
        }
        .privacySensitive().interactiveDismissDisabled(busy || changed)
        .onChange(of: phase) { _, next in if next == .background { dismiss() } }
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var changed: Bool {
        var initial = ActiveSalePortal.Draft(state)
        if ActiveSalePortal.day(initial.date) == ActiveSalePortal.day(fields.date) { initial.date = fields.date }
        return initial != fields
    }

    @ViewBuilder private var references: some View {
        Text(state.needsReceipt ? "Укажите номер и дату подтверждения общей оплаченной суммы на портале." :
             "Завершите оформление на портале и перенесите реквизиты из документов. Не вводите паспортные данные.")
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        if state.needsReceipt {
            field("Номер подтверждения", $fields.receipt)
        } else {
            field("Номер регистрации поездки", $fields.registration)
            field("Номер договора", $fields.contract)
            field("Номер инвойса", $fields.invoice)
        }
        Text("До 80 символов. Латинские буквы, цифры, дефис, точка, подчёркивание или косая черта.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
        DatePicker(state.needsReceipt ? "Дата подтверждения" : "Дата инвойса", selection: $fields.date,
                   in: ActiveSalePortal.date(0)...Date(), displayedComponents: .date)
            .environment(\.timeZone, ActiveSalePortal.timeZone)
        Divider()
        LabeledContent(state.needsReceipt ? "Получено по кассе" : "Стоимость поездки", value: ActiveSale.money(target))
        TextField("Сумма по документу в USD", text: $fields.amount)
            .keyboardType(.decimalPad).businessInputSurface()
        if !fields.amount.isEmpty && ActiveSalePortal.minor(fields.amount) != target {
            Text("Суммы не совпадают. Проверьте документ и валюту.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        TextField(title, text: value).textInputAutocapitalization(.never)
            .autocorrectionDisabled().businessInputSurface().accessibilityLabel(title)
    }

    private func submit() {
        guard let command, !busy, !needsRefresh, phase == .active else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await save(command)
                dismiss()
            } catch let problem as AgencySalesContract.Rejected where problem.status == 422 {
                message = "Проверьте реквизиты, дату и сумму документа."
            } catch let problem as AgencySalesContract.Rejected where problem.status == 409 {
                message = "Проверьте версию продажи и убедитесь, что этот инвойс не привязан к другой продаже. Обновите данные."
                needsRefresh = true
            } catch {
                message = "Не удалось подтвердить результат. Вернитесь к продаже и обновите данные перед повторной сверкой."
                needsRefresh = true
            }
        }
    }
}
