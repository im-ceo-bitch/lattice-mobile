import SwiftUI

private enum PersonalBusinessKey: EnvironmentKey {
    static let defaultValue: KeplerOrganizations? = nil
}
extension EnvironmentValues {
    var personalBusinessClient: KeplerOrganizations? {
        get { self[PersonalBusinessKey.self] }
        set { self[PersonalBusinessKey.self] = newValue }
    }
}

enum AgencyCompanyEntryAction: Equatable {
    case create, join, existing
    var title: String {
        switch self {
        case .create: return "Создать компанию"
        case .join: return "Подключиться к компании"
        case .existing: return "Мои компании"
        }
    }
}

@MainActor
struct PersonalOrganizationsView: View {
    typealias API = KeplerOrganizations
    let client: API
    var initialExpiry: Date? = nil
    var standalone = false
    var accountLabel = ""
    var onSignOut: (() -> Void)? = nil
    var onSessionRejected: (() -> Void)? = nil
    var initialAction: AgencyCompanyEntryAction? = nil
    var onPersonalAccount: (() -> Void)? = nil
    var personalIdentity: AgencyIdentityStore? = nil
    var onCloseWorkspace: (() -> Void)? = nil
    var onMembershipSelection: ((API.Organization?) -> Void)? = nil
    var onInitialRouteResolved: (() -> Void)? = nil
    @Environment(\.personalBusinessClient) private var current
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @EnvironmentObject private var setup: OperatorSetupStore
    @State private var expiry: Date?
    @State private var password = ""
    @State private var organizations = [API.Organization]()
    @State private var selected: API.Organization?
    @State private var members = [API.Member]()
    @State private var remote: API.Draft?
    @State private var pending: API.Creation?
    @State private var journalAvailable = false
    @State private var pendingDirectoryChecked = false
    @State private var name = ""
    @State private var slug = ""
    @State private var recipient = ""
    @State private var invitationDuties: Set<StaffDuty> = [.sales]
    @State private var token = ""
    @State private var issued: StaffInvitationContent?
    @State private var notice: String?
    @State private var job: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var loaded = false
    @State private var initialBootstrapped = false
    @State private var initialRouteResolved = false
    @State private var openingOrganization = false
    @State private var refreshing = false
    @State private var wasBackgrounded = false
    @State private var needsForegroundRefresh = false
    @State private var lastWorkspaceAttempt: TimeInterval?
    @State private var planningDirty = false
    @StateObject private var membershipCadence = AgencyPollingCadence(interval: 60, maximum: 300)
    private var routing: Bool {
        standalone && (!initialRouteResolved || openingOrganization)
    }
    private var mutationBusy: Bool { job != nil && (!refreshing || selected == nil) }
    @State private var creationStep = 0
    @State private var creatorRole: API.CreatorRole = .owner
    @State private var invitationPreview: API.InvitationPreview?
    @State private var workspaceLifetime = UUID()
    @State private var detailTab: Int?
    @State private var confirmLogout = false
    @State private var sidebarOpen = false
    @State private var sidebarPage: MorePage?
    @State private var categoryCounts: [String: Int] = [:]
    @State private var onboarding = API.Workspace()
    @State private var branding: API.WorkspaceRecord?
    @State private var brandEdit = API.Workspace()
    @State private var brandEditVersion: Int?
    @State private var morePage: MorePage?
    private enum MorePage: String, Identifiable, Hashable {
        case payables = "Расчёты с поставщиками", financeSettings = "Настройки кассы"
        case appearance = "Оформление", help = "Помощь", about = "О приложении"
        case partners = "Партнёры", departures = "Календарь и задачи"
        case company = "Организация", brand = "Фирменный стиль", verification = "Верификация", team = "Команда", finance = "Финансы", security = "Аккаунт и безопасность"
        var id: String { rawValue }
    }
    private let tabs = ["Главная","Пакеты","Брони","Клиенты","Управление"] + ["Касса", "Задачи"]
    private let tabIcons = ["house","square.stack","ticket","person.2","square.grid.2x2","banknote","calendar"]
    // These flags come from the immutable app bundle. Avoid reading JSON on
    // every render and every sidebar animation.
    private static let registryEnabled = API.agencySalesEnabled
    private static let scheduleEnabled = API.agencyManagementEnabled
    private func visibleTabs(_ org: API.Organization) -> [Int] {
        AgencyWorkspaceLayout.tabs(for: org, standalone: standalone, registryEnabled: Self.registryEnabled)
    }
    private var activeBrand: AgencyBrandPalette {
        AgencyBrandPalette(createdOrg != nil ? createdBrand?.accent : (selected == nil ? (showCreate && creationStep >= 3 ? onboarding.accent : nil) : branding?.payload?.accent))
    }
    @State private var checkedDomain: String?
    @State private var createdOrg: API.Organization?
    @State private var createdBrand: API.Workspace?
    @State private var activeCTA: String?
    @State private var workspaceSection = 0
    @State private var ownerDataReady = false
    @State private var planCounts: PlanCounts?
    @State private var workspaceNotice: String?
    private struct PlanCounts: Equatable {
        let products: Int
        let departures: Int
        let incomplete: Int
        let upcoming: [BusinessDeparturePlan]
    }
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var confirm: Change?
    @State private var discardConfirmation = false
    @State private var editProfile: ProfileEdit?
    @State private var planning: PlanningAccess?
    @State private var sales: PlanningAccess?
    private struct PlanningAccess: Identifiable {
        let org: API.Organization
        let expiresAt: Date
        var startsManagement = false
        var planSection: BusinessTourPlanningSection = .groups
        var createProduct = false
        var category: String? = nil
        var salesSection = 0
        let id = UUID()
    }
    private struct ProfileEdit: Identifiable {
        let org: API.Organization
        let draft: API.Draft?
        let id = UUID()
    }
    private enum Change {
        case transfer(API.Organization, OperatorSetup, Int)
        case member(API.Organization, API.Member, Set<StaffDuty>?)
        var question: String {
            switch self {
            case let .transfer(org, draft, version):
                return "Передать сохранённую анкету «\(draft.trimmedName)» без логотипа в «\(org.name)»? Версия на сервере · \(version). Локальная копия сохранится."
            case let .member(org, member, next):
                return "\(org.name) · \(member.label) · \(next.map(StaffDuty.label) ?? (member.member == nil ? "Отозвать приглашение" : "Отозвать доступ"))?"
            }
        }
    }
    private var sessionValid: Bool {
        current?.sessionID == client.sessionID && current?.uid == client.uid &&
        (standalone || (!lock.isLocked && auth.user?.login == client.workspaceLogin))
    }
    private var valid: Bool { sessionValid && phase == .active }
    private var readScopeCurrent: Bool { sessionValid && (standalone ? phase != .background : phase == .active) }

