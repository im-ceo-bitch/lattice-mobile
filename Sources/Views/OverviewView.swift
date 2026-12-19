import Foundation
import SwiftUI
import UIKit
import CryptoKit

@MainActor
final class OverviewStore: ObservableObject {
    @Published var bookings: [BookingSummary] = []
    @Published var unreadChats = 0
    @Published var newRequests: Int?
    @Published var loading = false
    @Published private(set) var events: [BusinessSecurityLoginEvent] = []
    @Published private(set) var eventsUnavailable = false
    @Published private(set) var loadingEvents = false
    private var eventGeneration = UUID()
    var recentSecurityEvent: BusinessSecurityLoginEvent? { events.first { !$0.isCurrent } }
    @Published var refreshWarning: String?
    @Published var hasLoadedBookings = false
    @Published var hasLoadedChats = false
    private var refreshGeneration = UUID()

    func reloadSecurityEvents() async {
        let request = UUID()
        eventGeneration = request
        loadingEvents = true
        defer { if eventGeneration == request { loadingEvents = false } }
        let response = try? await APIClient.shared.businessSecurityEvents(limit: 8)
        guard !Task.isCancelled, eventGeneration == request else { return }
        guard let response, response.ok else { eventsUnavailable = true; return }
        eventsUnavailable = false
        events = response.events
    }

    func reload() async {
        let generation = UUID()
        refreshGeneration = generation
        loading = true
        defer { if refreshGeneration == generation { loading = false } }
        async let bookingsTask = APIClient.shared.bookings()
        async let chatsTask = APIClient.shared.businessChatThreads()
        async let requestsTask = APIClient.shared.conciergeRequests()
        var failed: [String] = []
        let newBookings = try? await bookingsTask
        guard !Task.isCancelled, refreshGeneration == generation else { return }
        if let newBookings { bookings = newBookings; hasLoadedBookings = true }
        else { failed.append("бронирования") }
        let newChats = try? await chatsTask
        guard !Task.isCancelled, refreshGeneration == generation else { return }
        if let newChats { unreadChats = newChats.filter(\.unreadForStaff).count; hasLoadedChats = true }
        else { failed.append("чаты") }
        let requests = try? await requestsTask
        guard !Task.isCancelled, refreshGeneration == generation else { return }
        if let requests { newRequests = requests.filter { $0.status == "CARE_REQUEST" }.count } else { failed.append("заявки") }
        refreshWarning = failed.isEmpty ? nil : "Не обновлено: " + failed.joined(separator: ", ") + ". Показаны последние доступные данные."
    }
}

