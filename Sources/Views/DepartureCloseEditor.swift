import SwiftUI

/// The confirmation always refers to the figures actually shown to the operator.
struct DepartureCloseSelection: Identifiable {
    let id = UUID()
    let data: DepartureClose
    let action: DepartureClose.Action
    var issue: DepartureClose.Issue? = nil
}

@MainActor
struct DepartureCloseEditor: View {
    let session: DepartureCloseSession
    let target: DepartureCloseSelection
    @State private var note = ""
    @State private var amount = ""
    @State private var saleID = ""
    @State private var confirmed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand

    private var attestation: String? {
        switch target.action {
        case .depart: return "Все участники на месте. Состав группы окончательный."
        case .close: return "Я сверил выписку, передачи наличных, авансы и остатки по счетам. Курсовые разницы учтены."
        case .resolve: return "Решение проверено. Все связанные операции отражены в кассе."
        default: return nil
        }
    }

    private var instruction: String {
        switch target.action {
        case .gather: return "Укажите место сбора и ответственного. После начала сбора даты и способ работы с поставщиками будут зафиксированы."
        case .depart: return "Укажите транспорт и время отправления. После подтверждения нельзя будет добавлять брони или менять состав групп."
        case .return: return "Укажите время возвращения. Доступ гидов к контактам участников завершится. Владелец закроет расчёты отдельно, когда будут погашены все долги."
        case .close: return "Укажите номер сверки или документа. Суммы сохранятся в истории. Для исправлений потребуется снова открыть расчёты."
        case .regroup: return "Укажите, что нужно исправить. Сбор остановится, а заказы и платежи сохранятся. После изменений проверьте документы и начните сбор заново."
        case .reopen: return "Укажите причину исправления. Предыдущий итог останется в истории. После корректировок понадобится новая сверка."
        case .dispute: return "Укажите спорную сумму и основание. Закрытие расчётов приостановится до решения."
        case .refundDue: return "Отметьте, сколько нужно вернуть клиенту. Для перечисления денег оформите возврат в кассе."
        case .resolve: return "Укажите решение и номер подтверждающего документа. Эта запись завершит обращение без движения денег."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(target.data.name.isEmpty ? "Выезд" : target.data.name).font(BusinessDesign.TypeStyle.section)
                    Text(instruction).foregroundStyle(BusinessDesign.muted)
                    if target.action == .close || target.action == .reopen, let report = target.data.financial {
                        totals(report)
                    }
                    if target.action.opensIssue { issueFields }
                    if let issue = target.issue {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent(issue.kind == .dispute ? "Спор" : "К возврату",
                                           value: AgencyDepartureWork.amount(issue.amountMinor, "USD"))
                            Text(issue.note)
                            if let sale = issue.saleID, let report = target.data.financial {
                                Text("Бронь " + report.bookingCode(sale)).font(.footnote)
                            }
                        }.padding(BusinessDesign.Size.controlInset).businessCard()
                    }
                    Text("Основание").font(.headline)
                    TextField("Краткое пояснение или номер документа", text: $note)
                        .businessInputSurface().accessibilityLabel("Основание")
                    Text("От 3 до 160 символов в одной строке. Запись останется в истории. Не указывайте реквизиты карт и паспортов.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    if let attestation {
                        Toggle(attestation, isOn: $confirmed).tint(brand.tint)
                    }
                    if let message = session.message { Text(message).font(.subheadline) }
                    if session.needsReload {
                        Text("Вернитесь к выезду и обновите данные.").font(.subheadline)
                    }
                    actionButton
                }
                .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                .disabled(!session.ready)
            }
            .background(BusinessDesign.background).scrollDismissesKeyboard(.interactively)
            .navigationTitle(target.action.title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.needsReload ? "Закрыть" : "Отмена") { dismiss() }.disabled(session.busy)
                }
            }
        }
    }

    private var actionButton: some View {
        let change = DepartureClose.Change(snapshot: target.data, action: target.action, note: note,
                                            amount: amount, reference: target.issue?.id ?? saleID)
        let enabled = phase == .active && session.ready && change != nil && (attestation == nil || confirmed)
        return Button(target.action.title) {
            guard enabled, let change else { return }
            Task {
                if await session.run(change) { dismiss() }
            }
        }.buttonStyle(BusinessActionStyle(isLoading: session.busy)).disabled(!enabled)
    }

    @ViewBuilder private var issueFields: some View {
        Text("Сумма в долларах США").font(.headline)
        TextField("0,00", text: $amount).keyboardType(.decimalPad)
            .businessInputSurface().accessibilityLabel("Сумма в долларах США")
        if !amount.isEmpty && (FinanceAmount.cents(amount) ?? 0) < 1 {
            Text("Введите от 0,01 до 5 000 000 долларов, не более двух знаков после запятой.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        if let report = target.data.financial, !report.saleIDs.isEmpty {
            NavigationLink {
                DepartureCloseSalePicker(report: report, selected: $saleID)
            } label: {
                BusinessOperatorRow(title: saleID.isEmpty ? "Связать с бронью" : "Бронь " + report.bookingCode(saleID),
                    subtitle: saleID.isEmpty ? "Необязательно" : "Изменить или убрать привязку",
                    symbol: "ticket", symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
    }

    private func totals(_ report: DepartureClose.Finance) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            LabeledContent("Получено", value: AgencyDepartureWork.amount(report.paidMinor, report.currency))
            LabeledContent("Расходы", value: AgencyDepartureWork.amount(report.expenseMinor, report.currency))
            LabeledContent("Остаток", value: AgencyDepartureWork.amount(report.profitMinor, report.currency)).font(.headline)
        }.monospacedDigit().padding(BusinessDesign.Size.controlInset).businessCard()
    }
}

@MainActor
private struct DepartureCloseSalePicker: View {
    let report: DepartureClose.Finance
    @Binding var selected: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        let debt = Dictionary(uniqueKeysWithValues: report.debts.map { ($0.saleID, $0.dueMinor) })
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rows = report.saleIDs.filter { term.isEmpty || $0.contains(term) }
        List {
            Button("Без привязки к брони") { selected = ""; dismiss() }
            if rows.isEmpty { Text("Бронь не найдена").foregroundStyle(BusinessDesign.muted) }
            ForEach(rows, id: \.self) { id in
                Button {
                    selected = id
                    dismiss()
                } label: {
                    HStack {
                        let amount = debt[id].map { "К оплате " + AgencyDepartureWork.amount($0, report.currency) }
                        BusinessOperatorRow(title: "Бронь " + report.bookingCode(id), subtitle: amount,
                                            symbol: "ticket", symbolColor: brand.tint, chevron: false)
                        if id == selected { Image(systemName: "checkmark").foregroundStyle(brand.tint) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(id == selected ? .isSelected : [])
            }
        }
        .listStyle(.plain).searchable(text: $query, prompt: "Номер брони из кассы")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Выберите бронь").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
    }
}
