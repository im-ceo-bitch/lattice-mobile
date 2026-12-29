import SwiftUI

extension AgencyFinance {
    var personalCash: Account? { accounts.first { $0.id == uid } }
    var recipients: [Member] { members.filter { $0.id != uid && ($0.role == "owner" || $0.cashier) } }
    var servesQueue: Bool { owner || (cashier && ["cashier", "hybrid"].contains(mode)) }

    func label(_ id: String) -> String {
        if id == "bank" { return "Счёт компании" }
        if id == uid { return "Моя касса" }
        if let member = members.first(where: { $0.id == id }) {
            if member.role == "owner", !member.label.hasPrefix("Владелец") { return "Владелец · " + member.label }
            return member.label
        }
        return "Сотрудник · " + String(id.suffix(8))
    }

    static func modeTitle(_ mode: String) -> String {
        switch mode {
        case "managers": return "Менеджеры"
        case "cashier": return "Отдельная касса"
        case "hybrid": return "Менеджеры и кассиры"
        case "owner": return "Только владелец"
        default: return "Режим не определён"
        }
    }

    static func day(_ day: Int) -> String {
        Date(timeIntervalSince1970: Double(day) * 86_400)
            .formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: TimeZone(secondsFromGMT: 0) ?? .current))
    }
}

extension AgencyFinance.Account {
    var available: Int { balanceMinor - pendingMinor }
}

enum FinanceAction: String {
    case collect, request, bankReceipt, cancel, handover, accept, deposit, expense, refund, count
    case policy, grant, revoke, opening, invoice, settle, recoverCash, bankCheck

    var title: String {
        switch self {
        case .collect: return "Принять наличные"
        case .request: return "Запросить оплату в кассе"
        case .bankReceipt: return "Учесть поступление на счёт"
        case .cancel: return "Отменить заявку"
        case .handover: return "Передать наличные"
        case .accept: return "Подтвердить получение"
        case .deposit: return "Внести наличные на счёт"
        case .expense: return "Записать расход"
        case .refund: return "Учесть возврат клиенту"
        case .count: return "Сверить и закрыть смену"
        case .bankCheck: return "Сверить с выпиской"
        case .recoverCash: return "Получить остаток от сотрудника"
        case .policy: return "Приём наличных"
        case .grant: return "Назначить кассиром"
        case .revoke: return "Снять полномочия кассира"
        case .opening: return "Начальный остаток"
        case .invoice: return "Добавить счёт поставщика"
        case .settle: return "Учесть оплату поставщику"
        }
    }

    var journalTitle: String {
        switch self {
        case .collect: return "Получены наличные"
        case .request: return "Запрос в кассу"
        case .bankReceipt: return "Поступление на счёт"
        case .cancel: return "Заявка отменена"
        case .handover: return "Передача наличных"
        case .accept: return "Передача подтверждена"
        case .deposit: return "Из кассы на счёт"
        case .expense: return "Расход"
        case .refund: return "Возврат клиенту"
        case .count: return "Сверка кассы и закрытие смены"
        case .bankCheck: return "Сверка счёта"
        case .recoverCash: return "Возврат остатка владельцу"
        case .policy: return "Изменение режима кассы"
        case .grant: return "Назначение кассира"
        case .revoke: return "Отзыв полномочий кассира"
        case .opening: return "Начальный остаток"
        case .invoice: return "Счёт поставщика"
        case .settle: return "Оплата поставщику"
        }
    }

