import SwiftUI

struct EmployeesView: View {
    var guidesOnly = false
    init(guidesOnly: Bool = false) { self.guidesOnly = guidesOnly }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.businessUsesPersistentSidebar) private var usesPersistentSidebar
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var generation = UUID()
    @State private var removing: BusinessTeamMember?
    @State private var deleting = false
    @State private var search = ""
    @State private var status = 0
    private var canEdit: Bool { auth.user?.role.lowercased() == "superadmin" && !lock.isLocked }
    private var visible: [BusinessTeamMember] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return members.filter { person in
            let guide = person.roleKind.lowercased() == "guide" || person.isHeadGuide == true
            let active = status == 0 || (status == 1 ? person.active : !person.active)
            let fields = [person.displayName, person.roleTitle] + (person.languages ?? [])
            return (!guidesOnly || guide) && active && (text.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(text) })
        }
    }
    @State private var members: [BusinessTeamMember] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var showAdd = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            TextField("Имя, роль или язык", text: $search).businessInputSurface()
            BusinessHeaderPills(labels: ["Все", "Активные", "Неактивные"], selected: status) { status = $0 }
            Text("Профиль сотрудника не выдаёт доступ в организацию.").font(.footnote).foregroundStyle(.secondary)
            if !loading && visible.isEmpty && errorMessage == nil { ContentUnavailableView("Нет совпадений", systemImage: "person.2") }
            ForEach(visible) { member in
                NavigationLink {
                    TeamMemberEditorView(member: member) { updated in
                        if let index = members.firstIndex(where: { $0.id == updated.id }) { members[index] = updated }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 16) {
                        employeeAvatar(member)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(member.displayName).font(BusinessDesign.TypeStyle.title)
                            }
                            Text(employeeRoleLine(member))
                                .font(.caption).foregroundStyle(.secondary)
                            if !member.instagram.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("@" + member.instagram.trimmingCharacters(in: CharacterSet(charactersIn: " @")))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.blue)
                            }
                            HStack(spacing: 6) {
                                Circle().fill(member.active ? Color.green : Color.gray).frame(width: 7, height: 7)
                                Text((member.active ? "Активен" : "Неактивен") + (member.publicVisible ? " · Публичный" : " · Скрытый"))
                            }
                            .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    if let years = member.experienceYears { Label("Опыт: \(years) лет", systemImage: "briefcase").font(.subheadline) }
                    if let languages = member.languages, !languages.isEmpty { Label(languages.joined(separator: " · "), systemImage: "globe").font(.subheadline).foregroundStyle(.secondary) }
                    let bio = member.bioRU ?? member.bio
                    if !bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Text(bio).font(.subheadline).foregroundStyle(.secondary).lineLimit(4) }
                    }
                    .foregroundStyle(BusinessDesign.ink).padding(20).frame(maxWidth: .infinity, alignment: .leading).businessCard()
                }.buttonStyle(.plain)
                .contextMenu {
                    if canEdit && !member.isOwner && !deleting {
                        Button(role: .destructive) { removing = member } label: { Label("Удалить", systemImage: "trash") }
                    }
                }
            }
            }.padding(18).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle(guidesOnly ? "Гиды" : "Сотрудники")
        .businessNavigationSurface()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if !usesPersistentSidebar {
                ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() }.foregroundStyle(BusinessDesign.headerInk) }
            }
            if canEdit { ToolbarItem(placement: .topBarTrailing) { Button { showAdd = true } label: { Image(systemName: "plus") }.foregroundStyle(BusinessDesign.headerInk) } }
        }
        .sheet(isPresented: $showAdd, onDismiss: { Task { await load() } }) {
            NavigationStack {
                TeamMemberEditorView(member: .emptyGuide, creating: true) { created in
                    members.removeAll { $0.id == created.id }; members.append(created)
                    showAdd = false
                }
            }
        }
        .overlay { if loading { ProgressView() } }
        .privacySensitive()
        .task(id: auth.user?.login) { generation = UUID(); members = []; showAdd = false; removing = nil; deleting = false; search = ""; status = 0; errorMessage = nil; await load() }
        .onChange(of: lock.isLocked) { _, locked in
            if locked { generation = UUID(); members = []; showAdd = false; search = ""; removing = nil; deleting = false }
            else { Task { await load() } }
        }
        .confirmationDialog("Удалить профиль сотрудника?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { person in
            Button("Удалить профиль", role: .destructive) { Task { await delete(person) } }
        } message: { person in Text(person.displayName + " · Проверьте назначения. Удаление профиля не заменяет отзыв доступа.") }
        .refreshable { await load() }
    }

    @ViewBuilder private func employeeAvatar(_ member: BusinessTeamMember) -> some View {
        if let path = member.photoURL, !path.isEmpty {
            BusinessPrivateImage(path: path) {
                avatarPlaceholder(member)
            }
            .frame(width: 84, height: 84)
            .clipped()
            .clipShape(Circle())
        } else {
            avatarPlaceholder(member).frame(width: 84, height: 84).clipShape(Circle())
        }
    }

    private func avatarPlaceholder(_ member: BusinessTeamMember) -> some View {
        Circle()
            .fill(BusinessDesign.secondarySurface)
            .overlay(Text(initials(member)).font(.headline))
    }

    @MainActor private func load() async {
        guard !lock.isLocked, !deleting, let account = auth.user?.login else { return }
        let ticket = UUID()
        generation = ticket
        loading = true
        defer { if ticket == generation { loading = false } }
        do {
            let incoming = try await APIClient.shared.businessTeam()
            guard !Task.isCancelled, ticket == generation, account == auth.user?.login, !lock.isLocked else { return }
            guard Set(incoming.map(\.id)).count == incoming.count, !incoming.contains(where: { $0.id.isEmpty }) else { throw APIError.invalidResponse }
            members = incoming
            errorMessage = nil
        } catch {
            guard ticket == generation, account == auth.user?.login, !lock.isLocked else { return }
            errorMessage = "Не удалось получить актуальный состав команды."
        }
    }

    @MainActor private func delete(_ member: BusinessTeamMember) async {
        guard canEdit, !loading, !deleting, let account = auth.user?.login, !member.isOwner,
              members.contains(where: { $0.id == member.id && !$0.isOwner }) else { return }
        let ticket = UUID()
        generation = ticket; deleting = true
        defer { if ticket == generation { deleting = false } }
        do {
            try await APIClient.shared.deleteBusinessTeamMember(id: member.id)
            guard ticket == generation, canEdit, account == auth.user?.login else { return }
            members.removeAll { $0.id == member.id }
        } catch {
            guard ticket == generation, canEdit, account == auth.user?.login else { return }
            errorMessage = "Результат удаления не подтверждён. Обновите список."
        }

    }

    private func initials(_ member: BusinessTeamMember) -> String {
        let value = [member.firstName, member.lastName].filter { !$0.isEmpty }.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        return value.isEmpty ? "i" : value
    }

    private func employeeRoleLine(_ member: BusinessTeamMember) -> String {
        if member.isOwner { return "Владелец" }
        if member.roleKind.lowercased() == "guide" {
            let title = member.isHeadGuide == true ? "Главный гид iumrah" : "Персональный гид iumrah"
            return member.experienceYears.map { title + " · стаж \($0) лет" } ?? title
        }
        return member.roleTitle.isEmpty ? roleTitle(member.roleKind) : member.roleTitle
    }

    private func roleTitle(_ value: String) -> String {
        switch value { case "owner": return "Владелец"; case "manager": return "Менеджер"; case "operations": return "Операции"; case "guide": return "Гид"; default: return "Сотрудник" }
    }
}