struct BusinessOverviewHome: View {
    var body: some View {
        ScrollView { OverviewView() }
            .background(BusinessDesign.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
    }
}

struct OverviewView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.businessAdaptiveLayout) private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @StateObject private var store = OverviewStore()

    private func dismissalID(_ event: BusinessSecurityLoginEvent) -> String {
        let scope = [AppConfig.apiBaseURL.absoluteString, auth.user?.login ?? "", event.id].joined(separator: "\n")
        return SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    @AppStorage("iumrah.business.security.dismissedEvent") private var dismissedSecurityEvent = ""

    var checking: Int { store.bookings.filter { operationalStatus($0) == .availabilityCheck }.count }
    var payment: Int { store.bookings.filter { operationalStatus($0) == .paymentPending }.count }
    var active: Int { store.bookings.filter { [.bookingConfirmed, .readyToTravel, .inTrip].contains(operationalStatus($0)) }.count }

    private func operationalStatus(_ booking: BookingSummary) -> TripStatus {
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

    var body: some View {
        VStack(spacing: 0) {
            BusinessRootMasthead(section: .overview, notifications: AnyView(notificationLink), onRefresh: { Task { await store.reload(); await store.reloadSecurityEvents() } })
            VStack(alignment: .leading, spacing: 20) {
                if let warning = store.refreshWarning {
                    Text(warning).font(.footnote).foregroundStyle(.secondary)
                    Button("Повторить") { Task { await store.reload() } }.font(.subheadline.weight(.semibold))
                }
                businessSummary
                Button { navigation.showConfigurator() } label: {
                    Text("Новое бронирование")
                }.buttonStyle(BusinessActionStyle())
                if let event = store.recentSecurityEvent, dismissalID(event) != dismissedSecurityEvent {
                    securityBanner(event)
                }
                if let next = nextDeparture {
                    Text("Ближайший выезд").font(BusinessDesign.TypeStyle.section)
                    NavigationLink {
                        BookingDetailView(bookingID: next.id, initialSummary: next)
                    } label: { BookingRow(booking: next, showsChevron: true) }
                    .buttonStyle(.plain)
                }
                NavigationLink { BusinessOperatorCalendarView() } label: {
                    BusinessOperatorRow(title: "Календарь", subtitle: "Даты поездок и возвращений", symbol: "calendar", chevron: false)
                }.buttonStyle(.plain)
                attentionList
                Text("Последние бронирования").font(BusinessDesign.TypeStyle.section)
                if store.loading && !store.hasLoadedBookings {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if store.hasLoadedBookings && store.bookings.isEmpty {
                    ContentUnavailableView("Бронирований пока нет", systemImage: "suitcase.rolling")
                }
                ForEach(store.bookings.sorted { $0.createdAt > $1.createdAt }.prefix(4)) { booking in
                    NavigationLink {
                        BookingDetailView(bookingID: booking.id, initialSummary: booking)
                    } label: { BookingRow(booking: booking, showsChevron: true) }
                    .buttonStyle(.plain)
                }
                Button { navigation.openBookings(filter: "all") } label: { Text("Текущие бронирования") }
                    .buttonStyle(BusinessActionStyle(primary: false))
            }
            .padding(.horizontal, BusinessDesign.Space.page)
            .padding(.bottom, 24)
            .frame(maxWidth: 980)
        }
        .frame(maxWidth: .infinity)
        .onChange(of: store.unreadChats, initial: true) { _, count in if store.hasLoadedChats { navigation.unreadChatCount = count } }
        .onChange(of: store.hasLoadedChats) { _, loaded in if loaded { navigation.unreadChatCount = store.unreadChats } }
        .task(id: phase) {
            guard phase == .active else { return }
            await store.reload()
            await store.reloadSecurityEvents()
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessSecurityNewSession)) { _ in
            Task { await store.reloadSecurityEvents() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("iumrah.business.bookingOperationsChanged"))) { _ in
            Task { await store.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatChanged)) { _ in Task { await store.reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatRead)) { _ in Task { await store.reload() } }
        .refreshable {
            await store.reload()
            await store.reloadSecurityEvents()
        }
    }

    private var notificationLink: some View {
        NavigationLink { OperatorLoginEvents(store: store) } label: {
            Image(systemName: store.eventsUnavailable ? "bell.slash" : "bell")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(BusinessDesign.ink)
                .frame(width: 44, height: 44)
                .businessGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Уведомления о входах")
    }

    private var nextDeparture: BookingSummary? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        let today = Calendar.current.startOfDay(for: Date())
        return store.bookings.filter {
            let status = operationalStatus($0)
            guard [.bookingConfirmed, .readyToTravel].contains(status),
                  let departure = formatter.date(from: String($0.startDate.prefix(10))) else { return false }
            return departure >= today
        }.min { $0.startDate < $1.startDate }
    }

    private var businessSummary: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : (layout.supportsDenseDashboard ? 4 : 2)), spacing: 12) {
            Button { navigation.openBookings(filter: "all") } label: {
                metric("Открытые брони", value: store.hasLoadedBookings ? String(store.bookings.filter { !operationalStatus($0).isCompleted }.count) : "—")
            }.buttonStyle(.plain)
            Button { navigation.openBookings(filter: "active") } label: {
                metric("Активные поездки", value: store.hasLoadedBookings ? String(active) : "—")
            }.buttonStyle(.plain)
            Button { navigation.openBookings(filter: "payment") } label: {
                metric("Ожидают оплаты", value: store.hasLoadedBookings ? String(payment) : "—")
            }.buttonStyle(.plain)
            Button { navigation.showRequests() } label: {
                metric("Новые заявки", value: store.newRequests.map { String($0) } ?? "—")
            }.buttonStyle(.plain)
        }
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(value).font(.system(.largeTitle, weight: .semibold)).monospacedDigit()
                .foregroundStyle(BusinessDesign.ink)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
        .businessCard()
    }

    private var exceptions: [OperatorTaskEntry] {
        Array(OperatorTaskEntry.queue(store.bookings).prefix(3))
    }

    private var attentionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Требуют внимания").font(BusinessDesign.TypeStyle.section).padding(.bottom, 8)
            ForEach(exceptions) { entry in
                NavigationLink {
                    BookingDetailView(bookingID: entry.booking.id, initialSummary: entry.booking,
                                      openingSection: OperatorTaskRoute.section(entry.task.key))
                } label: {
                    BusinessOperatorRow(title: entry.task.title,
                                        subtitle: entry.booking.bookingDisplayNumber ?? String(entry.booking.id.suffix(8)),
                                        symbol: "exclamationmark.circle", symbolColor: .orange)
                }.buttonStyle(.plain)
                BusinessInlineDivider()
            }
            if store.bookings.contains(where: { !operationalStatus($0).isCompleted && $0.operationTasks == nil }) {
                Text("По части бронирований задачи недоступны.").font(.footnote).foregroundStyle(.secondary)
            }
            Button { navigation.openBookings(filter: "availability") } label: {
                BusinessOperatorRow(title: "Проверить наличие",
                                    subtitle: store.hasLoadedBookings ? "\(checking) бронирований" : "Данные недоступны",
                                    symbol: "checkmark.magnifyingglass", symbolColor: .orange)
            }.buttonStyle(.plain)
            BusinessInlineDivider()
            Button { navigation.navigate(to: .chats) } label: {
                BusinessOperatorRow(title: "Сообщения",
                                    subtitle: store.hasLoadedChats ? "\(store.unreadChats) непрочитанных" : "Данные недоступны",
                                    symbol: "bubble.left.and.bubble.right")
            }.buttonStyle(.plain)
            BusinessInlineDivider()
            Button { navigation.navigate(to: .operations) } label: {
                BusinessOperatorRow(title: "Все операции", subtitle: "Задачи по бронированиям", symbol: "checklist")
            }.buttonStyle(.plain)
        }
    }

    private func securityBanner(_ event: BusinessSecurityLoginEvent) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(BusinessDesign.ink)
            VStack(alignment: .leading, spacing: 5) {
                Text("Новый вход").font(.headline)
                Text(event.deviceName.isEmpty ? event.deviceModel : event.deviceName)
                    .font(.subheadline).foregroundStyle(.secondary)
                NavigationLink {
                    BusinessSessionsView()
                } label: {
                    Text("Проверить устройства").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(BusinessDesign.ink)
            }
            Spacer(minLength: 0)
            Button {
                dismissedSecurityEvent = dismissalID(event)
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть уведомление о входе")
        }
        .padding(16)
        .businessCard(radius: 22)
    }
}

