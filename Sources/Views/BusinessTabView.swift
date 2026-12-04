import SwiftUI

@MainActor
final class BusinessNavigationStore: ObservableObject {
    @Published var selection: BusinessWorkspaceSection = .overview
    @Published var bookingFilterRequest: String?
    @Published var unreadChatCount = 0
    @Published var openFlightCatalog = false
    @Published var openRequests = false
    @Published var configuratorRequest = 0
    var consumedConfiguratorRequest = 0
    func showConfigurator() { configuratorRequest += 1 }
    func showRequests() { openRequests = true; selection = .bookings }
    func openBookings(filter: String = "all") { bookingFilterRequest = filter; selection = .bookings }


    func navigate(to section: BusinessWorkspaceSection) {
        selection = section
    }
}

enum BusinessWorkspaceSection: String, Identifiable, CaseIterable, Hashable {
    case overview
    case account
    case bookings
    case chats
    case flights
    case intelligence
    case profile
    case security
    case sessions
    case employees
    case archive
    case payments
    case ziyarats
    case notifications
    case esimCenter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .account: return "Аккаунт"
        case .bookings: return "Поездки"
        case .chats: return "Сообщения"
        case .flights: return "Каталоги"
        case .intelligence: return "Аналитика"
        case .profile: return "Мой профиль"
        case .security: return "Безопасность"
        case .sessions: return "Устройства и сеансы"
        case .employees: return "Сотрудники"
        case .archive: return "Архив клиентов"
        case .payments: return "Платежи"
        case .ziyarats: return "Зияраты"
        case .notifications: return "Создать уведомление"
        case .esimCenter: return "eSIM Center"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .account: return "person.crop.circle"
        case .bookings: return "suitcase.rolling.fill"
        case .chats: return "message.fill"
        case .flights: return "square.stack"
        case .intelligence: return "chart.xyaxis.line"
        case .profile: return "person.crop.circle"
        case .security: return "lock.shield.fill"
        case .sessions: return "lock.shield"
        case .employees: return "person.2"
        case .archive: return "archivebox"
        case .payments: return "creditcard.and.123"
        case .ziyarats: return "map.fill"
        case .notifications: return "bell.badge.fill"
        case .esimCenter: return "simcard.2.fill"
        }
    }

    static let primary: [BusinessWorkspaceSection] = [
        .overview, .bookings, .chats, .flights, .account
    ]

    static let administration: [BusinessWorkspaceSection] = [
        .intelligence, .profile, .security, .sessions, .employees, .archive, .payments, .notifications
    ]
}

/// Adaptive application shell.
/// - Compact width: preserves the established iPhone bottom-tab + drawer UI.
/// - iPad regular/wide: persistent product sidebar.
/// - Mac Catalyst: desktop sidebar at every supported window size.
struct BusinessTabView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.businessAdaptiveLayout) private var layout
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @State private var configuratorOpen = false

    var body: some View {
        ZStack {
            Group {
            if layout.usesWorkspaceNavigation {
                BusinessWorkspaceView()
            } else {
                BusinessCompactTabView()
            }
            }
            .opacity(configuratorOpen ? 0 : 1)
            .allowsHitTesting(!configuratorOpen)
            .accessibilityHidden(configuratorOpen)
            if configuratorOpen, let owner = auth.user?.login {
                BusinessNativeConfiguratorView(owner: owner, onClose: { configuratorOpen = false })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(BusinessDesign.background.ignoresSafeArea())
                    .zIndex(1)
            }
        }
        .onChange(of: navigation.configuratorRequest, initial: true) { _, request in
            guard request > navigation.consumedConfiguratorRequest, !appLock.isLocked, auth.user != nil else { return }
            navigation.consumedConfiguratorRequest = request
            configuratorOpen = true
        }
        .onChange(of: appLock.isLocked) { _, locked in if locked { configuratorOpen = false; navigation.consumedConfiguratorRequest = navigation.configuratorRequest } }
        .onChange(of: auth.user?.login) { _, _ in configuratorOpen = false; navigation.consumedConfiguratorRequest = navigation.configuratorRequest }
        .onChange(of: navigation.selection) { _, section in if configuratorOpen { configuratorOpen = false } }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessFlightPriceOpen)) { _ in
            navigation.openFlightCatalog = true; navigation.navigate(to: .flights)
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessOfferOpen)) { _ in navigation.navigate(to: .bookings) }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingOpen)) { _ in
            navigation.navigate(to: .bookings)
        }
        .task(id: auth.user?.login) { await updateUnreadChats() }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatChanged)) { _ in Task { await updateUnreadChats() } }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatRead)) { _ in Task { await updateUnreadChats() } }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessChatOpen)) { _ in
            navigation.navigate(to: .chats)
        }
        .onAppear {
            if BusinessNotificationRoute.pendingBooking != nil || BusinessNotificationRoute.pendingOffer != nil { navigation.navigate(to: .bookings) }
            else if BusinessNotificationRoute.pendingChat != nil { navigation.navigate(to: .chats) }
            else if UserDefaults.standard.string(forKey: "iumrah.price.pendingFlightKey") != nil {
                navigation.openFlightCatalog = true; navigation.navigate(to: .flights)
            }
        }
    }
    private func updateUnreadChats() async {
        let login = auth.user?.login
        guard login != nil, let threads = try? await APIClient.shared.businessChatThreads(), !Task.isCancelled, login == auth.user?.login else { return }
        navigation.unreadChatCount = threads.filter(\.unreadForStaff).count
    }
}

