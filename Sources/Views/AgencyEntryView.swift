import SwiftUI

/// Dedicated, non-staff personal entry. No staff API or privileged tab root
/// becomes reachable from this public entry. Identity-only workspace until later
/// tenant-scoped operating screens are accepted.
@MainActor
struct AgencyEntryView: View {
    let rootPresentation: Bool

    private let onLaunchResolved: (() -> Void)?

    init(rootPresentation: Bool = false, onLaunchResolved: (() -> Void)? = nil) {
        self.rootPresentation = rootPresentation
        self.onLaunchResolved = onLaunchResolved
        _identity = StateObject(wrappedValue: AgencyIdentityStore(persistSession: rootPresentation))
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var auth: AuthStore
    @StateObject private var identity: AgencyIdentityStore
    @State private var sessionsPresented = false
    @StateObject private var emptyStaffDraft = OperatorSetupStore(owner: "")
    @State private var registration = false
    @State private var recovery = false
    @State private var email = ""
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var first = ""
    @State private var last = ""
    @State private var code = ""
    @State private var expired = false
    @State private var companyChoice: AgencyCompanyEntryAction?
    @State private var attemptedCompany = false
    @State private var explicitAccountPage = false
    @State private var returnedFromBackground = false
    @State private var resolvedOrganizationSessionID: UUID?

    private var awaitingCompany: Bool {
        !explicitAccountPage && (!attemptedCompany || identity.busy || identity.companyNeedsRenewal)
    }
    private var startupReady: Bool {
        if identity.restoreState == .retry { return true }
        guard identity.restoreState == .ready else { return false }
        if let session = identity.session { return resolvedOrganizationSessionID == session.client.sessionID }
        if identity.personalSession != nil { return !awaitingCompany }
        return true
    }
    private enum Field: Hashable { case email, code, first, last, password, confirmation }
    @FocusState private var focused: Field?

    var body: some View {
        lifecycleContent
            .onChange(of: startupReady, initial: true) { _, ready in
                if rootPresentation && ready { onLaunchResolved?() }
            }
    }

    private var routeContent: some View {
        // Keep the public, signed-out screen independent of UIKit navigation.
        // The persistent host owns session cleanup across login/logout transitions.
        ZStack {
            if rootPresentation && identity.restoreState != .ready {
                restoreContent
            } else if let session = identity.session {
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
                .background {
                    // Also covers open sheets, document viewers and nested navigation.
                    BusinessScenePrivacyShield(identity: identity)
                        .frame(width: 0, height: 0)
                }
            } else if let account = identity.personalSession {
                if awaitingCompany { BusinessWorkspaceLoadingView() }
                else { companyEntry(account) }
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
    }

    // Workspace has its own foreground membership check. Only watch an
    // authenticated personal profile when there is no company to check.
    private var personalWatchID: UUID? {
        guard rootPresentation, phase == .active, !identity.busy, identity.session == nil else { return nil }
        return identity.personalSession?.id
    }

    private var lifecycleContent: some View {
        routeContent
        .interactiveDismissDisabled(identity.busy || identity.personalSession != nil)
        .privacySensitive()
        .task { if rootPresentation { identity.restore() } }
        .task(id: personalWatchID) {
            guard let id = personalWatchID else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                guard !Task.isCancelled, personalWatchID == id else { return }
                identity.validateForegroundSession()
            }
        }
        .sheet(isPresented: $sessionsPresented) {
            NavigationStack { BusinessSessionsView(personal: identity) }
                .id(identity.personalSession?.id)
        }
        .onDisappear {
            if !rootPresentation { identity.close() }
            clearSecrets()
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                returnedFromBackground = true
                identity.suspendWorkspaceChecks()
                // Preserve the server challenge while the user retrieves the email code.
                // The authenticated lease still expires at the server-issued deadline.
                clearSecrets()
                if !rootPresentation { identity.close(notice: "Для защиты данных войдите снова.") }
                else { identity.suspendInteractiveAuthentication() }
            } else if next == .active {
                identity.validateForegroundSession(recheckRemote: returnedFromBackground)
                identity.resumeWorkspaceChecks()
                returnedFromBackground = false
                if identity.companyNeedsRenewal { attemptedCompany = false }
                openCompanyIfNeeded()
            }
        }
        .onChange(of: auth.state) { _, next in if !rootPresentation && next != .signedOut { finish() } }
        .onChange(of: identity.registrationCompleted) { _, completed in if completed { registration = false; clearSecrets() } }
        .onChange(of: identity.recoveryCompleted) { _, completed in if completed { recovery = false; clearSecrets() } }
        .onChange(of: identity.personalSession?.id) { _, _ in
            if identity.personalSession == nil { sessionsPresented = false }
            clearSecrets(); registration = false; recovery = false; companyChoice = nil; attemptedCompany = false; explicitAccountPage = false; focused = nil
            openCompanyIfNeeded()
        }
        .onChange(of: identity.busy) { _, busy in if !busy { openCompanyIfNeeded() } }
        .onChange(of: identity.session?.client.sessionID) { _, newID in
            clearSecrets(); registration = false
            if newID == nil {
                resolvedOrganizationSessionID = nil
                if identity.companyNeedsRenewal {
                    attemptedCompany = false
                    openCompanyIfNeeded()
                }
            }
        }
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
                                  onSignOut: {
                                      guard identity.session?.client.sessionID == session.client.sessionID else { return }
                                      identity.close()
                                  },
                                  onSessionRejected: {
                                      guard identity.session?.client.sessionID == session.client.sessionID else { return }
                                      identity.closeCompany(notice: "Доступ к компании не подтверждён. Откройте её снова.")
                                      identity.recheckPersonalSession()
                                  },
                                  initialAction: companyChoice,
                                  onPersonalAccount: {
                                      guard identity.session?.client.sessionID == session.client.sessionID else { return }
                                      companyChoice = nil; attemptedCompany = true; explicitAccountPage = true; identity.closeCompany()
                                  },
                                  onOpenSessions: {
                                      guard identity.session?.client.sessionID == session.client.sessionID else { return }
                                      sessionsPresented = true
                                  },
                                  onMembershipSelection: { organization in
                                      let id = session.client.sessionID
                                      guard identity.session?.client.sessionID == id else { return }
                                      identity.watchWorkspace(organization, sessionID: id)
                                  },
                                  onInitialRouteResolved: {
                                      if identity.session?.client.sessionID == session.client.sessionID {
                                          resolvedOrganizationSessionID = session.client.sessionID
                                      }
                                  })
            .environment(\.personalBusinessClient, session.client)
            .environmentObject(emptyStaffDraft)
    }

