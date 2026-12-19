import SwiftUI

enum OperatorTaskRoute {
    static func section(_ key: String) -> Int {
        switch key {
        case "departure", "trip", "ticket_purchase": return 1
        case "documents": return 2
        case "receipt", "payment", "refund", "finance_close": return 3
        default: return 0
        }
    }
}

// Reduce each authorized detail immediately. No passport fields, files, phone
// numbers, provider references or financial amounts in batch state.
struct OperatorReviewResult: Identifiable {
    let id: String
    let number: String
    let documents: String
    let services: String
    let exceptions: [String]
    let missing: Bool
    let section: Int

    init(_ detail: BookingDetailResponse) {
        id = detail.booking.id
        number = detail.booking.bookingDisplayNumber ?? String(detail.booking.id.suffix(8))
        let docs = detail.checkout?.documentRequirements
        let items = detail.operationsCenter?.services
        let live = detail.operation?.tripStatus == .inTrip || detail.booking.status == .inTrip
        var issues = [String]()
        var incomplete = false
        var destination = 0
        if let docs, !docs.isEmpty {
            documents = "Документы · \(docs.filter { $0.ready }.count) из \(docs.count)"
            for doc in docs where !doc.ready {
                let person = doc.travelerPosition.map { " · пассажир \($0)" } ?? ""
                issues.append(doc.label + person)
            }
        } else {
            documents = "Требования к документам не получены"
            incomplete = true
        }
        if detail.checkout?.allTravelersComplete == false { issues.append("Не все анкеты заполнены") }
        if !issues.isEmpty || incomplete { destination = 2 }
        let beforeServices = issues.count
        if let items, !items.isEmpty {
            let count = items.filter { live ? $0.execution == "completed" : $0.availability == "confirmed" }.count
            services = (live ? "Выполнено услуг" : "Подтверждено услуг") + " · \(count) из \(items.count)"
            for item in items {
                if item.availability != "confirmed" {
                    issues.append(item.label + " · " + item.availabilityTitle)
                }
                if ["delayed", "rescheduled"].contains(item.execution) || (live && !["planned","in_progress","completed"].contains(item.execution)) {
                    issues.append(item.label + " · " + item.executionTitle)
                }
            }
        } else {
            services = "Сведения об услугах отсутствуют"
            incomplete = true
        }
        if destination == 0 && (issues.count > beforeServices || incomplete) { destination = 1 }
        if detail.operationsCenter?.cancellationRequestedAt != nil {
            issues.insert("Запрошена отмена", at: 0)
            destination = 0
        }
        exceptions = issues
        missing = incomplete
        section = destination
    }
}

