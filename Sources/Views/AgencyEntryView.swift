import SwiftUI

/// Dedicated, non-staff personal entry. No staff API or privileged tab root
/// becomes reachable from this public entry. Identity-only workspace until later
/// tenant-scoped operating screens are accepted.
@MainActor
struct AgencyEntryView: View {
    let rootPresentation: Bool

    init(rootPresentation: Bool = false) { self.rootPresentation = rootPresentation }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var identity = AgencyIdentityStore()
    @StateObject private var emptyStaffDraft = OperatorSetupStore(owner: "")
    @State private var registration = false
    @State private var email = ""
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var first = ""
    @State private var last = ""
    @State private var code = ""
    @State private var expired = false
    private enum Field: Hashable { case email, code, first, last, password, confirmation }
    @FocusState private var focused: Field?

    var body: some View {
        // Keep the public, signed-out screen independent of UIKit navigation.
        // The persistent host owns session cleanup across login/logout transitions.
        ZStack {
            if let session = identity.session {
                // Only the organizations screen owns the title and bar appearance.
                // Never reuse a navigation controller from another personal session.
                NavigationStack {
                    organizationContent(session)
                        .toolbar {
                            if !rootPresentation {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Закрыть", action: finish)
                                }
                            }
                        }
                }
                .id(session.client.sessionID)
            } else if rootPresentation {
                entryContent
            } else {
                NavigationStack {
                    entryContent
                        .background(BusinessDesign.background)
                        .navigationTitle("Business")
                        .navigationBarTitleDisplayMode(.inline)
                        .businessNavigationSurface()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Закрыть", action: finish)
                            }
                        }
                }
            }
        }
        .background(BusinessDesign.background)
        .interactiveDismissDisabled(identity.busy || identity.session != nil)
        .privacySensitive()
        .onDisappear { identity.close(); clearSecrets() }
        .onChange(of: phase) { _, next in
            if next == .background {
                // Preserve the server challenge while the user retrieves the email code.
                // The authenticated lease still expires at the server-issued deadline.
                clearSecrets()
                if !rootPresentation { identity.close(notice: "Для защиты данных войдите снова.") }
                else { identity.suspendInteractiveAuthentication() }
            } else if next == .active {
                identity.validateForegroundSession()
            }
        }
        .onChange(of: auth.state) { _, next in if !rootPresentation && next != .signedOut { finish() } }
        .onChange(of: identity.registrationCompleted) { _, completed in if completed { registration = false; clearSecrets() } }
        .onChange(of: identity.session?.client.sessionID) { _, _ in clearSecrets(); registration = false }
        .task(id: identity.challenge?.challengeID) {
            expired = false
            guard let challenge = identity.challenge, let end = AgencyIdentityPolicy.serverDate(challenge.expiresAt) else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                guard !Task.isCancelled, identity.challenge?.challengeID == challenge.challengeID else { return }
                expired = true; code = ""
            } catch {}
        }
    }

    private func organizationContent(_ session: AgencyIdentityStore.Session) -> some View {
        PersonalOrganizationsView(client: session.client, initialExpiry: session.expiry,
                                  standalone: true, accountLabel: session.displayName.isEmpty ? session.email : session.displayName,
                                  onSignOut: { identity.close() },
                                  onSessionRejected: { identity.close(notice: "Доступ не подтверждён. Войдите снова.") })
            .environment(\.personalBusinessClient, session.client)
            .environmentObject(emptyStaffDraft)
    }

    private var entryContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.lg) {
                BusinessBrandLogo(width: 150).frame(height: 40, alignment: .leading)
                if focused == nil {
                    BusinessOrbit(diameter: 154, pinnedSymbol: "building.2", isActive: !identity.busy)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                Text(registration ? "Создайте аккаунт" : "Войдите в Business")
                    .font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("business.public.entry.title")
                if AgencyIdentityPolicy.isEnabled {
                    Text(registration ? "Создайте личный аккаунт, затем компанию или примите приглашение." :
                            "Войдите с личной почтой. Выберите компанию, в которой у вас есть доступ.")
                        .foregroundStyle(BusinessDesign.muted)
                    credentialsCard
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Подключение готовится", systemImage: "lock.shield")
                            .font(BusinessDesign.TypeStyle.title)
                        Text("Сервер личных аккаунтов Business ещё не подключён. Вход через глобального администратора отключён.")
                            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                        if !rootPresentation {
                            Button("Вернуться ко входу", action: finish).buttonStyle(BusinessActionStyle())
                        }
                    }.padding(BusinessDesign.Size.controlInset).businessCard()
                }
            }
            .frame(maxWidth: 620)
            .padding(BusinessDesign.Space.page).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var credentialsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Электронная почта").font(.subheadline.weight(.semibold))
            TextField("name@example.com", text: $email)
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .businessInputSurface().focused($focused, equals: .email).disabled(identity.challenge != nil)
                .accessibilityLabel("Электронная почта").accessibilityIdentifier("business.public.entry.email")
            if registration && identity.challenge != nil {
                Text("Код из письма").font(.subheadline.weight(.semibold))
                TextField("6 цифр", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .businessInputSurface().focused($focused, equals: .code)
                    .onChange(of: code) { _, value in code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
                TextField("Имя", text: $first).textContentType(.givenName).businessInputSurface().focused($focused, equals: .first)
                TextField("Фамилия", text: $last).textContentType(.familyName).businessInputSurface().focused($focused, equals: .last)
            }
            if !registration || identity.challenge != nil {
                Text("Пароль").font(.subheadline.weight(.semibold))
                SecureField(registration ? "От 8 до 128 символов" : "Введите пароль", text: $password)
                    .textContentType(registration ? .newPassword : .password)
                    .businessInputSurface().focused($focused, equals: .password)
                    .accessibilityIdentifier("business.public.entry.password")
                if registration {
                    SecureField("Повторите пароль", text: $repeatPassword).textContentType(.newPassword)
                        .businessInputSurface().focused($focused, equals: .confirmation)
                }
            }
            if let error = identity.error {
                Text(error).font(.footnote).foregroundStyle(BusinessDesign.muted).accessibilityLabel("Состояние: " + error)
            }
            if expired {
                Text("Код истёк. Запросите новый.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if identity.busy { ProgressView("Проверяем доступ…").frame(maxWidth: .infinity) }
            Button(action: submit) { Text(actionTitle) }
                .buttonStyle(BusinessActionStyle()).disabled(!canSubmit)
                .accessibilityIdentifier("business.public.entry.submit")
            if registration, identity.challenge != nil {
                Button("Изменить почту или запросить новый код") {
                    identity.resetRegistration(); clearSecrets()
                }.buttonStyle(BusinessActionStyle(primary: false))
            }
            BusinessInlineDivider()
            Button(registration ? "Уже есть аккаунт? Войти" : "Создать личный аккаунт") {
                identity.resetRegistration(); clearSecrets(); registration.toggle()
            }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("business.public.entry.toggleRegistration")
            Text("Доступ требует подтверждённую почту, пароль и основное устройство.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        .disabled(identity.busy).padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var normalizedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var actionTitle: String {
        if !registration { return "Войти" }
        return identity.challenge == nil ? "Получить код" : "Создать аккаунт"
    }
    private var canSubmit: Bool {
        guard !identity.busy, AgencyIdentityPolicy.validEmail(normalizedEmail) else { return false }
        if !registration { return AgencyIdentityPolicy.validPassword(password) }
        if identity.challenge == nil { return true }
        return !expired && AgencyIdentityPolicy.validCode(code) && AgencyIdentityPolicy.validName(first) &&
            AgencyIdentityPolicy.validName(last) && AgencyIdentityPolicy.validPassword(password) && password == repeatPassword
    }
    private func submit() {
        guard canSubmit, AgencyIdentityPolicy.isEnabled else { return }
        focused = nil
        let secret = password
        let oneTimeCode = code
        clearSecrets()
        if !registration { identity.login(email: normalizedEmail, password: secret) }
        else if identity.challenge == nil { identity.startRegistration(email: normalizedEmail) }
        else { identity.confirmRegistration(email: normalizedEmail, code: oneTimeCode, first: first, last: last, password: secret) }
    }
    private func clearSecrets() { password = ""; repeatPassword = ""; code = "" }
    private func finish() { identity.close(); clearSecrets(); dismiss() }
}
