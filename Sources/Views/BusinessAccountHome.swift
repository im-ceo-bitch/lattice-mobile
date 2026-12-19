import SwiftUI

/// Organization settings require the new multi-tenant backend. Until then this
/// workspace presents the authenticated business account and existing, real tools.
struct BusinessAccountHome: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @EnvironmentObject private var setup: OperatorSetupStore
    @EnvironmentObject private var editor: OperatorSetupEditor
    @State private var showSetup = false
    @State private var demo = false
    @State private var logout = false
    @State private var profile: BusinessTeamMember?
    @State private var sectionFilter = 0
    @State private var revision = UUID()
    @Environment(\.personalBusinessClient) private var personal
    @State private var refreshError: String?
    private var owner: Bool { auth.user?.role.lowercased() == "superadmin" }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BusinessRootMasthead(section: .account, pills: AnyView(BusinessHeaderPills(labels: ["Все", "Управление", "Безопасность"], selected: sectionFilter) { sectionFilter = $0 }), onRefresh: { Task { await refreshProfile() } })
                VStack(alignment: .leading, spacing: 22) {
                    profileRow
                    if let refreshError { Text(refreshError).font(.footnote).foregroundStyle(.secondary) }
                    if sectionFilter != 2 { management }
                    if sectionFilter != 1 { security }
                    Button("Выйти", role: .destructive) { logout = true }
                        .buttonStyle(BusinessActionStyle(primary: false))
                    Text(buildIdentity).font(.caption.monospacedDigit())
                        .foregroundStyle(BusinessDesign.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("business.buildIdentity")
                }
                .padding(.horizontal, BusinessDesign.Space.page)
                .padding(.bottom, 30)
                .businessAdaptiveReadableWidth()
            }
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .privacySensitive()
        .task(id: auth.user?.login) { resetAccount(); await refreshProfile() }
        .onChange(of: owner) { _, _ in resetAccount(); Task { await refreshProfile() } }
        .refreshable { await refreshProfile() }
        .sheet(isPresented: $showSetup, onDismiss: { setup.reload() }) {
            OperatorSetupView()
        }
        .fullScreenCover(isPresented: $demo) { OperatorWalkthrough() }
        .onChange(of: lock.isLocked) { _, locked in if locked { resetAccount() } else { Task { await refreshProfile() } } }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $logout) {
            Button("Выйти", role: .destructive) { Task { await auth.logout() } }
        }
    }

    private var profileRow: some View {
        NavigationLink { ProfileView() } label: {
            HStack(spacing: 14) {
                if let path = profile?.photoURL, !path.isEmpty {
                    BusinessPrivateImage(path: path) { avatar }.frame(width: 58, height: 58).clipShape(Circle())
                } else { avatar.frame(width: 58, height: 58) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(profile?.displayName.isEmpty == false ? (profile?.displayName ?? "") : (auth.user?.displayName ?? "Мой профиль"))
                        .font(BusinessDesign.TypeStyle.title)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(auth.user?.login ?? "").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let role = profile?.roleTitle, !role.isEmpty { Text(role).font(.caption).foregroundStyle(BusinessDesign.muted) }
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.forward").foregroundStyle(BusinessDesign.muted)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .businessCard()
        }.buttonStyle(.plain)
    }

    private var management: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Управление").font(BusinessDesign.TypeStyle.section).padding(.bottom, 8)
            if owner {
                if let issue = setup.problem {
                    Text(issue).font(.footnote).foregroundStyle(.secondary)
                    Button("Загрузить заново") { setup.reload() }.frame(minHeight: 44)
                } else {
                    if setup.saved.versionID != nil {
                        CompanyReview(draft: setup.saved)
                    }
                    Button { showSetup = true } label: {
                        BusinessOperatorRow(title: setup.saved.trimmedName.isEmpty ? "Анкета компании" : setup.saved.trimmedName,
                                            subtitle: editor.dirty ? "Продолжить заполнение · есть изменения" : (setup.saved.versionID == nil ? "Заполнить на устройстве" : "Черновик на устройстве"),
                                            symbol: "building.2")
                    }.buttonStyle(.plain)
                }
                BusinessInlineDivider()
            }
            if let personal, !lock.isLocked, personal.workspaceLogin == auth.user?.login {
                row("Организации", "Персональный доступ Kepler", "building.2.crop.circle") {
                    PersonalOrganizationsView(client: personal)
                }
                BusinessInlineDivider()
            }
            row("Помощь", "Настройка, доступ и отчёты", "questionmark.circle") { OperatorHelp() }
            BusinessInlineDivider()
            row("Команда", "Сотрудники и гиды", "person.2") { EmployeesView() }
            BusinessInlineDivider()
            if owner {
                row("Финансы", "Поступления, возвраты и закрытие", "chart.bar") { OperatorFinanceView() }
                BusinessInlineDivider()
            }
            row("Реквизиты", "Шаблоны оплаты", "creditcard") { PaymentsView() }
            if let login = auth.user?.login, !login.isEmpty {
                BusinessInlineDivider()
                row("Оформление", "Цвет интерфейса на устройстве", "paintpalette") { OperatorBrandSettings(owner: login) }
            }
            if owner {
                BusinessInlineDivider()
                row("Подключения", "Каталоги и уведомления", "antenna.radiowaves.left.and.right") { OperatorDiagnostics() }
                BusinessInlineDivider()
                Button { demo = true } label: {
                    BusinessOperatorRow(title: "Демонстрация", subtitle: "Safa Umrah · локальный пример", symbol: "play.rectangle")
                }.buttonStyle(.plain)
                BusinessInlineDivider()
                row("Аналитика", "Показатели бизнеса", "chart.xyaxis.line") { IntelligenceView() }
            }
            BusinessInlineDivider()
            Button { navigation.navigate(to: .flights) } label: {
                BusinessOperatorRow(title: "Поставщики и каталоги", subtitle: "Доступные услуги", symbol: "square.stack")
            }.buttonStyle(.plain)
            BusinessInlineDivider()
            row("Архив клиентов", "Завершённые путешествия", "archivebox") { ClientArchiveView() }
            BusinessInlineDivider()
            row("Создать уведомление", "Коммуникация", "bell.badge") { NotificationsComposerView() }
        }
    }

    private var security: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Безопасность и настройки").font(BusinessDesign.TypeStyle.section).padding(.bottom, 8)
            row("Безопасность", "Защита доступа", "lock.shield") { BusinessSecuritySettingsView() }
            BusinessInlineDivider()
            row("Устройства и сеансы", "Активные подключения", "desktopcomputer") { BusinessSessionsView() }
            BusinessInlineDivider()
            row("Звук уведомлений", nil, "speaker.wave.2") { BusinessNotificationSoundView() }
            BusinessInlineDivider()
            row("Диагностика уведомлений", nil, "bell") { BusinessPushDiagnosticsView() }
        }
    }

    private var buildIdentity: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "Business · \(version) (\(build))"
    }

    private var avatar: some View {
        Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(BusinessDesign.muted)
    }

    private func row<Destination: View>(_ title: String, _ subtitle: String?, _ symbol: String,
                                        @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination()) {
            BusinessOperatorRow(title: title, subtitle: subtitle, symbol: symbol, chevron: false)
        }.buttonStyle(.plain)
    }

    private func resetAccount() {
        revision = UUID()
        profile = nil
        refreshError = nil
        showSetup = false
        logout = false
        demo = false
        sectionFilter = 0
    }

    @MainActor private func refreshProfile() async {
        let account = auth.user?.login
        guard account != nil, !lock.isLocked else { return }
        let token = UUID()
        revision = token
        do {
            let result = try await APIClient.shared.businessProfile()
            guard revision == token, !lock.isLocked, !Task.isCancelled, account == auth.user?.login else { return }
            profile = result; refreshError = nil
        } catch {
            guard revision == token, !lock.isLocked, !Task.isCancelled, account == auth.user?.login else { return }
            refreshError = "Не удалось обновить профиль. Показаны доступные данные."
        }
    }
}
