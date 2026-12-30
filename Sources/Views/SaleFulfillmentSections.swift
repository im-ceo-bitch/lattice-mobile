import SwiftUI
import UIKit
import PDFKit

extension SaleSandbox.Action {
    var title: String {
        switch self {
        case .contact: return "Подтвердить контакт"
        case .verify: return "Подтвердить анкету"
        case .reserve: return "Забронировать места"
        case .cancel: return "Отменить черновик"
        case .cash: return "Принять наличные"
        case .online: return "Оплатить через iumrah Pay"
        case .direct: return "Учесть прямые расходы"
        case .order: return "Отправить заказ"
        case .confirm: return "Подтвердить от поставщика"
        case .pay: return "Зарезервировать оплату"
        case .reconcile: return "Сверить списание"
        case .documents: return "Подготовить документы"
        case .gather: return "Отметить сбор группы"
        case .depart: return "Отправить группу"
        case .return: return "Подтвердить возвращение"
        case .audit: return "Завершить сверку"
        case .close: return "Закрыть выезд"
        }
    }

    func title(in mode: SaleFulfillmentMode) -> String {
        if self == .online && mode == .manual { return "Учесть перевод" }
        return title
    }

    func receipt(in mode: SaleFulfillmentMode) -> String {
        switch self {
        case .contact: return "Контакт подтверждён"
        case .verify: return "Анкета проверена"
        case .reserve: return "Места забронированы"
        case .cancel: return "Черновик отменён"
        case .cash: return "Наличные приняты"
        case .online: return mode == .manual ? "Перевод учтён" : "Поступление через iumrah Pay"
        case .direct: return "Прямые расходы учтены"
        case .order: return "Заказ отправлен"
        case .confirm: return "Поставщик подтвердил заказ"
        case .pay: return "Сумма зарезервирована"
        case .reconcile: return "Списание подтверждено"
        case .documents: return "Документы готовы"
        case .gather: return "Группа в сборе"
        case .depart: return "Группа отправлена"
        case .return: return "Группа вернулась"
        case .audit: return "Сверка завершена"
        case .close: return "Выезд закрыт"
        }
    }
}

/// These sections are children of the normal sale List. There is no second
/// navigation root, credential, local balance or standalone presentation client.
@MainActor
struct SaleFulfillmentSections: View {
    typealias Action = SaleSandbox.Action
    let detail: ActiveSaleDetail
    let ledger: SaleSandbox
    let busy: Bool

    private var sale: ActiveSale { detail.sale }
    private var due: Int { sale.cashDueMinor ?? 0 }
    private var paid: Int { sale.cashPaidMinor ?? 0 }
    @Binding var approval: SampleApproval?
    @Binding var document: SampleReceipt?
    let submit: (SaleSandbox.Command) -> Void
    @State private var amount = ""
    @State private var byCard = false
    @State private var journal = false
    @State private var expanded = false
    @FocusState private var editingAmount: Bool
    private var value: Int { ActiveSalePortal.minor(amount) ?? 0 }
    private func money(_ amount: Int) -> String { ActiveSale.money(amount) }

    var body: some View {
        Group {
            Section {
                LabeledContent("Оформление", value: ledger.mode.title)
                LabeledContent("Выезд", value: AgencyDepartureWork.dateText(sale.startDay))
                if ledger.phase == .closed {
                    Label("Выезд закрыт", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green).accessibilityIdentifier("sale.closed")
                    LabeledContent("Прибыль", value: money(ledger.profitMinor)).font(.headline)
                }
            }
            if ledger.phase == .draft {
                review
            } else if ledger.phase != .cancelled {
                collections
                if paid > 0 { suppliers }
                if ledger.has(.documents) { documents }
                if ledger.has(.return) { summary }
                nextAction
            }
            if !ledger.history.isEmpty { history }
            if ledger.allowed.contains(.cancel) {
                Section { Button(Action.cancel.title, role: .destructive) { request(.cancel) } }
            }
        }
        .disabled(busy)
        .onChange(of: sale.revision) { _, _ in
            amount = ""
            editingAmount = false
        }
    }

    private func request(_ action: Action, slot: Int? = nil, amount: Int? = nil) {
        guard !busy, ledger.allowed.contains(action), SaleSandbox.isScoped(sale.id) else { return }
        editingAmount = false
        let command = SaleSandbox.Command(action, revision: sale.revision, amount: amount, slot: slot)
        switch action {
        case .contact, .verify, .order, .confirm, .documents, .gather, .depart, .return:
            submit(command)
        default:
            approval = SampleApproval(command: command, title: action.title(in: ledger.mode), message: confirmation(command))
        }
    }

    private func confirmation(_ command: SaleSandbox.Command) -> String {
        switch command.action {
        case .cash, .online:
            let sum = command.amountMinor ?? 0
            return money(sum) + " · Остаток " + money(due - sum) + ". Тестовый расчёт без движения денег."
        case .reserve: return "Путешественников — \(sale.party). Стоимость — " + money(sale.totalMinor) + "."
        case .direct: return "Будут учтены расходы компании на " + money(ledger.directMinor) + "."
        case .pay, .reconcile: return "Сумма с комиссией — " + money(ledger.platformMinor + ledger.feeMinor) + ". Тестовый расчёт."
        case .cancel: return "Возобновить отменённый черновик нельзя."
        case .audit: return "Поступления " + money(paid) + ", расходы " + money(ledger.settledMinor) + "."
        case .close: return "Итоговая прибыль " + money(ledger.profitMinor) + ". Дальнейшие изменения будут закрыты."
        default: return command.action.title
        }
    }

