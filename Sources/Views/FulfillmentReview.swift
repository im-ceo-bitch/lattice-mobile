import SwiftUI

enum FulfillmentDecision: Identifiable {
    case limit, approve(GroupFulfillment.Order), run

    var id: String {
        switch self {
        case .limit: return "limit"
        case .run: return "run"
        case .approve(let order): return order.id
        }
    }

    var title: String {
        switch self {
        case .limit: return "Лимит выезда"
        case .run: return "Проверка заказов"
        case .approve: return "Изменение условий"
        }
    }

    var button: String {
        switch self {
        case .limit: return "Сохранить лимит"
        case .approve: return "Согласовать условия"
        case .run: return "Отправить поставщикам"
        }
    }
}

/// A review stays pinned to the quote that was opened. The server checks the
/// same witness under the writer lock before applying any decision.
@MainActor
struct FulfillmentReview: View {
    typealias S = GroupFulfillment
    let selection: FulfillmentDecision
    let data: S
    let session: GroupFulfillmentSession
    @State private var limit: String
    @State private var acknowledged = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand

    init(selection: FulfillmentDecision, data: S, session: GroupFulfillmentSession) {
        self.selection = selection
        self.data = data
        self.session = session
        _limit = State(initialValue: data.limitMinor == 0 ? "" : AgencyDepartureWork.amountText(data.limitMinor))
    }

    private var command: S.Command? {
        switch selection {
        case .limit: return S.Command(data, action: .limit, limit: limit)
        case .run: return acknowledged ? S.Command(data, action: .run) : nil
        case .approve(let item): return acknowledged ? S.Command(data, action: .approve, orderID: item.id) : nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    Text(data.name).font(BusinessDesign.TypeStyle.section)
                    switch selection {
                    case .limit: policy
                    case .approve(let line): exception(line)
                    case .run: sendList
                    }
                    confirm
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BusinessDesign.background)
            .navigationTitle(selection.title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(session.busy)
                }
            }
        }
        .interactiveDismissDisabled(session.busy)
        .privacySensitive().allowsHitTesting(phase == .active && session.current)
        .overlay { if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var deadline: Int? {
        switch selection {
        case .limit: return nil
        case .approve(let order): return order.nextChange(after: data.now)
        case .run: return data.eligible.compactMap { $0.nextChange(after: data.now) }.min()
        }
    }

    private var confirm: some View {
        let now = session.serverNow
        let end = deadline
        let start = Date()
        let change = end.map { start.addingTimeInterval(Double(max(0, $0 - now)) + 0.1) }
        let times = [start] + (change.map { [$0] } ?? [])
        return TimelineView(.explicit(times)) { _ in
            if let end, session.serverNow >= end {
                Text("Срок решения, оплаты или отмены изменился. Закройте проверку и обновите заказы.")
                    .font(.subheadline)
            } else {
                Button(selection.button) {
                    guard let command, session.ready else { return }
                    Task {
                        await session.submit(command)
                        dismiss()
                    }
                }
                .buttonStyle(BusinessActionStyle(isLoading: session.busy))
                .disabled(command == nil || !session.ready || phase != .active)
            }
        }
    }

    private func money(_ cents: Int) -> String { AgencyDepartureWork.amount(cents, "USD") }

    @ViewBuilder private var policy: some View {
        LabeledContent("Бюджет выезда", value: money(data.budgetMinor))
        LabeledContent("Уже принято обязательств", value: money(data.committedMinor))
        TextField("Лимит в USD", text: $limit).keyboardType(.decimalPad)
            .businessInputSurface().accessibilityLabel("Лимит выезда в долларах США")
        Text("Лимит действует на все группы этого выезда и включает комиссию. Сохранение лимита не отправляет заказы.")
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        if let cents = AgencyDepartureWork.parseBudget(limit) {
            if cents > data.budgetMinor { Text("Сумма превышает бюджет выезда.") }
            else if cents < data.committedMinor { Text("Лимит не может быть меньше принятых обязательств.") }
            else if cents == 0 { Text("Нулевой лимит приостанавливает отправку заказов.") }
        } else if !limit.isEmpty { Text("Введите сумму с точностью до цента.") }
    }

    @ViewBuilder private func exception(_ line: S.Order) -> some View {
        Text(line.issue.title).font(.headline)
        if let service = data.services.first(where: { $0.orders.contains(line) }) {
            detail(line, service)
        }
        Text("Согласование действует только для этой версии предложения. Для отправки понадобится отдельное подтверждение. При изменении цены проверьте условия заново.")
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        Toggle("Принимаю цену, комиссию и условия отмены", isOn: $acknowledged).tint(brand.tint)
    }

    @ViewBuilder private var sendList: some View {
        let eligible = data.eligible
        let sum = eligible.reduce(0) { $0 + $1.totalMinor + $1.feeMinor }
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            LabeledContent("Отправляем заказов", value: String(eligible.count))
            LabeledContent("С комиссией до", value: money(sum)).font(.headline)
            LabeledContent("Уже принято обязательств", value: money(data.committedMinor))
            LabeledContent("Лимит выезда", value: money(data.limitMinor))
        }.monospacedDigit().padding(BusinessDesign.Size.controlInset).businessCard()
        Text("Список включает все группы выезда. Поставщики получат только перечисленные заказы. Остальные заказы сохранят свой статус. Оплата выполняется отдельно.")
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        ForEach(data.services) { service in
            ForEach(service.orders.filter { $0.issue == .eligible }) { line in
                detail(line, service)
            }
        }
        Toggle("Проверил список, суммы и сроки отмены", isOn: $acknowledged).tint(brand.tint)
    }

    private func detail(_ line: S.Order, _ service: S.Service) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Label(service.groupName + " · " + service.component.title, systemImage: service.component.symbol)
                .font(.headline)
            Text(line.supplierName)
            Text(line.title + " · " + String(line.id.suffix(6)).uppercased())
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            BusinessInlineDivider()
            FulfillmentTerms(line: line, now: data.now)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(BusinessDesign.Size.controlInset).businessCard()
    }
}
