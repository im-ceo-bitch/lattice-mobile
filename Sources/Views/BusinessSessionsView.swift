import SwiftUI
import UIKit

@MainActor
struct BusinessSessionsView: View {
    var personal: AgencyIdentityStore? = nil
    // Set only when this is the account page in the workspace navigation stack.
    var accountHeader: String? = nil
    private var scope: String? {
        if let personal { return personal.personalSession?.id.uuidString }
        return auth.user?.login
    }
    private var sessionAccessAllowed: Bool {
        if let personal { return personal.personalSession?.isCurrent() == true }
        return !lock.isLocked && auth.user != nil
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.businessUsesPersistentSidebar) private var usesPersistentSidebar
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.businessAdaptiveLayout) private var layout

    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var epoch = UUID()
    @State private var loadedSessions: (scope: String, value: BusinessSessionsResponse)?
    private var response: BusinessSessionsResponse? {
        guard sessionAccessAllowed, let loadedSessions, loadedSessions.scope == scope else { return nil }
        return loadedSessions.value
    }
    @State private var loading = true
    @State private var workingSessionID: String?
    @State private var errorMessage: String?
    @State private var confirmation: Confirmation?

    private var currentSession: BusinessAccountSession? {
        response?.sessions.first(where: \.isCurrent)
    }

    private var otherSessions: [BusinessAccountSession] {
        response?.sessions.filter { !$0.isCurrent } ?? []
    }

    var body: some View {
        content
        .background {
            if accountHeader == nil {
                LinearGradient(colors: [BusinessDesign.background, BusinessDesign.tertiarySurface],
                               startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            } else {
                BusinessDesign.background.ignoresSafeArea()
            }
        }
        .navigationTitle(accountHeader == nil ? "Устройства и сеансы" : "Аккаунт и безопасность")
        .navigationBarTitleDisplayMode(.large)
        .businessNavigationSurface()
        .toolbar {
            if accountHeader == nil && !usesPersistentSidebar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }.foregroundStyle(BusinessDesign.headerInk)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading || workingSessionID != nil)
                .accessibilityLabel("Обновить сеансы")
            }
        }
        .privacySensitive()
        .task(id: scope) { clear(); await load() }
        .onChange(of: lock.isLocked) { _, locked in
            guard personal == nil else { return }
            clear()
            if !locked { Task { await load() } }
        }
        .alert(item: $confirmation) { item in
            switch item {
            case .approve(let session):
                return Alert(title: Text("Подтвердить устройство?"),
                             message: Text("«\(session.displayName)» · \(session.activityLine). Подтверждайте только собственный вход."),
                             primaryButton: .default(Text("Подтвердить")) { Task { await approve(session) } },
                             secondaryButton: .cancel(Text("Отмена")))
            case .terminate(let session):
                return Alert(
                    title: Text(session.isCurrent ? "Выйти на этом устройстве?" : "Завершить сеанс?"),
                    message: Text(session.isCurrent
                        ? "Для следующего входа потребуется логин и пароль. Основной статус устройства сохранится."
                        : "Устройство «\(session.displayName)» немедленно потеряет доступ к iumrah Business."),
                    primaryButton: .destructive(Text("Завершить")) {
                        Task { await terminate(session) }
                    },
                    secondaryButton: .cancel(Text("Отмена"))
                )
            case .terminateOthers:
                return Alert(
                    title: Text("Завершить все другие сеансы?"),
                    message: Text("Все остальные устройства потеряют доступ. Текущий основной сеанс останется активным."),
                    primaryButton: .destructive(Text("Завершить все")) {
                        Task { await terminateOthers() }
                    },
                    secondaryButton: .cancel(Text("Отмена"))
                )
            }
        }
        .alert("Не удалось выполнить действие", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("Понятно", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Попробуйте ещё раз.")
        }
    }

    private var content: some View {
        ScrollView {
            Group {
                if layout.supportsDenseDashboard {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(spacing: 22) {
                            sessionHeader
                            sessionsColumn
                        }
                        .frame(maxWidth: .infinity, alignment: .top)

                        VStack(spacing: 16) {
                            if response != nil {
                                policyCard
                                expirationCard
                            }
                        }
                        .frame(width: 330, alignment: .top)
                    }
                } else {
                    VStack(spacing: 22) {
                        sessionHeader
                        sessionsColumn
                        if response != nil {
                            policyCard
                            expirationCard
                        }
                    }
                }
            }
            .businessAdaptiveDetailWidth()
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 42)
        }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var sessionHeader: some View {
        if let accountHeader, let account = personal?.personalSession {
            let name = account.displayName.isEmpty ? accountHeader : account.displayName
            BusinessOperatorRow(title: name.isEmpty ? account.email : name,
                                subtitle: name.isEmpty || name == account.email ? nil : account.email,
                                symbol: "person.crop.circle", chevron: false)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        } else if accountHeader == nil {
            hero
        }
    }

    @ViewBuilder
    private var sessionsColumn: some View {
        if loading && response == nil {
            ProgressView("Проверяем сеансы…").frame(maxWidth: .infinity).padding()
        }
        if let currentSession {
            sectionLabel("ЭТО УСТРОЙСТВО")
            SessionCard(
                session: currentSession,
                currentIsPrimary: currentSession.isPrimary,
                working: workingSessionID == currentSession.id,
                onApprove: nil,
                showsTrust: personal == nil,
                onTerminate: { confirmation = .terminate(currentSession) }
            )
        }

        if response != nil && otherSessions.isEmpty {
            Label("Других активных сеансов нет", systemImage: "checkmark.shield")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(18).businessCard()
        }
        if response == nil && !loading {
            Button("Повторить проверку") { Task { await load() } }.buttonStyle(BusinessActionStyle(primary: false))
        }
        if !otherSessions.isEmpty {
            sectionLabel("АКТИВНЫЕ СЕАНСЫ")
            VStack(spacing: 12) {
                ForEach(otherSessions) { session in
                    SessionCard(
                        session: session,
                        currentIsPrimary: currentSession?.isPrimary == true,
                        working: workingSessionID == session.id,
                        onApprove: personal == nil && currentSession?.isPrimary == true && !session.trusted
                            ? { confirmation = .approve(session) }
                            : nil,
                        showsTrust: personal == nil,
                        onTerminate: currentSession?.isPrimary == true
                            ? { confirmation = .terminate(session) }
                            : nil
                    )
                }
            }

            if currentSession?.isPrimary == true {
                Button(role: .destructive) {
                    confirmation = .terminateOthers
                } label: {
                    Text("Завершить все другие сеансы")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 56)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .background(Color.secondary.opacity(0.10), in: Capsule())
                .disabled(workingSessionID != nil)
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(BusinessDesign.securityBlue.opacity(0.10))
                    .frame(width: 108, height: 108)
                Circle()
                    .stroke(BusinessDesign.line, lineWidth: 1)
                    .frame(width: 92, height: 92)
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 43, weight: .medium))
                    .foregroundStyle(BusinessDesign.securityBlue)
            }
            .background(BusinessDesign.secondarySurface, in: Circle())

            VStack(spacing: 8) {
                Text("Контроль каждого входа")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text(personal == nil ? "Проверяйте устройства, подтверждайте свои входы и мгновенно отключайте неизвестные сеансы." : "Проверяйте активные входы и завершайте неизвестные сеансы.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var policyCard: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.green)
                .frame(width: 44, height: 44)
                .background(Color.green.opacity(0.11), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(response == nil ? "Статус не подтверждён" : "Управление основным устройством")
                    .font(.headline)
                Text(response == nil ? "Обновите список для проверки прав." : currentSession?.isPrimary == true
                    ? "Только это устройство может завершать другие сеансы. Новые входы никогда не смогут отключить Вас."
                    : "Это устройство может завершить только собственный сеанс. Управление другими входами доступно исключительно основному устройству.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .businessCard()
    }

    private var expirationCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 42, height: 42)
                .background(BusinessDesign.secondarySurface, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("Автоматическое завершение")
                    .font(.subheadline.weight(.semibold))
                Group {
                    if response?.policy == "absolute_7_days" {
                        Text("Семь дней с момента входа. Активность не продлевает срок.")
                    } else if let value = currentSession?.expiresAt, let deadline = BusinessAccountSession.serverDate(value) {
                        Text("Срок текущего сеанса по данным сервера · \(deadline.formatted())")
                    } else if let days = response?.inactivityDays, days > 0, response?.policy == "primary_only_revocation" {
                        Text("Срок без активности · \(days) дн.")
                    } else { Text("Срок не получен") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(17)
        .businessCard()
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.bottom, -12)
    }

    private func clear() {
        epoch = UUID()
        loadedSessions = nil
        workingSessionID = nil
        errorMessage = nil
        confirmation = nil
        loading = false
    }

    @MainActor private func load() async {
        guard !loading, workingSessionID == nil, sessionAccessAllowed, let login = scope else { return }
        let token = UUID()
        epoch = token
        loading = true
        defer { if token == epoch { loading = false } }
        do {
            let next: BusinessSessionsResponse
            if let personal { next = try await personal.personalSessions() }
            else { next = try await APIClient.shared.businessSessions() }
            let current = next.sessions.filter(\.isCurrent)
            guard next.ok, !next.currentSessionID.isEmpty, current.count == 1,
                  current.first?.id == next.currentSessionID,
                  Set(next.sessions.map(\.id)).count == next.sessions.count,
                  !next.sessions.contains(where: { $0.id.isEmpty }) else { throw URLError(.badServerResponse) }
            guard token == epoch, login == scope, sessionAccessAllowed, !Task.isCancelled else { return }
            loadedSessions = (login, next)
            errorMessage = nil
        } catch {
            guard token == epoch, login == scope, sessionAccessAllowed, !Task.isCancelled else { return }
            loadedSessions = nil
            errorMessage = "Не удалось проверить сеансы. Обновите список."
        }
    }

    @MainActor private func change(_ id: String, action: () async throws -> Void) async {
        guard !loading, workingSessionID == nil, sessionAccessAllowed,
              let login = scope, currentSession?.isPrimary == true else { return }
        let token = epoch
        workingSessionID = id
        var uncertain = false
        do { try await action() } catch { uncertain = true }
        guard token == epoch, login == scope, sessionAccessAllowed else { return }
        workingSessionID = nil
        loadedSessions = nil
        await load()
        if uncertain && login == scope && sessionAccessAllowed {
            errorMessage = "Ответ не получен. Проверьте список перед повторным действием."
        }
    }

    @MainActor private func approve(_ session: BusinessAccountSession) async {
        guard personal == nil, otherSessions.contains(session), !session.trusted else { return }
        await change(session.id) { try await APIClient.shared.approveBusinessSession(id: session.id) }
    }

    @MainActor private func terminate(_ session: BusinessAccountSession) async {
        if session.isCurrent {
            guard currentSession == session, !loading, workingSessionID == nil, sessionAccessAllowed else { return }
            workingSessionID = session.id
            if let personal { personal.close() } else { await auth.logout() }
            if accountHeader == nil { dismiss() }
        } else if otherSessions.contains(session) {
            await change(session.id) {
                if let personal { try await personal.revokePersonalSession(session.id) }
                else { _ = try await APIClient.shared.terminateBusinessSession(id: session.id) }
            }
        }
    }

    @MainActor private func terminateOthers() async {
        guard !otherSessions.isEmpty else { return }
        await change("others") {
            if let personal { try await personal.revokeOtherPersonalSessions() }
            else { try await APIClient.shared.terminateOtherBusinessSessions() }
        }
    }
}

private struct SessionCard: View {
    let session: BusinessAccountSession
    let currentIsPrimary: Bool
    let working: Bool
    let onApprove: (() -> Void)?
    var showsTrust: Bool = true
    let onTerminate: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 14) {
                deviceIcon
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(session.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        if session.isCurrent {
                            Text("ЭТО ВЫ")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.5)
                                .padding(.horizontal, 7)
                                .frame(height: 20)
                                .foregroundStyle(BusinessDesign.securityBlue)
                                .background(BusinessDesign.securityBlue.opacity(0.10), in: Capsule())
                        }
                    }
                    Text(session.softwareLine)
                        .font(.subheadline)
                    Text(session.activityLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                trustBadge
            }

            if let onApprove {
                Divider().opacity(0.65)
                Button("Подтвердить моё устройство", action: onApprove)
                    .buttonStyle(BusinessActionStyle(primary: false))
                    .disabled(working)
            }

            if let onTerminate {
                Button(working ? "Подождите…" : (session.isCurrent ? "Завершить этот сеанс" : "Завершить сеанс"), role: .destructive, action: onTerminate)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(working)
            } else if !session.isCurrent && !currentIsPrimary {
                Divider().opacity(0.65)
                Label("Управляется основным устройством", systemImage: "lock.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(17)
        .businessCard()
    }

    private var deviceIcon: some View {
        let platform = session.platform.lowercased()
        let isMac = platform == "macos" || platform == "mac" || session.deviceModel.lowercased().contains("mac")
        let isAndroid = platform == "android"
        let isIPad = !isMac && session.deviceModel.lowercased().contains("ipad")
        let tint: Color = isAndroid ? .green : (isMac ? .indigo : .blue)
        let symbol = isAndroid ? "apps.iphone" : (isMac ? "macbook" : (isIPad ? "ipad" : "iphone.gen3"))

        return ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.gradient)
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 48, height: 48)
        .shadow(color: tint.opacity(0.20), radius: 8, y: 4)
    }

    @ViewBuilder private var trustBadge: some View {
        if session.isPrimary {
            Image(systemName: "crown.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel("Основное устройство")
        } else if showsTrust && session.trusted {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
                .accessibilityLabel("Подтверждённое устройство")
        } else if showsTrust {
            Text("НОВЫЙ")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Color.orange.opacity(0.11), in: Capsule())
        }
    }
}