private struct OperatorLoginEvents: View {
    @ObservedObject var store: OverviewStore
    var body: some View {
        List {
            if store.eventsUnavailable {
                Text("Не удалось обновить входы. Сохранённые сведения могут устареть.")
                Button("Повторить") { Task { await store.reloadSecurityEvents() } }
            } else if store.loadingEvents {
                ProgressView()
            } else if store.events.isEmpty {
                Text("Входов пока нет")
            }
            ForEach(store.events) { event in
                NavigationLink { BusinessSessionsView() } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.deviceName.isEmpty ? event.deviceModel : event.deviceName).font(.headline)
                        if event.isCurrent { Text("Это устройство").font(.subheadline) }
                        if let date = UmrahPackageDraft.date(event.createdAt) {
                            Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        } else { Text(event.createdAt).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Входы в аккаунт")
        .businessNavigationSurface()
        .task { await store.reloadSecurityEvents() }
        .refreshable { await store.reloadSecurityEvents() }
    }
}

struct IgnavUsageCard: View {
    let usage: IgnavUsageSnapshot?
    let loading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "airplane.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(BusinessDesign.accent)
                    .frame(width: 48, height: 48)
                    .background(BusinessDesign.softOrange, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("IGNAV API").font(.caption2.bold()).tracking(1.5).foregroundStyle(.secondary)
                    Text("Бюджет поисковых запросов").font(.headline)
                }
                Spacer()
                if loading && usage == nil { ProgressView() }
            }

            if let usage {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(usage.remainingRequests)")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("осталось в \(usage.period)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(usage.successfulRequests) / \(usage.monthlyBudget)")
                            .font(.headline.monospacedDigit())
                        Text("успешных запросов")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ProgressView(value: min(1, max(0, usage.usedFraction)))
                    .tint(usage.usedFraction >= 0.85 ? Color.red : BusinessDesign.accent)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                    Text(usage.trackingNote)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if let last = usage.lastSuccessAt, !last.isEmpty {
                    Text("Последний успешный запрос: \(last.replacingOccurrences(of: "T", with: " ").prefix(16)) UTC")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            } else if !loading {
                Text("Статистика Ignav временно недоступна.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .businessCard(radius: 30)
    }
}

private struct StatCard: View {
    let title: String; let value: Int; let subtitle: String; var attention = false; var available = true
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 10)
            Text(available ? String(value) : "—").font(BusinessDesign.TypeStyle.hero).monospacedDigit().foregroundStyle(attention ? BusinessDesign.accent : BusinessDesign.ink)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
        .background(attention ? BusinessDesign.softOrange : BusinessDesign.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(BusinessDesign.line))
    }
}

struct BookingRow: View {
    let booking: BookingSummary
    var showsChevron = false
    var showsTask = false

