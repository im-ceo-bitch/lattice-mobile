import SwiftUI

@MainActor
struct DepartureCloseReport: View {
    let data: DepartureClose
    let report: DepartureClose.Finance
    @Binding var selection: DepartureCloseSelection?

    var body: some View {
        Text("Расчёты по выезду").font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            LabeledContent("Оплачено броней", value: "\(report.paidSales) из \(report.sales)")
            LabeledContent("Продажи", value: money(report.totalMinor))
            LabeledContent("Возвраты", value: money(report.refundedMinor))
            LabeledContent("Получено за вычетом возвратов", value: money(report.paidMinor))
            LabeledContent("Долг клиентов", value: money(report.dueMinor))
            BusinessInlineDivider()
            LabeledContent("Оплаченные расходы", value: money(report.expenseMinor))
            LabeledContent("К оплате поставщикам", value: money(report.payableMinor))
            BusinessInlineDivider()
            LabeledContent("Остаток", value: money(report.profitMinor)).font(.headline)
            Text("Из поступлений вычтены возвраты, оплаченные расходы и остаток по счетам поставщиков.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        .monospacedDigit().padding(BusinessDesign.Size.controlInset).businessCard()

        if report.reconcile {
            Label("Есть расхождение между бронями и журналом платежей. До сверки суммы предварительные.",
                  systemImage: "exclamationmark.triangle").font(.subheadline)
        }
        if report.review && !data.blockers.contains("REVIEW") {
            Label("Проверьте данные клиентов и поступления по броням.",
                  systemImage: "checklist").font(.subheadline)
        }
        if report.pendingCash > 0 || report.uncounted > 0 {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                LabeledContent("Открытые заявки и передачи", value: String(report.pendingCash))
                LabeledContent("Ждут сверки кассы", value: String(report.uncounted))
                Text("Завершите передачи и сверьте деньги в кассе. Закрытие смены учитывается отдельно.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            .padding(BusinessDesign.Size.controlInset).businessCard()
        }
        if !report.debts.isEmpty {
            DisclosureGroup("Долги по броням · \(report.debts.count)") {
                LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                    ForEach(report.debts) { debt in
                        BusinessInlineDivider()
                        LabeledContent("Бронь \(report.bookingCode(debt.id))", value: money(debt.dueMinor))
                    }
                }.padding(.top, 8)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        if !report.invoices.isEmpty {
            DisclosureGroup("Открытые счета · \(report.openInvoices)") {
                LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                    ForEach(report.invoices) { invoice in
                        BusinessInlineDivider()
                        LabeledContent("Счёт \(code(invoice.id))", value: money(invoice.remainingMinor))
                        if !invoice.note.isEmpty { Text(invoice.note).font(.subheadline) }
                    }
                    if report.openInvoices > report.invoices.count {
                        Text("Показаны первые \(report.invoices.count) счетов. Полный список доступен в кассе.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }
                }.padding(.top, 8)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        if data.phase != .closed {
            Text("Споры и возвраты").font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            ForEach(report.issues) { issue in
                VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                    LabeledContent(issue.kind == .dispute ? "Спор" : "К возврату", value: money(issue.amountMinor))
                        .font(.headline)
                    Text("Обращение \(code(issue.id))").font(.footnote).foregroundStyle(BusinessDesign.muted)
                    Text(issue.note)
                    if let sale = issue.saleID { Text("Бронь \(report.bookingCode(sale))").font(.subheadline) }
                    Text(date(issue.created)).font(.footnote).foregroundStyle(BusinessDesign.muted)
                    Button("Урегулировать") {
                        selection = DepartureCloseSelection(data: data, action: .resolve, issue: issue)
                    }
                    .buttonStyle(BusinessActionStyle(primary: false))
                    .accessibilityHint("Указать решение по сумме \(money(issue.amountMinor))")
                }
                .padding(BusinessDesign.Size.controlInset).businessCard()
            }
            Menu {
                Button("Открыть спор") { selection = DepartureCloseSelection(data: data, action: .dispute) }
                Button("Отметить сумму к возврату") { selection = DepartureCloseSelection(data: data, action: .refundDue) }
            } label: {
                Label("Добавить спор или возврат", systemImage: "plus.circle").font(.headline).frame(minHeight: 44)
            }
            Text("Запись приостанавливает закрытие расчётов. Сам платёж или возврат оформляется в кассе.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }
}

@MainActor
struct DepartureCloseHistory: View {
    let data: DepartureClose
    var body: some View {
        DisclosureGroup {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                ForEach(data.history) { event in
                    BusinessInlineDivider()
                    Text(event.action.eventTitle).font(.headline)
                    let actor = event.actorID == data.uid ? "Вы" : "Сотрудник " + code(event.actorID)
                    Text(actor + " · " + date(event.created)).font(.footnote).foregroundStyle(BusinessDesign.muted)
                    Text(event.note).font(.subheadline)
                    if data.isOwner, let ref = event.reference {
                        Text((event.action == .resolve ? "Обращение " : "Бронь ") + code(ref)).font(.footnote)
                    }
                    if data.isOwner, let amount = event.amountMinor {
                        Text(money(amount)).monospacedDigit()
                    }
                    if data.isOwner, let paid = event.paidMinor, let expense = event.expenseMinor,
                       let result = event.profitMinor {
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent("Получено", value: money(paid))
                            LabeledContent("Расходы", value: money(expense))
                            LabeledContent("Остаток при закрытии", value: money(result))
                        }.font(.subheadline).monospacedDigit()
                    }
                }
                if data.history.count == 60 {
                    Text("Показаны последние 60 записей.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
            }.padding(.top, 8)
        } label: {
            Text("История выезда").font(.headline)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
}

private extension DepartureClose.Action {
    var eventTitle: String {
        switch self {
        case .gather: return "Начался сбор"
        case .depart: return "Группа отправилась"
        case .return: return "Группа вернулась"
        case .close: return "Расчёты закрыты"
        case .regroup: return "Выезд возвращён к подготовке"
        case .reopen: return "Расчёты снова открыты"
        case .dispute: return "Открыт спор"
        case .refundDue: return "Зарегистрирован запрос на возврат"
        case .resolve: return "Вопрос урегулирован"
        }
    }
}

private func money(_ value: Int) -> String { AgencyDepartureWork.amount(value, "USD") }
private func code(_ id: String) -> String { String(id.suffix(8)).uppercased() }
private func date(_ value: Int) -> String {
    Date(timeIntervalSince1970: Double(value)).formatted(date: .abbreviated, time: .shortened)
}