struct TeamMemberEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var createdID: String?
    @State private var unknownResult = false
    @State private var invalidated = false
    private var editable: Bool { !invalidated && !lock.isLocked && auth.user?.role.lowercased() == "superadmin" }
    @State var member: BusinessTeamMember
    var creating = false
    let onSaved: (BusinessTeamMember) -> Void
    @State private var pendingPhotoData: Data?
    @State private var saving = false
    @State private var errorMessage: String?

    var body: some View {
        TeamMemberForm(member: $member, pendingPhotoData: $pendingPhotoData, ownerMode: member.isOwner)
            .disabled(!editable || saving)
            .privacySensitive()
            .interactiveDismissDisabled(saving)
            .onChange(of: lock.isLocked) { _, locked in if locked { invalidated = true; pendingPhotoData = nil; dismiss() } }
            .onChange(of: auth.user?.login) { _, _ in invalidated = true; pendingPhotoData = nil; dismiss() }
            .navigationTitle(creating ? "Новый сотрудник" : editable ? "Изменить сотрудника" : "Сотрудник")
            .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                if creating { ToolbarItem(placement: .topBarLeading) { Button("Отмена") { dismiss() }.foregroundStyle(BusinessDesign.headerInk) } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(saving ? "Сохраняю…" : "Сохранить") { Task { await save() } }
                        .fontWeight(.semibold).disabled(saving || !editable || unknownResult)
                }
            }
            .alert("Не удалось сохранить", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
    }

    @MainActor private func save() async {
        guard editable, !saving, !unknownResult, let account = auth.user?.login else { return }
        saving = true
        defer { saving = false }
        let inserting = creating && createdID == nil
        var profileSaved = false
        do {
            var saved = inserting ? try await APIClient.shared.createBusinessTeamMember(member) : try await APIClient.shared.updateBusinessTeamMember(member)
            guard editable, auth.user?.login == account else { return }
            guard !saved.id.isEmpty, inserting || saved.id == member.id else { throw APIError.invalidResponse }
            profileSaved = true
            member = saved
            if inserting { createdID = saved.id }
            if let pendingPhotoData {
                let updated = try await APIClient.shared.uploadBusinessTeamPhoto(memberID: saved.id, imageData: pendingPhotoData)
                guard editable, auth.user?.login == account else { return }
                guard updated.id == saved.id else { throw APIError.invalidResponse }
                saved = updated
                self.pendingPhotoData = nil
            }
            member = saved
            onSaved(saved)
            if creating { dismiss() }
        } catch {
            guard editable, auth.user?.login == account else { return }
            if profileSaved { errorMessage = "Профиль сохранён. Фото не подтверждено. Можно повторить сохранение." }
            else {
                unknownResult = inserting
                errorMessage = "Результат не подтверждён. Закройте форму и обновите команду перед повтором."
            }
        }
    }
}