    // Authorization scope is not the same thing as a transient scene interruption.
    private func destinationScope(_ item: PlanningAccess) -> Bool {
        // Re-entering the same company must not revive a dismissed route.
        readScopeCurrent && standalone &&
            (planning?.id == item.id || sales?.id == item.id) &&
            selected?.id == item.org.id &&
            selected?.role == item.org.role && selected?.legal == item.org.legal &&
            selected?.isPendingOwner == item.org.isPendingOwner &&
            AgencyWorkspaceMembership.decision(current: item.org, incoming: selected) == .unchanged &&
            expiry == item.expiresAt && item.expiresAt > Date()
    }
    private var validName: Bool {
        AgencyIdentityPolicy.validCompany(name: name, slug: slug)
    }
    private var canCheckDomain: Bool {
        AgencyIdentityPolicy.validCompanyName(name) && AgencyIdentityPolicy.validDomainLabel(slug)
    }
    private var pageTitle: String {
        if routing { return "" }
        if createdOrg != nil { return "Компания создана" }
        if selected != nil { return morePage?.rawValue ?? rootTitle(workspaceSection) }
        if showCreate { return "Новая компания" }
        if showJoin { return "Приглашение" }
        return "Мои организации"
    }
    // Separate opaque View boundaries keep SwiftUI's type-checker from solving one
    // enormous nested generic expression. The same modifier order and state are retained.
    var body: some View {
        confirmationLayer.agencyBrand(activeBrand)
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var workspaceContent: some View {
        Group {
            if sessionValid && routing {
                BusinessWorkspaceLoadingView()
            } else if sessionValid, let org = selected, standalone, createdOrg == nil {
                workspaceTabs(org)
                    .id(org.id)
                    .overlay(alignment: .top) {
                        WorkspaceWelcome(active: workspaceRoot && workspaceSection == 0 && !sidebarOpen && valid)
                    }
            } else if standalone {
                NavigationStack {
                    contentScroll()
                        .navigationTitle(pageTitle).navigationBarTitleDisplayMode(.large)
                        .businessNavigationSurface()
                        .toolbar {
                            if let onCloseWorkspace {
                                ToolbarItem(placement: .cancellationAction) { Button("Закрыть", action: onCloseWorkspace) }
                            }
                        }
                }
            } else {
                contentScroll()
                    .navigationTitle(pageTitle).navigationBarTitleDisplayMode(.large)
                    .businessNavigationSurface()
            }
        }
    }

    private var workspaceRoot: Bool {
        morePage == nil && planning == nil && sales == nil &&
            issued == nil && detailTab == nil && editProfile == nil
    }

    private func workspaceTabs(_ org: API.Organization) -> some View {
        NavigationOverlay(isPresented: $sidebarOpen,
            configuration: OverlayConfiguration(edgeSwipeEnabled: workspaceRoot,
                openingAnywhere: false, openingAxisRatio: 1.6),
            onClosed: {
                if let page = sidebarPage { sidebarPage = nil; openMore(page, org: org) }
            }) {
            TabView(selection: $workspaceSection) {
                ForEach(visibleTabs(org), id: \.self) { index in
                    workspaceStack(org, tab: index)
                        .tabItem { Label(tabs[index], systemImage: tabIcons[index]) }
                        .tag(index)
                }
            }
            // Tab selection changes presentation only. Never fetch/reset workspace here.
        } menu: {
            sidebar(org)
        } closedControls: {
            EmptyView()
        } openControls: {
            Button { sidebarOpen = false } label: {
                Label("Закрыть", systemImage: "xmark").padding(14)
            }.buttonStyle(.borderedProminent).tint(activeBrand.tint).padding(.bottom, 20)
        }
    }

    private var navigationChrome: some View {
        workspaceContent.privacySensitive().background(BusinessDesign.background)
    }

    private func rootTitle(_ tab: Int) -> String {
        switch tab {
        case 1: return "Пакеты и выезды"
        case 2: return "Бронирования"
        default: return tabs[tab]
        }
    }

    // A multi-tab host retains inactive roots. Only the initiating tab may observe or
    // dismiss its route. A hidden stack must never consume another tab's navigation.
    private func route<T>(_ source: Binding<T>, at tab: Int, fallback: T) -> Binding<T> {
        Binding(get: { workspaceSection == tab ? source.wrappedValue : fallback },
                set: { next in if workspaceSection == tab { source.wrappedValue = next } })
    }

    private func workspaceStack(_ org: API.Organization, tab: Int) -> some View {
        NavigationStack {
            workspaceRootView(org, tab: tab)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { sidebarOpen.toggle() } label: { Image(systemName: "line.3.horizontal") }
                            .accessibilityLabel("Открыть меню")
                    }
                    if let onCloseWorkspace {
                        ToolbarItem(placement: .topBarTrailing) { Button("Закрыть", action: onCloseWorkspace) }
                    }
                }
                .navigationDestination(isPresented: route(planningPresented, at: tab, fallback: false)) {
                    if let item = planning { planningDestination(item) }
                }
                .navigationDestination(item: route(morePagePresented, at: tab, fallback: nil)) { page in
                    if sessionValid, let currentOrg = selected, currentOrg.id == org.id {
                        workspaceDestination(page, org: currentOrg)
                            .agencyBrand(activeBrand).toolbar(.hidden, for: .tabBar)
                    }
                }
        }
    }

    @ViewBuilder private func workspaceRootView(_ org: API.Organization, tab: Int) -> some View {
        if (tab == 2 || tab == 3), let expiry, expiry > Date(), org.canSell {
            commercialRoot(org, tab: tab, expiry: expiry)
        } else if (tab == AgencyWorkspaceLayout.cash || tab == AgencyWorkspaceLayout.calendar),
                  let expiry, expiry > Date() {
            specialistRoot(org, tab: tab, expiry: expiry)
        } else {
            contentScroll(tab: tab)
                .navigationTitle(rootTitle(tab)).navigationBarTitleDisplayMode(.large)
                .businessNavigationSurface()
        }
    }

    private func tabScope(_ org: API.Organization, expiry end: Date, tab: Int) -> Bool {
        standalone && readScopeCurrent && expiry == end && end > Date() && workspaceSection == tab &&
            AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged
    }

    @ViewBuilder private func specialistRoot(_ org: API.Organization, tab: Int, expiry end: Date) -> some View {
        let lifetime = workspaceLifetime
        let scope = {
            lifetime == workspaceLifetime && readScopeCurrent && expiry == end && end > Date() &&
                AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged
        }
        let detail: (Bool) -> Void = { pushed in
            guard lifetime == workspaceLifetime else { return }
            if pushed && scope() && workspaceSection == tab { detailTab = tab }
            else if !pushed && detailTab == tab { detailTab = nil }
        }
        // Visibility pauses background reads without revoking the organization
        // lease. A return to the tab keeps the query and the last good snapshot.
        let visible = workspaceSection == tab && morePage == nil && sales == nil && planning == nil
        if tab == AgencyWorkspaceLayout.cash, org.canCollect, org.showsFinance, !org.isPendingOwner {
            AgencyFinanceView(client: client, org: org, valid: scope, tabVisible: visible, onDetailChange: detail)
        } else if tab == AgencyWorkspaceLayout.calendar, org.seesDepartureWork {
            AgencyDepartureCalendar(client: client, org: org, valid: scope, tabVisible: visible, onDetailChange: detail)
        }
    }

    private func registryAction(_ org: API.Organization, tab: Int, expiry: Date) -> (() -> Void)? {
        guard standalone, Self.registryEnabled, org.canSell || org.registryOnly,
              AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal) else { return nil }
        return {
            guard valid, tabScope(org, expiry: expiry, tab: tab), workspaceRoot else { return }
            sales = PlanningAccess(org: org, expiresAt: expiry, salesSection: tab)
        }
    }

    @ViewBuilder private func commercialRoot(_ org: API.Organization, tab: Int, expiry: Date) -> some View {
        // Returning to the same company must not revive tasks from the last visit.
        let lifetime = workspaceLifetime
        let scope = { lifetime == workspaceLifetime && tabScope(org, expiry: expiry, tab: tab) }
        let denied: @MainActor () async -> Void = {
            guard scope() else { return }
            await verifyMembership(force: true)
        }
        let detail: (Bool) -> Void = { pushed in
            guard lifetime == workspaceLifetime else { return }
            if pushed && scope() { detailTab = tab }
            else if !pushed && detailTab == tab { detailTab = nil }
        }
        let visible = workspaceSection == tab && sales == nil && morePage == nil && planning == nil
        let registry = registryAction(org, tab: tab, expiry: expiry)
        if tab == 2 {
            BusinessActiveSalesView(client: client, org: org, valid: scope, onAccessDenied: denied,
                embedded: true, onOpenRegistry: registry, onDetailChange: detail, tabVisible: visible)
        } else {
            ActiveSaleClientsView(client: client, org: org, valid: scope, onAccessDenied: denied,
                embedded: true, onOpenRegistry: registry, onDetailChange: detail, tabVisible: visible)
        }
    }

    private var sessionLifecycle: some View {
        navigationChrome
        .onChange(of: sessionValid) { _, value in if !value { reset() } }
        .onChange(of: phase) { _, next in
            if next == .background {
                wasBackgrounded = true
                if issued != nil { needsForegroundRefresh = true }
                password = ""; recipient = ""; token = ""; invitationPreview = nil; issued = nil; sidebarOpen = false
                if !standalone { reset() }
                else if job != nil {
                    // Reconcile an interrupted write once when foreground returns.
                    // A cancelled background read never wipes a confirmed snapshot.
                    // Also revalidate an interrupted pull-to-refresh, even
                    // if the last attempt was less than 30 seconds ago.
                    needsForegroundRefresh = true
                    generation = UUID()
                    job?.cancel()
                    job = nil
                    activeCTA = nil
                    refreshing = false; openingOrganization = false
                }
            } else if next == .active {
                let resume = wasBackgrounded
                wasBackgrounded = false
                bootstrapWorkspace()
                if resume { refreshOnForegroundIfNeeded() }
            }
        }
        .onDisappear { if !standalone { reset() } }
        .task { bootstrapWorkspace() }
        .task(id: phase) {
            guard standalone, phase == .active else { return }
            while !Task.isCancelled {
                await verifyMembership()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    private func bootstrapWorkspace() {
        guard standalone, valid else { return }
        if !initialBootstrapped, let initialExpiry, initialExpiry > Date(), expiry == nil {
            initialBootstrapped = true
            showCreate = initialAction == .create
            showJoin = initialAction == .join
            expiry = initialExpiry
        }
        guard !initialRouteResolved, job == nil, let expiry, expiry > Date() else { return }
        reload(force: false)
    }

    private func refreshOnForegroundIfNeeded() {
        guard standalone, valid, initialRouteResolved, job == nil, let expiry, expiry > Date(),
              issued == nil, !showCreate, !showJoin else { return }
        let age = ProcessInfo.processInfo.systemUptime - (lastWorkspaceAttempt ?? -Double.infinity)
        if needsForegroundRefresh || age >= 30 {
            let interrupted = needsForegroundRefresh
            needsForegroundRefresh = false
            if let org = selected, onMembershipSelection != nil {
                // The presentation host independently proves membership, even
                // when this view is covered by a sheet. Refresh projections only.
                run(refreshAfter: false, isRefresh: true) {
                    try await open(org, policy: interrupted ? .reload : .cached)
                }
            } else {
                reload(force: interrupted)
            }
        } else if planningDirty {
            refreshPlanningIfDirty()
        }
    }

    // Check only the directory, independently of tab selection. Most checks
    // should perform one read, publish nothing and leave every route intact.
    private func verifyMembership(force: Bool = false) async {
        if let org = selected, onMembershipSelection != nil {
            if force { AgencyMembershipAlert.post(sessionID: client.sessionID, organizationID: org.id) }
            return
        }
        guard valid, initialRouteResolved, job == nil,
              let expiry, expiry > Date(), !Task.isCancelled else { return }
        let watched = selected
        let age = ProcessInfo.processInfo.systemUptime - (lastWorkspaceAttempt ?? -Double.infinity)
        guard (force || age >= 30), membershipCadence.begin(force: force) else { return }
        let key = generation
        do {
            let directory = try await client.organizations(policy: .reload)
            guard !Task.isCancelled, generation == key, valid, selected?.id == watched?.id,
                  self.expiry == expiry, expiry > Date() else { return }
            membershipCadence.succeed()
            if organizations != directory { organizations = directory }
            guard let org = watched else { return }
            let latest = directory.first { $0.id == org.id }
            switch AgencyWorkspaceMembership.decision(current: org, incoming: latest) {
            case .unchanged: return
            case .removed:
                clearSelection()
                notice = "Доступ к компании больше не подтверждён."
                await client.invalidateOrganizationReads(org.id)
            case .changed:
                guard let latest else { return }
                clearSelection()
                openingOrganization = true
                run(refreshAfter: false, isRefresh: true) { try await open(latest) }
            }
        } catch {
            guard !Task.isCancelled, generation == key, valid, selected?.id == watched?.id,
                  !(error is CancellationError) else { return }
            switch error as? API.Fault {
            case .login:
                reset()
                (onSessionRejected ?? onSignOut)?()
            case .denied:
                clearSelection(); organizations = []; loaded = false
                notice = "Доступ к компании больше не подтверждён."
                if let watched { await client.invalidateOrganizationReads(watched.id) }
            default:
                // An unreachable server is not proof of removal.
                membershipCadence.fail(accessLost: false)
            }
        }
    }

    private var profileSheetLayer: some View {
        sessionLifecycle
        .sheet(item: $editProfile) { item in
            AgencyCompanyDraftEditor(client: client, org: item.org, remote: item.draft,
                                     valid: { readScopeCurrent && editProfile?.id == item.id && selected?.id == item.org.id && selected?.role == item.org.role && (expiry ?? .distantPast) > Date() },
                                     onSaved: { if editProfile?.id == item.id { reload(force: false) } }).agencyBrand(activeBrand)
        }
    }

    private var planningPresented: Binding<Bool> {
        Binding(get: { planning != nil }, set: { presented in
            guard !presented, planning != nil else { return }
            planning = nil
            refreshPlanningIfDirty()
        })
    }

    private var morePagePresented: Binding<MorePage?> {
        Binding(get: { standalone ? morePage : nil }, set: { morePage = $0 })
    }

    private func planningDestination(_ item: PlanningAccess) -> some View {
        AgencyPlanningView(client: client, org: item.org, expiresAt: item.expiresAt, initialSection: item.planSection,
            initialCreate: item.createProduct, initialCategory: item.category, embedded: true,
            valid: { destinationScope(item) },
            onSnapshot: { products, departures in
                guard destinationScope(item) else { return }
                commitPlans(projectPlans(products, departures))
                planningDirty = false
            },
            onMutationStarted: { if destinationScope(item) { planningDirty = true } })
            .id(client.sessionID.uuidString + ":" + item.org.id).agencyBrand(activeBrand)
            .toolbar(.hidden, for: .tabBar)
    }

    private func pageCurrent(_ page: MorePage, _ org: API.Organization) -> Bool {
        standalone && readScopeCurrent && morePage == page && (expiry ?? .distantPast) > Date() &&
        AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged
    }

    @ViewBuilder private func workspaceDestination(_ page: MorePage, org: API.Organization) -> some View {
        switch page {
        case .security where standalone:
            if let personalIdentity, personalIdentity.session?.client.sessionID == client.sessionID {
                BusinessSessionsView(personal: personalIdentity, accountHeader: accountLabel)
            } else {
                ContentUnavailableView("Доступ к аккаунту закрыт", systemImage: "lock.shield")
            }
        case .partners where org.managesDepartureWork:
            AgencyPartnersView(client: client, org: org, valid: { pageCurrent(page, org) })
        case .departures where org.seesDepartureWork:
            AgencyDepartureCalendar(client: client, org: org, valid: { pageCurrent(page, org) })
        case .payables where org.role == .owner && org.showsFinance:
            PayablesView(client: client, org: org, valid: { pageCurrent(page, org) })
        case .financeSettings where org.role == .owner && org.showsFinance:
            AgencyFinanceView(client: client, org: org, valid: { pageCurrent(page, org) },
                startsInSettings: true, onMutation: { if pageCurrent(page, org) { reload(force: false) } })
        case .finance where org.showsFinance && !org.isPendingOwner:
            AgencyFinanceView(client: client, org: org, valid: { pageCurrent(page, org) },
                onMutation: { if pageCurrent(page, org) && org.managesTeam { reload(force: false) } })
        default:
            moreDestination(page, org: org)
        }
    }

    private var issuedInMorePage: Binding<Bool> {
        Binding(get: { issued != nil }, set: { if !$0 { finishInvitation() } })
    }

    @ViewBuilder private func moreDestination(_ page: MorePage, org: API.Organization) -> some View {
        switch page {
        case .help, .about, .appearance:
            ScrollView {
                moreContent(page, org: org)
                    .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .background(BusinessDesign.background)
            .navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.large)
            .businessNavigationSurface()
        default:
            managedDestination(page, org: org)
        }
    }

    private func managedDestination(_ page: MorePage, org: API.Organization) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let notice { Text(notice).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                moreContent(page, org: org)
            }.disabled(mutationBusy).padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .refreshable { reload(); await job?.value }
        .background(BusinessDesign.background)
        .navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar).businessNavigationSurface()
        .sheet(isPresented: issuedInMorePage) {
            if let issued { StaffInvitationSheet(invitation: issued) { finishInvitation() } }
        }
    }

    private var issuedAtRoot: Binding<Bool> {
        Binding(get: { standalone && issued != nil && morePage == nil },
                set: { if !$0 && morePage == nil { finishInvitation() } })
    }

    private var presentationLayer: some View {
        profileSheetLayer
        .sheet(isPresented: issuedAtRoot) {
            if let issued { StaffInvitationSheet(invitation: issued) { finishInvitation() } }
        }
        .sheet(item: $sales) { item in
            salesDestination(item)
        }
    }

    private func salesDestination(_ item: PlanningAccess) -> some View {
        AgencySalesView(client: client, org: item.org, expiresAt: item.expiresAt, openManagement: item.startsManagement, initialSection: item.salesSection,
            valid: { destinationScope(item) })
            .id(client.sessionID.uuidString + ":sales:" + item.org.id).agencyBrand(activeBrand)
    }

    private var leaseLayer: some View {
        presentationLayer
        .task(id: expiry) {
            guard let end = expiry else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                if !Task.isCancelled && expiry == end { reset() }
            } catch {}
        }
    }

    private var confirmationPresented: Binding<Bool> {
        Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
    }

    private var confirmationLayer: some View {
        leaseLayer
        .alert(confirm?.question ?? "", isPresented: confirmationPresented, presenting: confirm) { change in
            Button("Подтвердить") { apply(change) }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Отказаться от сохранённого запроса?", isPresented: $discardConfirmation, titleVisibility: .visible) {
            Button("Отказаться", role: .destructive) { if let pending { discard(pending) } }
        } message: {
            Text("Компания могла быть создана. Проверьте список организаций, прежде чем начинать ещё один запрос.")
        }
    }

    private func contentScroll(tab: Int? = nil) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if sessionValid {
                    if standalone, !accountLabel.isEmpty, selected == nil, !showCreate, !showJoin, createdOrg == nil {
                        HStack {
                            BusinessOperatorRow(title: accountLabel, subtitle: "Личный аккаунт", symbol: "person.crop.circle", chevron: false)
                            Spacer(minLength: 0)
                        }
                    }
                    if !standalone {
                        Text("Персональный доступ Kepler").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                    if let expiry, expiry > Date() {
                        if let issued, !standalone {
                            StaffInvitationActions(invitation: issued)
                            action("Готово") { finishInvitation() }
                        } else if let createdOrg {
                            creationSuccess(createdOrg)
                        } else if companyCreationInFlight {
                            creationProgress
                        } else if loaded && showJoin && selected == nil {
                            joinCompany
                        } else if let selected {
                            details(selected, tab: tab ?? workspaceSection)
                        } else if loaded && pending != nil && showCreate && activeCTA != "Создать компанию" {
                            pendingCreation
                        } else if loaded && showCreate && (!standalone || journalAvailable) {
                            creationWizard
                        } else {
                            directory
                        }
                        if selected == nil, !showCreate, !showJoin, createdOrg == nil, issued == nil {
                            if let onPersonalAccount {
                                Button("Личный аккаунт") { reset(); onPersonalAccount() }
                                    .buttonStyle(BusinessActionStyle(primary: false))
                            }
                            if let onSignOut {
                                Button("Выйти из личного аккаунта") { reset(); onSignOut() }
                                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            } else {
                                Button("Закрыть доступ на экране") { reset() }.frame(minHeight: 44)
                            }
                        }
                    } else {
                        if standalone {
                            ContentUnavailableView("Подтвердите доступ снова", systemImage: "lock.shield",
                                                   description: Text("В целях безопасности локальный доступ закрыт."))
                            if let onSignOut {
                                action("Вернуться ко входу") { reset(); onSignOut() }
                            }
                        } else {
                            Text("Подтвердите пароль личного аккаунта на основном устройстве. Доступ действует до 15 минут.").font(.subheadline)
                            SecureField("Пароль", text: $password).textContentType(.password).businessInputSurface()
                            action("Подтвердить") {
                                let secret = password
                                password = ""
                                run {
                                    let date = try await client.unlock(secret)
                                    try Task.checkCancellation()
                                    guard date > Date() else { throw API.Fault.denied }
                                    expiry = date
                                }
                            }.disabled(password.isEmpty)
                        }
                    }
                } else { ContentUnavailableView("Доступ закрыт", systemImage: "lock") }
            }.disabled(mutationBusy).padding(18).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.always)
        .refreshable {
            guard valid, let expiry, expiry > Date(), createdOrg == nil, issued == nil,
                  (!loaded || (!showCreate && !showJoin)) else { return }
            reload()
            // Native refresh control remains visible until the actual request completes.
            await job?.value
        }
    }

    @ViewBuilder private var directory: some View {
        if loaded {
            if organizations.isEmpty {
                Text("Создайте агентство или примите приглашение от владельца.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
            ForEach(organizations) { org in
                Button {
                    run(refreshAfter: false) { try await open(org) }
                } label: {
                    HStack(spacing: 4) {
                        BusinessOperatorRow(title: org.name, subtitle: org.roleTitle + " · " + (org.domainAddress ?? org.slug), symbol: "building.2")
                        if org.verification == .verified {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.blue)
                                .accessibilityLabel("iumrah Verified")
                        }
                    }.padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain)
            }
            if pending != nil {
                action("Продолжить создание") { showCreate = true; showJoin = false }
            } else if organizations.isEmpty && (!standalone || journalAvailable) {
                action("Создать компанию") { beginCreation() }
            } else if organizations.isEmpty {
                Text("Создание компании временно закрыто: не удалось проверить сохранённый запрос. Потяните вниз, чтобы обновить список.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if organizations.isEmpty && pending == nil {
                Button("Принять приглашение") { showJoin = true; showCreate = false; notice = nil }
                    .buttonStyle(BusinessActionStyle(primary: false))
            } else if organizations.count > 1 {
                Text("Существующие организации сохранены. Новые компании в этом аккаунте недоступны.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        } else if job != nil {
            VStack(alignment: .leading, spacing: 12) {
                RoundedRectangle(cornerRadius: 12).fill(BusinessDesign.secondarySurface).frame(width: 144, height: 20)
                RoundedRectangle(cornerRadius: 12).fill(BusinessDesign.secondarySurface).frame(height: 52)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
                .accessibilityLabel("Загружаем организации")
        } else {
            action("Обновить список") { reload() }
        }
    }

    private func beginCreation() {
        guard organizations.isEmpty else { return }
        showCreate = true; showJoin = false; creationStep = 0
        name = ""; slug = ""; onboarding = API.Workspace(); creatorRole = .owner; checkedDomain = nil; notice = nil
    }

    private let stepTitles = ["Ваша роль", "Компания", "Адрес компании", "Фирменный стиль"]
    @ViewBuilder private var creationWizard: some View {
        Text("Шаг \(creationStep+1) из \(stepTitles.count)").font(.footnote.weight(.semibold)).foregroundStyle(BusinessDesign.muted)
        ProgressView(value: Double(creationStep+1), total: Double(stepTitles.count)).tint(activeBrand.tint)
        Text(stepTitles[creationStep]).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        switch creationStep {
        case 0:
            BusinessOrbit(diameter: 144, paletteMode: .platform).frame(maxWidth: .infinity).accessibilityHidden(true)
            ForEach(API.CreatorRole.allCases, id: \.self) { choice in
                Button { creatorRole = choice } label: {
                    HStack {
                        BusinessOperatorRow(title: choice == .owner ? "Владелец" : "Менеджер",
                            subtitle: choice == .owner ? "Создаю свою компанию" : "Настраиваю компанию и приглашаю владельца",
                            symbol: choice == .owner ? "person.crop.circle.badge.checkmark" : "person.2", chevron: false)
                        Image(systemName: creatorRole == choice ? "checkmark.circle.fill" : "circle").foregroundStyle(activeBrand.tint)
                    }.padding(BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain).accessibilityAddTraits(creatorRole == choice ? .isSelected : [])
            }
            action("Продолжить") { creationStep = 1 }
        case 1:
            TextField("Название агентства", text: $name).businessInputSurface().textContentType(.organizationName)
                .accessibilityIdentifier("business.company.name")
            locationFields($onboarding)
            action("Продолжить") {
                if slug.isEmpty { slug = AgencyIdentityPolicy.normalizedDomainLabel(name) }
                creationStep = 2
            }.disabled(!AgencyIdentityPolicy.validCompanyName(name) || !onboarding.locationValid)
        case 2:
            TextField("safaritravel", text: $slug).autocorrectionDisabled().textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable).businessInputSurface().accessibilityIdentifier("business.company.slug")
                .onChange(of: slug) { _, value in
                    let normalized = AgencyIdentityPolicy.normalizedDomainLabel(value)
                    if normalized != value { slug = normalized }
                    checkedDomain = nil; notice = nil
                }
            domainRows(slug.isEmpty ? "safaritravel" : slug)
            Text("Адреса резервируются в Business; публичный сайт подключается отдельным релизом.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            action("Проверить и продолжить") { checkDomain() }.disabled(!canCheckDomain)
        default:
            AgencyLogoPicker(logo: $onboarding.logo).padding(BusinessDesign.Size.controlInset).businessCard()
            AgencyAccentFields(accent: $onboarding.accent)
            Text("Логотип и цвет можно добавить позже.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            action("Создать компанию") { finishCreation() }
                .disabled(!onboarding.valid || checkedDomain != slug || !canCheckDomain)
                .accessibilityIdentifier("business.company.confirm")
            Button("Пропустить оформление") {
                onboarding.logo = ""; onboarding.accent = "#101010"; finishCreation()
            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(checkedDomain != slug || !canCheckDomain || job != nil)
        }
        Button(creationStep == 0 ? "Все организации" : "Назад") {
            notice = nil
            if creationStep == 0 { showCreate = false } else { creationStep -= 1 }
        }.buttonStyle(BusinessActionStyle(primary: false))
    }
    private func finishCreation() {
        guard checkedDomain == slug, canCheckDomain, onboarding.valid else { return }
        activeCTA = "Создать компанию"
        create(API.Creation(name: name.trimmingCharacters(in: .whitespacesAndNewlines), slug: slug, requestID: UUID(),
            workspace: onboarding, creatorRole: creatorRole))
    }

    private func domainRows(_ label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(API.DomainRoot.allCases) { root in
                BusinessOperatorRow(title: root.address(label: label), subtitle: root == .uz ? "Узбекистан" : "Международный адрес", symbol: "globe", chevron: false)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func locationFields(_ value: Binding<API.Workspace>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Страна", text: value.country).businessInputSurface()
            TextField("Город", text: value.city).businessInputSurface()
            TextField("Валюта (UZS, USD, SAR…)", text: value.currency).textInputAutocapitalization(.characters)
                .autocorrectionDisabled().keyboardType(.asciiCapable).businessInputSurface()
                .onChange(of: value.wrappedValue.currency) { _, next in value.wrappedValue.currency = String(next.uppercased().filter { $0.isASCII && $0.isLetter }.prefix(3)) }
        }
    }
    private func contactFields(_ value: Binding<API.Workspace>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Рабочая почта", text: value.email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().businessInputSurface()
            TextField("Рабочий телефон", text: value.phone).keyboardType(.phonePad).businessInputSurface()
        }
    }
    private func checkDomain() {
        guard canCheckDomain else { return }
        let label = slug
        run(refreshAfter: false) {
            let available = try await client.domainAvailable(label: label)
            try Task.checkCancellation()
            guard valid, slug == label else { return }
            guard available else { notice = "Этот идентификатор уже занят. Выберите другой."; return }
            checkedDomain = label; creationStep = 3
        }
    }

    // Show Organic only while the real, journaled server creation request runs.
    // The same request ID and existing success/failure/cancellation flow are unchanged.
    private var companyCreationInFlight: Bool {
        job != nil && pending != nil &&
            (activeCTA == "Создать компанию" || activeCTA == "Повторить запрос")
    }

    private var creationProgress: some View {
        VStack(alignment: .leading, spacing: 16) {
            BusinessOrganic(diameter: 176)
                .frame(maxWidth: .infinity)
            Text("Создаём компанию").font(BusinessDesign.TypeStyle.hero)
                .accessibilityAddTraits(.isHeader)
            Text("Ожидаем подтверждение рабочего пространства от сервера.")
                .foregroundStyle(BusinessDesign.muted)
        }
        .accessibilityIdentifier("business.company.creation.progress")
    }

    @ViewBuilder private var pendingCreation: some View {
        if let pending {
            Text("Подтвердите создание").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            Text("Не удалось подтвердить результат запроса. Повторите именно его, чтобы не создать вторую компанию.")
                .foregroundStyle(BusinessDesign.muted)
            BusinessOperatorRow(title: pending.name, subtitle: pending.slug + ".iumrah.uz · .iumrah.app",
                                symbol: "building.2", chevron: false)
            action("Повторить запрос") { create(pending) }.disabled(!journalAvailable && standalone)
            Button("Проверить список организаций") { showCreate = false; reload() }
                .buttonStyle(BusinessActionStyle(primary: false))
            Button("Отказаться от сохранённого запроса") { discardConfirmation = true }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .disabled((!journalAvailable && standalone) || !pendingDirectoryChecked)
        }
    }

    @ViewBuilder private func creationSuccess(_ org: API.Organization) -> some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 64, weight: .light))
            .foregroundStyle(activeBrand.tint).frame(maxWidth: .infinity).accessibilityHidden(true)
        BusinessOperatorRow(title: org.name, subtitle: org.domainAddresses.joined(separator: " · "), symbol: "building.2", chevron: false)
        Text("Ваше рабочее пространство готово. Проверка организации доступна в разделе «Управление».")
            .foregroundStyle(BusinessDesign.muted)
        action("Открыть рабочее пространство") {
            run(refreshAfter: false) {
                try await open(org)
                createdOrg = nil; createdBrand = nil
            }
        }.accessibilityIdentifier("business.company.openWorkspace")
        Button("Все организации") { createdOrg = nil; createdBrand = nil; showCreate = false; clearSelection() }
            .buttonStyle(BusinessActionStyle(primary: false))
    }

    @ViewBuilder private var joinCompany: some View {
        Text("Подключитесь к компании").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        Text("Вставьте сообщение с приглашением или одноразовый код.").foregroundStyle(BusinessDesign.muted)
        TextField("Код приглашения", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
            .businessInputSurface().privacySensitive()
            .onChange(of: token) { _, input in
                invitationPreview = nil
                if let code = StaffInvitationContent.extractedCode(from: input), code != input {
                    token = code
                } else if input.utf8.count > 4096 {
                    token = ""
                }
            }
        if let preview = invitationPreview {
            BusinessOperatorRow(title: preview.name, subtitle: preview.roleTitle, symbol: "building.2", chevron: false)
                .padding(BusinessDesign.Size.controlInset).businessCard()
            if preview.currentRole == .owner {
                Text("Вы получите управление компанией и доступом команды. Сотрудник, создавший компанию, останется менеджером.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            action(preview.currentRole == .owner ? "Принять права владельца" : "Присоединиться") {
                let value = token
                run(refreshAfter: false) {
                    let joinedID = try await client.accept(value)
                    let confirmed = try await client.organizations()
                    try Task.checkCancellation()
                    guard valid, let joined = confirmed.first(where: { $0.id == joinedID && $0.id == preview.org }) else { throw API.Fault.unavailable }
                    organizations = confirmed; loaded = true; token = ""; invitationPreview = nil; showJoin = false
                    try await open(joined)
                }
            }
        } else {
            action("Проверить код") {
                let value = token
                run(refreshAfter: false) {
                    let preview = try await client.previewInvitation(value)
                    guard valid, token == value else { return }
                    invitationPreview = preview
                }
            }.disabled(!AgencyIdentityPolicy.validSecret(token))
        }
        Button("Все организации") { showJoin = false; token = ""; notice = nil }
            .buttonStyle(BusinessActionStyle(primary: false))
    }

    @ViewBuilder private var fields: some View {
        TextField("Название", text: $name).businessInputSurface()
        if selected?.workspaceReady != 1 {
            TextField("Идентификатор компании", text: $slug).autocorrectionDisabled().textInputAutocapitalization(.never).businessInputSurface()
        }
        Text("После настройки организации её идентификатор закреплён за обоими адресами.").font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    @ViewBuilder private func details(_ org: API.Organization, tab: Int) -> some View {
        if !standalone, tab == 4, let page = morePage {
            Button { morePage = nil; notice = nil } label: {
                Label("Управление", systemImage: "chevron.left").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            moreContent(page, org: org)
        } else {
            if tab == 4 {
                organizationCard(org)
            } else if tab == 0 {
                Button { openMore(.company, org: org) } label: {
                    HStack(spacing: 10) {
                        AgencyLogoView(encoded: branding?.payload?.logo ?? "", size: 36)
                        Text(org.name).font(.headline).foregroundStyle(BusinessDesign.ink)
                        Image(systemName: "chevron.forward").font(.caption.weight(.medium)).foregroundStyle(BusinessDesign.muted)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Профиль организации")
            }
            if let workspaceNotice { Text(workspaceNotice).font(.footnote).foregroundStyle(BusinessDesign.muted) }
            if !standalone {
                let choices = visibleTabs(org)
                BusinessHeaderPills(labels: choices.map { tabs[$0] }, selected: choices.firstIndex(of: tab) ?? 0) { index in
                    guard choices.indices.contains(index) else { return }
                    workspaceSection = choices[index]
                    morePage = nil
                }
            }
            switch tab {
            case 0: workspaceOverview(org)
            case 1: packages(org)
            case 2: commercial(org, clients: false)
            case 3: commercial(org, clients: true)
            default: moreMenu(org)
            }
            if !standalone {
                Button("Все организации") { clearSelection() }.buttonStyle(BusinessActionStyle(primary: false))
            }
        }
    }
    @ViewBuilder private func workspaceOverview(_ org: API.Organization) -> some View {
        if standalone, org.managesTeam, ownerDataReady {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                if org.isPendingOwner {
                    quickCard("Пригласить владельца", symbol: "person.crop.circle.badge.plus", detail: "Код для владельца") {
                        openMore(.team, org: org)
                    }
                } else {
                    quickCard("Пригласить сотрудника", symbol: "person.badge.plus", detail: "Выбрать обязанности") {
                        openMore(.team, org: org)
                    }
                }
                quickCard("Настройки компании", symbol: "building.2", detail: "Профиль и адреса") { openMore(.company, org: org) }
            }
        }
        if standalone, org.canSell {
            workspaceLink("Активные продажи", subtitle: "Новая продажа, клиенты и документы", symbol: "ticket") {
                workspaceSection = 2
            }
        }
        if standalone && org.showsFinance && !org.isPendingOwner {
            workspaceLink("Касса", subtitle: org.canCollect ? "Приём оплаты и журнал операций" : "Мои оплаты и заявки",
                          symbol: "banknote") { openMore(.finance, org: org) }
        }
        if standalone && org.managesDepartureWork {
            workspaceLink("Партнёры и договоры", subtitle: "Поставщики, тарифы и заказы", symbol: "building.2.crop.circle") {
                openMore(.partners, org: org)
            }
        }
        if standalone && !org.canBook && !org.canSell && !org.managesTeam && !org.seesDepartureWork && !org.showsFinance {
            if org.registryOnly && Self.registryEnabled {
                workspaceLink("Сводка бронирований", subtitle: "Просмотр без изменений", symbol: "ticket") { workspaceSection = 2 }
            } else {
                workspaceLink("Аккаунт и безопасность", subtitle: "Мои устройства и сеансы", symbol: "lock.shield") {
                    openMore(.security, org: org)
                }
                Text("Доступ к задачам и операциям назначает владелец компании.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
        }
        if let planCounts {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                workspaceMetric("Пакеты", planCounts.products, symbol: "square.stack")
                workspaceMetric("Выезды", planCounts.departures, symbol: "airplane.departure")
            }
        } else if standalone && org.canBook {
            BusinessOperatorRow(title: "Планирование", subtitle: "Показатели пока недоступны", symbol: "chart.bar", chevron: false)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }
        if org.canAdminister && org.verification != .verified {
            workspaceLink("Верификация компании", subtitle: org.verification?.title ?? "Статус неизвестен", symbol: "checkmark.shield") {
                openMore(.verification, org: org)
            }
        }
        if org.canAdminister && org.workspaceReady != 1 {
            workspaceLink("Настроить организацию", subtitle: "Логотип, цвет и оба адреса", symbol: "paintpalette") { openMore(.brand, org: org) }
        }
        if standalone, org.canBook, let expiry {
            action("Создать пакет") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products, createProduct: true) }
        }
        if let counts = planCounts {
            Text("Ближайшие выезды").font(BusinessDesign.TypeStyle.section)
            if counts.upcoming.isEmpty {
                Text("Запланированных выездов пока нет.").font(.subheadline).foregroundStyle(BusinessDesign.muted)
            } else {
                ForEach(counts.upcoming) { departure in
                    BusinessOperatorRow(title: departure.displayName.isEmpty ? "Выезд" : departure.displayName,
                        subtitle: BusinessPlanningRules.dateText(departure.startDate) + " — " + BusinessPlanningRules.dateText(departure.endDate),
                        symbol: "calendar", symbolColor: activeBrand.tint, chevron: false)
                        .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }
            }
            if counts.incomplete > 0 {
                workspaceLink("Требуется подготовка", subtitle: "Незаполненных планов: " + String(counts.incomplete), symbol: "checklist") {
                    workspaceSection = 1
                }
            }
        }
        if standalone && org.seesDepartureWork {
            workspaceLink("Календарь и задачи", subtitle: org.managesDepartureWork ? "Группы, бюджет и ответственные" : "Мои назначения по выездам", symbol: "calendar") {
                openMore(.departures, org: org)
            }
        }
        if standalone, Self.scheduleEnabled, org.canSell, let expiry {
            workspaceLink("Календарь, задачи и история", subtitle: "Управление поездками", symbol: "calendar") {
                sales = PlanningAccess(org: org, expiresAt: expiry, startsManagement: true)
            }
        }
    }
    @ViewBuilder private func packages(_ org: API.Organization) -> some View {
        if standalone, org.canBook, let expiry {
            action("Создать пакет") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products, createProduct: true) }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(BusinessPackageCategory.values, id: \.self) { category in
                    quickCard(BusinessPackageCategory.title(category), symbol: BusinessPackageCategory.symbol(category),
                        detail: planCounts == nil ? "Пакеты" : "\(categoryCounts[category, default: 0]) пакетов") {
                        planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products, category: category)
                    }
                }
            }
            workspaceLink("Все пакеты", subtitle: "Продукты и программа поездки", symbol: "square.stack") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products) }
            workspaceLink("Групповые выезды", subtitle: "Даты, группы и ресурсы", symbol: "person.3") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .groups) }
            workspaceLink("Архив", subtitle: "Архивированные планы", symbol: "archivebox") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .archive) }
        } else { Text("Для этой роли редактирование планов недоступно.").foregroundStyle(BusinessDesign.muted) }
    }
    @ViewBuilder private func commercial(_ org: API.Organization, clients: Bool) -> some View {
        // The sales team sees its list directly. A registry-only membership keeps
        // the separate agency route without receiving access to any personal sales.
        if let expiry, let registry = registryAction(org, tab: clients ? 3 : 2, expiry: expiry) {
            workspaceLink(clients ? "CRM агентства" : "Реестр броней", subtitle: "Записи вашей организации",
                          symbol: clients ? "person.2" : "ticket", perform: registry)
        } else {
            ContentUnavailableView(clients ? "Клиенты по назначению" : "Доступ к продажам ограничен",
                systemImage: clients ? "person.2" : "ticket",
                description: Text("Ваша роль в компании — " + org.roleTitle + ". Уточните права доступа у владельца."))
            if standalone && org.seesDepartureWork {
                workspaceLink("Календарь и задачи", subtitle: "Мои назначения по выездам", symbol: "calendar") {
                    openMore(.departures, org: org)
                }
            }
            if standalone && org.showsFinance && !org.isPendingOwner {
                workspaceLink("Касса", subtitle: "Оплаты и журнал операций", symbol: "banknote") {
                    openMore(.finance, org: org)
                }
            }
        }
    }
    private func workspaceLink(_ title: String, subtitle: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            BusinessOperatorRow(title: title, subtitle: subtitle, symbol: symbol, symbolColor: activeBrand.tint)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }.buttonStyle(.plain)
    }
    private func organizationCard(_ org: API.Organization) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                AgencyLogoView(encoded: branding?.payload?.logo ?? "", size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(org.name).font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
                    Text(org.roleTitle).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    if org.verification == .verified {
                        Label("iumrah Verified", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(activeBrand.tint)
                    }
                }
                Spacer(minLength: 0)
            }
            if standalone && organizations.count > 1 {
                BusinessInlineDivider()
                Button(action: leaveWorkspace) {
                    Label("Сменить организацию", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.tint(activeBrand.tint)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func managementSection<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text(title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: rows)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }
    }

    private func managementRow(_ title: String, _ symbol: String, subtitle: String? = nil,
                               first: Bool = false, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            if !first { BusinessInlineDivider().padding(.leading, 44) }
            Button(action: action) {
                if let subtitle, !subtitle.isEmpty {
                    BusinessOperatorRow(title: title, subtitle: subtitle, symbol: symbol, symbolColor: activeBrand.tint)
                } else {
                    HStack(spacing: 14) {
                        Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                            .foregroundStyle(activeBrand.tint).frame(width: 30).accessibilityHidden(true)
                        Text(title).font(.headline).foregroundStyle(BusinessDesign.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.forward").font(.subheadline.weight(.medium))
                            .foregroundStyle(BusinessDesign.muted).accessibilityHidden(true)
                    }
                    .padding(.vertical, 10).frame(minHeight: 58).contentShape(Rectangle())
                }
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private func moreMenu(_ org: API.Organization) -> some View {
        managementSection("Организация") {
            managementRow("Профиль компании", "building.2", subtitle: org.domainAddress, first: true) {
                openMore(.company, org: org)
            }
            if org.canAdminister {
                managementRow("Фирменный стиль", "paintpalette") { openMore(.brand, org: org) }
                managementRow("Верификация", "checkmark.shield", subtitle: org.verification?.title) {
                    openMore(.verification, org: org)
                }
            }
            if org.managesTeam {
                managementRow("Команда и полномочия", "person.2") { openMore(.team, org: org) }
            }
        }
        if standalone {
            operationalSections(org)
            personalSections(org)
        } else {
            workspaceLink("Аккаунт и безопасность", subtitle: "Сведения о доступе", symbol: "lock.shield") {
                openMore(.security, org: org)
            }
        }
    }

    @ViewBuilder private func operationalSections(_ org: API.Organization) -> some View {
        let canPlan = org.canBook && expiry != nil
        if canPlan || org.managesDepartureWork || org.seesDepartureWork {
            managementSection("Работа") {
                if canPlan, let expiry {
                    managementRow("Каталоги", "list.bullet.rectangle", subtitle: "Пакеты и ресурсы", first: true) {
                        planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products)
                    }
                }
                if org.managesDepartureWork {
                    managementRow("Партнёры и договоры", "building.2.crop.circle", first: !canPlan) {
                        openMore(.partners, org: org)
                    }
                }
                if org.seesDepartureWork {
                    managementRow("Календарь и задачи", "calendar",
                                  subtitle: org.managesDepartureWork ? "Выезды и настройки автоматизации" : "Мои назначения",
                                  first: !canPlan && !org.managesDepartureWork) {
                        openMore(.departures, org: org)
                    }
                }
            }
        }
        if org.showsFinance && !org.isPendingOwner {
            managementSection("Финансы") {
                managementRow("Касса", "banknote",
                              subtitle: org.role == .owner ? "Сводка, платежи и журнал операций" : "Платежи и журнал операций",
                              first: true) { openMore(.finance, org: org) }
                if org.role == .owner {
                    managementRow("Расчёты с поставщиками", "doc.text") { openMore(.payables, org: org) }
                    managementRow("Настройки кассы", "slider.horizontal.3") { openMore(.financeSettings, org: org) }
                }
            }
        }
    }

    @ViewBuilder private func personalSections(_ org: API.Organization) -> some View {
        managementSection("Личный аккаунт") {
            managementRow("Аккаунт и безопасность", "lock.shield", subtitle: accountLabel, first: true) {
                openMore(.security, org: org)
            }
            managementRow("Оформление", "circle.lefthalf.filled") { openMore(.appearance, org: org) }
            WorkspaceSystemSettings()
        }
        managementSection("Приложение") {
            managementRow("Помощь", "questionmark.circle", first: true) { openMore(.help, org: org) }
            managementRow("О приложении", "info.circle") { openMore(.about, org: org) }
        }
        if let onSignOut {
            Button("Выйти из аккаунта", role: .destructive) { confirmLogout = true }
                .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                .confirmationDialog("Выйти из аккаунта на этом устройстве?", isPresented: $confirmLogout, titleVisibility: .visible) {
                    Button("Выйти", role: .destructive) { reset(); onSignOut() }
                    Button("Отмена", role: .cancel) {}
                }
        }
    }
    private func openMore(_ page: MorePage, org: API.Organization) {
        guard valid, AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged else { return }
        // Keep one instance per specialty instead of stacking a second copy
        // from a home shortcut on top of an already loaded tab.
        if page == .finance, visibleTabs(org).contains(AgencyWorkspaceLayout.cash) {
            workspaceSection = AgencyWorkspaceLayout.cash
            return
        }
        if page == .departures, visibleTabs(org).contains(AgencyWorkspaceLayout.calendar) {
            workspaceSection = AgencyWorkspaceLayout.calendar
            return
        }
        if page == .team { recipient = ""; invitationDuties = [.sales] }
        if page == .brand {
            brandEditVersion = branding?.version
            brandEdit = branding?.payload ?? API.Workspace()
            if let profile = remote?.payload {
                if brandEdit.country.isEmpty { brandEdit.country = profile.country }
                if let currency = profile.currency, !currency.isEmpty { brandEdit.currency = currency }
                if brandEdit.email.isEmpty { brandEdit.email = profile.email ?? "" }
                if brandEdit.phone.isEmpty { brandEdit.phone = profile.phone ?? "" }
            }
        }
        if !standalone { workspaceSection = 4 }; morePage = page
    }
    @ViewBuilder private func moreContent(_ page: MorePage, org: API.Organization) -> some View {
        switch page {
        case .company: companySettings(org)
        case .brand:
            if org.canAdminister, let record = branding {
                if record.payload == nil { Text("Заполните профиль организации и закрепите оба адреса.").foregroundStyle(BusinessDesign.muted) }
                AgencyLogoPicker(logo: $brandEdit.logo)
                AgencyAccentFields(accent: $brandEdit.accent)
                locationFields($brandEdit)
                contactFields($brandEdit)
                if brandEditVersion != record.version {
                    Text("Данные изменились на сервере. Загрузите актуальный профиль перед сохранением.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                    Button("Загрузить актуальный профиль") { openMore(.brand, org: org) }.buttonStyle(BusinessActionStyle(primary: false))
                }
                action("Сохранить фирменный стиль") {
                    guard let expected = brandEditVersion, expected == record.version else { return }
                    let value = brandEdit
                    run {
                        try await client.saveWorkspace(value, to: org, version: expected)
                        let confirmed = try await client.workspace(org)
                        try Task.checkCancellation()
                        guard valid, confirmed.version > record.version, let saved = confirmed.payload else { throw API.Fault.unavailable }
                        branding = confirmed; brandEdit = saved; brandEditVersion = confirmed.version
                        notice = "Фирменный стиль сохранён."
                    }
                }.disabled(!brandEdit.valid || brandEditVersion != record.version || !AgencyIdentityPolicy.validDomainLabel(org.slug))
            } else if let brand = branding?.payload {
                AgencyLogoView(encoded: brand.logo, size: 112)
                LabeledContent("Акцентный цвет", value: brand.accent)
                Text("Фирменный стиль настраивает владелец или администратор компании.").foregroundStyle(BusinessDesign.muted)
            } else { Text("Настройки не получены. Потяните вниз для обновления.").foregroundStyle(BusinessDesign.muted) }
        case .verification:
            Label(org.verification?.title ?? "Статус неизвестен", systemImage: "checkmark.shield")
                .font(.headline).foregroundStyle(org.verification == .verified ? Color.blue : BusinessDesign.ink)
            Text("Для проверки нужны актуальные сведения организации. Заполните анкету и проверьте контактные данные.")
                .foregroundStyle(BusinessDesign.muted)
            if org.role == .owner && ownerDataReady {
                workspaceLink("Анкета организации", subtitle: "Проверить сведения", symbol: "list.bullet.rectangle") { editProfile = ProfileEdit(org: org, draft: remote) }
            }
        case .team:
            if org.managesTeam && ownerDataReady { team(org) }
            else { Text("Команда не подтверждена. Потяните вниз для обновления.").foregroundStyle(BusinessDesign.muted) }
        case .finance, .payables, .financeSettings, .partners, .departures:
            ContentUnavailableView("Доступ закрыт", systemImage: "lock.shield")
        case .security:
            BusinessOperatorRow(title: accountLabel.isEmpty ? "Business-аккаунт" : accountLabel,
                                subtitle: org.roleTitle, symbol: "person.crop.circle", chevron: false)
            if let expiry { LabeledContent("Доступ до", value: expiry.formatted()) }
        case .appearance: WorkspaceAppearancePicker()
        case .help: WorkspaceHelp()
        case .about: WorkspaceAbout()
        }
    }
    @ViewBuilder private func companySettings(_ org: API.Organization) -> some View {
        domainRows(org.slug)
        Text(org.workspaceReady == 1 ? "Оба адреса закреплены в Business. Публичный сайт подключается отдельно." : "Завершите настройку фирменного стиля, чтобы подтвердить оба адреса.").font(.footnote).foregroundStyle(BusinessDesign.muted)
        if org.canAdminister {
            DisclosureGroup("Изменить данные") {
                fields
                action("Сохранить") { run { try await client.edit(org, name: name, slug: slug) } }
                    .disabled(!validName || (org.name == name && org.slug == slug))
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        if org.role == .owner && ownerDataReady {
            workspaceLink("Анкета организации", subtitle: remote == nil ? "Заполнить" : "Сохранённые данные", symbol: "list.bullet.rectangle") {
                editProfile = ProfileEdit(org: org, draft: remote)
            }
            if !standalone, auth.user?.role.lowercased() == "superadmin", setup.saved.versionID != nil, setup.problem == nil, setup.saved.issues.isEmpty {
                CompanyReview(draft: setup.saved)
                action("Перенести сохранённую анкету") { confirm = .transfer(org, setup.saved, remote?.version ?? 0) }
            }
        }
    }

    private func workspaceMetric(_ title: String, _ value: Int, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(BusinessDesign.muted)
            Text(String(value)).font(.title.bold()).monospacedDigit()
            Text(title).font(.subheadline).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }

    private var invitationEmail: String {
        recipient.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder private func team(_ org: API.Organization) -> some View {
        if org.isPendingOwner {
            Text("После передачи вы останетесь менеджером. Приглашённый владелец получит управление компанией и командой.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        } else {
            Text("Обязанности").font(BusinessDesign.TypeStyle.section)
            Text("Можно выбрать несколько. Сотрудник увидит все доступные действия в одном приложении.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            StaffDutyPicker(selection: $invitationDuties, mayAssignAdmin: org.role == .owner)
                .disabled(mutationBusy)
        }
        TextField(org.isPendingOwner ? "Почта владельца" : "Почта сотрудника (необязательно)", text: $recipient)
            .textContentType(.emailAddress).keyboardType(.emailAddress)
            .textInputAutocapitalization(.never).autocorrectionDisabled().businessInputSurface()
            .onChange(of: recipient) { _, email in
                if email.count > 254 { recipient = String(email.prefix(254)) }
            }
        Text(invitationEmail.isEmpty && !org.isPendingOwner
             ? "Код действует 24 часа. Его сможет принять первый сотрудник, которому вы его передадите."
             : "Передайте код лично. В течение 24 часов его можно принять только с указанной подтверждённой почтой.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
        if org.isPendingOwner {
            let offered = members.contains { $0.role == .owner && $0.member == nil && $0.expiry > Int(Date().timeIntervalSince1970) }
            action("Пригласить владельца") { issueInvitation(org, role: .owner) }
                .disabled(offered || !AgencyIdentityPolicy.validEmail(invitationEmail))
            if offered {
                Text("Код уже выдан. Чтобы заменить его, отзовите действующее приглашение.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        } else {
            action("Создать приглашение") {
                issueInvitation(org, role: StaffDuty.storageRole(invitationDuties),
                                email: invitationEmail.isEmpty ? nil : invitationEmail, duties: invitationDuties)
            }.disabled(invitationDuties.isEmpty || (!invitationEmail.isEmpty && !AgencyIdentityPolicy.validEmail(invitationEmail)))
        }
        if !members.isEmpty {
            Text("Сотрудники и приглашения").font(BusinessDesign.TypeStyle.section)
            ForEach(members) { member in
                teamRow(member, in: org)
                BusinessInlineDivider()
            }
        }
    }
    private func teamRow(_ member: API.Member, in org: API.Organization) -> some View {
        let deadline = Date(timeIntervalSince1970: Double(member.expiry))
        let state = member.member != nil ? "В команде" : deadline <= Date() ? "Истекло" : "До " + deadline.formatted()
        return VStack(alignment: .leading, spacing: 8) {
            Text(member.label).font(.headline)
            Text(member.roleTitle + " · " + state).font(.subheadline).foregroundStyle(BusinessDesign.muted)
            if org.mayEdit(member, as: client.uid) {
                StaffMemberControls(original: member.effectiveDuties, mayAssignAdmin: org.role == .owner,
                                    accepted: member.member != nil) { next in
                    confirm = .member(org, member, next)
                }
                .id(org.id + ":" + member.id + ":" + String(member.version))
                .disabled(mutationBusy)
            }
        }
    }
    private func finishInvitation() {
        guard issued != nil else { return }
        issued = nil
        reload(force: false)
    }
    private func issueInvitation(_ org: API.Organization, role: API.Role, email: String? = nil, duties: Set<StaffDuty>? = nil) {
        let target = role == .owner ? invitationEmail : email
        guard target.map(AgencyIdentityPolicy.validEmail) ?? true else { return }
        guard valid, selected?.id == org.id, org.managesTeam, ownerDataReady,
              AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged else { return }
        run {
            let receipt = try await client.invite(org, role: role, email: target, duties: duties)
            try Task.checkCancellation()
            guard valid, AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged else { return }
            recipient = ""
            invitationDuties = [.sales]
            let titles = duties.map { StaffDuty.ordered($0).map(\.title) } ?? [role.title]
            let sender = accountLabel.contains("@") || accountLabel.isEmpty ? org.roleTitle : accountLabel
            issued = StaffInvitationContent(organization: org.name, inviter: sender, duties: titles,
                                            code: receipt.code, expiresAt: receipt.expiry, boundToEmail: target != nil)
        }
    }
    private func quickCard(_ title: String, symbol: String, detail: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol).font(.system(size: 29, weight: .medium)).foregroundStyle(activeBrand.tint)
                Spacer(minLength: 4)
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.caption).foregroundStyle(BusinessDesign.muted)
            }.padding(16).frame(maxWidth: .infinity, minHeight: 125, alignment: .leading).businessCard()
        }.buttonStyle(.plain).disabled(mutationBusy)
    }
    private func sidebar(_ org: API.Organization) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AgencyLogoView(encoded: branding?.payload?.logo ?? "", size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(org.name).font(.title2.bold())
                        Text(org.roleTitle).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    }
                }
                if organizations.count > 1 {
                    Button {
                        sidebarPage = nil
                        sidebarOpen = false
                        leaveWorkspace()
                    } label: {
                        Label("Сменить организацию", systemImage: "arrow.triangle.2.circlepath").frame(minHeight: 44)
                    }.tint(activeBrand.tint).disabled(mutationBusy)
                }
                ForEach(visibleTabs(org), id: \.self) { index in
                    Button { workspaceSection = index; sidebarOpen = false } label: {
                        BusinessOperatorRow(title: tabs[index], subtitle: "", symbol: tabIcons[index], chevron: false)
                            .padding(.horizontal, 12)
                    }.buttonStyle(.plain)
                }
                Divider()
                if org.managesTeam {
                    Button { sidebarPage = .team; sidebarOpen = false } label: { Label("Команда", systemImage: "person.2") }.padding(12)
                }
                Button { sidebarPage = .security; sidebarOpen = false } label: { Text("Аккаунт и безопасность") }.buttonStyle(.plain).padding(12)
            }.padding(24).padding(.bottom, 70)
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title) {
            guard !mutationBusy else { return }
            activeCTA = title
            perform()
            if job == nil { activeCTA = nil }
        }.buttonStyle(BusinessActionStyle(isLoading: mutationBusy && activeCTA == title)).disabled(mutationBusy)
    }
    private func apply(_ change: Change) {
        switch change {
        case let .member(org, member, next):
            guard AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged,
                  org.managesTeam, ownerDataReady, members.contains(member) else { return }
            run { try await client.update(member, in: org, duties: next) }
        case let .transfer(org, draft, version):
            guard !standalone, auth.user?.role.lowercased() == "superadmin", setup.saved == draft,
                  AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged,
                  org.role == .owner, ownerDataReady, (remote?.version ?? 0) == version else { return }
            run { try await client.transfer(draft, to: org, version: version) }
        }
    }
    private func create(_ value: API.Creation) {
        guard valid, job == nil, let expiry, expiry > Date() else { return }
        if standalone {
            do { try AgencyCreationJournal.save(value, uid: client.uid) }
            catch {
                journalAvailable = false
                notice = "Не удалось надёжно сохранить запрос. Обновите список прежде, чем повторить."
                return
            }
        }
        pending = value
        pendingDirectoryChecked = false
        run(refreshAfter: false) {
            let createdID = try await client.create(value)
            try Task.checkCancellation()
            let confirmed = try await client.organizations()
            try Task.checkCancellation()
            guard valid, let org = confirmed.first(where: { $0.id == createdID && (value.creatorRole == .manager ? $0.isPendingOwner : $0.role == .owner) }),
                  org.slug == value.slug, value.workspace == nil || org.workspaceReady == 1 else {
                throw API.Fault.unavailable
            }
            // The receipt and directory now agree. Resolve before opening
            // additional optional endpoints; a failed team fetch must not
            // turn a confirmed creation into a new request.
            if standalone { try AgencyCreationJournal.resolve(value, uid: client.uid) }
            organizations = confirmed
            loaded = true
            pending = nil
            showCreate = false; showJoin = false; checkedDomain = nil
            try Task.checkCancellation()
            if standalone { try await open(org) } else { createdOrg = org; createdBrand = value.workspace }
        }
    }
    private func discard(_ value: API.Creation) {
        guard valid, job == nil, loaded, pendingDirectoryChecked else { return }
        if standalone {
            do { try AgencyCreationJournal.resolve(value, uid: client.uid) }
            catch { journalAvailable = false; notice = "Не удалось закрыть сохранённый запрос. Обновите список."; return }
        }
        pending = nil
        pendingDirectoryChecked = false
        showCreate = false
        if organizations.isEmpty { beginCreation() } else { reload() }
    }
    private func restoreCreation() {
        guard standalone else { pendingDirectoryChecked = pending != nil; return }
        do {
            pending = try AgencyCreationJournal.load(uid: client.uid)
            pendingDirectoryChecked = pending != nil
            journalAvailable = true
        } catch {
            journalAvailable = false
            showCreate = false
            notice = "Не удалось проверить сохранённый запрос. Создание компании приостановлено."
        }
    }
    // Each endpoint settles independently. An authorization failure is never
    // treated as optional data; only non-authority failures may degrade a snapshot.
    private enum WorkspacePart<Value> {
        case notRequired, loaded(Value), unavailable
        var failed: Bool { if case .unavailable = self { return true }; return false }
    }

    private func workspacePart<Value>(_ operation: () async throws -> Value) async throws -> WorkspacePart<Value> {
        do {
            let value = try await operation()
            try Task.checkCancellation()
            return .loaded(value)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            if let fault = error as? API.Fault {
                switch fault { case .login, .denied: throw error; default: break }
            }
            return .unavailable
        }
    }

    private struct TeamProjection {
        let members: [API.Member]
        let draft: API.Draft?
    }
    private struct PlanProjection {
        let counts: PlanCounts
        let categories: [String: Int]
    }
    private func readBrand(_ org: API.Organization, policy: AgencyReadPolicy) async throws -> WorkspacePart<API.WorkspaceRecord> {
        guard standalone else { return .notRequired }
        return try await workspacePart { try await client.workspace(org, policy: policy) }
    }
    private func readTeam(_ org: API.Organization, policy: AgencyReadPolicy) async throws -> WorkspacePart<TeamProjection> {
        guard org.managesTeam else { return .notRequired }
        return try await workspacePart {
            async let people = client.team(org, policy: policy)
            let draft = org.role == .owner ? try await client.draft(org, policy: policy) : nil
            return TeamProjection(members: try await people, draft: draft)
        }
    }
    private func projectPlans(_ allProducts: [BusinessTourPlan], _ allDepartures: [BusinessDeparturePlan]) -> PlanProjection {
        let products = allProducts.filter { !$0.archived }
        let departures = allDepartures.filter { !$0.archived }
        let next = departures.filter { $0.startDate >= Calendar.current.startOfDay(for: Date()) }
            .sorted { $0.startDate < $1.startDate }
        return PlanProjection(
            counts: PlanCounts(products: products.count, departures: departures.count,
                incomplete: products.filter { !AgencyPlanningContract.canStartDeparture($0) }.count,
                upcoming: Array(next.prefix(3))),
            categories: Dictionary(grouping: products, by: \.category).mapValues(\.count))
    }

    private func readPlans(_ org: API.Organization, policy: AgencyReadPolicy) async throws -> WorkspacePart<PlanProjection> {
        guard standalone, AgencyPlanningContract.canEdit(role: org.role.rawValue, legal: org.legal),
              org.canBook else { return .notRequired }
        return try await workspacePart {
            let plans = try await client.remotePlans(in: org, policy: policy)
            return projectPlans(plans.products, plans.departures)
        }
    }

    private func commitPlans(_ projection: PlanProjection) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if planCounts != projection.counts { planCounts = projection.counts }
            if categoryCounts != projection.categories { categoryCounts = projection.categories }
        }
    }

    private func refreshPlanningIfDirty() {
        guard planningDirty, let org = selected, valid else { return }
        run(refreshAfter: false, isRefresh: true) {
            do {
                let part = try await readPlans(org, policy: .reload)
                try Task.checkCancellation()
                guard selected?.id == org.id, valid else { return }
                if case let .loaded(projection) = part {
                    commitPlans(projection)
                    planningDirty = false
                } else if part.failed {
                    workspaceNotice = "Не удалось подтвердить изменения планирования. Обновите данные."
                }
            } catch API.Fault.denied {
                if selected?.id == org.id {
                    planCounts = nil; categoryCounts = [:]
                    needsForegroundRefresh = true
                }
                throw API.Fault.denied
            }
        }
    }

    @MainActor private func open(_ org: API.Organization, policy: AgencyReadPolicy = .cached) async throws {
        try Task.checkCancellation()
        guard readScopeCurrent, (expiry ?? .distantPast) > Date() else { throw API.Fault.login }
        let key = generation
        let sameCompany = AgencyWorkspaceMembership.decision(current: org, incoming: selected) == .unchanged
        let changedVersion = selected?.version != org.version
        if !sameCompany {
            // A role/tenant change must immediately remove old privileged surfaces.
            clearSelection()
            openingOrganization = true
        }
        defer { if generation == key { openingOrganization = false } }

        do {
            if !sameCompany {
                await client.invalidateOrganizationReads(org.id)
                try Task.checkCancellation()
            }
            async let brandRead = readBrand(org, policy: policy)
            async let teamRead = readTeam(org, policy: policy)
            async let planRead = readPlans(org, policy: policy)
            let (brand, people, plans) = try await (brandRead, teamRead, planRead)
            try Task.checkCancellation()
            guard generation == key, readScopeCurrent, (expiry ?? .distantPast) > Date() else { throw CancellationError() }

            // Commit synchronously: no intermediate unbranded dashboard, missing
            // cards, or invented zeroes. Keep only previously confirmed data in
            // the same company/role if an optional endpoint is temporarily down.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if !sameCompany || changedVersion { name = org.name; slug = org.slug }
                if case let .loaded(record) = brand, branding != record { branding = record }
                if case let .loaded(team) = people {
                    if members != team.members { members = team.members }
                    if remote != team.draft { remote = team.draft }
                    if !ownerDataReady { ownerDataReady = true }
                }
                if case let .loaded(projection) = plans {
                    commitPlans(projection)
                    planningDirty = false
                }
                let nextNotice: String? = (brand.failed || people.failed || plans.failed)
                    ? "Не все данные получены. Потяните вниз, чтобы повторить обновление." : nil
                if workspaceNotice != nextNotice { workspaceNotice = nextNotice }
                if selected != org {
                    selected = org
                    onMembershipSelection?(org)
                }
            }
        } catch API.Fault.denied {
            if generation == key {
                clearSelection(); organizations = []; loaded = false
            }
            throw API.Fault.denied
        }
    }
    private func leaveWorkspace() {
        guard valid, !mutationBusy else { return }
        if refreshing {
            generation = UUID(); job?.cancel(); job = nil; refreshing = false
        }
        clearSelection()
    }

    private func clearSelection() {
        if selected != nil { onMembershipSelection?(nil) }
        workspaceLifetime = UUID()
        selected = nil
        issued = nil
        notice = nil
        membershipCadence.reset()
        planningDirty = false
        sidebarOpen = false; sidebarPage = nil; detailTab = nil; confirmLogout = false; invitationPreview = nil; categoryCounts = [:]
        workspaceSection = 0; morePage = nil; branding = nil; brandEditVersion = nil; brandEdit = API.Workspace(); planCounts = nil; ownerDataReady = false; workspaceNotice = nil
        members = []
        remote = nil
        name = ""
        slug = ""
        recipient = ""
        invitationDuties = [.sales]
        token = ""
        confirm = nil
        editProfile = nil
        planning = nil
        sales = nil
    }
    private func reset() {
        generation = UUID()
        job?.cancel()
        job = nil
        refreshing = false; openingOrganization = false; initialRouteResolved = false
        wasBackgrounded = false; needsForegroundRefresh = false; lastWorkspaceAttempt = nil
        activeCTA = nil; createdOrg = nil; createdBrand = nil; creationStep = 0; onboarding = API.Workspace(); brandEdit = API.Workspace(); checkedDomain = nil
        showCreate = false; showJoin = false; pendingDirectoryChecked = false
        clearSelection()
        organizations = []
        password = ""
        expiry = nil
        pending = nil
        journalAvailable = false
        issued = nil
        loaded = false
        notice = nil
    }
    private func reload(force: Bool = true) {
        run(isRefresh: true, policy: force ? .reload : .cached) { }
    }

    private func run(refreshAfter: Bool = true, isRefresh: Bool = false, policy: AgencyReadPolicy = .cached, _ operation: @escaping @MainActor () async throws -> Void) {
        guard valid, expiry == nil || (expiry ?? .distantPast) > Date() else { return }
        if standalone, expiry == nil { return }
        if job != nil {
            // Only a read-only refresh may be superseded. Never repeat or cancel
            // a write merely because the user initiates another action.
            guard refreshing, !isRefresh, selected != nil else { return }
            generation = UUID(); job?.cancel(); job = nil
        }
        generation = UUID()
        let key = generation
        refreshing = isRefresh
        if !isRefresh { notice = nil }
        job = Task { @MainActor in
            var readingDirectory = false
            defer {
                if generation == key {
                    job = nil; refreshing = false; activeCTA = nil
                    if standalone && !initialRouteResolved && readScopeCurrent {
                        initialRouteResolved = true
                        onInitialRouteResolved?()
                    }
                }
            }
            do {
                try Task.checkCancellation()
                try await operation()
                guard readScopeCurrent, generation == key, refreshAfter, issued == nil else { return }
                let previous = selected?.id
                readingDirectory = true
                lastWorkspaceAttempt = ProcessInfo.processInfo.systemUptime
                let values = try await client.organizations(policy: policy)
                try Task.checkCancellation()
                guard readScopeCurrent, generation == key else { return }
                readingDirectory = false
                if isRefresh, notice != nil { notice = nil }
                if organizations != values { organizations = values }
                if !loaded { loaded = true }
                if !isRefresh || !initialRouteResolved || pending != nil || !journalAvailable { restoreCreation() }
                if let previous {
                    if let org = values.first(where: { $0.id == previous }) { try await open(org, policy: policy) }
                    else { clearSelection(); notice = "Доступ к компании больше не подтверждён." }
                }
                else if standalone && values.count == 1 && pending == nil && createdOrg == nil {
                    showCreate = false; showJoin = false
                    try await open(values[0], policy: policy)
                } else if standalone && values.isEmpty && pending != nil {
                    showCreate = true; showJoin = false
                }
            } catch {
                guard readScopeCurrent, generation == key, !Task.isCancelled, !(error is CancellationError) else { return }
                switch error as? API.Fault {
                case .login:
                    reset()
                    if standalone { (onSessionRejected ?? onSignOut)?() }
                    else { notice = "Войдите снова в личный аккаунт." }
                case .denied:
                    if readingDirectory { clearSelection(); organizations = []; loaded = false }
                    else if selected != nil {
                        // A denied write can be the first sign of a revoked role.
                        clearSelection(); organizations = []; loaded = false
                    }
                    notice = "Операция недоступна для вашей роли или приглашение недействительно. Обновите данные."
                case .limited: notice = "Лимит попыток. Дождитесь окончания ограничения."
                case .conflict: notice = "Изменились данные, права или адрес уже занят. Проверьте список перед повтором."
                case .invalid: notice = "Проверьте введённые данные."
                default: notice = "Результат не подтверждён. Проверьте подключение и повторите запрос."
                }
                // A transient failure does not erase the current page, input,
                // or durable creation journal. Server still gates every write.
            }
        }
    }
}
