import SwiftUI

/// The public entry point is independent of staff authentication and its cookie.
struct RootView: View {
    @State private var minimumRevealComplete = false
    @State private var entryReady = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var launchRevealing: Bool { !minimumRevealComplete || !entryReady }

    var body: some View {
        ZStack {
            // Restore the actual route concurrently with the launch mark.
            // Never expose intermediate account/directory screens at cold start.
            AgencyEntryView(rootPresentation: true, onLaunchResolved: { entryReady = true })
                .allowsHitTesting(!launchRevealing)
                .accessibilityHidden(launchRevealing)
            if launchRevealing {
                ZStack {
                    BusinessDesign.background.ignoresSafeArea()
                    BusinessLaunchMark()
                    if minimumRevealComplete {
                        VStack {
                            Spacer()
                            ProgressView().accessibilityLabel("Открываем Business")
                                .padding(.bottom, 36)
                        }
                    }
                }.transition(.opacity).zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { BusinessDesign.background.ignoresSafeArea() }
        .tint(BusinessDesign.ink)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: launchRevealing)
        .task {
            guard !minimumRevealComplete else { return }
            if !reduceMotion { try? await Task.sleep(for: .seconds(1.28)) }
            guard !Task.isCancelled else { return }
            minimumRevealComplete = true
        }
    }
}

// Retained for the separate internal staff product; never mounted by RootView.

private struct LegacyStaffRootView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var launchRevealing = true
    @State private var launchStarted = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch auth.state {
            case .checking: Color(uiColor: .systemBackground)
            case .signedOut: LoginView()
            case .signedIn:
                if let user = auth.user {
                    OperatorSessionRoot().id(user.login)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { BusinessDesign.background.ignoresSafeArea() }
        .tint(BusinessDesign.ink)
        .allowsHitTesting(!launchRevealing && auth.state != .checking)
        .accessibilityHidden(launchRevealing || auth.state == .checking)
        .overlay {
            if launchRevealing || auth.state == .checking {
                BusinessLaunchMark().transition(.opacity).zIndex(1)
            }
        }
        .task(id: auth.state) {
            guard launchRevealing, auth.state != .checking else { return }
            let remaining = max(0, 1.28 - Date().timeIntervalSince(launchStarted))
            if !reduceMotion { try? await Task.sleep(for: .seconds(remaining)) }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { launchRevealing = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessSessionInvalidated)) { notification in
            auth.handleSessionInvalidated(token: notification.object as? String)
        }
        .onChange(of: auth.state) { _, state in
            if state == .signedIn, let login = auth.user?.login {
                appLock.bindAccount(login)
                Task { await auth.expireWeeklySessionIfNeeded() }
            } else if state == .signedOut {
                appLock.didSignOut()
                navigation.unreadChatCount = 0
                navigation.bookingFilterRequest = nil
                navigation.groupWork.removeAll()
                navigation.selections = DepartureSelections()
                navigation.configuratorContact = nil
                navigation.configuratorRequest = 0
                navigation.consumedConfiguratorRequest = 0
                navigation.openFlightCatalog = false
                navigation.openRequests = false
                navigation.secondarySection = nil
                navigation.selection = .overview
                BusinessNotificationRoute.pendingOffer = nil
                BusinessNotificationRoute.pendingBooking = nil
                BusinessNotificationRoute.pendingChat = nil
            }
        }
        .onChange(of: appLock.isLocked) { _, locked in
            guard locked else { return }
            Task { await APIClient.shared.discardPerformanceCaches() }
            navigation.secondarySection = nil
            navigation.groupWork.removeAll()
            navigation.selections = DepartureSelections()
            navigation.configuratorContact = nil
            navigation.consumedConfiguratorRequest = navigation.configuratorRequest
        }
        .onChange(of: auth.passwordLoginSerial) { _, _ in
            if let login = auth.user?.login { appLock.didPasswordLogin(account: login) }
        }
        .onChange(of: scenePhase) { _, next in
            switch next {
            case .active:
                appLock.sceneDidBecomeActive(authenticated: auth.state == .signedIn)
                Task {
                    await auth.expireWeeklySessionIfNeeded()
                    if auth.state == .signedIn { await BusinessNotifications.registerCurrentDeviceIfPossible() }
                }
            case .background:
                // Face ID temporarily moves a scene into .inactive. Only a real
                // background transition counts towards automatic PIN locking.
                appLock.sceneDidMoveToBackground()
            case .inactive:
                break
            @unknown default: break
            }
        }
    }
}


@MainActor
private struct OperatorWorkspaceRoot: View {
    @StateObject private var setup: OperatorSetupStore

    init(owner: String) {
        _setup = StateObject(wrappedValue: OperatorSetupStore(owner: owner))
    }

    var body: some View {
        BusinessTabView().environmentObject(setup)
    }
}

// Scene-local editor outlives the locked workspace but is discarded on sign-out.
@MainActor
private struct OperatorSessionRoot: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var editor = OperatorSetupEditor()

    @ViewBuilder var body: some View {
        if appLock.isLocked {
            BusinessAppUnlockView()
        } else if let user = auth.user {
            OperatorWorkspaceRoot(owner: user.login)
                .modifier(OperatorAccent(owner: user.login))
                .environmentObject(editor)
                .allowsHitTesting(scenePhase == .active)
        }
    }
}