    @ViewBuilder private var review: some View {
        Section("Контакт") {
            Text(ledger.contact.name).font(.headline)
            LabeledContent("Основной", value: ledger.contact.phone)
            LabeledContent("Резервный", value: ledger.contact.backupPhone)
            if ledger.allowed.contains(.contact) { actionButton(.contact) }
            else { Label("Подтверждён", systemImage: "checkmark.circle") }
        }
        if sale.hasContact {
            Section("Паспорта · \(detail.travelers.filter { $0.verifiedAt != nil }.count)/\(sale.party)") {
                ForEach(detail.travelers) { person in
                    let f = person.fields
                    VStack(alignment: .leading, spacing: 6) {
                        Text(f.firstName + " " + f.lastName).font(.headline)
                        Text(f.passport + " · " + f.nationality).foregroundStyle(.secondary)
                        if person.verifiedAt != nil {
                            Label("Проверено", systemImage: "checkmark.circle").font(.subheadline)
                        } else {
                            LabeledContent("Дата рождения", value: f.birth)
                            LabeledContent("Действителен до", value: f.expiry)
                            Button(Action.verify.title) { request(.verify, slot: person.slot) }
                                .buttonStyle(.borderless).frame(minHeight: 44)
                                .disabled(!ledger.allowed.contains(.verify))
                                .accessibilityIdentifier("sale.verify.\(person.slot)")
                        }
                    }.padding(.vertical, 5)
                }
            }
        }
        if ledger.allowed.contains(.reserve) { Section { actionButton(.reserve) } }
    }