    private var statusLabel: String {
        if let raw = booking.operationStatus, let status = TripStatus(rawValue: raw) { return status.title }
        return booking.status.shortLabel
    }

    private var displayName: String {
        let value = booking.clientName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty || value == "Паломник" ? "Имя не синхронизировано" : value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(statusLabel).font(.caption.weight(.semibold)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                Text(displayName).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if showsChevron { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(booking.originCode).font(.title2.bold())
                Image(systemName: "airplane").foregroundStyle(.secondary)
                Text(booking.outboundDestination).font(.title2.bold())
                Spacer(minLength: 4)
                Label(String(booking.travelerCount), systemImage: "person.2").font(.caption)
            }.foregroundStyle(BusinessDesign.ink)
            if !booking.flightName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(booking.flightName).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("\(booking.startDate) — \(booking.endDate)").font(.caption).foregroundStyle(.secondary)
            if showsTask, let task = booking.operationTasks?.min(by: { $0.priority < $1.priority }) {
                Label(task.title, systemImage: task.priority == 0 ? "exclamationmark.circle" : "clock")
                    .font(.caption.weight(.semibold)).foregroundStyle(task.priority == 0 ? Color.orange : BusinessDesign.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text(booking.totalUsd, format: .currency(code: "USD")).font(.title2.bold()).monospacedDigit()
            if let number = booking.bookingDisplayNumber, !number.isEmpty {
                Text("Бронь \(number)").font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let id = booking.pilgrimID, !id.isEmpty {
                Label("Iumrah ID \(id)", systemImage: "doc.on.doc").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contextMenu { Button { UIPasteboard.general.string = id } label: { Label("Копировать Iumrah ID", systemImage: "doc.on.doc") } }
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).businessCard(radius: 28)
    }
}
