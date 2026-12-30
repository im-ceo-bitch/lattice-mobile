import SwiftUI

@MainActor
final class BusinessNavigationStore: ObservableObject {
    @Published var groupWork = [UUID:GroupWorkSnapshot]()
    @Published var selections = DepartureSelections() {
        didSet {
            for id in Array(groupWork.keys) {
                guard let snapshot = groupWork[id] else { continue }
                let current = selections.party(for: id, login: snapshot.owner).members
                let previous = oldValue.party(for: id, login: snapshot.owner).members
                if current.isEmpty { groupWork.removeValue(forKey: id) }
                else if previous != current { groupWork[id]?.reconcile(current) }
            }
        }
    }
    @Published var selection: BusinessWorkspaceSection = .overview
    @Published var secondarySection: BusinessWorkspaceSection?
    @Published var bookingFilterRequest: String?
    @Published var unreadChatCount = 0
    @Published var openFlightCatalog = false
    @Published var openRequests = false
    @Published var configuratorRequest = 0
    var consumedConfiguratorRequest = 0
    // Ephemeral contact only; reset on close, session change and lock.
    var configuratorContact: PilgrimSummary?
    func showConfigurator() { showConfigurator(contact: nil) }
    func showConfigurator(contact: PilgrimSummary?) { secondarySection = nil; configuratorContact = contact; configuratorRequest += 1 }
    func showRequests() { openRequests = true; navigate(to: .bookings) }
    func openBookings(filter: String = "all") { bookingFilterRequest = filter; navigate(to: .bookings) }


    func navigate(to section: BusinessWorkspaceSection) {
        if BusinessWorkspaceSection.primary.contains(section) {
            secondarySection = nil
            selection = section
        } else {
            secondarySection = section
        }
    }
}

enum BusinessWorkspaceSection: String, Identifiable, CaseIterable, Hashable {
    case overview
    case account
    case bookings
    case clients
    case operations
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
        case .account: return "Компания"
        case .bookings: return "Туры"
        case .clients: return "Клиенты"
        case .operations: return "Операции"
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
        case .overview: return "house"
        case .account: return "building.2"
        case .bookings: return "suitcase.rolling"
        case .clients: return "person.2"
        case .operations: return "checklist"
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
        .overview, .bookings, .clients, .operations, .account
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
    @State private var activeContact: PilgrimSummary?