    @ViewBuilder private var collections: some View {
        Section("Расчёты с клиентом") {
            LabeledContent("Принято", value: money(paid))
            if ledger.cashMinor > 0 { LabeledContent("Наличные", value: money(ledger.cashMinor)) }
            if ledger.onlineMinor > 0 { LabeledContent(ledger.mode.onlineLabel, value: money(ledger.onlineMinor)) }
            if due == 0 {
                Label("Оплачено полностью", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                LabeledContent("Остаток", value: money(due)).font(.headline)
            }
            if ledger.allowed.contains(.cash) || ledger.allowed.contains(.online) {
                Picker("Способ оплаты", selection: $byCard) {
                    Text("Наличные").tag(false)
                    Text(ledger.mode.onlineLabel).tag(true)
                }.pickerStyle(.segmented)
                TextField("Сумма в USD", text: $amount)
                    .businessInputSurface().keyboardType(.decimalPad).focused($editingAmount)
                    .accessibilityIdentifier("sale.amount")
                let lastInstallment = ledger.history.filter { $0.amountMinor != nil }.count >= 199
                if lastInstallment { Text("Последним платежом закройте весь остаток.").font(.footnote) }
                HStack {
                    if due > 50_000 && !lastInstallment {
                        Button(money(50_000)) { amount = "500"; editingAmount = false }
                            .accessibilityIdentifier("sale.advance")
                    }
                    Spacer()
                    Button("Весь остаток") {
                        amount = String(due / 100) + "." + String(format: "%02d", due % 100)
                        editingAmount = false
                    }.accessibilityIdentifier("sale.full")
                }.buttonStyle(.borderless)
                if !amount.isEmpty && (value <= 0 || value > due) {
                    Text("Укажите сумму от 0,01 до " + money(due)).font(.footnote).foregroundStyle(.secondary)
                }
                let method: Action = byCard ? .online : .cash
                Button(method.title(in: ledger.mode)) { request(method, amount: value) }
                    .disabled(value < 1 || value > due || (lastInstallment && value != due) || !ledger.allowed.contains(method))
                    .accessibilityIdentifier("sale." + method.rawValue)
            }
        }
    }

    private struct Component: Identifiable {
        let id: String
        let label: String
        let minor: Int
    }
    private static let items = [
        Component(id: "flight", label: "Перелёт", minor: 46_000),
        Component(id: "hotel", label: "Отели Мекки и Медины", minor: 21_000),
        Component(id: "visa", label: "Виза", minor: 12_500),
        Component(id: "bus", label: "Автобус", minor: 5_500),
        Component(id: "guide", label: "Гид", minor: 6_000),
        Component(id: "meal", label: "Питание", minor: 6_000),
        Component(id: "visit", label: "Зиярат", minor: 3_000)
    ]
    private var suppliers: some View {
        Section("Поставщики") {
            DisclosureGroup("Состав пакета", isExpanded: $expanded) {
                ForEach(Self.items) { item in
                    let platform = ledger.mode == .iumrah || (ledger.mode == .hybrid && item.id == "hotel")
                    LabeledContent {
                        Text(money(item.minor * sale.party)).monospacedDigit()
                    } label: {
                        Text(item.label)
                        Text(platform ? "iumrah" : "Напрямую").font(.caption)
                    }
                }
            }
            if ledger.directMinor > 0 {
                LabeledContent(ledger.has(.direct) ? "Учтено напрямую" : "Напрямую", value: money(ledger.directMinor))
            }
            if ledger.platformMinor > 0 {
                LabeledContent("Через iumrah", value: money(ledger.platformMinor))
                LabeledContent("Комиссия", value: money(ledger.feeMinor))
                if ledger.has(.reconcile) {
                    Label("Списание сверено", systemImage: "checkmark.circle")
                } else if ledger.has(.pay) {
                    LabeledContent("В резерве", value: money(ledger.platformMinor + ledger.feeMinor))
                } else if ledger.has(.confirm) {
                    Label("Заказ подтверждён", systemImage: "checkmark.circle")
                } else if ledger.has(.order) {
                    Label("Ожидает поставщика", systemImage: "clock")
                }
            }
        }
    }

    private var documents: some View {
        Section("Документы поездки") {
            ForEach(SampleReceipt.Kind.allCases, id: \.self) { kind in
                Button {
                    document = SampleReceipt(kind: kind, detail: detail)
                } label: {
                    Label(kind.rawValue, systemImage: "doc.richtext")
                }
            }
            ForEach(detail.travelers) { person in
                Text(person.fields.firstName + " " + person.fields.lastName)
            }
        }
    }

    private var summary: some View {
        Section("Сверка выезда") {
            LabeledContent("Поступления", value: money(paid))
            LabeledContent("Расходы с комиссией", value: money(ledger.settledMinor))
            LabeledContent("Результат", value: money(paid - ledger.settledMinor)).font(.headline)
            if due > 0 {
                Text("До закрытия нужно принять ещё " + money(due) + ".")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var nextAction: some View {
        let choices = ledger.allowed.filter { ![Action.cash, .online, .cancel, .verify, .contact, .reserve].contains($0) }
        if !choices.isEmpty {
            Section {
                ForEach(choices) { action in
                    if action == .confirm {
                        Text("Ответ поставщика").font(.footnote).foregroundStyle(.secondary)
                    }
                    actionButton(action)
                }
            }
        }
    }

    private func actionButton(_ action: Action) -> some View {
        Button(action.title) { request(action) }
            .accessibilityIdentifier("sale." + action.rawValue)
    }

    private var history: some View {
        Section {
            DisclosureGroup("Журнал выезда", isExpanded: $journal) {
                ForEach(ledger.history.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.action.receipt(in: ledger.mode) + (entry.slot.map { " · \($0)" } ?? ""))
                        if let sum = entry.amountMinor { Text(money(sum)).monospacedDigit() }
                        Text(Date(timeIntervalSince1970: Double(entry.at)), format: .dateTime.day().month().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct SampleApproval {
    let command: SaleSandbox.Command
    let title: String
    let message: String
}
struct SampleReceipt: Identifiable {
    enum Kind: String, CaseIterable { case ticket = "Авиабилет", voucher = "Ваучер отеля", visa = "Визовая карточка" }
    let id = UUID()
    let kind: Kind
    let detail: ActiveSaleDetail

    @MainActor func render() -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for traveler in detail.travelers {
                context.beginPage()
                let field = traveler.fields
                func line(_ text: String, _ y: CGFloat, _ size: CGFloat, bold: Bool = false) {
                    let font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
                    (text as NSString).draw(in: CGRect(x: 42, y: y, width: 510, height: 60),
                        withAttributes: [.font: font, .foregroundColor: UIColor.black])
                }
                line("iumrah Business", 44, 21, bold: true)
                line("ОБРАЗЕЦ  ·  НЕДЕЙСТВИТЕЛЕН ДЛЯ ПОЕЗДКИ", 96, 16, bold: true)
                line(kind.rawValue, 170, 34, bold: true)
                line(field.firstName + " " + field.lastName, 256, 25, bold: true)
                line(field.passport + "  ·  " + field.nationality, 308, 18)
                line(detail.sale.title, 372, 20, bold: true)
                line("Дата выезда  " + AgencyDepartureWork.dateText(detail.sale.startDay), 414, 18)
                switch kind {
                case .ticket: line("Ташкент → Джидда     /     Медина → Ташкент", 484, 18)
                case .voucher: line("Мекка и Медина  ·  Двухместный номер", 484, 18)
                case .visa: line("Саудовская Аравия  ·  Умра", 484, 18)
                }
                line("Заявка  " + detail.sale.id, 690, 15)
                line("Тестовые данные. Документ не выдавался поставщиком.", 744, 15)
            }
        }
    }
}

struct SampleReceiptPreview: View {
    let receipt: SampleReceipt
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack {
            SampleReceiptPDF(receipt: receipt)
                .navigationTitle(receipt.kind.rawValue)
                .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .privacySensitive()
        .onChange(of: phase) { _, value in if value != .active { dismiss() } }
    }
}

private struct SampleReceiptPDF: UIViewRepresentable {
    let receipt: SampleReceipt
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data: receipt.render())
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
