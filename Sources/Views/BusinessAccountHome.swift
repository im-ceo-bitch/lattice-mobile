import SwiftUI

struct BusinessAccountHome: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var logout = false
    @State private var profile: BusinessTeamMember?
    @State private var sectionFilter = 0
    @State private var refreshError: String?
    private var owner: Bool { auth.user?.role.lowercased() == "superadmin" }
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BusinessRootMasthead(section: .account, pills: AnyView(BusinessHeaderPills(labels: ["Все", "Управление", "Безопасность"], selected: sectionFilter) { sectionFilter = $0 }), onRefresh: { Task { await refreshProfile() } })
                VStack(alignment: .leading, spacing: 18) {
                    NavigationLink { ProfileView() } label: {
                        HStack(spacing: 16) {
                            if let path = profile?.photoURL, !path.isEmpty {
                                BusinessPrivateImage(path: path) { avatar }.frame(width: 64, height: 64).clipShape(Circle())
                            } else { avatar.frame(width: 64, height: 64) }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(profile?.displayName.isEmpty == false ? (profile?.displayName ?? "") : (auth.user?.displayName ?? "iumrah Business")).font(BusinessDesign.TypeStyle.title)
                                Text(auth.user?.login ?? "").font(.subheadline).foregroundStyle(.secondary)
                                if let role = profile?.roleTitle, !role.isEmpty { Text(role).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).businessCard()
                    }.buttonStyle(.plain)
                    Text(buildIdentity)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("business.buildIdentity")
                    if let refreshError { Text(refreshError).font(.caption).foregroundStyle(.secondary) }
                    if sectionFilter != 2 {
                        Text("Управление бизнесом").font(BusinessDesign.TypeStyle.section)
                        VStack(spacing: 0) {
                            if owner { row("Аналитика", "chart.xyaxis.line") { IntelligenceView() }; Divider() }
                            row("Платежи", "creditcard") { PaymentsView() }; Divider()
                            row("Сотрудники", "person.2") { EmployeesView() }; Divider()
                            row("Архив клиентов", "archivebox") { ClientArchiveView() }; Divider()
                            row("Создать уведомление", "bell.badge") { NotificationsComposerView() }
                        }.padding(.horizontal, 16).businessCard()
                    }
                    if sectionFilter != 1 {
                        Text("Безопасность и диагностика").font(BusinessDesign.TypeStyle.section)
                        VStack(spacing: 0) {
                            row("Безопасность", "lock.shield") { BusinessSecuritySettingsView() }; Divider()
                            row("Устройства и сеансы", "desktopcomputer") { BusinessSessionsView() }; Divider()
                            row("Звук уведомлений", "speaker.wave.2") { BusinessNotificationSoundView() }; Divider()
                            row("Диагностика уведомлений", "bell") { BusinessPushDiagnosticsView() }
                        }.padding(.horizontal, 16).businessCard()
                    }
                    Button("Выйти", role: .destructive) { logout = true }.buttonStyle(BusinessActionStyle(primary: false))
                }.padding(.horizontal, 16).padding(.top, -10).padding(.bottom, 30).businessAdaptiveReadableWidth()
            }
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .task { await refreshProfile() }
        .refreshable { await refreshProfile() }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $logout) { Button("Выйти", role: .destructive) { Task { await auth.logout() } } }
    }
    private var buildIdentity: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "UI 2.0 · 06.12.2026 · \(version) (\(build))"
    }
    private var avatar: some View { Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
    private func row<Destination: View>(_ title: String, _ symbol: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).frame(width: 28)
                Text(title).font(.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }.frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func refreshProfile() async {
        do { profile = try await APIClient.shared.businessProfile(); refreshError = nil }
        catch { refreshError = "Не удалось обновить профиль. Показаны сохранённые данные." }
    }
}