    private var restoreContent: some View {
        VStack(spacing: 22) {
            BusinessOrbit(diameter: 184.8, pinnedSymbol: "lock.shield", isActive: identity.restoreState == .checking, paletteMode: .platform)
                .accessibilityHidden(true)
            if identity.restoreState == .checking {
                ProgressView()
                Text("Проверяем ваш сеанс…").foregroundStyle(BusinessDesign.muted)
            } else {
                Text("Не удалось проверить сеанс").font(BusinessDesign.TypeStyle.title)
                Text("Проверьте подключение или повторите проверку.")
                    .foregroundStyle(BusinessDesign.muted).multilineTextAlignment(.center)
                Button("Повторить") { identity.restore() }.buttonStyle(BusinessActionStyle())
                Button("Выйти из аккаунта", role: .destructive) { identity.close() }
            }
        }.padding(BusinessDesign.Space.page).frame(maxWidth: 500)
    }

    private var entryContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.lg) {
                if focused == nil {
                    BusinessOrbit(diameter: 184.8, pinnedSymbol: "building.2", isActive: !identity.busy, paletteMode: .platform)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                if AgencyIdentityPolicy.isPersonalIdentityEnabled {
                    modePicker
                }
                Text(recovery ? "Восстановите пароль" : (registration ? "Создайте аккаунт" : "Войдите в Business"))
                    .font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("business.public.entry.title")
                if AgencyIdentityPolicy.isPersonalIdentityEnabled {
                    Text(recovery ? "Получите код на почту и установите новый пароль." : (registration ? "Зарегистрируйтесь с вашей электронной почтой." :
                            "Войдите с электронной почтой и паролем."))
                        .foregroundStyle(BusinessDesign.muted)
                    credentialsCard
                    if rootPresentation && !registration && !recovery && focused == nil {
                        PresentationLink(compact: true).disabled(identity.busy)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Нет подключения", systemImage: "wifi.slash")
                            .font(BusinessDesign.TypeStyle.title)
                        Text("Не удалось настроить защищённое соединение. Обновите приложение.")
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

    // Registration/login grant only the personal account. The user decides
    // which company action to take next; authorization stays with the server.
    private func companyEntry(_ account: AgencyIdentityStore.PersonalSession) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.lg) {
                if focused == nil {
                    BusinessOrbit(diameter: 184.8, pinnedSymbol: "building.2", isActive: !identity.busy, paletteMode: .platform)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                Text("Ваш аккаунт").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("business.public.account.title")
                BusinessOperatorRow(title: account.displayName.isEmpty ? account.email : account.displayName,
                                    subtitle: account.email, symbol: "person.crop.circle", chevron: false)
                Text("Откройте рабочее пространство или управляйте устройствами вашего аккаунта.").foregroundStyle(BusinessDesign.muted)
                Button("Открыть Business") { selectCompany(.existing) }
                    .buttonStyle(BusinessActionStyle(isLoading: identity.busy))
                    .disabled(identity.busy)
                    .accessibilityIdentifier("business.public.company.existing")
                if let error = identity.error {
                    Text(error).font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                Button { sessionsPresented = true } label: {
                    BusinessOperatorRow(title: "Устройства и сеансы", subtitle: "Управление входами", symbol: "laptopcomputer.and.iphone", chevron: true)
                }.buttonStyle(.plain)
                Button("Выйти из аккаунта") { identity.close(); clearSecrets() }
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(identity.busy)
            }
            .frame(maxWidth: 620)
            .padding(BusinessDesign.Space.page).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func openCompanyIfNeeded() {
        guard phase == .active, identity.personalSession != nil, identity.session == nil, !identity.busy, !attemptedCompany, !explicitAccountPage else { return }
        attemptedCompany = true
        selectCompany(.existing)
    }

    private func selectCompany(_ choice: AgencyCompanyEntryAction) {
        guard !identity.busy else { return }
        explicitAccountPage = false
        attemptedCompany = true
        identity.clearCompanyError()
        clearSecrets()
        companyChoice = choice
        // The personal session has already authenticated the user. The company
        // server resolves membership and permissions, with no second password.
        identity.authorizeCompany()
    }

    private var modePicker: some View {
        // System segmented control adapts to Liquid Glass on the current OS.
        // A single email State lives outside both modes, including recovery.
        Picker("Авторизация", selection: Binding(
            get: { registration }, set: { next in
                guard !identity.busy else { return }
                identity.resetRegistration()
                clearSecrets(); recovery = false; registration = next; focused = nil
            })) {
            Text("Вход").tag(false)
            Text("Регистрация").tag(true)
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .accessibilityIdentifier("business.public.entry.mode")
        .disabled(identity.busy)
    }

    private var credentialsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Электронная почта").font(.subheadline.weight(.semibold))
            TextField("Введите электронную почту", text: $email)
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .businessInputSurface().focused($focused, equals: .email).disabled(identity.challenge != nil)
                .accessibilityLabel("Электронная почта").accessibilityIdentifier("business.public.entry.email")
            if (registration || recovery) && identity.challenge != nil {
                Text("Код из письма").font(.subheadline.weight(.semibold))
                TextField("6 цифр", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .businessInputSurface().focused($focused, equals: .code)
                    .onChange(of: code) { _, value in code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
                if registration {
                TextField("Имя", text: $first).textContentType(.givenName).businessInputSurface().focused($focused, equals: .first)
                TextField("Фамилия", text: $last).textContentType(.familyName).businessInputSurface().focused($focused, equals: .last)
                } else {
                    Text("Если к этой почте привязан аккаунт Business, код будет отправлен.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
            }
            if (!registration && !recovery) || identity.challenge != nil {
                Text(recovery ? "Новый пароль" : "Пароль").font(.subheadline.weight(.semibold))
                SecureField((registration || recovery) ? "От 8 до 128 символов" : "Введите пароль", text: $password)
                    .textContentType((registration || recovery) ? .newPassword : .password)
                    .businessInputSurface().focused($focused, equals: .password)
                    .accessibilityIdentifier("business.public.entry.password")
                if registration || recovery {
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
            Button(action: submit) { Text(actionTitle) }
                .buttonStyle(BusinessActionStyle(isLoading: identity.busy)).disabled(!canSubmit)
                .accessibilityIdentifier("business.public.entry.submit")
            if (registration || recovery), identity.challenge != nil {
                Button("Изменить почту или запросить новый код") {
                    identity.resetRegistration(); clearSecrets()
                }.buttonStyle(BusinessActionStyle(primary: false))
            }
            if !registration {
                Button(recovery ? "Вернуться ко входу" : "Забыли пароль?") {
                    identity.resetRegistration(); clearSecrets(); recovery.toggle(); focused = nil
                }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("business.public.entry.recovery")
            }
        }
        .disabled(identity.busy).padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var normalizedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var actionTitle: String {
        if recovery { return identity.challenge == nil ? "Получить код" : "Изменить пароль и войти" }
        if !registration { return "Войти" }
        return identity.challenge == nil ? "Получить код" : "Создать аккаунт"
    }
    private var canSubmit: Bool {
        guard !identity.busy, AgencyIdentityPolicy.validEmail(normalizedEmail) else { return false }
        if !registration && !recovery { return AgencyIdentityPolicy.validPassword(password) }
        if identity.challenge == nil { return true }
        return !expired && AgencyIdentityPolicy.validCode(code) && (!registration || (AgencyIdentityPolicy.validName(first) && AgencyIdentityPolicy.validName(last))) && AgencyIdentityPolicy.validPassword(password) && password == repeatPassword
    }
    private func submit() {
        guard canSubmit, AgencyIdentityPolicy.isPersonalIdentityEnabled else { return }
        focused = nil
        let secret = password
        let oneTimeCode = code
        clearSecrets()
        if recovery {
            if identity.challenge == nil { identity.startRecovery(email: normalizedEmail) }
            else { identity.confirmRecovery(email: normalizedEmail, code: oneTimeCode, password: secret) }
        } else if !registration { identity.login(email: normalizedEmail, password: secret) }
        else if identity.challenge == nil { identity.startRegistration(email: normalizedEmail) }
        else { identity.confirmRegistration(email: normalizedEmail, code: oneTimeCode, first: first, last: last, password: secret) }
    }
    private func clearSecrets() { password = ""; repeatPassword = ""; code = "" }
    private func finish() { identity.close(); clearSecrets(); dismiss() }
}

/// A single neutral routing state, separate from authentication and company creation.
struct BusinessWorkspaceLoadingView: View {
    var body: some View {
        VStack(spacing: 18) {
            ProgressView()
            Text("Открываем рабочее пространство").font(.subheadline)
                .foregroundStyle(BusinessDesign.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BusinessDesign.background)
        .accessibilityElement(children: .combine)
    }
}
