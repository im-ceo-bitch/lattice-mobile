import SwiftUI

struct ClientArchiveView: View {
    var archiveOnly = true
    var rootWorkspace = false
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.businessAdaptiveLayout) private var layout
    @Environment(\.businessUsesPersistentSidebar) private var usesPersistentSidebar

    @State private var pilgrims: [PilgrimSummary] = []
    @State private var search = ""
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var selectedPilgrim: PilgrimSummary?
    @State private var loadGeneration = UUID()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if layout.supportsTwoPaneWorkspace {
                desktopWorkspace
            } else {
                compactList
            }
        }
        .background(BusinessDesign.background)
        .navigationTitle(archiveOnly ? "Архив клиентов" : "Клиенты")
        .navigationBarTitleDisplayMode(.inline)
        .businessNavigationSurface()
        .toolbar(rootWorkspace ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !usesPersistentSidebar && !rootWorkspace {
                ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() }.foregroundStyle(BusinessDesign.headerInk) }
            }
        }
        .overlay { if loading { ProgressView() } }
        .task { await load() }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingChanged)) { _ in
            Task { await load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .onChange(of: appLock.isLocked) { _, locked in
            if locked { loadGeneration = UUID(); pilgrims = []; selectedPilgrim = nil; loading = false }
            else { Task { await load() } }
        }
        .onChange(of: auth.user?.login) { _, _ in loadGeneration = UUID(); pilgrims = []; selectedPilgrim = nil }
        .onChange(of: search) { _, _ in
            guard layout.supportsTwoPaneWorkspace else { return }
            if !filtered.contains(where: { $0.id == selectedPilgrim?.id }) {
                self.selectedPilgrim = filtered.first
            }
        }
    }

    private var compactList: some View {
        List {
            listContent(navigates: true)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var desktopWorkspace: some View {
        HStack(spacing: 0) {
            List {
                listContent(navigates: false)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(width: layout.listPaneWidth)

            Divider()

            Group {
                if let selectedPilgrim {
                    BusinessAdaptivePaneHost {
                        PilgrimDetailView(pilgrimID: selectedPilgrim.id)
                    }
                    .id(selectedPilgrim.id)
                } else {
                    ContentUnavailableView(
                        "Выберите клиента",
                        systemImage: "person.text.rectangle",
                        description: Text("История поездок и контакты откроются справа.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func listContent(navigates: Bool) -> some View {
        if rootWorkspace {
            BusinessRootMasthead(section: .clients, onRefresh: { Task { await load() } })
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            Button { navigation.showConfigurator() } label: { Text("Новое бронирование") }
                .buttonStyle(BusinessActionStyle())
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            Button { navigation.navigate(to: .chats) } label: {
                BusinessOperatorRow(title: "Сообщения", subtitle: navigation.unreadChatCount > 0 ? "\(navigation.unreadChatCount) непрочитанных" : nil, symbol: "bubble.left.and.bubble.right")
            }
            .buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(BusinessDesign.muted)
            TextField("Имя, телефон или ID", text: $search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
            }
        }
        .businessInputSurface()
        .listRowSeparator(.hidden).listRowBackground(Color.clear)
        if let errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                Text(errorMessage).font(.footnote).foregroundStyle(.secondary)
                Button("Повторить") { Task { await load() } }
            }.listRowBackground(Color.clear)
        } else if !loading && filtered.isEmpty {
            ContentUnavailableView(search.isEmpty ? "Клиентов пока нет" : "Ничего не найдено", systemImage: "person.2")
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
        }

        ForEach(filtered) { pilgrim in
            if navigates {
                NavigationLink { PilgrimDetailView(pilgrimID: pilgrim.id) } label: {
                    pilgrimRow(pilgrim)
                }
                .listRowBackground(Color.clear)
            } else {
                Button { selectedPilgrim = pilgrim } label: {
                    pilgrimRow(pilgrim)
                }
                .buttonStyle(.plain)
                .listRowBackground(
                    selectedPilgrim?.id == pilgrim.id
                        ? BusinessDesign.secondarySurface.opacity(0.72)
                        : Color.clear
                )
            }
        }
    }

    private func pilgrimRow(_ pilgrim: PilgrimSummary) -> some View {
        BusinessOperatorRow(
            title: pilgrim.displayName,
            subtitle: [pilgrim.id, pilgrim.phone.isEmpty ? nil : pilgrim.phone].compactMap { $0 }.joined(separator: " · "),
            symbol: "person.crop.circle",
            chevron: false
        )
    }

    private var filtered: [PilgrimSummary] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return pilgrims }
        let phoneQuery = query.filter { $0.isNumber }
        let isNumber = !phoneQuery.isEmpty && query.allSatisfy { $0.isNumber || "+- ()#".contains($0) }
        return pilgrims.filter { person in
            let fields = [person.displayName, person.firstName, person.lastName, person.email, person.id]
            let words = query.split(whereSeparator: { $0.isWhitespace })
            let nameMatch = words.allSatisfy { word in fields.contains { $0.localizedCaseInsensitiveContains(String(word)) } }
            return nameMatch || (isNumber && (person.phone.filter { $0.isNumber }.contains(phoneQuery) || person.id == phoneQuery))
        }
    }

    @MainActor private func load() async {
        let account = auth.user?.login
        guard account != nil, !appLock.isLocked else { return }
        let generation = UUID()
        loadGeneration = generation
        if pilgrims.isEmpty { loading = true }
        defer { if loadGeneration == generation { loading = false } }
        do {
            let incoming = try await APIClient.shared.pilgrims(archiveOnly: archiveOnly)
            guard !Task.isCancelled, loadGeneration == generation, account == auth.user?.login, !appLock.isLocked else { return }
            pilgrims = incoming
            errorMessage = nil
            if layout.supportsTwoPaneWorkspace {
                if let selectedPilgrim,
                   let refreshed = filtered.first(where: { $0.id == selectedPilgrim.id }) {
                    self.selectedPilgrim = refreshed
                } else {
                    selectedPilgrim = filtered.first
                }
            }
        } catch {
            guard !Task.isCancelled, loadGeneration == generation, account == auth.user?.login, !appLock.isLocked else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct PilgrimDetailView: View {
    let pilgrimID: String
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var appLock: BusinessAppLockStore
    @State private var detail: PilgrimDetailResponse?
    @State private var loading = true
    @State private var error: String?
    @State private var generation = UUID()
    @State private var section = 0
    @State private var tripFilter = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let detail, detail.pilgrim.id == pilgrimID {
                    header(detail.pilgrim)
                    if let owner = auth.user?.login, !appLock.isLocked {
                        ClientSessionGroups(owner: owner, clientID: pilgrimID).id(owner)
                    }
                    BusinessHeaderPills(labels: ["Поездки", "Контакты"], selected: section) { section = $0 }
                    if section == 0 { trips(detail.trips) }
                    else { contacts(detail.pilgrim) }
                }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 22) }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
                    Button("Повторить") { Task { await load() } }.buttonStyle(BusinessActionStyle(primary: false))
                }
            }.businessAdaptiveDetailWidth().padding(18)
        }
        .background(BusinessDesign.background)
        .navigationTitle(detail?.pilgrim.displayName ?? "Клиент")
        .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .task(id: pilgrimID) { detail = nil; tripFilter = 0; section = 0; await load() }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingChanged)) { _ in Task { await load() } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await load() } } }
        .onChange(of: auth.user?.login) { _, _ in generation = UUID(); detail = nil }
        .onChange(of: appLock.isLocked) { _, locked in
            if locked { generation = UUID(); detail = nil; loading = false }
            else { Task { await load() } }
        }
    }

    private func header(_ pilgrim: PilgrimSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pilgrim.displayName).font(.largeTitle.bold())
            Text("iumrah ID · " + pilgrim.id).font(.subheadline.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            if !pilgrim.phone.isEmpty { Label(pilgrim.phone, systemImage: "phone") }
            if !pilgrim.email.isEmpty { Label(pilgrim.email, systemImage: "envelope") }
            HStack { Text("Поездок: \(pilgrim.totalTrips)"); Spacer(); if let completed = pilgrim.completedTrips { Text("Завершено: \(completed)") } }
                .font(.subheadline).foregroundStyle(.secondary)
            Button { navigation.showConfigurator(contact: pilgrim) } label: { Text("Новая поездка") }
                .buttonStyle(BusinessActionStyle()).disabled(error != nil || loading || appLock.isLocked)
            Text("Контакт будет подставлен в оформление. Привязку ID подтверждает сервер.").font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).businessCard()
    }
    private func trips(_ items: [BookingOperation]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let visible = items.filter { tripFilter == 0 || ($0.tripStatus.isCompleted ? tripFilter == 2 : tripFilter == 1) }
            if !items.isEmpty {
                Picker("Период", selection: $tripFilter) {
                    Text("Все").tag(0)
                    Text("Текущие").tag(1)
                    Text("История").tag(2)
                }.pickerStyle(.segmented).padding(.bottom, 12)
            }
            if visible.isEmpty { ContentUnavailableView("Нет поездок", systemImage: "suitcase.rolling") }
            ForEach(visible, id: \.tripID) { trip in
                NavigationLink { BookingDetailView(bookingID: trip.bookingID) } label: {
                    BusinessOperatorRow(
                        title: trip.bookingDisplayNumber ?? trip.bookingNumber.map { String(format: "#%04d", $0) } ?? "Поездка",
                        subtitle: ([trip.startDate, trip.endDate].compactMap { $0 }.joined(separator: " — ") + " · " + trip.tripStatus.title),
                        symbol: "suitcase.rolling"
                    )
                }.buttonStyle(.plain).disabled(trip.bookingID.isEmpty)
                if !trip.bookingID.isEmpty {
                    HStack(spacing: 14) {
                        NavigationLink {
                            BookingDetailView(bookingID: trip.bookingID, openingSection: 1)
                        } label: { Label("Поездка", systemImage: "airplane") }
                        NavigationLink {
                            BookingDetailView(bookingID: trip.bookingID, openingSection: 2)
                        } label: { Label("Документы", systemImage: "doc.text") }
                    }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                BusinessInlineDivider()
            }
        }
    }
    private func contacts(_ pilgrim: PilgrimSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !pilgrim.phone.isEmpty {
                BusinessOperatorRow(title: "Телефон", subtitle: pilgrim.phone, symbol: "phone", chevron: false).textSelection(.enabled)
                BusinessInlineDivider()
            }
            if !pilgrim.email.isEmpty {
                BusinessOperatorRow(title: "Почта", subtitle: pilgrim.email, symbol: "envelope", chevron: false).textSelection(.enabled)
                BusinessInlineDivider()
            }
            BusinessOperatorRow(title: "iumrah ID", subtitle: pilgrim.id, symbol: "person.text.rectangle", chevron: false).textSelection(.enabled)
        }
    }
    @MainActor private func load() async {
        let token = UUID(); generation = token
        let account = auth.user?.login
        guard account != nil, !appLock.isLocked else { return }
        loading = true; error = nil
        defer { if token == generation { loading = false } }
        do {
            let incoming = try await APIClient.shared.pilgrimDetail(id: pilgrimID)
            guard !Task.isCancelled, token == generation, account == auth.user?.login, !appLock.isLocked else { return }
            guard incoming.ok, incoming.pilgrim.id == pilgrimID,
                  !pilgrimID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  Set(incoming.trips.map(\.tripID)).count == incoming.trips.count,
                  incoming.trips.allSatisfy({ $0.pilgrimID == pilgrimID && !$0.tripID.isEmpty }) else { throw APIError.invalidResponse }
            detail = incoming
        } catch {
            guard !Task.isCancelled, token == generation, account == auth.user?.login else { return }
            detail = nil
            self.error = error.localizedDescription
        }
    }
}
