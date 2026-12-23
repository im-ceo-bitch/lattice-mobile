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
    @State private var didAutoOpen = false
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var confirm: Change?
    @State private var editProfile: ProfileEdit?
    @State private var planning: PlanningAccess?
    @State private var sales: PlanningAccess?
    private struct PlanningAccess: Identifiable {
        let org: API.Organization
        let expiresAt: Date
        var startsManagement = false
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
                return "\(org.name) · \(member.recipient) · \(role?.title ?? "Отозвать доступ")?"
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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if valid {
                    if standalone, !accountLabel.isEmpty {
                        HStack {
                            BusinessOperatorRow(title: accountLabel, subtitle: "Личный аккаунт", symbol: "person.crop.circle", chevron: false)
                            Spacer(minLength: 0)
                        }
                    }
                    if !standalone {
                        Text("Персональный доступ Kepler").font(.footnote).foregroundStyle(.secondary)
                    }
                    if job != nil { ProgressView("Проверяем данные…") }
                    if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                    if let expiry, expiry > Date() {
                        Text("Доступ до \(expiry.formatted(date: .omitted, time: .standard))").font(.caption)
                        if let issued {
                            Text("Код действует 24 часа и предназначен только для указанной почты сотрудника.").font(.subheadline)
                            Text(issued).textSelection(.enabled).font(.body.monospaced())
                            ShareLink(item: "Приглашение в iumrah Business: " + issued).buttonStyle(BusinessActionStyle(primary: false))
                            action("Скрыть код") { self.issued = nil; reload() }
                        } else if let selected {
                            details(selected)
                        } else {
                            directory
                        }
                        if let onSignOut {
                            Button("Выйти из личного аккаунта") { reset(); onSignOut() }
                                .buttonStyle(BusinessActionStyle(primary: false))
                        } else {
                            Button("Закрыть доступ на экране") { reset() }.frame(minHeight: 44)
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
        }.privacySensitive().background(BusinessDesign.background)
        .navigationTitle("Организации").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .onChange(of: sessionValid) { _, value in if !value { reset() } }
        .onChange(of: phase) { _, next in
            if next == .background {
                password = ""; token = ""; issued = nil
                if !standalone { reset() }
                else if job != nil {
                    generation = UUID()
                    job?.cancel()
                    job = nil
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
                                     onSaved: { reload() })
        }
        .sheet(item: $planning) { item in
            AgencyPlanningView(client: client, org: item.org, expiresAt: item.expiresAt,
                valid: { valid && standalone && selected?.id == item.org.id && expiry == item.expiresAt })
                .id(client.sessionID.uuidString + ":" + item.org.id)
        }
        .sheet(item: $sales) { item in
            AgencySalesView(client: client, org: item.org, expiresAt: item.expiresAt, openManagement: item.startsManagement,
                valid: { valid && standalone && selected?.id == item.org.id && expiry == item.expiresAt })
                .id(client.sessionID.uuidString + ":sales:" + item.org.id)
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
    }

    @ViewBuilder private var directory: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Мои организации").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button { reload() } label: { Image(systemName: "arrow.clockwise").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("Обновить список")
        }
        if loaded {
            if organizations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Начните с компании").font(BusinessDesign.TypeStyle.title)
                    Text("Создайте агентство или примите приглашение от владельца.")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
            }
            ForEach(organizations) { org in
                Button {
                    run { try await open(org) }
                } label: {
                    HStack(spacing: 4) {
                        BusinessOperatorRow(title: org.name, subtitle: org.role.title + " · " + org.slug, symbol: "building.2")
                        if org.verification == .verified {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.blue)
                                .accessibilityLabel("iumrah Verified")
                        }
                    }.padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain)
            }
            if let pending {
                Text("Проверьте, появилась ли «\(pending.name)» в списке. При необходимости повторите исходный запрос.")
                action("Повторить запрос") { create(pending) }.disabled(!journalAvailable && standalone)
                Button("Удалить сохранённый запрос") { discard(pending) }
                    .frame(minHeight: 44).disabled(!journalAvailable && standalone)
            } else if !standalone || journalAvailable {
                DisclosureGroup("Новая организация", isExpanded: $showCreate) {
                    fields
                    action("Создать компанию") { create(API.Creation(name: name.trimmingCharacters(in: .whitespacesAndNewlines), slug: slug, requestID: UUID())) }.disabled(!validName)
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            } else {
                Text("Создание компании временно закрыто: не удалось проверить сохранённый запрос. Обновите список.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            DisclosureGroup("Принять приглашение", isExpanded: $showJoin) {
                SecureField("Код приглашения", text: $token).businessInputSurface()
                action("Принять") {
                    let value = token
                    token = ""
                    run { let joinedID = try await client.accept(value)
                        let confirmed = try await client.organizations()
                        try Task.checkCancellation()
                        guard valid, let joined = confirmed.first(where: { $0.id == joinedID && $0.role != .owner }) else {
                            throw API.Fault.unavailable
                        }
                        organizations = confirmed
                        loaded = true
                        try await open(joined) }
                }.disabled(!AgencyIdentityPolicy.validSecret(token))
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
    }

    @ViewBuilder private var fields: some View {
        TextField("Название", text: $name).businessInputSurface()
        TextField("Идентификатор компании", text: $slug).autocorrectionDisabled().textInputAutocapitalization(.never).businessInputSurface()
        if validName { Text(slug).font(.subheadline.weight(.semibold)) }
        Text("Строчные латинские буквы, цифры и внутренние дефисы. Идентификатор должен быть уникальным; сайт не публикуется автоматически.").font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    @ViewBuilder private func details(_ org: API.Organization) -> some View {
        Button("Все организации") { clearSelection() }.frame(minHeight: 44)
        VStack(alignment: .leading, spacing: 8) {
            Text(org.name).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            Text(org.role.title + " · " + org.slug).font(.subheadline)
            if org.verification == .verified {
                Label("iumrah Verified", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.blue)
            } else {
                Text(org.verification?.title ?? "Статус проверки неизвестен")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
        if standalone, API.agencyManagementEnabled, AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal), let expiry {
            Button { sales = PlanningAccess(org: org, expiresAt: expiry, startsManagement: true) } label: {
                BusinessOperatorRow(title: "Обзор агентства", subtitle: org.role == .viewer ? "Показатели" : "Календарь, задачи и история", symbol: "chart.bar.xaxis")
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
        if standalone, AgencyPlanningContract.canEdit(role: org.role.rawValue, legal: org.legal), let expiry {
            Button { planning = PlanningAccess(org: org, expiresAt: expiry) } label: {
                BusinessOperatorRow(title: "Туры и выезды", subtitle: "Продукты, программа, группы и ресурсы", symbol: "square.stack")
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
        if standalone, AgencySalesContract.canRead(role: org.role.rawValue, legal: org.legal), let expiry {
            if API.agencySalesEnabled {
                Button { sales = PlanningAccess(org: org, expiresAt: expiry) } label: {
                    BusinessOperatorRow(title: "Продажи и места", subtitle: "Предложения, резервы, реестр", symbol: "ticket")
                        .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain)
            }
        }
        if org.role == .admin || org.role == .owner {
            DisclosureGroup("Изменить данные") {
                fields
                action("Сохранить") {
                    run { try await client.edit(org, name: name, slug: slug) }
                }.disabled(!validName || (org.name == name && org.slug == slug))
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        if org.role == .owner {
            Text("О компании").font(BusinessDesign.TypeStyle.section)
            if let remote { Text("\(remote.payload.name) · \(remote.payload.country)").font(.subheadline) }
            else { Text("Добавьте страну и контактные данные. Остальное можно дополнить позже.").font(.subheadline).foregroundStyle(BusinessDesign.muted) }
            Button { editProfile = ProfileEdit(org: org, draft: remote) } label: {
                BusinessOperatorRow(title: "Анкета компании", subtitle: remote == nil ? "Заполнить" : "Открыть сохранённую версию", symbol: "list.bullet.rectangle")
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
            if !standalone, auth.user?.role.lowercased() == "superadmin", setup.saved.versionID != nil, setup.problem == nil, setup.saved.issues.isEmpty {
                CompanyReview(draft: setup.saved)
                action("Перенести сохранённую анкету") { confirm = .transfer(org, setup.saved, remote?.version ?? 0) }
            }
            team(org)
        } else {
            Text("Управление командой и анкетой доступно владельцу.").font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private func team(_ org: API.Organization) -> some View {
        Text("Команда").font(BusinessDesign.TypeStyle.section)
        if members.isEmpty { Text("Приглашений нет. Владелец не входит в список приглашений.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
        ForEach(members) { member in
            VStack(alignment: .leading, spacing: 8) {
                Text(member.recipient).font(.headline)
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
        TextField("Почта сотрудника", text: $recipient).keyboardType(.emailAddress).textInputAutocapitalization(.never).businessInputSurface()
        Picker("Роль", selection: $role) {
            ForEach(API.Role.allCases.filter { $0 != .owner }, id: \.self) { option in Text(option.title).tag(option) }
        }
        action("Создать приглашение") {
            run {
                let code = try await client.invite(org, email: recipient, role: role)
                try Task.checkCancellation()
                issued = code
            }
        }.disabled(!AgencyIdentityPolicy.validEmail(recipient))
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(BusinessActionStyle())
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
        run {
            let createdID = try await client.create(value)
            try Task.checkCancellation()
            let confirmed = try await client.organizations()
            try Task.checkCancellation()
            guard valid, let org = confirmed.first(where: { $0.id == createdID && $0.role == .owner }),
                  org.slug == value.slug else {
                throw API.Fault.unavailable
            }
            // The receipt and directory now agree. Resolve before opening
            // additional optional endpoints; a failed team fetch must not
            // turn a confirmed creation into a new request.
            if standalone { try AgencyCreationJournal.resolve(value, uid: client.uid) }
            organizations = confirmed
            loaded = true
            pending = nil
            try await open(org)
            try Task.checkCancellation()
        }
    }
    private func discard(_ value: API.Creation) {
        guard valid, job == nil, loaded else { return }
        if standalone {
            do { try AgencyCreationJournal.resolve(value, uid: client.uid) }
            catch { journalAvailable = false; notice = "Не удалось закрыть сохранённый запрос. Обновите список."; return }
        }
        pending = nil
    }
    private func restoreCreation() {
        guard standalone else { return }
        do {
            pending = try AgencyCreationJournal.load(uid: client.uid)
            journalAvailable = true
        } catch {
            journalAvailable = false
            notice = "Не удалось проверить сохранённый запрос. Создание компании приостановлено."
        }
    }
    @MainActor private func open(_ org: API.Organization) async throws {
        if org.role == .owner {
            let people = try await client.team(org)
            let draft = try await client.draft(org)
            try Task.checkCancellation()
            guard valid, (expiry ?? .distantPast) > Date() else { throw API.Fault.login }
            members = people
            remote = draft
        }
        try Task.checkCancellation()
        guard valid, (expiry ?? .distantPast) > Date() else { throw API.Fault.login }
        selected = org
        name = org.name
        slug = org.slug
    }
    private func clearSelection() {
        selected = nil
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

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard valid, job == nil, expiry == nil || (expiry ?? .distantPast) > Date() else { return }
        if standalone, expiry == nil { return }
        let key = generation
        let previous = selected?.id
        let opening = selected == nil && loaded
        notice = nil
        job = Task { @MainActor in
            defer { if generation == key { job = nil } }
            do {
                try Task.checkCancellation()
                try await operation()
                guard valid, generation == key, issued == nil else { return }
                if selected != nil && (opening || previous == nil) { return }
                let values = try await client.organizations()
                try Task.checkCancellation()
                guard valid, generation == key else { return }
                clearSelection()
                organizations = values
                loaded = true
                restoreCreation()
                if let org = values.first(where: { $0.id == previous }) { try await open(org) }
                else if !didAutoOpen, initialAction == .existing, values.count == 1, let org = values.first {
                    didAutoOpen = true
                    try await open(org)
                }
            } catch {
                guard valid, generation == key else { return }
                clearSelection()
                organizations = []
                loaded = false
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
                case .conflict: notice = "Изменились данные или права. Обновите список и проверьте идентификатор."
                case .invalid: notice = "Проверьте введённые данные и обновите список."
                default: notice = "Результат не подтверждён. Обновите список и проверьте команду перед повтором."
                }
            }
        }
    }
}