private struct BusinessCompactTabView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var sidebar = BusinessSidebarStore()
    @State private var pendingAction: BusinessQuickAccessAction?

    private var canOpen: Bool {
        !appLock.isLocked && scenePhase == .active && sidebar.quickAccessRoots.contains(navigation.selection)
    }

    var body: some View {
        NavigationOverlay(isPresented: $sidebar.isOpen,
                          configuration: OverlayConfiguration(edgeSwipeEnabled: canOpen,
                                                              openingAnywhere: true, openingAxisRatio: 1.65),
                          onClosed: finishAction) {
            tabs
        } menu: {
            BusinessQuickAccessMenu { action in
                guard canOpen else { return }
                pendingAction = action
                sidebar.isOpen = false
            }
        } closedControls: {
            // TabView owns its actual native bar. Do not overlay an imitation.
            EmptyView()
        } openControls: {
            Button { sidebar.isOpen = false } label: {
                Label("Закрыть", systemImage: "xmark")
                    .font(.headline)
                    .padding(.horizontal, 22).frame(minHeight: 48)
                    .businessGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
            .accessibilityLabel("Закрыть быстрое меню")
        }
        .environmentObject(sidebar)
        .tint(BusinessDesign.ink)
        .background(BusinessDesign.background.ignoresSafeArea())
        .onAppear {
            if !BusinessWorkspaceSection.primary.contains(navigation.selection) { navigation.selection = .account }
        }
        .onChange(of: navigation.selection) { _, value in
            cancelMenu()
            if !BusinessWorkspaceSection.primary.contains(value) { navigation.selection = .account }
        }
        .onChange(of: appLock.isLocked) { _, locked in if locked { cancelMenu() } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { cancelMenu() } }
        .onChange(of: auth.user?.login) { _, _ in cancelMenu() }
        .onChange(of: canOpen) { _, available in if !available { cancelMenu() } }
    }

    private var tabs: some View {
        TabView(selection: $navigation.selection) {
            NavigationStack { BusinessOverviewHome().businessQuickAccessRoot(.overview) }
                .tag(BusinessWorkspaceSection.overview)
                .tabItem { Label("Обзор", systemImage: "square.grid.2x2.fill") }
            NavigationStack { BookingsView().businessQuickAccessRoot(.bookings) }
                .tag(BusinessWorkspaceSection.bookings)
                .tabItem { Label("Поездки", systemImage: "suitcase.rolling.fill") }
            NavigationStack { ChatsView().businessQuickAccessRoot(.chats) }
                .tag(BusinessWorkspaceSection.chats)
                .tabItem { Label("Сообщения", systemImage: "message.fill") }
                .badge(navigation.unreadChatCount)
            NavigationStack { BusinessCatalogsView().businessQuickAccessRoot(.flights) }
                .tag(BusinessWorkspaceSection.flights)
                .tabItem { Label("Каталоги", systemImage: "square.stack") }
            NavigationStack { BusinessAccountHome().businessQuickAccessRoot(.account) }
                .tag(BusinessWorkspaceSection.account)
                .tabItem { Label("Аккаунт", systemImage: "person.crop.circle") }
        }
        // Keep the existing account/detail navigation behaviour. The new
        // toolbar menu control is gated separately by root visibility.
        .environment(\.businessUsesPersistentSidebar, true)
        .environment(\.businessQuickAccessAvailable, true)
    }

    private func cancelMenu() {
        pendingAction = nil
        sidebar.isOpen = false
    }

    private func finishAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        guard canOpen, auth.user != nil else { return }
        action.perform(using: navigation)
    }
}

