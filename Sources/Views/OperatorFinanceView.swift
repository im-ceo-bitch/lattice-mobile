import SwiftUI

// Keep only server-reported financial values. Never infer receipts from
// booking status, retail totals, or a locally prepared departure.
struct OperatorFinanceLine: Identifiable {
    let id: String
    let number: String
    let travelers: Int?
    let accrued: Int?
    let retained: Int?
    let balance: Int?
    let issue: String?
    let paid: Int?
    let refunded: Int?
    let expense: Int?
    let net: Int?
    let terminal: Bool
    let disputed: Bool
    var closed: Bool { net != nil }
    var needsReview: Bool { disputed || paid == nil || (terminal && (!closed || refunded == nil)) }

    init(_ detail: BookingDetailResponse) {
        let center = detail.operationsCenter
        let close = center?.financialClose
        let cancellation = center?.cancellation
        let review = detail.checkout?.paymentReview
        id = detail.booking.id
        number = detail.booking.bookingDisplayNumber ?? String(detail.booking.id.suffix(8))
        let fallback = detail.booking.status == .completed || detail.booking.status == .cancelled
        terminal = detail.operation?.tripStatus.isCompleted ?? fallback
        let cancelled = (detail.operation?.tripStatus == .cancelled) || detail.booking.status == .cancelled
        travelers = !cancelled && detail.booking.travelerCount > 0 ? detail.booking.travelerCount : nil
        let uncertain = (review?.reconciliationRequired == true && review?.reconciled != true)
            || cancellation?.historicalUnverified == true
            || (review?.historicalConfirmed == true && review?.reconciled != true)
        let receipts = [close?.paidCents, cancellation?.paidCents, review?.paidCents].compactMap { $0 }
        let refunds = [close?.refundedCents, cancellation?.refundedCents].compactMap { $0 }
        let conflict = Set(receipts).count > 1 || Set(refunds).count > 1
            || receipts.contains(where: { $0 < 0 }) || refunds.contains(where: { $0 < 0 })
            || (refunds.first ?? 0) > (receipts.first ?? 0)
        let currencies = Set((detail.pricingLines.map(\.currency) + [detail.pricingReport?.currency, detail.pricingOverride?.currency].compactMap { $0 }).map { $0.uppercased() })
        let unsupported = currencies != ["USD"]
        let invalid = (close?.expenseCents ?? 0) < 0 || (review?.dueCents ?? 0) < 0 || (close?.retainedCents ?? 0) < 0
        let blocked = uncertain || conflict || unsupported || invalid
        if unsupported { issue = currencies.isEmpty ? "Валюта не указана" : "Валюта не подтверждена как USD" }
        else if uncertain { issue = "Исторические платежи требуют сверки" }
        else if conflict || invalid { issue = "Суммы расходятся или некорректны" }
        else if terminal && close == nil { issue = "Поездка завершена без финансового закрытия" }
        else if receipts.isEmpty { issue = "Нет подтверждённых данных об оплате" }
        else { issue = nil }
        accrued = blocked || cancelled ? nil : review?.dueCents
        retained = blocked ? nil : close?.retainedCents
        if !blocked, !cancelled, close == nil, let due = review?.dueCents, let received = receipts.first {
            balance = max(0, due - received)
        } else { balance = nil }
        disputed = blocked
        paid = blocked ? nil : receipts.first
        refunded = blocked ? nil : refunds.first
        expense = blocked ? nil : close?.expenseCents
        net = blocked ? nil : close?.netCents
    }
}

