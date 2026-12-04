import SwiftUI

struct BusinessAccountHome: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var logout = false
    private var owner: Bool { auth.user?.role.lowercased() == "superadmin" }
    var body: some View {
        List {
            Section {
                BusinessPageHeading(title: "Аккаунт", subtitle: "Управление и безопасность")
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            Section {
                NavigationLink { ProfileView() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 42)).foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(auth.user?.displayName ?? "iumrah Business").font(.headline)
                            Text(auth.user?.login ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 8)
                }
            }
            Section("Управление бизнесом") {
                if owner { NavigationLink { IntelligenceView() } label: { Label("Аналитика", systemImage: "chart.xyaxis.line") } }
                NavigationLink { PaymentsView() } label: { Label("Платежи", systemImage: "creditcard") }
                NavigationLink { EmployeesView() } label: { Label("Сотрудники", systemImage: "person.2") }
                NavigationLink { ClientArchiveView() } label: { Label("Архив клиентов", systemImage: "archivebox") }
                NavigationLink { NotificationsComposerView() } label: { Label("Создать уведомление", systemImage: "bell.badge") }
            }
            Section("Безопасность и диагностика") {
                NavigationLink { BusinessSecuritySettingsView() } label: { Label("Безопасность", systemImage: "lock.shield") }
                NavigationLink { BusinessSessionsView() } label: { Label("Устройства и сеансы", systemImage: "desktopcomputer") }
                NavigationLink { BusinessNotificationSoundView() } label: { Label("Звук уведомлений", systemImage: "speaker.wave.2") }
                NavigationLink { BusinessPushDiagnosticsView() } label: { Label("Диагностика уведомлений", systemImage: "bell") }
            }
            Section { Button("Выйти", role: .destructive) { logout = true } }
        }
        .scrollContentBackground(.hidden)
        .background(BusinessDesign.background)
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { BusinessSidebarButton() }
            ToolbarItem(placement: .principal) { BusinessBrandLogo(width: 150, foreground: .white).frame(height: 36) }
        }
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .confirmationDialog("Выйти из аккаунта?", isPresented: $logout) { Button("Выйти", role: .destructive) { Task { await auth.logout() } } }
    }
}
