import Foundation
import SwiftUI
import UIKit

@MainActor
final class OverviewStore: ObservableObject {
    @Published var bookings: [BookingSummary] = []
    @Published var unreadChats = 0
    @Published var newRequests: Int?
    @Published var loading = false
    @Published var recentSecurityEvent: BusinessSecurityLoginEvent?
    @Published var refreshWarning: String?
    @Published var hasLoadedBookings = false
    @Published var hasLoadedChats = false
    private var refreshGeneration = UUID()

    func reloadSecurityEvents() async {
        guard let response = try? await APIClient.shared.businessSecurityEvents(limit: 8) else { return }
        recentSecurityEvent = response.events.first(where: { !$0.isCurrent })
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
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @State private var configuring = false
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                OverviewView()
            }.padding(16).frame(maxWidth: 980).frame(maxWidth: .infinity)
        }
        .background(BusinessDesign.background.ignoresSafeArea())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { BusinessSidebarButton() }
            ToolbarItem(placement: .principal) { BusinessBrandLogo(width: 150, foreground: .white).frame(height: 36) }
        }
        .onChange(of: navigation.configuratorRequest, initial: true) { _, _ in openIfRequested() }
        .onChange(of: navigation.selection) { _, section in if section != .overview { configuring = false } else { openIfRequested() } }
        .onChange(of: appLock.isLocked) { _, locked in if locked { configuring = false; navigation.consumedConfiguratorRequest = navigation.configuratorRequest } }
        .onChange(of: auth.user?.login) { _, _ in configuring = false; navigation.consumedConfiguratorRequest = navigation.configuratorRequest }
        .sheet(isPresented: $configuring) {
            NavigationStack {
                BusinessNativeConfiguratorView(owner: auth.user?.login ?? "")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { configuring = false } } }
            }
        }
    }
    private func openIfRequested() {
        guard !appLock.isLocked, navigation.selection == .overview, navigation.configuratorRequest > navigation.consumedConfiguratorRequest else { return }
        navigation.consumedConfiguratorRequest = navigation.configuratorRequest; configuring = true
    }
}

struct OverviewView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.businessAdaptiveLayout) private var layout
    @StateObject private var store = OverviewStore()
    @State private var showUmrahBuilder = false
    @State private var showPush = false
    @State private var showConcierge = false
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
        VStack(spacing: 16) {
                BusinessPageHeading(title: "Обзор", subtitle: "Центр управления iumrah")
                HStack {
                    Button { Task { await store.reload(); await store.reloadSecurityEvents() } } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    Spacer()
                    Menu {
                        Button("Диагностика уведомлений") { showPush = true }
                        Button("Выйти", role: .destructive) { Task { await auth.logout() } }
                    } label: { Image(systemName: "ellipsis.circle") }
                }.font(.subheadline).foregroundStyle(BusinessDesign.ink)
                businessSummary
                Button { navigation.showConfigurator() } label: {
                    Label("Создать поездку", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                }.buttonStyle(BusinessActionStyle(primary: true))
                if let warning = store.refreshWarning {
                    Label(warning, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let event = store.recentSecurityEvent, event.id != dismissedSecurityEvent {
                    securityBanner(event)
                }
                Text("Требуют внимания").font(BusinessDesign.TypeStyle.section).frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: layout.supportsDenseDashboard ? 4 : 2), spacing: 10) {
                    Button { navigation.showRequests() } label: { StatCard(title: "Новые заявки", value: store.newRequests ?? 0, subtitle: "на расчёт", available: store.newRequests != nil) }.buttonStyle(.plain)
                    Button { navigation.openBookings(filter: "payment") } label: { StatCard(title: "Ожидают оплаты", value: payment, subtitle: "ожидают", available: store.hasLoadedBookings) }.buttonStyle(.plain)
                    Button { navigation.navigate(to: .chats) } label: { StatCard(title: "Сообщения", value: store.unreadChats, subtitle: "непрочитанных", available: store.hasLoadedChats) }.buttonStyle(.plain)
                    Button { navigation.openBookings(filter: "availability") } label: { StatCard(title: "Проверка наличия", value: checking, subtitle: "бронирования", available: store.hasLoadedBookings) }.buttonStyle(.plain)
                }


                VStack(alignment: .leading, spacing: 12) {
                    HStack { Text("Последние бронирования").font(.title2.bold()); Spacer(); if store.loading { ProgressView() } }
                    ForEach(store.bookings.sorted { $0.createdAt > $1.createdAt }.prefix(5)) { booking in
                        NavigationLink {
                            BookingDetailView(bookingID: booking.id)
                        } label: {
                            BookingRow(booking: booking, showsChevron: false)
                        }
                        .buttonStyle(.plain)
                    }
                    Button { navigation.openBookings() } label: { Label("Все бронирования", systemImage: "arrow.right") }.buttonStyle(BusinessActionStyle(primary: false))
                    if store.hasLoadedBookings && store.bookings.isEmpty && !store.loading { Text("Бронирований пока нет.").foregroundStyle(.secondary).padding(.vertical, 30).frame(maxWidth: .infinity) }
                }

            }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showPush) { NavigationStack { BusinessPushDiagnosticsView() } }
        .onChange(of: store.unreadChats, initial: true) { _, count in if store.hasLoadedChats { navigation.unreadChatCount = count } }
        .onChange(of: store.hasLoadedChats) { _, loaded in if loaded { navigation.unreadChatCount = store.unreadChats } }
        .task {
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

    private var businessSummary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Объём бронирований · без отменённых").font(.subheadline).foregroundStyle(.white.opacity(0.75))
            if store.hasLoadedBookings {
                Text(store.bookings.filter { operationalStatus($0) != .cancelled }.reduce(0.0) { $0 + $1.totalUsd }, format: .currency(code: "USD"))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
            } else { Text("—").font(.largeTitle.bold()) }
            Divider().overlay(.white.opacity(0.2))
            HStack(spacing: 20) {
                Button { navigation.openBookings(filter: "all") } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Бронирования").font(.caption).foregroundStyle(.white.opacity(0.75))
                        Text(store.hasLoadedBookings ? String(store.bookings.count) : "—").font(.title2.bold())
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
                Button { navigation.openBookings(filter: "active") } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Активные поездки").font(.caption).foregroundStyle(.white.opacity(0.75))
                        Text(store.hasLoadedBookings ? String(active) : "—").font(.title2.bold())
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white).background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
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
                dismissedSecurityEvent = event.id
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