    var hint: String {
        switch self {
        case .collect: return "Подтвердите только фактически полученные деньги. Сумма попадёт в вашу кассу."
        case .request: return "Оплата будет учтена, когда её примут в кассе."
        case .bankReceipt: return "Сверьте сумму с выпиской. Запись учитывает уже полученный перевод."
        case .cancel: return "Заявка закроется. Баланс и полученные платежи не изменятся."
        case .handover: return "Сумма остаётся за вами до подтверждения получателем и недоступна для других операций."
        case .accept: return "Подтвердите, что пересчитали и получили деньги. Выручка не меняется."
        case .deposit: return "Учитывайте внесение только после зачисления на счёт компании."
        case .expense: return "Для уже оплаченного счёта из списка поставщиков используйте действие «Учесть оплату поставщику»."
        case .refund: return "Запишите фактическую выдачу денег клиенту. Сумма к получению по брони увеличится."
        case .bankCheck: return "Введите остатки по банковской выписке. Сверка фиксирует расхождения и не меняет баланс."
        case .count: return "До сверки завершите передачи или включите их в пересчёт. Запись закроет смену и сохранит расхождение. Баланс останется прежним."
        case .recoverCash: return "Подтвердите только деньги, которые сотрудник уже передал вам лично. Сверьте их с актом передачи и укажите основание. Сумма перейдёт в вашу кассу без изменения выручки."
        case .policy: return "Владелец может принимать оплату при любом режиме. Изменения применяются в компании."
        case .grant: return "Сотрудник сможет работать с запросами при отдельной кассе или совместном приёме."
        case .revoke: return "Сотрудник утратит полномочия кассира. Учтённые операции сохранятся."
        case .opening: return "Укажите остаток до начала учёта. Ввести его можно один раз для каждого счёта. В выручку он не входит."
        case .invoice: return "Счёт увеличивает задолженность перед поставщиком. Учитывайте расход после оплаты."
        case .settle: return "Укажите фактически перечисленную сумму. Можно учесть часть счёта."
        }
    }
}

struct FinanceDraft: Identifiable {
    let id = UUID()
    let action: FinanceAction
    var sale: AgencyFinance.Sale? = nil
    var entry: AgencyFinance.Entry? = nil
    var target: String? = nil
    var group: String? = nil
    var former: AgencyFinance.Account? = nil
    init(_ action: FinanceAction, sale: AgencyFinance.Sale? = nil, entry: AgencyFinance.Entry? = nil,
         target: String? = nil, group: String? = nil, former: AgencyFinance.Account? = nil) {
        self.action = action
        self.sale = sale
        self.entry = entry
        self.target = target
        self.group = group
        self.former = former
    }
}

