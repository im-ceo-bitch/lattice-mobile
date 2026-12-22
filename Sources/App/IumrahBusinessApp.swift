import SwiftUI
import UIKit
import UserNotifications

@main
struct IumrahBusinessApp: App {
    @StateObject private var auth = AuthStore(staffEnabled: false)
    @StateObject private var navigation = BusinessNavigationStore()
    @StateObject private var appLock = BusinessAppLockStore()

    var body: some Scene {
        WindowGroup {
            BusinessAdaptiveLayoutHost {
                RootView()
                    .background {
                        BusinessPlatformWindowConfiguration()
                    }
                    .background {
                        BusinessScenePrivacyShield()
                            .frame(width: 0, height: 0)
                    }
            }
            .environmentObject(auth)
            .environmentObject(navigation)
            .environmentObject(appLock)
            .task {
                // Existing installations may still be registered for staff-only pushes.
                // Do not expose old staff notifications in the public Business app.
                UIApplication.shared.unregisterForRemoteNotifications()
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            }
        }
        .commands {
            BusinessNavigationCommands(navigation: navigation)
        }
    }
}