struct BusinessOperationsReview: View {
    let bookings: [BookingSummary]
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var results = [String: OperatorReviewResult]()
    @State private var failed = Set<String>()
    @State private var job: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var filter = 0
    @State private var query = ""
    @State private var done = 0
    @State private var total = 0
    @State private var stale = false
    @State private var preview = false
    @State private var lastChecked: Date?
    private var eligible: Set<String> { Set(bookings.map(\.id)) }
    private var visible: [BookingSummary] {
        bookings.filter { value in
            let fields = [value.bookingDisplayNumber ?? "", value.id, value.clientName ?? "", value.originCode, value.startDate]
            return query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    private var rows: [OperatorReviewResult] {
        bookings.compactMap { results[$0.id] }.filter {
            filter == 0 || (filter == 1 && !$0.exceptions.isEmpty) || (filter == 2 && $0.missing)
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Проверка читает статусы документов и услуг. Файлы и сообщения не отправляются.").font(.footnote).foregroundStyle(.secondary)
                if total == 0 { selection } else { report }
            }.businessAdaptiveReadableWidth().padding(18)
        }
        .background(BusinessDesign.background)
        .navigationTitle("Проверка поездок").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.visible, for: .navigationBar)
        .privacySensitive()
        .onChange(of: eligible) { _, available in
            guard !selected.isSubset(of: available) else { return }
            stop()
            selected.formIntersection(available)
            results = results.filter { available.contains($0.key) }
            failed.formIntersection(available)
            stale = true
            if selected.isEmpty { clear() }
        }
        .onDisappear { stop() }
        .confirmationDialog("Проверить бронирования · " + String(selected.count) + "?", isPresented: $preview, titleVisibility: .visible) {
            Button("Начать проверку") { results.removeAll(); failed.removeAll(); run(selected) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Запросим документы и услуги по выбранным броням, включая скрытые поиском. Изменения не отправляются.")
        }
        .onChange(of: lock.isLocked) { _, locked in if locked { clear(); dismiss() } }
        .onChange(of: auth.user?.login) { _, _ in clear(); dismiss() }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingChanged)) { _ in stop(); stale = true }
    }
    private var selection: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Имя, номер, дата или аэропорт", text: $query).businessInputSurface()
            HStack {
                Button("Выбрать найденные") { selected.formUnion(visible.map(\.id)) }
                Spacer()
                Button("Снять выбор") { selected.removeAll() }
            }.font(.subheadline)
            if !selected.isEmpty {
                DisclosureGroup("Состав проверки · " + String(selected.count)) {
                    ForEach(bookings.filter { selected.contains($0.id) }) { item in
                        Button("Убрать · " + (item.bookingDisplayNumber ?? item.id)) { selected.remove(item.id) }
                            .frame(minHeight: 44)
                    }
                }
            }
            Button("Проверить поездки · \(selected.count)") { preview = true }
                .buttonStyle(BusinessActionStyle()).disabled(selected.isEmpty)
            LazyVStack(spacing: 0) {
                ForEach(visible) { item in
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        BusinessOperatorRow(title: item.bookingDisplayNumber ?? String(item.id.suffix(8)),
                            subtitle: [item.clientName ?? "", item.startDate].joined(separator: " · "),
                            symbol: selected.contains(item.id) ? "checkmark.circle.fill" : "circle", chevron: false)
                    }.buttonStyle(.plain)
                    BusinessInlineDivider()
                }
            }
        }
    }
    private var report: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Проверено \(results.count) из \(selected.count)").font(.title2.bold())
            Text("Замечания · " + String(results.values.filter { !$0.exceptions.isEmpty }.count) +
                 "   Неполные данные · " + String(results.values.filter { $0.missing }.count)).font(.subheadline)
            if let lastChecked {
                Text("Последний ответ · " + lastChecked.formatted(date: .abbreviated, time: .shortened)).font(.footnote)
            }
            if job != nil {
                ProgressView(value: Double(done), total: Double(max(1,total)))
                Button("Остановить") { stop() }
            } else {
                if stale { Text("Данные изменились. Повторите проверку.").foregroundStyle(.orange) }
                let pending = selected.subtracting(results.keys)
                if !pending.isEmpty && !stale {
                    Button("Повторить непроверенные · \(pending.count)") { run(pending) }.buttonStyle(BusinessActionStyle())
                }
                Button("Проверить заново") { preview = true }.buttonStyle(BusinessActionStyle(primary: false))
                Button("Изменить выбор") { clear() }
            }
            if !failed.isEmpty {
                Text("Ошибки загрузки · \(failed.count)").font(.headline)
                ForEach(bookings.filter { failed.contains($0.id) }) { item in
                    Text(item.bookingDisplayNumber ?? String(item.id.suffix(8))).font(.subheadline)
                }
            }
            BusinessHeaderPills(labels: ["Все", "Требуют действий", "Неполные данные"], selected: filter) { filter = $0 }
            if rows.isEmpty && job == nil { Text("Нет результатов по фильтру").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                NavigationLink {
                    BookingDetailView(bookingID: row.id, openingSection: row.section)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        BusinessOperatorRow(title: row.number, subtitle: row.documents, symbol: "doc.text")
                        Text(row.services).font(.subheadline)
                        ForEach(Array(row.exceptions.enumerated()), id: \.offset) { _, message in
                            Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
                        }
                    }.padding(16).businessCard()
                }.buttonStyle(.plain).disabled(job != nil)
            }
        }
    }
    private func stop() { generation = UUID(); job?.cancel(); job = nil }
    private func clear() { stop(); results.removeAll(); failed.removeAll(); total = 0; filter = 0; stale = false }
    private func run(_ ids: Set<String>) {
        guard job == nil, !ids.isEmpty, ids.isSubset(of: eligible), let account = auth.user?.login, !lock.isLocked else { return }
        let token = UUID()
        generation = token; total = ids.count; done = 0
        failed.subtract(ids)
        if ids == selected { lastChecked = nil }
        if ids == selected { stale = false }
        job = Task { @MainActor in
            defer { if token == generation { job = nil } }
            for id in ids.sorted() {
                guard token == generation, !Task.isCancelled, auth.user?.login == account, !lock.isLocked else { return }
                do {
                    let response = try await APIClient.shared.bookingDetail(id: id)
                    guard token == generation, !Task.isCancelled, auth.user?.login == account, !lock.isLocked else { return }
                    if response.ok && response.booking.id == id &&
                        (response.operation == nil || response.operation?.bookingID == id) {
                        lastChecked = Date()
                        results[id] = OperatorReviewResult(response)
                        failed.remove(id)
                    } else { failed.insert(id) }
                } catch {
                    guard token == generation, !Task.isCancelled, auth.user?.login == account, !lock.isLocked else { return }
                    failed.insert(id)
                }
                done += 1
            }
        }
    }
}