private struct BusinessWorkspaceView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @StateObject private var compatibilitySidebarStore = BusinessSidebarStore()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List {
                Section {
                    ForEach(BusinessWorkspaceSection.primary) { section in
                        workspaceRow(section)
                    }
                }

                Section("Управление") {
                    ForEach(BusinessWorkspaceSection.administration.filter { $0 != .intelligence || auth.user?.role.lowercased() == "superadmin" }) { section in
                        workspaceRow(section)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        Task { await auth.logout() }
                    } label: {
                        Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .principal) { BusinessBrandLogo(width: 150, foreground: .white).frame(height: 36) } }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 300)
        } detail: {
            BusinessAdaptivePaneHost {
                NavigationStack { workspaceDestination(navigation.selection) }
                    .id(navigation.selection)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .environmentObject(compatibilitySidebarStore)
        .environment(\.businessUsesPersistentSidebar, true)
        .tint(BusinessDesign.ink)
        .background(BusinessDesign.background.ignoresSafeArea())
    }

    @ViewBuilder
    private func workspaceRow(_ section: BusinessWorkspaceSection) -> some View {
        Button {
            navigation.navigate(to: section)
        } label: {
            Label(section.title, systemImage: section.systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(navigation.selection == section ? .semibold : .regular)
        .foregroundStyle(navigation.selection == section ? BusinessDesign.ink : .primary)
        .listRowBackground(
            navigation.selection == section
                ? BusinessDesign.secondarySurface
                : Color.clear
        )
        .accessibilityAddTraits(navigation.selection == section ? .isSelected : [])
    }

    @ViewBuilder
    private func workspaceDestination(_ section: BusinessWorkspaceSection) -> some View {
        switch section {
        case .overview: BusinessOverviewHome()
        case .account: BusinessAccountHome()
        case .bookings: BookingsView()
        case .chats: ChatsView()
        case .flights: BusinessCatalogsView()
        case .intelligence: IntelligenceView()
        case .profile: ProfileView()
        case .security: BusinessSecuritySettingsView()
        case .sessions: BusinessSessionsView()
        case .employees: EmployeesView()
        case .archive: ClientArchiveView()
        case .payments: PaymentsView()
        case .ziyarats: ZiyaratsView()
        case .notifications: NotificationsComposerView()
        case .esimCenter: ESIMCenterView()
        }
    }
}

struct BusinessNavigationCommands: Commands {
    @ObservedObject var navigation: BusinessNavigationStore

    var body: some Commands {
        CommandMenu("Navigate") {
            Button("Обзор") { navigation.navigate(to: .overview) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Бронирования") { navigation.navigate(to: .bookings) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Сообщения") { navigation.navigate(to: .chats) }.keyboardShortcut("3", modifiers: .command)
            Button("Каталоги") { navigation.navigate(to: .flights) }.keyboardShortcut("4", modifiers: .command)
            Button("Аккаунт") { navigation.navigate(to: .account) }.keyboardShortcut("5", modifiers: .command)

            Divider()

            Button("Архив клиентов") { navigation.navigate(to: .archive) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Новое уведомление") { navigation.navigate(to: .notifications) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }
}