struct OperatorFinanceView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @Environment(\.dismiss) private var dismiss
    @State private var bookings = [BookingSummary]()
    @State private var selection = Set<String>()
    @State private var lines = [String: OperatorFinanceLine]()
    @State private var failures = Set<String>()
    @State private var filter = 0
    @State private var query = ""
    @State private var message: String?
    @State private var loaded = false
    @State private var running = false
    @State private var generation = UUID()
    @State private var request: Task<Void, Never>?
    @State private var showingReport = false
    @State private var stale = false
    @State private var lastRead: Date?
    @State private var preview = false
    private var allowed: Bool { !lock.isLocked && auth.user?.role.lowercased() == "superadmin" }
    private var visible: [BookingSummary] {
        bookings.filter { item in
            query.isEmpty || [item.bookingDisplayNumber ?? "", item.id, item.startDate, item.originCode]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    private var values: [OperatorFinanceLine] {
        bookings.compactMap { lines[$0.id] }.filter { line in
            switch filter {
            case 1: return line.needsReview
            case 2: return line.closed
            case 3: return line.terminal && !line.closed
            default: return true
            }
        }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !allowed { ContentUnavailableView("Нет доступа", systemImage: "lock") }
                else {
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    if showingReport { report } else { picker }
                }
            }.businessAdaptiveReadableWidth().padding(18)
        }.background(BusinessDesign.background)
        .navigationTitle("Финансы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.visible, for: .navigationBar)
        .task { if !loaded { await load() } }
        .privacySensitive()
        .confirmationDialog("Проверить выбранные брони · " + String(selection.count) + "?", isPresented: $preview, titleVisibility: .visible) {
            Button("Сформировать отчёт") { start(selection, fresh: true) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Учитываются и выбранные ранее строки вне текущего поиска. Денежные операции не выполняются.") }
        .onDisappear { stop() }
        .onChange(of: allowed) { _, enabled in if !enabled { reset(); dismiss() } }
        .onChange(of: auth.user?.login) { _, _ in reset(); dismiss() }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingChanged)) { _ in stop(); stale = true }
    }
    private var picker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Сверка бронирований").font(.title2.bold())
            Text("Выберите поездки для отчёта в USD. Данные загружаются по каждой брони отдельно.").font(.subheadline).foregroundStyle(.secondary)
            TextField("Номер, дата или аэропорт", text: $query).businessInputSurface()
            if running { ProgressView() }
            else {
                if !selection.isEmpty {
                    DisclosureGroup("Выбрано · " + String(selection.count)) {
                        ForEach(bookings.filter { selection.contains($0.id) }) { item in
                            Button("Убрать · " + (item.bookingDisplayNumber ?? String(item.id.suffix(8)))) {
                                selection.remove(item.id)
                            }.frame(minHeight: 44)
                        }
                    }
                }
                Button("Обновить список") { Task { await load() } }
                if loaded && visible.isEmpty { ContentUnavailableView("Бронирований не найдено", systemImage: "tray") }
                if !bookings.isEmpty {
                    HStack {
                        Button("Выбрать найденные") { selection.formUnion(visible.map(\.id)) }
                        Spacer()
                        Button("Очистить") { selection.removeAll() }
                    }.font(.subheadline)
                    Button("Сверить · \(selection.count)") { preview = true }
                        .buttonStyle(BusinessActionStyle()).disabled(selection.isEmpty)
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(visible) { item in
                    Button {
                        if !selection.insert(item.id).inserted { selection.remove(item.id) }
                    } label: {
                        BusinessOperatorRow(title: item.bookingDisplayNumber ?? String(item.id.suffix(8)),
                            subtitle: item.startDate + " · " + item.originCode + " → " + item.outboundDestination,
                            symbol: selection.contains(item.id) ? "checkmark.circle.fill" : "circle", chevron: false)
                    }.buttonStyle(.plain).disabled(running)
                    BusinessInlineDivider()
                }
            }
        }
    }
    @ViewBuilder private var report: some View {
        Text("Загружено \(lines.count) из \(selection.count)").font(.headline)
        if let lastRead { Text("Последний ответ · " + lastRead.formatted(date: .abbreviated, time: .shortened)).font(.footnote) }
        if running {
            ProgressView(value: Double(lines.count + failures.count), total: Double(max(1, selection.count)))
            Button("Остановить") { stop() }
        } else {
            if stale { Label("Сведения изменились. Обновите отчёт.", systemImage: "arrow.clockwise").foregroundStyle(.orange) }
            let pending = selection.subtracting(lines.keys)
            if !pending.isEmpty && !stale {
                Text("Непроверенные брони исключены из сумм.").font(.footnote)
                Button("Повторить оставшиеся · \(pending.count)") { start(pending, fresh: false) }.buttonStyle(BusinessActionStyle())
            }
            HStack {
                Button("Изменить выбор") { showingReport = false }
                Spacer()
                Button("Обновить отчёт") { preview = true }
            }
        }
        if !stale {
        BusinessHeaderPills(labels: ["Все", "К сверке", "Закрытые", "Без закрытия"], selected: filter) { filter = $0 }
        let rows = values
        VStack(alignment: .leading, spacing: 12) {
            Text("По фильтру · \(rows.count)").font(.headline)
            let people = rows.compactMap(\.travelers)
            LabeledContent("Участники без отмен · \(people.count)/\(rows.count)", value: people.isEmpty ? "—" : String(describing: people.reduce(Decimal.zero) { $0 + Decimal($1) }))
            LabeledContent("Завершено или отменено", value: String(rows.filter(\.terminal).count))
            LabeledContent("Финансы закрыты", value: String(rows.filter(\.closed).count))
            LabeledContent("Суммы исключены", value: String(rows.filter(\.disputed).count))
            BusinessInlineDivider()
            metric("Начислено без отмен", rows, \.accrued)
            metric("Остаток к оплате", rows, \.balance)
            metric("Поступления", rows, \.paid)
            metric("Учтённые возвраты", rows, \.refunded)
            BusinessInlineDivider()
            Text("По финансово закрытым броням").font(.subheadline.bold())
            metric("Осталось у компании", rows, \.retained)
            metric("Расходы", rows, \.expense)
            metric("Результат", rows, \.net)
            Text("У каждой суммы указано число учтённых броней. Противоречивые данные исключены. Итоги отражают записи Business и требуют сверки с платёжной системой.").font(.caption).foregroundStyle(.secondary)
        }.padding(18).businessCard()
        DisclosureGroup("Как читать отчёт") {
            Text("Участники учитываются по числу путешественников в бронях. Данные о проданных местах группы, обязательствах и комиссиях Payments недоступны. Каждая денежная строка суммирует только известные суммы в USD. Дробь показывает охват внутри фильтра. Остаток рассчитывается по открытым начислениям за вычетом поступлений без отмен. Отсутствующие возвраты не считаются нулём. Завершение поездки и финансовое закрытие проверяются отдельно. Выборка броней не является отчётом по группе или выпиской банка.").font(.subheadline)
        }
        ForEach(rows) { line in
            NavigationLink { BookingDetailView(bookingID: line.id, openingSection: 3) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    BusinessOperatorRow(title: line.number, subtitle: line.disputed ? "Требуется сверка сумм" : line.closed ? "Финансы закрыты" : line.terminal ? "Поездка закончена · проверить закрытие" : "Финансы открыты", symbol: line.needsReview ? "exclamationmark.circle" : "creditcard")
                    if let issue = line.issue { Text(issue).font(.footnote).foregroundStyle(.orange) }
                    Text("Поступления · " + (line.paid.map { usd(Decimal($0)) } ?? "Нет данных")).font(.footnote)
                }
            }.buttonStyle(.plain).disabled(running)
            BusinessInlineDivider()
        }
        }
        ForEach(bookings.filter { failures.contains($0.id) }) { item in
            Label("Ошибка загрузки · " + (item.bookingDisplayNumber ?? String(item.id.suffix(8))), systemImage: "exclamationmark.circle")
        }
    }
    private func usd(_ cents: Decimal) -> String { (cents / 100).formatted(.currency(code: "USD")) }
    private func metric(_ title: String, _ rows: [OperatorFinanceLine], _ key: KeyPath<OperatorFinanceLine, Int?>) -> some View {
        let amounts = rows.compactMap { $0[keyPath: key] }
        let cents = amounts.reduce(Decimal.zero) { $0 + Decimal($1) }
        return LabeledContent(title + " · \(amounts.count)/\(rows.count)", value: amounts.isEmpty ? "—" : usd(cents))
    }
    private func stop() { generation = UUID(); request?.cancel(); request = nil; running = false }
    private func reset() { stop(); bookings = []; selection = []; lines = [:]; failures = []; loaded = false }
    @MainActor private func load() async {
        guard allowed, !running, let account = auth.user?.login else { return }
        let token = UUID(); generation = token; running = true
        defer { if generation == token { running = false } }
        do {
            let incoming = try await APIClient.shared.bookings()
            guard !Task.isCancelled, token == generation, allowed, account == auth.user?.login else { return }
            var seen = Set<String>()
            guard incoming.allSatisfy({ !$0.id.isEmpty && seen.insert($0.id).inserted }) else { throw APIError.invalidResponse }
            bookings = incoming
            selection.formIntersection(seen); loaded = true; message = nil
        } catch {
            if token == generation { message = "Список не обновлён. Повторите загрузку." }
        }
    }
    private func start(_ ids: Set<String>, fresh: Bool) {
        guard allowed, !running, let account = auth.user?.login, !ids.isEmpty else { return }
        guard ids.isSubset(of: selection), fresh || !stale else { return }
        if fresh { lastRead = nil; lines = [:]; failures = []; filter = 0; stale = false }
        failures.subtract(ids)
        let token = UUID(); generation = token; running = true; showingReport = true
        request = Task { @MainActor in
            defer { if token == generation { running = false; request = nil } }
            for id in ids.sorted() {
                guard token == generation, !Task.isCancelled, allowed, account == auth.user?.login else { return }
                do {
                    let detail = try await APIClient.shared.bookingDetail(id: id)
                    guard token == generation, !Task.isCancelled, allowed, account == auth.user?.login else { return }
                    if detail.ok && detail.booking.id == id && (detail.pricingOverride == nil || detail.pricingOverride?.bookingID == id) && (detail.operation == nil || detail.operation?.bookingID == id) {
                        lines[id] = OperatorFinanceLine(detail)
                        lastRead = Date()
                    }
                    else { failures.insert(id) }
                } catch {
                    guard token == generation, !Task.isCancelled, allowed, account == auth.user?.login else { return }
                    failures.insert(id)
                }
            }
        }
    }
}
