import Foundation
import SwiftUI
import UIKit

@MainActor
final class OverviewStore: ObservableObject {
    @Published var bookings: [BookingSummary] = []
    @Published var unreadChats = 0
    @Published var newRequests: Int?
    @Published var ignavUsage: IgnavUsageSnapshot?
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
        async let usageTask = APIClient.shared.ignavUsage()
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
        let newUsage = try? await usageTask
        guard !Task.isCancelled, refreshGeneration == generation else { return }
        if let newUsage { ignavUsage = newUsage }
        else { failed.append("Ignav") }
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
                NavigationLink { UmrahBuilderView(owner: auth.user?.login ?? "", embedded: true) } label: {
                    Label("Черновики и ручное оформление", systemImage: "tray.full").frame(maxWidth: .infinity)
                }.buttonStyle(BusinessActionStyle(primary: false))
            }.padding(16).frame(maxWidth: 980).frame(maxWidth: .infinity)
        }
        .background(BusinessDesign.background.ignoresSafeArea())
        .navigationTitle("iUmrah Business").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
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
                if auth.user?.role.lowercased() == "superadmin" { kelvinBriefing }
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
                Button { navigation.showRequests() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bubble.left.and.bubble.right").font(.title2).frame(width: 44, height: 44).background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: 15))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Заявки на расчёт").font(.headline)
                            Text(store.newRequests.map { "Новых: \($0) · открыть список" } ?? "Входящие запросы на расчёт").font(.caption).foregroundStyle(BusinessDesign.muted)
                        }
                        Spacer(); Image(systemName: "chevron.right").foregroundStyle(BusinessDesign.muted)
                    }.foregroundStyle(BusinessDesign.ink).padding(BusinessDesign.Space.md).businessCard()
                }.buttonStyle(.plain)
                BusinessPageHeading(title: "Требуют внимания", subtitle: store.hasLoadedBookings ? "Операционные задачи" : "Данные бронирований ещё не загружены")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: layout.supportsDenseDashboard ? 4 : 2), spacing: 10) {
                    Button { navigation.showRequests() } label: { StatCard(title: "НОВЫЕ ЗАЯВКИ", value: store.newRequests ?? 0, subtitle: "на расчёт", available: store.newRequests != nil) }.buttonStyle(.plain)
                    Button { navigation.openBookings(filter: "payment") } label: { StatCard(title: "ОПЛАТА", value: payment, subtitle: "ожидают", available: store.hasLoadedBookings) }.buttonStyle(.plain)
                    Button { navigation.navigate(to: .chats) } label: { StatCard(title: "ЧАТЫ", value: store.unreadChats, subtitle: "непрочитанных", available: store.hasLoadedChats) }.buttonStyle(.plain)
                    Button { navigation.openBookings(filter: "all") } label: { StatCard(title: "АКТИВНЫЕ", value: active, subtitle: "поездки", available: store.hasLoadedBookings) }.buttonStyle(.plain)
                }

                Button { navigation.openBookings(filter: "availability") } label: { Label(store.hasLoadedBookings ? "Проверка наличия: \(checking)" : "Проверка наличия: —", systemImage: "magnifyingglass").frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(BusinessActionStyle(primary: false))
                VStack(alignment: .leading, spacing: 12) {
                    HStack { Text("Последние бронирования").font(.title2.bold()); Spacer(); if store.loading { ProgressView() } }
                    ForEach(store.bookings.prefix(5)) { booking in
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
                .padding(18).businessCard(radius: 28)
                DisclosureGroup("Служебные инструменты") {
                    Button { showPush = true } label: { Label("Диагностика push", systemImage: "bell.badge") }.buttonStyle(BusinessActionStyle(primary: false))
                    IgnavUsageCard(usage: store.ignavUsage, loading: store.loading)
                }.padding(16).businessCard(radius: 22)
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

    private var briefingText: String {
        let requests = store.newRequests.map { String($0) } ?? "нет данных"
        let unpaid = store.hasLoadedBookings ? String(payment) : "нет данных"
        let trips = store.hasLoadedBookings ? String(active) : "нет данных"
        let chats = store.hasLoadedChats ? String(store.unreadChats) : "нет данных"
        return "Заявки: \(requests) · Ожидают оплаты: \(unpaid) · Активные поездки: \(trips) · Непрочитанные чаты: \(chats)"
    }
    private var kelvinBriefing: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                BusinessKelvinPresence().environment(\.colorScheme, .dark).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text("kelvin.").font(.title2.weight(.semibold))
                    Text("Business Intelligence").font(.caption).foregroundStyle(.white.opacity(0.65))
                }; Spacer()
            }
            Text("Твоя бизнес-сводка.").font(.title2.weight(.semibold))
            Text(briefingText).font(.subheadline).foregroundStyle(.white.opacity(0.8))
            if let warning = store.refreshWarning { Text(warning).font(.caption).foregroundStyle(.white.opacity(0.7)) }
            Button {
                navigation.discussWithKelvin("Проанализируй текущую сводку iUmrah и предложи приоритеты. " + briefingText + (store.refreshWarning.map { " Источник: \($0)" } ?? ""))
            } label: {
                Label("Обсудить с Kelvin", systemImage: "arrow.up.right").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 12).foregroundStyle(.black).background(.white, in: Capsule())
            }.buttonStyle(.plain)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white).background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 32))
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

private struct IgnavUsageCard: View {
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
            Text(title).font(.caption2.bold()).tracking(1.5).foregroundStyle(.secondary)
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

    private var statusLabel: String {
        if let raw = booking.operationStatus, let status = TripStatus(rawValue: raw) { return status.title }
        return booking.status.shortLabel
    }

    private var displayName: String {
        let value = booking.clientName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty || value == "Паломник" ? "Имя не синхронизировано" : value
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(statusLabel)
                        .font(.caption2.bold())
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 27)
                        .background(BusinessDesign.secondarySurface, in: Capsule())
                    Spacer(minLength: 8)
                    Text(booking.totalUsd, format: .currency(code: "USD").precision(.fractionLength(0)))
                        .font(.title3.bold())
                        .monospacedDigit()
                }

                Text(displayName)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .lineLimit(1)

                if !booking.flightName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label(booking.flightName, systemImage: "airplane.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    if let bookingNumber = booking.bookingDisplayNumber, !bookingNumber.isEmpty {
                        Text("Бронь \(bookingNumber)")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(BusinessDesign.secondarySurface, in: Capsule())
                    }
                    if let pilgrimID = booking.pilgrimID, !pilgrimID.isEmpty {
                        HStack(spacing: 5) {
                            Text("Iumrah ID \(pilgrimID)")
                                .monospaced()
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(BusinessDesign.secondarySurface, in: Capsule())
                        .textSelection(.enabled)
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = pilgrimID
                            } label: {
                                Label("Копировать Iumrah ID", systemImage: "doc.on.doc")
                            }
                        }
                    }

                    Label("\(booking.originCode) → \(booking.outboundDestination)", systemImage: "airplane")
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Label("\(booking.travelerCount)", systemImage: "person.2.fill")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 22)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(BusinessDesign.tertiarySurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(BusinessDesign.line, lineWidth: 1))
    }
}