private enum Confirmation: Identifiable {
    case approve(BusinessAccountSession)
    case terminate(BusinessAccountSession)
    case terminateOthers

    var id: String {
        switch self {
        case .approve(let session): return "approve-\(session.id)"
        case .terminate(let session): return "terminate-\(session.id)"
        case .terminateOthers: return "terminate-others"
        }
    }
}

private extension BusinessAccountSession {
    var displayName: String {
        let platformValue = platform.lowercased()
        if platformValue == "macos" || platformValue == "mac" {
            if !deviceName.isEmpty, deviceName != "Mac" { return deviceName }
            if !deviceModel.isEmpty { return deviceModel }
            return "Mac"
        }
        if !deviceModel.isEmpty, deviceModel != "iPhone" { return deviceModel }
        if !deviceName.isEmpty { return deviceName }
        if !deviceModel.isEmpty { return deviceModel }
        return platformValue == "android" ? "Android" : "iPhone"
    }

    var softwareLine: String {
        let os = [osName, osVersion].filter { !$0.isEmpty }.joined(separator: " ")
        let app = appVersion.isEmpty ? "" : "iumrah Business \(appVersion)"
        return [os, app].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var activityLine: String {
        let country = countryCode.isEmpty
            ? ""
            : (Locale(identifier: "ru_RU").localizedString(forRegionCode: countryCode) ?? countryCode)
        let location = [city, country].filter { !$0.isEmpty }.joined(separator: ", ")
        let activity = isCurrent ? "текущий сеанс" : Self.relativeTime(lastActiveAt)
        return [location, activity].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func serverDate(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let regular = ISO8601DateFormatter()
        regular.formatOptions = [.withInternetDateTime]
        return fractional.date(from: raw) ?? regular.date(from: raw)
    }

    static func relativeTime(_ raw: String) -> String {
        guard let date = serverDate(raw) else { return "время неизвестно" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