    var body: some View {
        routedWorkspace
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

    private var workspaceContent: some View {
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
                BusinessNativeConfiguratorView(owner: owner, contact: activeContact, onClose: closeConfigurator)
                    .id(navigation.consumedConfiguratorRequest)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(BusinessDesign.background.ignoresSafeArea())
                    .zIndex(1)
            }
        }
    }

    private var routedWorkspace: some View {
        workspaceContent
        .onChange(of: navigation.configuratorRequest, initial: true) { _, request in
            guard request > navigation.consumedConfiguratorRequest, !appLock.isLocked, auth.user != nil else { return }
            navigation.consumedConfiguratorRequest = request
            activeContact = navigation.configuratorContact
            navigation.configuratorContact = nil
            configuratorOpen = true
        }
        .onChange(of: appLock.isLocked) { _, locked in if locked { closeConfigurator(); navigation.secondarySection = nil; navigation.consumedConfiguratorRequest = navigation.configuratorRequest } }
        .onChange(of: auth.user?.login) { _, _ in navigation.selections = DepartureSelections(); closeConfigurator(); navigation.secondarySection = nil; navigation.consumedConfiguratorRequest = navigation.configuratorRequest }
        .onChange(of: navigation.secondarySection) { _, section in
            if section != nil { closeConfigurator() }
        }
        .sheet(item: Binding(
            get: { !appLock.isLocked && auth.state == .signedIn ? navigation.secondarySection : nil },
            set: { navigation.secondarySection = $0 }
        )) { section in
            BusinessSecondaryWorkspace(section: section)
        }
        .onChange(of: navigation.selection) { _, section in if configuratorOpen { closeConfigurator() } }
    }

    private func closeConfigurator() { configuratorOpen = false; activeContact = nil; navigation.configuratorContact = nil }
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
                                                              openingAnywhere: false, openingAxisRatio: 1.65),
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
                Text("Закрыть")
                    .font(.headline)
                    .padding(.horizontal, 22).frame(minHeight: 48)
                    .background(BusinessDesign.secondarySurface, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
            .accessibilityLabel("Закрыть быстрое меню")
        }
        .environmentObject(sidebar)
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
                .tabItem { Label("Обзор", systemImage: "house") }
            NavigationStack { BookingsView().businessQuickAccessRoot(.bookings) }
                .tag(BusinessWorkspaceSection.bookings)
                .tabItem { Label("Туры", systemImage: "suitcase.rolling") }
            NavigationStack { ClientArchiveView(archiveOnly: false, rootWorkspace: true).businessQuickAccessRoot(.clients) }
                .tag(BusinessWorkspaceSection.clients)
                .tabItem { Label("Клиенты", systemImage: "person.2") }
                .badge(navigation.unreadChatCount)
            NavigationStack { BusinessOperatorOperationsView().businessQuickAccessRoot(.operations) }
                .tag(BusinessWorkspaceSection.operations)
                .tabItem { Label("Операции", systemImage: "checklist") }
            NavigationStack { BusinessAccountHome().businessQuickAccessRoot(.account) }
                .tag(BusinessWorkspaceSection.account)
                .tabItem { Label("Компания", systemImage: "building.2") }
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
            .toolbar { ToolbarItem(placement: .principal) { BusinessBrandLogo(width: 150, foreground: BusinessDesign.ink).frame(height: 36) } }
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
        case .clients: ClientArchiveView(archiveOnly: false, rootWorkspace: true)
        case .operations: BusinessOperatorOperationsView()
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
            Button("Туры") { navigation.navigate(to: .bookings) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Клиенты") { navigation.navigate(to: .clients) }.keyboardShortcut("3", modifiers: .command)
            Button("Операции") { navigation.navigate(to: .operations) }.keyboardShortcut("4", modifiers: .command)
            Button("Компания") { navigation.navigate(to: .account) }.keyboardShortcut("5", modifiers: .command)

            Divider()

            Button("Архив клиентов") { navigation.navigate(to: .archive) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Новое уведомление") { navigation.navigate(to: .notifications) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }
}

/// Working legacy modules are secondary pages, not extra permanent tabs.
private struct BusinessSecondaryWorkspace: View {
    let section: BusinessWorkspaceSection
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var sidebar = BusinessSidebarStore()

    var body: some View {
        BusinessAdaptivePaneHost {
            NavigationStack {
                if !appLock.isLocked && auth.state == .signedIn { destination }
                else { BusinessDesign.background.ignoresSafeArea() }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if section != .chats && section != .flights {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .businessGlass(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Закрыть")
                        Spacer()
                        Text(section.title).font(.headline).lineLimit(1)
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }
                    .padding(.horizontal, BusinessDesign.Space.page)
                    .padding(.vertical, 6)
                    .background(BusinessDesign.background)
                }
            }
        }
        .environmentObject(sidebar)
        .environment(\.businessSecondaryPage, section == .chats || section == .flights)
        .environment(\.businessUsesPersistentSidebar, true)
        .environment(\.businessQuickAccessAvailable, false)
        .foregroundStyle(BusinessDesign.ink)
        .background(BusinessDesign.background.ignoresSafeArea())
    }

    @ViewBuilder private var destination: some View {
        switch section {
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
        case .overview: BusinessOverviewHome()
        case .bookings: BookingsView()
        case .clients: ClientArchiveView(archiveOnly: false, rootWorkspace: true)
        case .operations: BusinessOperatorOperationsView()
        case .account: BusinessAccountHome()
        }
    }
}
