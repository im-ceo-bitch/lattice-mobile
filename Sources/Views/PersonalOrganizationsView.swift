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
    var onOpenSessions: (() -> Void)? = nil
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
    @State private var role = API.Role.viewer
    @State private var token = ""
    @State private var issued: String?
    @State private var notice: String?
    @State private var job: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var loaded = false
    @State private var initialBootstrapped = false
    @State private var creationStep = 0
    @State private var onboarding = API.Workspace()
    @State private var branding: API.WorkspaceRecord?
    @State private var brandEdit = API.Workspace()
    @State private var brandEditVersion: Int?
    @State private var morePage: MorePage?
    private enum MorePage: String, Identifiable {
        case company = "Организация", brand = "Фирменный стиль", verification = "Верификация", team = "Команда", catalog = "Каталоги", finance = "Финансы", notifications = "Уведомления", security = "Аккаунт и безопасность"
        var id: String { rawValue }
    }
    private let tabs = ["Главная","Пакеты","Брони","Клиенты","Ещё"]
    private let tabIcons = ["house","square.stack","ticket","person.2","ellipsis"]
    private var activeBrand: AgencyBrandPalette {
        AgencyBrandPalette(createdOrg != nil ? createdBrand?.accent : (selected == nil ? (showCreate && creationStep >= 5 ? onboarding.accent : nil) : branding?.payload?.accent))
    }
    @State private var checkedDomain: String?
    @State private var createdOrg: API.Organization?
    @State private var createdBrand: API.Workspace?
    @State private var activeCTA: String?
    @State private var workspaceSection = 0
    @State private var ownerDataReady = false
    @State private var planCounts: PlanCounts?
    @State private var workspaceNotice: String?
    private struct PlanCounts {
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
        var salesSection = 0
        var id: String { org.id }
    }
    private struct ProfileEdit: Identifiable {
        let org: API.Organization
        let draft: API.Draft?
        var id: String { org.id }
    }
    private enum Change {
        case transfer(API.Organization, OperatorSetup, Int)
        case member(API.Organization, API.Member, API.Role?)
        var question: String {
            switch self {
            case let .transfer(org, draft, version):
                return "Передать сохранённую анкету «\(draft.trimmedName)» без логотипа в «\(org.name)»? Версия на сервере · \(version). Локальная копия сохранится."
            case let .member(org, member, role):
                return "\(org.name) · \(member.recipient.hasPrefix("code:") ? "Участник по коду" : member.recipient) · \(role?.title ?? "Отозвать доступ")?"
            }
        }
    }
    private var sessionValid: Bool {
        current?.sessionID == client.sessionID &&
        (standalone || (!lock.isLocked && auth.user?.login == client.workspaceLogin))
    }
    private var valid: Bool { sessionValid && phase == .active }
    private var validName: Bool {
        AgencyIdentityPolicy.validCompany(name: name, slug: slug)
    }
    private var canCheckDomain: Bool {
        AgencyIdentityPolicy.validCompanyName(name) && AgencyIdentityPolicy.validDomainLabel(slug)
    }
    private var pageTitle: String {
        if createdOrg != nil { return "Компания создана" }
        if selected != nil { return morePage?.rawValue ?? tabs[workspaceSection] }
        if showCreate { return "Новая компания" }
        if showJoin { return "Приглашение" }
        return "Организации"
    }
    var body: some View {
        Group {
            if valid, selected != nil, standalone, issued == nil, createdOrg == nil {
                TabView(selection: $workspaceSection) {
                    ForEach(tabs.indices, id: \.self) { index in
                        contentScroll(tab: index)
                            .tabItem { Label(tabs[index], systemImage: tabIcons[index]) }
                            .tag(index)
                    }
                }
                .onChange(of: workspaceSection) { _, next in
                    if next != 4 { morePage = nil }
                    notice = nil
                }
            } else {
                contentScroll()
            }
        }
        .privacySensitive().background(BusinessDesign.background)
        .navigationTitle(pageTitle).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .onChange(of: sessionValid) { _, value in if !value { reset() } }
        .onChange(of: phase) { _, next in
            if next == .background {
                password = ""; token = ""; issued = nil
                if !standalone { reset() }
                else if job != nil {
                    generation = UUID()
                    job?.cancel()
                    job = nil
                    activeCTA = nil
                    loaded = false
                }
            }
        }
        .onDisappear { reset() }
        .task(id: valid) {
            guard standalone, valid else { return }
            if !initialBootstrapped, let initialExpiry, initialExpiry > Date(), expiry == nil {
                initialBootstrapped = true
                showCreate = initialAction == .create
                showJoin = initialAction == .join
                expiry = initialExpiry
            }
            if let expiry, expiry > Date(), !loaded, job == nil { reload() }
        }
        .sheet(item: $editProfile) { item in
            AgencyCompanyDraftEditor(client: client, org: item.org, remote: item.draft,
                                     valid: { valid && selected?.id == item.org.id && (expiry ?? .distantPast) > Date() },
                                     onSaved: { reload() }).agencyBrand(activeBrand)
        }
        .sheet(item: $planning, onDismiss: reload) { item in
            AgencyPlanningView(client: client, org: item.org, expiresAt: item.expiresAt, initialSection: item.planSection, initialCreate: item.createProduct,
                valid: { valid && standalone && selected?.id == item.org.id && expiry == item.expiresAt })
                .id(client.sessionID.uuidString + ":" + item.org.id).agencyBrand(activeBrand)
        }
        .sheet(item: $sales, onDismiss: reload) { item in
            AgencySalesView(client: client, org: item.org, expiresAt: item.expiresAt, openManagement: item.startsManagement, initialSection: item.salesSection,
                valid: { valid && standalone && selected?.id == item.org.id && expiry == item.expiresAt })
                .id(client.sessionID.uuidString + ":sales:" + item.org.id).agencyBrand(activeBrand)
        }
        .task(id: expiry) {
            guard let end = expiry else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                if !Task.isCancelled && expiry == end { reset() }
            } catch {}
        }
        .alert(confirm?.question ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { change in
            Button("Подтвердить") { apply(change) }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Отказаться от сохранённого запроса?", isPresented: $discardConfirmation, titleVisibility: .visible) {
            Button("Отказаться", role: .destructive) { if let pending { discard(pending) } }
        } message: {
            Text("Компания могла быть создана. Проверьте список организаций, прежде чем начинать ещё один запрос.")
        }
        .agencyBrand(activeBrand)
    }

    private func contentScroll(tab: Int? = nil) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if valid {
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
                        if let issued {
                            Text("Код действует 24 часа и принимается один раз. Отправьте его только выбранному сотруднику.").font(.subheadline)
                            Text(issued).textSelection(.enabled).font(.body.monospaced())
                            ShareLink(item: "Приглашение в iumrah Business: " + issued).buttonStyle(BusinessActionStyle(primary: false))
                            action("Скрыть код") { self.issued = nil; reload() }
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
            }.disabled(job != nil).padding(18).businessAdaptiveReadableWidth()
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
        Text("Мои организации").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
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
                        BusinessOperatorRow(title: org.name, subtitle: org.role.title + " · " + (org.domainAddress ?? org.slug), symbol: "building.2")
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
        name = ""; slug = ""; onboarding = API.Workspace(); checkedDomain = nil; notice = nil
    }

    private let stepTitles = ["Добро пожаловать", "Название компании", "Расположение", "Адрес компании", "Логотип агентства", "Фирменный цвет", "Контакты", "Проверьте данные"]
    @ViewBuilder private var creationWizard: some View {
        Text("Шаг \(creationStep+1) из \(stepTitles.count)").font(.footnote.weight(.semibold)).foregroundStyle(BusinessDesign.muted)
        ProgressView(value: Double(creationStep+1), total: Double(stepTitles.count)).tint(activeBrand.tint)
        Text(stepTitles[creationStep]).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        switch creationStep {
        case 0:
            BusinessOrbit(diameter: 176, paletteMode: .platform)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Text("iUmrah Business — рабочее пространство туристического агентства. Здесь вы организуете умра-пакеты, управляете поездками и командой. Мы подготовим профиль вашей компании и два адреса в экосистеме iUmrah. Проверку организации вы пройдёте после настройки.")
                .font(.body).foregroundStyle(BusinessDesign.muted)
            action("Начать настройку") { creationStep = 1 }
        case 1:
            Text("Используйте название, под которым клиенты знают ваше агентство.").foregroundStyle(BusinessDesign.muted)
            TextField("Safari Travel", text: $name).businessInputSurface().textContentType(.organizationName)
                .accessibilityIdentifier("business.company.name")
            action("Продолжить") {
                if slug.isEmpty { slug = AgencyIdentityPolicy.normalizedDomainLabel(name) }
                creationStep = 2
            }.disabled(!AgencyIdentityPolicy.validCompanyName(name))
        case 2:
            Text("Укажите страну, город и основную валюту работы агентства.").foregroundStyle(BusinessDesign.muted)
            locationFields($onboarding)
            action("Продолжить") { creationStep = 3 }.disabled(!onboarding.locationValid)
        case 3:
            Text("Один идентификатор закрепляет сразу оба адреса агентства. Доступность проверяется окончательно при создании компании.")
                .foregroundStyle(BusinessDesign.muted)
            TextField("safaritravel", text: $slug).autocorrectionDisabled().textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable).businessInputSurface().accessibilityIdentifier("business.company.slug")
                .onChange(of: slug) { _, value in
                    let normalized = AgencyIdentityPolicy.normalizedDomainLabel(value)
                    if normalized != value { slug = normalized }
                    checkedDomain = nil; notice = nil
                }
            domainRows(slug.isEmpty ? "safaritravel" : slug)
            action("Проверить и продолжить") { checkDomain() }.disabled(!canCheckDomain)
        case 4:
            Text("Загрузите логотип вашего туристического агентства. Он будет связан с организацией и доступен для дальнейшей персонализации.").foregroundStyle(BusinessDesign.muted)
            AgencyLogoPicker(logo: $onboarding.logo).padding(BusinessDesign.Size.controlInset).businessCard()
            action("Продолжить") { creationStep = 5 }.disabled(onboarding.logo.isEmpty)
        case 5:
            Text("Выберите акцентный цвет компании. Он будет использоваться в Business и сохранён для будущего клиентского интерфейса.").foregroundStyle(BusinessDesign.muted)
            AgencyAccentFields(accent: $onboarding.accent)
            action("Продолжить") { creationStep = 6 }.disabled(AgencyBrandPalette(onboarding.accent).hex == nil)
        case 6:
            Text("Укажите рабочие контакты агентства, а не данные личного аккаунта.").foregroundStyle(BusinessDesign.muted)
            contactFields($onboarding)
            action("Продолжить") { creationStep = 7 }.disabled(!onboarding.contactValid)
        default:
            VStack(alignment: .leading, spacing: 12) {
                HStack { AgencyLogoView(encoded: onboarding.logo); Text(name).font(.headline) }
                LabeledContent("Расположение", value: onboarding.city + ", " + onboarding.country)
                LabeledContent("Валюта", value: onboarding.currency)
                LabeledContent("Цвет", value: onboarding.accent)
                LabeledContent("Почта", value: onboarding.email)
                LabeledContent("Телефон", value: onboarding.phone)
                BusinessInlineDivider()
                domainRows(slug)
                Label("Проверка компании после создания", systemImage: "checkmark.shield").font(.footnote)
                Text("Адреса резервируются в Business; публичный сайт подключается отдельным релизом.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            action("Создать компанию") {
                guard checkedDomain == slug, canCheckDomain, onboarding.valid else { return }
                create(API.Creation(name: name.trimmingCharacters(in: .whitespacesAndNewlines), slug: slug, requestID: UUID(), workspace: onboarding))
            }.disabled(!onboarding.valid || checkedDomain != slug || !canCheckDomain)
                .accessibilityIdentifier("business.company.confirm")
        }
        Button(creationStep == 0 ? "Все организации" : "Назад") {
            notice = nil
            if creationStep == 0 { showCreate = false }
            else { creationStep -= 1 }
        }.buttonStyle(BusinessActionStyle(primary: false))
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
            checkedDomain = label; creationStep = 4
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
        Text("Компания создана").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        BusinessOperatorRow(title: org.name, subtitle: org.domainAddresses.joined(separator: " · "), symbol: "building.2", chevron: false)
        Text("Ваше рабочее пространство готово. Проверка организации выполняется отдельно в разделе «Ещё».")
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
        Text("Используйте код приглашения от владельца компании.").foregroundStyle(BusinessDesign.muted)
        SecureField("Код приглашения", text: $token).businessInputSurface()
        action("Принять приглашение") {
            let value = token
            run(refreshAfter: false) {
                let joinedID = try await client.accept(value)
                let confirmed = try await client.organizations()
                try Task.checkCancellation()
                guard valid, let joined = confirmed.first(where: { $0.id == joinedID && $0.role != .owner }) else {
                    throw API.Fault.unavailable
                }
                organizations = confirmed; loaded = true; token = ""
                try await open(joined)
                showJoin = false
            }
        }.disabled(!AgencyIdentityPolicy.validSecret(token))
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
        if tab == 4, let page = morePage {
            Button { morePage = nil; notice = nil } label: {
                Label("Ещё", systemImage: "chevron.left").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            moreContent(page, org: org)
        } else {
            HStack(spacing: 12) {
                AgencyLogoView(encoded: branding?.payload?.logo ?? "")
                VStack(alignment: .leading, spacing: 4) {
                    Text(org.name).font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
                    Text(org.role.title).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    if org.verification == .verified {
                        Label("iumrah Verified", systemImage: "checkmark.seal.fill").font(.caption.weight(.semibold)).foregroundStyle(Color.blue)
                    }
                }
                Spacer(minLength: 0)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            if let workspaceNotice { Text(workspaceNotice).font(.footnote).foregroundStyle(BusinessDesign.muted) }
            if !standalone {
                BusinessHeaderPills(labels: tabs, selected: workspaceSection) { workspaceSection = $0; morePage = nil }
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
        Text("Обзор").font(BusinessDesign.TypeStyle.hero)
        if let planCounts {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                workspaceMetric("Пакеты", planCounts.products, symbol: "square.stack")
                workspaceMetric("Выезды", planCounts.departures, symbol: "airplane.departure")
            }
        } else {
            BusinessOperatorRow(title: "Планирование", subtitle: "Показатели пока недоступны", symbol: "chart.bar", chevron: false)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }
        if org.role == .owner && org.verification != .verified {
            workspaceLink("Верификация компании", subtitle: org.verification?.title ?? "Статус неизвестен", symbol: "checkmark.shield") {
                workspaceSection = 4; morePage = .verification
            }
        }
        if org.role == .owner && org.workspaceReady != 1 {
            workspaceLink("Настроить организацию", subtitle: "Логотип, цвет и оба адреса", symbol: "paintpalette") { openMore(.brand, org: org) }
        }
        if standalone, AgencyPlanningContract.canEdit(role: org.role.rawValue, legal: org.legal), let expiry {
            action("Создать пакет") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products, createProduct: true) }
        }
        Text("Ближайшие выезды").font(BusinessDesign.TypeStyle.section)
        if let counts = planCounts {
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
        } else { Text("Даты выездов пока не получены.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
        Text("Календарь и задачи").font(BusinessDesign.TypeStyle.section)
        if standalone, API.agencyManagementEnabled, AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal), let expiry {
            workspaceLink("Календарь, задачи и история", subtitle: "Управление поездками", symbol: "calendar") {
                sales = PlanningAccess(org: org, expiresAt: expiry, startsManagement: true)
            }
        } else {
            BusinessOperatorRow(title: "Операционный календарь", subtitle: "Подключение ещё не завершено", symbol: "calendar", chevron: false)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }
    }
    @ViewBuilder private func packages(_ org: API.Organization) -> some View {
        Text("Пакеты и выезды").font(BusinessDesign.TypeStyle.hero)
        if standalone, AgencyPlanningContract.canEdit(role: org.role.rawValue, legal: org.legal), let expiry {
            workspaceLink("Индивидуальные пакеты", subtitle: "Продукты и программа поездки", symbol: "square.stack") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .products) }
            workspaceLink("Групповые выезды", subtitle: "Даты, группы и ресурсы", symbol: "person.3") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .groups) }
            workspaceLink("Архив", subtitle: "Архивированные планы", symbol: "archivebox") { planning = PlanningAccess(org: org, expiresAt: expiry, planSection: .archive) }
        } else { Text("Для этой роли редактирование планов недоступно.").foregroundStyle(BusinessDesign.muted) }
    }
    @ViewBuilder private func commercial(_ org: API.Organization, clients: Bool) -> some View {
        Text(clients ? "Клиенты" : "Бронирования").font(BusinessDesign.TypeStyle.hero)
        if standalone, API.agencySalesEnabled, AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal), let expiry {
            workspaceLink(clients ? "CRM агентства" : "Реестр броней", subtitle: "Записи вашей организации", symbol: clients ? "person.2" : "ticket") {
                sales = PlanningAccess(org: org, expiresAt: expiry, salesSection: clients ? 3 : 2)
            }
        } else {
            ContentUnavailableView(clients ? "CRM пока недоступна" : "Бронирования пока недоступны",
                systemImage: clients ? "person.2" : "ticket",
                description: Text("Этот раздел появится после подключения коммерческих функций для вашей роли. Данные не имитируются."))
        }
    }
    private func workspaceLink(_ title: String, subtitle: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            BusinessOperatorRow(title: title, subtitle: subtitle, symbol: symbol, symbolColor: activeBrand.tint)
                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }.buttonStyle(.plain)
    }
    @ViewBuilder private func moreMenu(_ org: API.Organization) -> some View {
        Text("Управление").font(BusinessDesign.TypeStyle.hero)
        workspaceLink("Организация", subtitle: "Профиль и адреса", symbol: "building.2") { openMore(.company, org: org) }
        workspaceLink("Фирменный стиль", subtitle: "Логотип и основной цвет", symbol: "paintpalette") { openMore(.brand, org: org) }
        workspaceLink("Верификация", subtitle: org.verification?.title ?? "Статус неизвестен", symbol: "checkmark.shield") { openMore(.verification, org: org) }
        if org.role == .owner { workspaceLink("Команда", subtitle: "Роли и приглашения по коду", symbol: "person.2") { openMore(.team, org: org) } }
        workspaceLink("Каталоги", subtitle: "Продукты и ресурсы", symbol: "list.bullet.rectangle") { openMore(.catalog, org: org) }
        workspaceLink("Финансы", subtitle: "Состояние подключения", symbol: "creditcard") { openMore(.finance, org: org) }
        workspaceLink("Уведомления", subtitle: "Состояние подключения", symbol: "bell") { openMore(.notifications, org: org) }
        workspaceLink("Аккаунт и безопасность", subtitle: "Сеанс и выход", symbol: "lock.shield") { openMore(.security, org: org) }
        if organizations.count > 1 { Button("Выбрать существующую организацию") { clearSelection() }.buttonStyle(BusinessActionStyle(primary: false)) }
    }
    private func openMore(_ page: MorePage, org: API.Organization) {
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
        workspaceSection = 4; morePage = page
    }
    @ViewBuilder private func moreContent(_ page: MorePage, org: API.Organization) -> some View {
        Text(page.rawValue).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        switch page {
        case .company: companySettings(org)
        case .brand:
            if org.role == .owner, let record = branding {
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
                Text("Изменять фирменный стиль может владелец.").foregroundStyle(BusinessDesign.muted)
            } else { Text("Настройки не получены. Потяните вниз для обновления.").foregroundStyle(BusinessDesign.muted) }
        case .verification:
            Label(org.verification?.title ?? "Статус неизвестен", systemImage: "checkmark.shield")
                .font(.headline).foregroundStyle(org.verification == .verified ? Color.blue : BusinessDesign.ink)
            Text("Верификация проводится после онбординга. Для проверки потребуются корректные сведения организации. Подача документов пока не подключена; статус показывается непосредственно из backend.")
                .foregroundStyle(BusinessDesign.muted)
            if org.role == .owner && ownerDataReady {
                workspaceLink("Анкета организации", subtitle: "Проверить сведения", symbol: "list.bullet.rectangle") { editProfile = ProfileEdit(org: org, draft: remote) }
            }
        case .team:
            if org.role == .owner && ownerDataReady { team(org) }
            else { Text("Команда не подтверждена. Потяните вниз для обновления.").foregroundStyle(BusinessDesign.muted) }
        case .catalog:
            Text("Каталог планов и ресурсов компании доступен в разделе пакетов. Внешние коммерческие каталоги подключаются отдельно.").foregroundStyle(BusinessDesign.muted)
            action("Открыть пакеты") { workspaceSection = 1; morePage = nil }
        case .finance:
            ContentUnavailableView("Финансовый модуль пока недоступен", systemImage: "creditcard", description: Text("Платежи не активированы для этого рабочего пространства."))
        case .notifications:
            ContentUnavailableView("Уведомления пока недоступны", systemImage: "bell", description: Text("Персональные уведомления организации ещё не подключены."))
        case .security:
            BusinessOperatorRow(title: accountLabel.isEmpty ? "Business-аккаунт" : accountLabel, subtitle: org.role.title, symbol: "person.crop.circle", chevron: false)
            if let expiry { LabeledContent("Доступ до", value: expiry.formatted()) }
            if let onOpenSessions {
                workspaceLink("Устройства и сеансы", subtitle: "Управление входами", symbol: "laptopcomputer.and.iphone", perform: onOpenSessions)
            }
            if let onSignOut {
                Button("Выйти из Business") { reset(); onSignOut() }.buttonStyle(BusinessActionStyle(primary: false))
            }
        }
    }
    @ViewBuilder private func companySettings(_ org: API.Organization) -> some View {
        domainRows(org.slug)
        Text(org.workspaceReady == 1 ? "Оба адреса закреплены в Business. Публичный сайт подключается отдельно." : "Завершите настройку фирменного стиля, чтобы подтвердить оба адреса.").font(.footnote).foregroundStyle(BusinessDesign.muted)
        if org.role == .admin || org.role == .owner {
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

    @ViewBuilder private func team(_ org: API.Organization) -> some View {
        if members.isEmpty { Text("Приглашений нет. Владелец не входит в список приглашений.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
        ForEach(members) { member in
            VStack(alignment: .leading, spacing: 8) {
                Text(member.recipient.hasPrefix("code:") ? (member.member == nil ? "Приглашение по коду" : "Сотрудник " + String(member.id.suffix(6))) : member.recipient).font(.headline)
                let deadline = Date(timeIntervalSince1970: Double(member.expiry))
                Text(member.role.title + " · " + (member.member != nil ? "Принято" : deadline <= Date() ? "Истекло" : "До " + deadline.formatted()))
                if member.role != .owner {
                    Menu("Управлять доступом") {
                        if member.member != nil {
                            ForEach(API.Role.allCases.filter { $0 != .owner && $0 != member.role }, id: \.self) { option in
                                Button(option.title) { confirm = .member(org, member, option) }
                            }
                        }
                        Button("Отозвать", role: .destructive) { confirm = .member(org, member, nil) }
                    }.frame(minHeight: 44)
                }
            }
            BusinessInlineDivider()
        }
        Text("Выберите роль и отправьте одноразовый код сотруднику.").font(.subheadline).foregroundStyle(BusinessDesign.muted)
        Picker("Роль", selection: $role) {
            ForEach(API.Role.allCases.filter { $0 != .owner }, id: \.self) { option in Text(option.title).tag(option) }
        }
        action("Создать приглашение") {
            run {
                let code = try await client.invite(org, role: role)
                try Task.checkCancellation()
                issued = code
            }
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title) {
            guard job == nil else { return }
            activeCTA = title
            perform()
            if job == nil { activeCTA = nil }
        }.buttonStyle(BusinessActionStyle(isLoading: job != nil && activeCTA == title))
    }
    private func apply(_ change: Change) {
        switch change {
        case let .member(org, member, next):
            run { try await client.update(member, in: org, role: next) }
        case let .transfer(org, draft, version):
            guard !standalone, auth.user?.role.lowercased() == "superadmin", setup.saved == draft else { return }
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
            guard valid, let org = confirmed.first(where: { $0.id == createdID && $0.role == .owner }),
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
            createdOrg = org
            createdBrand = value.workspace
            showCreate = false; showJoin = false; checkedDomain = nil
            try Task.checkCancellation()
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
    @MainActor private func open(_ org: API.Organization) async throws {
        // The directory is authoritative for tenant and role. Optional reads
        // cannot prevent an otherwise confirmed company from opening.
        try Task.checkCancellation()
        guard valid, (expiry ?? .distantPast) > Date() else { throw API.Fault.login }
        let sameCompany = selected?.id == org.id && selected?.role == org.role
        let changedVersion = selected?.version != org.version
        if !sameCompany || changedVersion { name = org.name; slug = org.slug }
        selected = org
        if !sameCompany {
            workspaceSection = 0; morePage = nil; branding = nil
            members = []; remote = nil; ownerDataReady = false; planCounts = nil
        }
        workspaceNotice = nil
        if standalone {
            do {
                let currentBrand = try await client.workspace(org)
                try Task.checkCancellation()
                guard valid, selected?.id == org.id else { throw API.Fault.login }
                branding = currentBrand
            } catch {
                try Task.checkCancellation()
                if let fault = error as? API.Fault {
                    switch fault { case .login, .denied: throw error; default: break }
                }
                workspaceNotice = "Фирменный стиль не получен. Потяните вниз для обновления."
            }
        }
        if org.role == .owner {
            do {
                async let people = client.team(org)
                async let draft = client.draft(org)
                let (newMembers, newDraft) = try await (people, draft)
                try Task.checkCancellation()
                guard valid, selected?.id == org.id else { throw API.Fault.login }
                members = newMembers; remote = newDraft; ownerDataReady = true
            } catch {
                try Task.checkCancellation()
                if let fault = error as? API.Fault {
                    switch fault { case .login, .denied: throw error; default: break }
                }
                ownerDataReady = false
                workspaceNotice = "Часть данных компании не обновлена. Показаны последние подтверждённые данные."
            }
        }
        if standalone, AgencyPlanningContract.canEdit(role: org.role.rawValue, legal: org.legal) {
            do {
                let plans = try await client.remotePlans(in: org)
                try Task.checkCancellation()
                guard valid, selected?.id == org.id else { throw API.Fault.login }
                let activeProducts = plans.products.filter { !$0.archived }
                let activeDepartures = plans.departures.filter { !$0.archived }
                let next = activeDepartures.filter { $0.startDate >= Calendar.current.startOfDay(for: Date()) }
                    .sorted { $0.startDate < $1.startDate }
                planCounts = PlanCounts(products: activeProducts.count, departures: activeDepartures.count,
                    incomplete: activeProducts.filter { !AgencyPlanningContract.canStartDeparture($0) }.count,
                    upcoming: Array(next.prefix(3)))
            } catch {
                try Task.checkCancellation()
                if let fault = error as? API.Fault {
                    switch fault { case .login, .denied: throw error; default: break }
                }
                workspaceNotice = "Не все данные рабочей области обновлены. Потяните вниз, чтобы повторить."
            }
        }
    }
    private func clearSelection() {
        selected = nil
        workspaceSection = 0; morePage = nil; branding = nil; brandEditVersion = nil; brandEdit = API.Workspace(); planCounts = nil; ownerDataReady = false; workspaceNotice = nil
        members = []
        remote = nil
        name = ""
        slug = ""
        recipient = ""
        role = .viewer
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
    private func reload() { run { } }

    private func run(refreshAfter: Bool = true, _ operation: @escaping @MainActor () async throws -> Void) {
        guard valid, job == nil, expiry == nil || (expiry ?? .distantPast) > Date() else { return }
        if standalone, expiry == nil { return }
        let key = generation
        notice = nil
        job = Task { @MainActor in
            defer {
                if generation == key { job = nil; activeCTA = nil }
            }
            do {
                try Task.checkCancellation()
                try await operation()
                guard valid, generation == key, refreshAfter, issued == nil else { return }
                let previous = selected?.id
                let values = try await client.organizations()
                try Task.checkCancellation()
                guard valid, generation == key else { return }
                organizations = values
                loaded = true
                restoreCreation()
                if let previous {
                    if let org = values.first(where: { $0.id == previous }) { try await open(org) }
                    else { clearSelection(); notice = "Доступ к компании больше не подтверждён." }
                }
                else if standalone && values.count == 1 && pending == nil && createdOrg == nil {
                    showCreate = false; showJoin = false
                    try await open(values[0])
                } else if standalone && values.isEmpty && pending != nil {
                    showCreate = true; showJoin = false
                }
            } catch {
                guard valid, generation == key, !Task.isCancelled else { return }
                switch error as? API.Fault {
                case .login:
                    reset()
                    if standalone { (onSessionRejected ?? onSignOut)?() }
                    else { notice = "Войдите снова в личный аккаунт." }
                case .denied:
                    reset()
                    if standalone { (onSessionRejected ?? onSignOut)?() }
                    else { notice = "Проверьте доступ к компании и войдите в личный аккаунт заново." }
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
