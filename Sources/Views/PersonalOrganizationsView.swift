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

struct PersonalOrganizationsView: View {
    typealias API = KeplerOrganizations
    let client: API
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
    @State private var confirm: Change?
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
    private var valid: Bool {
        !lock.isLocked && current?.sessionID == client.sessionID && auth.user?.login == client.workspaceLogin && phase == .active
    }
    private var validName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        slug.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if valid {
                    Text("Персональный доступ · \(client.origin.host ?? "")").font(.footnote).foregroundStyle(.secondary)
                    if job != nil { ProgressView("Проверяем данные…") }
                    if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                    if let expiry, expiry > Date() {
                        Text("Доступ до \(expiry.formatted(date: .omitted, time: .standard))").font(.caption)
                        if let issued {
                            Text("Код показывается один раз. Письмо не отправлено. Передавайте только в тестовой среде.").font(.subheadline)
                            Text(issued).textSelection(.enabled).font(.body.monospaced())
                            action("Скрыть код") { self.issued = nil; reload() }
                        } else if let selected {
                            details(selected)
                        } else {
                            directory
                        }
                        Button("Закрыть доступ на экране") { reset() }.frame(minHeight: 44)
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
                } else { ContentUnavailableView("Доступ закрыт", systemImage: "lock") }
            }.disabled(job != nil).padding(18).businessAdaptiveReadableWidth()
        }.privacySensitive().background(BusinessDesign.background)
        .navigationTitle("Организации").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar(.visible, for: .navigationBar)
        .onChange(of: valid) { _, value in if !value { reset() } }
        .onDisappear { reset() }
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
        action("Обновить список") { reload() }
        if loaded {
            if organizations.isEmpty { Text("Нет доступных организаций") }
            ForEach(organizations) { org in
                Button {
                    run { try await open(org) }
                } label: {
                    BusinessOperatorRow(title: org.name, subtitle: org.role.title + " · " + org.slug, symbol: "building.2")
                }.buttonStyle(.plain)
            }
            if let pending {
                Text("Проверьте, появилась ли «\(pending.name)» в списке. При необходимости повторите исходный запрос.")
                action("Повторить запрос") { create(pending) }
                Button("Удалить сохранённый запрос") { self.pending = nil }.frame(minHeight: 44)
            } else {
                DisclosureGroup("Новая организация") {
                    fields
                    action("Создать") { create(API.Creation(name: name, slug: slug, requestID: UUID())) }.disabled(!validName)
                }
            }
            DisclosureGroup("Принять приглашение") {
                SecureField("Код приглашения", text: $token).businessInputSurface()
                action("Принять") {
                    let value = token
                    token = ""
                    run { try await client.accept(value) }
                }.disabled(token.isEmpty)
            }
        }
    }

    @ViewBuilder private var fields: some View {
        TextField("Название", text: $name).businessInputSurface()
        TextField("Поддомен", text: $slug).autocorrectionDisabled().textInputAutocapitalization(.never).businessInputSurface()
        Text("Латинские строчные буквы, цифры и внутренние дефисы. Регистрация не публикует сайт.").font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private func details(_ org: API.Organization) -> some View {
        Button("Все организации") { clearSelection() }.frame(minHeight: 44)
        Text(org.name).font(.title.bold())
        Text(org.role.title + " · " + org.slug)
        Text(org.legal == "unverified" ? "Компания не проверена" : "Статус Kepler · " + org.legal).foregroundStyle(.secondary)
        if org.role == .admin || org.role == .owner {
            DisclosureGroup("Изменить данные") {
                fields
                action("Сохранить") {
                    run { try await client.edit(org, name: name, slug: slug) }
                }.disabled(!validName || (org.name == name && org.slug == slug))
            }
        }
        if org.role == .owner {
            Text("Черновик").font(.headline)
            if let remote { Text("\(remote.payload.name) · \(remote.payload.country) · версия \(remote.version)") }
            else { Text("На сервере нет доступной анкеты") }
            if auth.user?.role.lowercased() == "superadmin", setup.saved.versionID != nil, setup.problem == nil, setup.saved.issues.isEmpty {
                CompanyReview(draft: setup.saved)
                action("Перенести сохранённую анкету") { confirm = .transfer(org, setup.saved, remote?.version ?? 0) }
            }
            team(org)
        }
    }

    @ViewBuilder private func team(_ org: API.Organization) -> some View {
        Text("Команда").font(.headline)
        if members.isEmpty { Text("Приглашений нет") }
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
        }.disabled(!StaffRecoveryInput.isValidEmail(recipient))
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(BusinessActionStyle())
    }
    private func apply(_ change: Change) {
        switch change {
        case let .member(org, member, next):
            run { try await client.update(member, in: org, role: next) }
        case let .transfer(org, draft, version):
            guard auth.user?.role.lowercased() == "superadmin", setup.saved == draft else { return }
            run { try await client.transfer(draft, to: org, version: version) }
        }
    }
    private func create(_ value: API.Creation) {
        pending = value
        run {
            try await client.create(value)
            try Task.checkCancellation()
            pending = nil
        }
    }
    @MainActor private func open(_ org: API.Organization) async throws {
        if org.role == .owner {
            let people = try await client.team(org)
            let draft = try await client.draft(org)
            try Task.checkCancellation()
            members = people
            remote = draft
        }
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
        issued = nil
        loaded = false
        notice = nil
    }
    private func reload() { run { } }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard valid, job == nil, expiry == nil || (expiry ?? .distantPast) > Date() else { return }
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
                if opening && selected != nil { return }
                let values = try await client.organizations()
                guard valid, generation == key else { return }
                clearSelection()
                organizations = values
                loaded = true
                if let org = values.first(where: { $0.id == previous }) { try await open(org) }
            } catch {
                guard valid, generation == key else { return }
                clearSelection()
                organizations = []
                loaded = false
                switch error as? API.Fault {
                case .login: reset(); notice = "Войдите снова в личный аккаунт."
                case .denied: reset(); notice = "Проверьте права, почту и основное устройство. Подтвердите доступ заново."
                case .limited: notice = "Лимит попыток. Дождитесь окончания ограничения."
                case .conflict: pending = nil; notice = "Изменились данные или права. Обновите список и проверьте поддомен."
                case .invalid: pending = nil; notice = "Проверьте введённые данные и обновите список."
                default: notice = "Результат не подтверждён. Обновите список и проверьте команду перед повтором."
                }
            }
        }
    }
}
