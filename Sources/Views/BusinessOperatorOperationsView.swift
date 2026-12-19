import Foundation
import SwiftUI

/// Existing API exposes outstanding booking tasks, not a task execution ledger.
/// The UI therefore shows genuine open tasks, current trip workflow and terminal
/// booking history; it never represents synthetic task history as completed work.
struct BusinessOperatorOperationsView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var query = ""
    @State private var taskKey = ""
    @State private var overdueOnly = false
    @State private var selected = 0
    @State private var clock = Date()
    @State private var refreshedAt: Date?
    private var reviewScope: [BookingSummary] {
        let ids = Set(filteredTasks.map { $0.booking.id })
        return activeBookings.filter { matches($0) && ((!overdueOnly && taskKey.isEmpty) || ids.contains($0.id)) }
    }
    private func matches(_ booking: BookingSummary) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || [context(booking), booking.id, booking.pilgrimID ?? "", booking.startDate].contains { $0.localizedCaseInsensitiveContains(q) }
    }
    private var filteredTasks: [OperatorTaskEntry] {
        openTasks.filter { entry in
            matches(entry.booking) && (taskKey.isEmpty || taskKey == entry.task.key)
                && (!overdueOnly || (entry.deadline ?? .distantFuture) < clock)
        }
    }
    @State private var bookings: [BookingSummary] = []
    @State private var hasLoaded = false
    @State private var loading = false
    @State private var error: String?
    @State private var generation = UUID()

    private var openTasks: [OperatorTaskEntry] { OperatorTaskEntry.queue(bookings) }

    private var activeBookings: [BookingSummary] {
        bookings.filter { !status($0).isCompleted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    private var historicalBookings: [BookingSummary] {
        bookings.filter { status($0).isCompleted }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BusinessRootMasthead(section: .operations,
                    pills: AnyView(BusinessHeaderPills(labels: ["Требуют действий", "В обработке", "История"],
                                                      selected: selected) { selected = $0 }),
                    onRefresh: { Task { await reload() } })
                VStack(alignment: .leading, spacing: 0) {
                    if loading && !hasLoaded {
                        ProgressView().frame(maxWidth: .infinity).padding(24)
                    }
                    if let error {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(error).font(.footnote).foregroundStyle(.secondary)
                            Button("Повторить") { Task { await reload() } }
                                .buttonStyle(BusinessActionStyle(primary: false))
                        }
                        .padding(.bottom, 16)
                    }
                    if hasLoaded {
                        TextField("Имя, номер, дата или ID", text: $query).businessInputSurface().padding(.bottom, 8)
                        if selected == 0 {
                            HStack {
                                Menu {
                                    Button("Все задачи") { taskKey = "" }
                                    ForEach(Array(Set(openTasks.map { $0.task.key })).sorted(), id: \.self) { key in
                                        Button(openTasks.first { $0.task.key == key }?.task.title ?? key) { taskKey = key }
                                    }
                                } label: {
                                    Label(openTasks.first { $0.task.key == taskKey }?.task.title ?? "Все задачи", systemImage: "line.3.horizontal.decrease.circle")
                                }
                                Spacer()
                                Toggle("Просрочены", isOn: $overdueOnly).fixedSize()
                            }.font(.footnote).padding(.vertical, 10)
                            HStack {
                                Text("Задач · " + String(filteredTasks.count)).font(.headline)
                                Spacer()
                                if overdueOnly || !taskKey.isEmpty || !query.isEmpty {
                                    Button("Сбросить") { taskKey = ""; query = ""; overdueOnly = false }.frame(minHeight: 44)
                                }
                            }
                            if let refreshedAt {
                                Text("Обновлено " + refreshedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            NavigationLink { BusinessOperationsReview(bookings: reviewScope) } label: {
                                BusinessOperatorRow(title: "Проверить поездки", subtitle: "Активные бронирования по фильтру · " + String(reviewScope.count), symbol: "checklist")
                            }.buttonStyle(.plain).disabled(reviewScope.isEmpty)
                            BusinessInlineDivider()
                            taskList
                        }
                        else if selected == 1 {
                            bookingList(activeBookings.filter(matches), emptyTitle: "Нет активных поездок",
                                        note: "Текущие состояния бронирований")
                        } else {
                            bookingList(historicalBookings.filter(matches), emptyTitle: "История пока пуста",
                                        note: "Завершённые и отменённые бронирования")
                        }
                    }
                }
                .padding(.horizontal, BusinessDesign.Space.page)
                if selected == 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Рабочие инструменты").font(BusinessDesign.TypeStyle.section)
                            .padding(.bottom, 6)
                        Button { navigation.navigate(to: .flights) } label: {
                            BusinessOperatorRow(title: "Каталог услуг", subtitle: "Перелёты, отели, транспорт и гиды", symbol: "square.stack")
                        }.buttonStyle(.plain)
                        BusinessInlineDivider()
                        Button { navigation.navigate(to: .notifications) } label: {
                            BusinessOperatorRow(title: "Уведомления", subtitle: "Создать сообщение", symbol: "bell")
                        }.buttonStyle(.plain)
                    }.padding(.horizontal, BusinessDesign.Space.page)
                }
            }
            .padding(.bottom, 24)
            .businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await reload() }
        .task(id: scenePhase) {
            while scenePhase == .active && !Task.isCancelled {
                clock = Date()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: auth.user?.login) {
            bookings = []; hasLoaded = false; error = nil
            query = ""; taskKey = ""; overdueOnly = false; refreshedAt = nil
            await reload()
        }
        .onChange(of: lock.isLocked) { _, locked in
            if locked { generation = UUID(); bookings = []; query = ""; hasLoaded = false; loading = false }
            else { Task { await reload() } }
        }
        .onChange(of: scenePhase) { _, state in
            if state == .active { Task { await reload() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingChanged)) { _ in
            Task { await reload() }
        }
    }

    @ViewBuilder private var taskList: some View {
        // An older server may omit operationTasks entirely. Distinguish unavailable
        // from a successfully fetched empty task list.
        if bookings.contains(where: { $0.operationTasks == nil && !status($0).isCompleted }) {
            Text("По части бронирований сведения о задачах не предоставлены.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                .padding(.bottom, 10)
        }
        if filteredTasks.isEmpty {
            let unavailable = bookings.contains { $0.operationTasks == nil && !status($0).isCompleted }
            ContentUnavailableView(!openTasks.isEmpty ? "Нет задач по фильтру" : unavailable ? "Задачи не загружены" : "Нет открытых задач",
                                   systemImage: unavailable ? "tray" : "checkmark.circle")
        } else {
            ForEach(filteredTasks) { entry in
                NavigationLink {
                    BookingDetailView(bookingID: entry.booking.id, initialSummary: entry.booking, openingSection: OperatorTaskRoute.section(entry.task.key))
                } label: {
                    BusinessOperatorRow(title: entry.task.title,
                                        subtitle: context(entry.booking) + (entry.task.priority == 0 ? " · Срочно" : "") + (entry.deadline.map { ($0 < clock ? " · Просрочено " : " · До ") + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""),
                                        symbol: symbol(entry.task.key),
                                        symbolColor: entry.task.priority == 0 ? .orange : BusinessDesign.ink)
                }
                .buttonStyle(.plain)
                BusinessInlineDivider()
            }
        }
    }

    @ViewBuilder private func bookingList(_ items: [BookingSummary], emptyTitle: String, note: String) -> some View {
        Text(note).font(.footnote).foregroundStyle(BusinessDesign.muted).padding(.bottom, 6)
        if items.isEmpty { ContentUnavailableView(emptyTitle, systemImage: "tray") }
        ForEach(items) { booking in
            NavigationLink {
                BookingDetailView(bookingID: booking.id, initialSummary: booking)
            } label: {
                BusinessOperatorRow(title: status(booking).shortTitle, subtitle: context(booking),
                                    symbol: status(booking).isCompleted ? "clock.arrow.circlepath" : "clock")
            }
            .buttonStyle(.plain)
            BusinessInlineDivider()
        }
    }

    private func context(_ booking: BookingSummary) -> String {
        let name = booking.clientName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = booking.bookingDisplayNumber ?? booking.bookingNumber.map { "#" + String($0) } ?? String(booking.id.suffix(8))
        return [name, number, booking.originCode + " – " + booking.outboundDestination]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func status(_ booking: BookingSummary) -> TripStatus {
        if let raw = booking.operationStatus, let value = TripStatus(rawValue: raw) { return value }
        switch booking.status {
        case .availabilityCheck: return .availabilityCheck
        case .paymentPending: return .paymentPending
        case .bookingConfirmed: return .bookingConfirmed
        case .readyToTravel: return .readyToTravel
        case .inTrip: return .inTrip
        case .completed: return .completed
        case .cancelled: return .cancelled
        }
    }

    private func symbol(_ key: String) -> String {
        switch key {
        case "documents": return "doc.text"
        case "receipt", "payment", "refund", "finance_close": return "creditcard"
        case "ticket_purchase", "departure": return "airplane"
        case "availability": return "checkmark.magnifyingglass"
        case "unassigned": return "person.2"
        case "cancellation": return "xmark.circle"
        case "trip": return "suitcase.rolling"
        default: return "list.bullet"
        }
    }

    @MainActor private func reload() async {
        guard !lock.isLocked, let account = auth.user?.login else { return }
        let request = UUID()
        generation = request; loading = true
        defer { if generation == request { loading = false } }
        do {
            let result = try await APIClient.shared.bookings()
            guard !Task.isCancelled, generation == request, !lock.isLocked, auth.user?.login == account else { return }
            guard Set(result.map(\.id)).count == result.count, !result.contains(where: { $0.id.isEmpty }) else {
                throw APIError.invalidResponse
            }
            bookings = result
            clock = Date(); refreshedAt = clock
            if !openTasks.contains(where: { $0.task.key == taskKey }) { taskKey = "" }
            hasLoaded = true; error = nil
        } catch {
            guard !Task.isCancelled, generation == request, !lock.isLocked, auth.user?.login == account else { return }
            self.error = hasLoaded ? "Не удалось обновить. Показаны последние доступные данные." : error.localizedDescription
        }
    }

}

struct OperatorTaskEntry: Identifiable {
    let booking: BookingSummary
    let task: BookingOperationTask
    let deadline: Date?
    var id: String { String(booking.id.utf8.count) + ":" + booking.id + task.key }
    static func queue(_ bookings: [BookingSummary]) -> [OperatorTaskEntry] {
        var seen = Set<String>()
        let entries = bookings.flatMap { booking in
            (booking.operationTasks ?? []).map { OperatorTaskEntry(booking: booking, task: $0, deadline: UmrahPackageDraft.date($0.dueAt)) }
        }
        return entries.sorted { a, b in
            if a.task.priority != b.task.priority { return a.task.priority < b.task.priority }
            let left = a.deadline ?? .distantFuture
            let right = b.deadline ?? .distantFuture
            return left == right ? a.id < b.id : left < right
        }.filter { seen.insert($0.id).inserted }
    }

}