@MainActor
struct AgencyFinanceOperation: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let snapshot: AgencyFinance
    let draft: FinanceDraft
    let valid: () -> Bool
    @Binding var pendingID: String?
    let finish: (String?) -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var tender = FinanceTender()
    @State private var counted: [String: String] = [:]
    @State private var note = ""
    @State private var group = ""
    @State private var target = ""
    @State private var source = ""
    @State private var initialized = false
    @State private var busy = false
    @State private var reviewed: FinanceCommand?
    @State private var uncertain: FinanceCommand?
    @State private var rejected: String?
    @State private var confirmLeave = false

    private var action: FinanceAction { draft.action }
    private var needsSource: Bool { [.refund, .expense, .settle].contains(action) }
    private var needsGroup: Bool { [.invoice, .expense].contains(action) }
    private var needsAmount: Bool { ![.policy, .grant, .revoke, .cancel, .accept].contains(action) }
    private var check: Bool { action == .count || action == .bankCheck }
    private var checkAccount: String { action == .bankCheck ? "bank" : snapshot.uid }
    private var result: AgencyFinance.CountResult? {
        check ? snapshot.reconcile(account: checkAccount, text: counted) : nil
    }
    private var fixedAmount: Int? { action == .collect ? draft.sale?.requestedMinor : nil }
    private var sources: [AgencyFinance.Account] { snapshot.accounts.filter { $0.id == snapshot.uid || $0.id == "bank" } }
    private var fromAccount: String? {
        if needsSource { return source }
        if [.handover, .deposit].contains(action) { return snapshot.uid }
        if action == .recoverCash { return draft.former?.id }
        return nil
    }
    private var pocket: AgencyFinance.Pocket? {
        guard let fromAccount else { return nil }
        return snapshot.balances(for: fromAccount).first { $0.currency == tender.currency }
    }
    private var currencies: [String] {
        guard snapshot.pockets != nil else { return ["USD"] }
        if let fromAccount {
            let choices = snapshot.balances(for: fromAccount).filter { $0.availableMinor > 0 }.map(\.currency)
            return choices.isEmpty ? ["USD"] : choices
        }
        return [.collect, .opening, .bankReceipt].contains(action) ? FinanceAmount.currencies : ["USD"]
    }
    private var canSplit: Bool {
        snapshot.owner && action == .collect && draft.sale?.requestID == nil && snapshot.pockets != nil
    }
    private var needsReference: Bool { [.bankReceipt, .deposit].contains(action) || tender.split }
    private var entered: Int? {
        if check { return result?.amountMinor }
        if tender.currency == "USD", let fixedAmount { return fixedAmount }
        if fromAccount != nil && pocket == nil { return nil }
        return tender.bookValue(from: pocket)
    }
    private var needsNote: Bool {
        [.expense, .refund, .invoice, .opening, .bankReceipt, .recoverCash, .bankCheck].contains(action) ||
        result?.mismatch == true || tender.split
    }
    private var maximum: Int? {
        let available = pocket?.availableBookMinor ?? 0
        switch action {
        case .request, .collect, .bankReceipt: return draft.sale?.dueMinor
        case .handover, .deposit, .recoverCash, .expense: return available
        case .settle: return min(available, draft.entry?.amountMinor ?? 0)
        case .refund: return min(available, draft.sale?.paidMinor ?? 0)
        default: return nil
        }
    }

    private var locked: Bool {
        let selected = group.isEmpty ? nil : group
        let departure = draft.sale?.groupID ?? draft.entry?.groupID ?? draft.group ?? selected
        return snapshot.closed(group: departure, sale: draft.sale?.id ?? draft.entry?.saleID)
    }

    private var issue: String? {
        if locked { return "Расчёты по этому выезду закрыты." }
        if action == .policy && target == snapshot.mode { return "Выберите другой режим." }
        if action == .handover && !snapshot.recipients.contains(where: { $0.id == target }) { return "Выберите получателя." }
        if check {
            if result == nil { return "Укажите фактический остаток в каждой валюте. Если денег нет, введите 0." }
        } else if needsAmount {
            guard currencies.contains(tender.currency) else { return "Выберите доступную валюту." }
            if tender.currency != "USD", fromAccount == nil, FinanceAmount.rate(tender.rate) == nil {
                return "Укажите положительный курс с точностью до шести знаков после запятой."
            }
            if let pocket, let native = tender.nativeMinor, native > 0, pocket.cost(of: native) == nil {
                return native > pocket.availableMinor ? "В этой валюте доступно " +
                    FinanceAmount.display(pocket.availableMinor, in: pocket.currency) + "." :
                    "Сумма или остаток меньше цента по учёту. Измените сумму или спишите весь доступный остаток."
            }
            guard let cents = entered, (1...500_000_000).contains(cents) else {
                return "Введите сумму с точностью до двух знаков. В пересчёте на USD от 0,01 до 5 000 000."
            }
            if let fixedAmount, cents != fixedAmount { return "Эквивалент должен совпасть с суммой заявки." }
            if tender.split && (!canSplit || (tender.bankMinor ?? 0) == 0) {
                return "Укажите сумму, зачисленную на счёт."
            }
            if let maximum, cents + (tender.bankMinor ?? 0) > maximum {
                return "Доступно " + ActiveSale.money(maximum) + "."
            }
        }
        if needsReference {
            guard FinanceAmount.validBankReference(tender.bankReference) else {
                return "Введите номер из выписки. От 3 до 80 знаков, латиница, цифры, точка, дефис, / или _."
            }
            if snapshot.entries.contains(where: { $0.bankReference?.uppercased() == tender.bankReference.uppercased() }) {
                return "Этот перевод уже учтён. Сверьте номер с журналом."
            }
        }
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if needsNote && clean.isEmpty { return "Укажите основание операции." }
        if clean.unicodeScalars.count > 160 || clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "Укажите до 160 символов в одной строке."
        }
        return nil
    }

    private func command() -> FinanceCommand {
        var value = FinanceCommand(revision: snapshot.revision, kind: action.rawValue)
        if needsAmount { value.amountMinor = entered ?? 0 }
        if check {
            if snapshot.pockets != nil { value.counts = result?.counts }
        } else if needsAmount {
            tender.apply(to: &value, incoming: fromAccount == nil, requiresReference: needsReference)
        }
        if needsSource { value.source = source }
        if needsGroup && !group.isEmpty { value.groupID = group }
        if needsNote || action == .settle { value.note = note.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch action {
        case .collect:
            value.saleID = draft.sale?.id
            value.reference = draft.sale?.requestID
        case .bankReceipt, .request, .refund: value.saleID = draft.sale?.id
        case .recoverCash: value.source = draft.former?.id
        case .cancel, .accept, .settle: value.reference = draft.entry?.id ?? draft.sale?.requestID
        case .policy, .grant, .revoke, .handover, .opening: value.target = target
        default: break
        }
        return value
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    if let rejected {
                        Label(rejected, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                        Button("Закрыть и обновить") { finish(nil) }.buttonStyle(BusinessActionStyle())
                    } else if let uncertain {
                        retryPanel(uncertain)
                    } else {
                        editor.disabled(busy)
                        if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                        Button("Проверить операцию") { reviewed = command() }
                            .buttonStyle(BusinessActionStyle(isLoading: busy))
                            .disabled(!initialized || issue != nil || busy || !valid())
                    }
                }.padding(BusinessDesign.Space.page).businessAdaptiveFormWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BusinessDesign.background)
            .navigationTitle(action.title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        if uncertain != nil { confirmLeave = true }
                        else if rejected != nil { finish(nil) }
                        else { dismiss() }
                    }.disabled(busy)
                }
            }
            .confirmationDialog(tender.split ? "Учесть наличные и перевод?" : action.title + "?", isPresented: Binding(get: { reviewed != nil },
                set: { if !$0 { reviewed = nil } }), titleVisibility: .visible, presenting: reviewed) { value in
                    Button("Подтвердить") { Task { await submit(value) } }
                    Button("Отмена", role: .cancel) {}
                } message: { value in Text(summary(value)) }
            .confirmationDialog("Результат ещё не подтверждён", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Закрыть и проверить журнал", role: .destructive) { finish(nil) }
            } message: {
                Text("После закрытия проверьте журнал операций, прежде чем вводить деньги повторно.")
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(busy || uncertain != nil || rejected != nil)
        .onAppear { initialize() }
        .allowsHitTesting(phase == .active && valid())
        .accessibilityHidden(phase != .active || !valid())
        .overlay { if phase != .active || !valid() { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func initialize() {
        guard !initialized else { return }
        initialized = true
        group = draft.group ?? ""
        target = draft.target ?? (action == .policy ? snapshot.mode : "")
        source = (snapshot.personalCash?.available ?? 0) > 0 ? snapshot.uid : (sources.first { $0.id == "bank" }?.id ?? snapshot.uid)
        if !currencies.contains(tender.currency) { tender.currency = currencies.first ?? "USD" }
        guard tender.currency == "USD" else { return }
        if [.request, .collect, .bankReceipt].contains(action), let due = draft.sale?.dueMinor {
            tender.amount = FinanceAmount.text(due)
        } else if action == .settle, let due = draft.entry?.amountMinor, let maximum {
            tender.amount = due <= maximum ? FinanceAmount.text(due) : ""
        }
    }

    @ViewBuilder private var editor: some View {
        Text(tender.split ? "В кассу попадут только наличные. Перевод будет учтён на счёте компании." : action.hint)
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let former = draft.former {
            LabeledContent("От сотрудника", value: snapshot.label(former.id))
            LabeledContent("Получатель", value: "Моя касса")
        }
        if let sale = draft.sale {
            Text(sale.title + " · " + String(sale.id.suffix(8)).uppercased()).font(.headline)
            LabeledContent("Остаток к оплате", value: ActiveSale.money(sale.dueMinor))
        }
        if let item = draft.entry {
            Text(FinanceAction(rawValue: item.kind)?.journalTitle ?? "Заявка").font(.headline)
            LabeledContent("Сумма", value: ActiveSale.money(item.amountMinor))
            if let currency = item.currency, currency != "USD", let native = item.nativeMinor {
                LabeledContent("К передаче", value: FinanceAmount.display(native, in: currency))
            }
            if !item.note.isEmpty { Text(item.note) }
            if let sale = item.saleID { LabeledContent("Бронь", value: String(sale.suffix(8)).uppercased()) }
            if item.kind == "handover" { LabeledContent("Отправитель", value: snapshot.label(item.actor)) }
        }
        if action == .policy {
            ForEach(["owner", "managers", "cashier", "hybrid"], id: \.self) { mode in
                Button { target = mode } label: {
                    HStack {
                        Text(AgencyFinance.modeTitle(mode))
                        Spacer()
                        Image(systemName: target == mode ? "checkmark.circle.fill" : "circle")
                    }
                    .frame(minHeight: BusinessDesign.Size.tap).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if ["cashier", "hybrid"].contains(target) && !snapshot.members.contains(where: { $0.cashier }) {
                Text("Назначьте кассира в настройках. Сейчас заявки может принять только владелец.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if action == .handover {
            Picker("Получатель", selection: $target) {
                Text("Выбрать").tag("")
                ForEach(snapshot.recipients) { member in Text(snapshot.label(member.id)).tag(member.id) }
            }.pickerStyle(.menu)
        } else if let target = draft.target {
            LabeledContent(action == .opening ? "Остаток для" : "Сотрудник", value: snapshot.label(target))
        }
        if let assigned = draft.group, needsGroup {
            let selected = snapshot.groups.first { $0.id == assigned }
            LabeledContent("Выезд", value: selected.map { $0.title + " · " + AgencyFinance.day($0.startDay) } ?? String(assigned.suffix(8)).uppercased())
        } else if needsGroup {
            Picker("Выезд", selection: $group) {
                Text("Общий по компании").tag("")
                ForEach(snapshot.groups.filter { $0.phase != "closed" }) { row in
                    Text(row.title + " · " + AgencyFinance.day(row.startDay)).tag(row.id)
                }
            }.pickerStyle(.menu)
        }
        if needsSource {
            Picker("Списать из", selection: Binding(get: { source }, set: { next in
                guard source != next else { return }
                source = next
                tender = FinanceTender(currency: currencies.first ?? "USD")
            })) {
                ForEach(sources) { account in
                    Text(snapshot.label(account.id) + " · " + ActiveSale.money(account.available)).tag(account.id)
                }
            }.pickerStyle(.menu)
        }
        if check { countFields }
        else if needsAmount { tenderFields }
        if needsReference {
            Text("Номер операции по выписке").font(.headline)
            TextField("Идентификатор перевода", text: $tender.reference)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .businessInputSurface().accessibilityLabel("Номер операции по выписке")
            Text("Один номер на один перевод. Не указывайте номер карты или счёта.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if needsNote || action == .settle {
            Text(action == .invoice ? "Поставщик и номер счёта" :
                 (action == .bankCheck ? "Дата и номер выписки" : (needsNote ? "Основание" : "Примечание"))).font(.headline)
            TextField(action == .invoice ? "Поставщик, счёт №" : "До 160 символов", text: $note).businessInputSurface()
        }
    }

    @ViewBuilder private var countFields: some View {
        ForEach(snapshot.balances(for: checkAccount), id: \.currency) { row in
            let label = (action == .count ? "Пересчитано, " : "По выписке, ") + row.currency
            VStack(alignment: .leading, spacing: 8) {
                Text(label).font(.headline)
                TextField("0,00", text: Binding(get: { counted[row.currency] ?? "" },
                                                set: { counted[row.currency] = $0 }))
                    .keyboardType(.decimalPad).businessInputSurface().accessibilityLabel(label)
                LabeledContent("По учёту", value: FinanceAmount.display(row.amountMinor, in: row.currency))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let input = counted[row.currency], let actual = FinanceAmount.cents(input, counting: true) {
                    if actual == row.amountMinor {
                        Label("Совпадает", systemImage: "checkmark.circle").font(.subheadline)
                    } else {
                        let difference = FinanceAmount.display(actual - row.amountMinor, in: row.currency)
                        Label("Расхождение · " + difference, systemImage: "exclamationmark.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }.monospacedDigit()
        }
    }

    @ViewBuilder private var tenderFields: some View {
        if let fixedAmount {
            LabeledContent("По заявке", value: ActiveSale.money(fixedAmount)).font(.headline)
        }
        if canSplit {
            Toggle("Часть поступила на счёт", isOn: Binding(get: { tender.split }, set: { enabled in
                guard enabled != tender.split else { return }
                tender.split = enabled
                tender.bankPart = ""
                if enabled && tender.currency == "USD" && entered == draft.sale?.dueMinor { tender.amount = "" }
            }))
        }
        if currencies.count > 1 {
            Picker("Валюта", selection: Binding(get: { tender.currency }, set: { currency in
                guard currency != tender.currency else { return }
                tender.currency = currency
                tender.amount = ""
                tender.rate = ""
            })) {
                ForEach(currencies, id: \.self) { code in Text(code).tag(code) }
            }.pickerStyle(.segmented)
        }
        if fixedAmount == nil || tender.currency != "USD" {
            let label = (tender.split ? "Наличными, " : "Сумма, ") + tender.currency
            Text(label).font(.headline)
            TextField("0,00", text: $tender.amount)
                .keyboardType(.decimalPad).businessInputSurface().accessibilityLabel(label)
            if tender.currency != "USD" {
                if let pocket {
                    LabeledContent("Доступно", value: FinanceAmount.display(pocket.availableMinor, in: pocket.currency))
                    if pocket.availableBookMinor <= min(maximum ?? 500_000_000, 500_000_000) {
                        Button("Весь остаток в " + pocket.currency) { tender.amount = FinanceAmount.text(pocket.availableMinor) }
                            .frame(minHeight: BusinessDesign.Size.tap)
                    }
                    Text("Эквивалент рассчитан по учётной стоимости доступного остатка.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    let rateLabel = tender.currency + " за 1 USD"
                    Text(rateLabel).font(.headline)
                    TextField("До 6 знаков после запятой", text: $tender.rate)
                        .keyboardType(.decimalPad).businessInputSurface().accessibilityLabel(rateLabel)
                }
                if let entered {
                    LabeledContent("Эквивалент", value: ActiveSale.money(entered)).font(.headline).monospacedDigit()
                }
            } else if let maximum, maximum > 0, !tender.split {
                Button("Вся сумма · " + ActiveSale.money(maximum)) { tender.amount = FinanceAmount.text(maximum) }
                    .frame(minHeight: BusinessDesign.Size.tap).disabled(maximum > 500_000_000)
            }
        }
        if tender.split {
            Text("На счёт, USD").font(.headline)
            TextField("0,00", text: $tender.bankPart)
                .keyboardType(.decimalPad).businessInputSurface().accessibilityLabel("На счёт, USD")
            if let maximum, let entered, maximum > entered {
                let left = maximum - entered
                Button("Остаток · " + ActiveSale.money(left)) { tender.bankPart = FinanceAmount.text(left) }
                    .frame(minHeight: BusinessDesign.Size.tap)
            }
            Text("Сверьте зачисление с выпиской. Обе части будут записаны вместе.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if let sale = draft.sale, [.collect, .bankReceipt, .refund].contains(action), let entered,
           !tender.split || (tender.bankMinor ?? 0) > 0 {
            let total = entered + (tender.bankMinor ?? 0)
            if total <= (action == .refund ? sale.paidMinor : sale.dueMinor) {
                if tender.split { LabeledContent("Итого", value: ActiveSale.money(total)).font(.headline) }
                let due = action == .refund ? sale.dueMinor + total : sale.dueMinor - total
                LabeledContent("Останется к оплате", value: ActiveSale.money(due)).monospacedDigit()
            }
        }
    }

    private func summary(_ value: FinanceCommand) -> String {
        var lines = [org.name]
        if let saleID = value.saleID ?? draft.entry?.saleID { lines.append("Бронь " + String(saleID.suffix(8)).uppercased()) }
        if let groupID = value.groupID ?? draft.entry?.groupID {
            if let row = snapshot.groups.first(where: { $0.id == groupID }) {
                lines.append(row.title + " · " + AgencyFinance.day(row.startDay))
            } else {
                lines.append("Выезд " + String(groupID.suffix(8)).uppercased())
            }
        }
        if let target = value.target { lines.append(action == .policy ? AgencyFinance.modeTitle(target) : snapshot.label(target)) }
        if let source = value.source { lines.append("Списать из · " + snapshot.label(source)) }
        if action == .recoverCash { lines.append("Передача владельцу состоялась") }
        if check {
            for row in snapshot.balances(for: checkAccount) {
                guard let actual = value.counts?[row.currency] ?? (row.currency == "USD" ? value.amountMinor : nil) else { continue }
                lines.append("Фактически · " + FinanceAmount.display(actual, in: row.currency))
                if actual != row.amountMinor {
                    lines.append("Расхождение · " + FinanceAmount.display(actual - row.amountMinor, in: row.currency))
                }
            }
        }
        if let currency = value.currency, let native = value.nativeMinor {
            lines.append(FinanceAmount.display(native, in: currency))
            if let rate = value.rateMicros { lines.append(FinanceAmount.rateLabel(rate, in: currency)) }
        }
        if let reference = value.bankReference { lines.append("Перевод № " + reference) }
        if let item = draft.entry, !item.note.isEmpty { lines.append(item.note) }
        if !value.note.isEmpty { lines.append(value.note) }
        if let bank = value.bankPartMinor {
            lines.append("В кассу · " + ActiveSale.money(value.amountMinor))
            lines.append("На счёт · " + ActiveSale.money(bank))
            lines.append("Итого · " + ActiveSale.money(value.amountMinor + bank))
        } else if needsAmount && !check { lines.append(ActiveSale.money(value.amountMinor)) }
        else if let item = draft.entry {
            if let currency = item.currency, currency != "USD", let native = item.nativeMinor {
                lines.append(FinanceAmount.display(native, in: currency))
            }
            lines.append(ActiveSale.money(item.amountMinor))
        }
        else if let amount = draft.sale?.requestedMinor { lines.append(ActiveSale.money(amount)) }
        return lines.joined(separator: "\n")
    }

    private func retryPanel(_ previous: FinanceCommand) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Нет подтверждения от сервера", systemImage: "exclamationmark.triangle").font(.headline)
            Text(summary(previous))
            Text("Операция могла пройти. Повтор отправит тот же номер и те же данные.").foregroundStyle(.secondary)
            Text("№ " + previous.id).font(.caption.monospaced()).textSelection(.enabled)
            Button("Проверить и повторить") { Task { await submit(previous) } }
                .buttonStyle(BusinessActionStyle(isLoading: busy)).disabled(busy || !valid())
        }
    }

    private func submit(_ value: FinanceCommand) async {
        guard !busy, !locked, valid(), phase == .active else { return }
        busy = true
        pendingID = value.id
        defer { busy = false }
        do {
            try await client.postFinance(org, value)
            guard valid(), !Task.isCancelled else { return }
            pendingID = nil
            finish(value.bankPartMinor == nil ? "Сохранено · " + action.journalTitle : "Учтены наличные и перевод на счёт.")
        } catch {
            guard valid(), !Task.isCancelled else { return }
            if let fault = error as? KeplerOrganizations.Fault {
                switch fault {
                case .denied, .login: finish(nil)
                case .invalid: rejected = "Проверьте параметры операции."
                case .conflict:
                    if value.saleID != nil {
                        rejected = "Операция недоступна. Перед повтором сверьте журнал, номер перевода и статус iUmrah Pay по брони."
                    } else {
                        rejected = value.bankReference == nil ? "Данные изменились или операция уже недоступна. Сверьте журнал." :
                            "Данные изменились или перевод уже учтён. Перед повтором сверьте номер с журналом."
                    }
                case .limited: rejected = "Слишком много запросов. Обновите данные через минуту."
                case .unavailable: uncertain = value
                }
            } else if let fault = error as? AgencySalesContract.Rejected {
                if fault.status == 403 || fault.status == 401 { finish(nil) }
                else { rejected = "Сервер отклонил операцию. Проверьте остатки, статус и полномочия." }
            } else { uncertain = value }
            if rejected != nil && uncertain == nil { pendingID = nil }
        }
    }
}
