import SwiftUI

/// An internal workspace within the selected agency, not another global tab.
/// Existing Root staff navigation and the planning screens remain unchanged.
@MainActor
struct AgencySalesView: View {
    typealias Sales = AgencySalesContract
    private enum Route: Hashable {
        case group(String), offer(String), booking(String), client(String), management
        case quote(group: String, previous: String?), quoteForClient(group: String, client: String), newForClient(String), newClient, newGroup
    }
    private struct Review {
        let command: Sales.Command
        let revision: Int
        let title: String
        let details: String
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var store: AgencySalesStore
    @State private var path: [Route] = []
    @State private var section = 0
    @State private var search = ""
    @State private var onlyOpen = false
    @State private var review: Review?
    @State private var confirmClose = false
    @State private var retryingRead = false
    @State private var replaying = false
    private struct GroupLaunch: Identifiable {
        let workspace: AgencyGroupStore
        var initialSection = 0
        var taskID: String? = nil
        var id: UUID { workspace.id }
    }
    @State private var groupWorkspace: GroupLaunch?
    @State private var leaveSalesAfterGroup = false

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, expiresAt: Date,
         openManagement: Bool = false, initialSection: Int = 0, valid: @escaping @MainActor () -> Bool) {
        _section = State(initialValue: initialSection)
        _store = StateObject(wrappedValue: AgencySalesStore(client: client, organization: org, expiresAt: expiresAt, valid: valid))
        _path = State(initialValue: openManagement && KeplerOrganizations.agencyManagementEnabled ? [.management] : [])
    }
    private var active: Bool { phase == .active && store.scopeIsCurrent }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if !store.isViewer {
                    BusinessHeaderPills(labels: ["Места", "Предложения", "Брони", "Клиенты"], selected: section) {
                        section = $0; search = ""; onlyOpen = false
                    }
                }
                page("Продажи и места") {
                    if store.scopeIsCurrent, let data = store.snapshot {
                        header(data)
                        if !data.overviewOnly {
                            searchField
                            switch section {
                            case 0: groups(data)
                            case 1: offers(data)
                            case 2: bookings(data)
                            default: clients(data)
                            }
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") {
                            if store.needsResolution { confirmClose = true } else { finish() }
                        }.disabled(store.busy)
                    }
                }
            }
            .navigationDestination(for: Route.self) { route in destination(route) }
        }
        .sheet(item: $groupWorkspace, onDismiss: {
            if leaveSalesAfterGroup { leaveSalesAfterGroup = false; finish() }
            else { Task { await store.refresh() } }
        }) { workspace in
            AgencyGroupWorkspaceView(store: workspace.workspace, abortSales: { leaveSalesAfterGroup = true },
                                     initialSection: workspace.initialSection, focusTaskID: workspace.taskID)
        }
        .background(BusinessDesign.background)
        .privacySensitive()
        .interactiveDismissDisabled(store.busy || store.needsResolution)
        .confirmationDialog(review?.title ?? "Подтвердить действие?",
            isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }),
            titleVisibility: .visible, presenting: review) { item in
                Button("Подтвердить") {
                    review = nil
                    Task { await store.submit(item.command, reviewedRevision: item.revision) }
                }
                Button("Отмена", role: .cancel) {}
            } message: { item in
                Text(item.details + "\nВерсия реестра: " + String(item.revision))
            }
        .confirmationDialog("Закрыть незавершённую операцию?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть", role: .destructive, action: finish)
        } message: {
            Text("Исходный ключ повтора хранится только в этой сессии. Выйдя, сначала проверьте реестр Kepler, прежде чем создавать новую запись.")
        }
        .task { if active, store.status == .idle { await store.refresh() } }
        .task(id: phase) {
            while !Task.isCancelled && active {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                if active { store.tick() }
            }
        }
        .task(id: store.expiresAt) {
            do {
                try await Task.sleep(for: .seconds(max(0, store.expiresAt.timeIntervalSinceNow)))
                if !Task.isCancelled { finish() }
            } catch {}
        }
        .onChange(of: store.scopeIsCurrent) { _, current in if !current { finish() } }
            .onChange(of: phase) { _, next in if next == .background { finish() } }
            .allowsHitTesting(phase == .active)
            .accessibilityHidden(phase != .active)
            .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
        .onChange(of: store.status) { _, value in
            if value == .denied || value == .closed { path = []; review = nil; search = "" }
        }
        .onChange(of: store.outcome?.id) { _, _ in
            if let result = store.outcome { navigate(result) }
        }
        .onDisappear { store.close() }
    }

    private func page<Content: View>(_ title: String, management: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text(store.organization.name).font(.subheadline.weight(.semibold)).foregroundStyle(BusinessDesign.muted)
                statusCard(management: management)
                if store.scopeIsCurrent, store.status != .denied, store.status != .closed { content() }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await refreshPage(management: management) } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Обновить данные Kepler").disabled(!active || store.busy || store.status == .denied)
            }
        }
        .refreshable { await refreshPage(management: management) }
    }

    private func refreshPage(management: Bool) async {
        guard active, !store.busy, store.status != .denied else { return }
        await store.refresh()
        if management, !store.isViewer, store.fresh { await store.loadManagementSchedule() }
    }

    private func statusCard(management: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Тестовый операционный контур", systemImage: "shield.lefthalf.filled")
                .font(.subheadline.weight(.semibold))
            Text("Только синтетические данные. Не проводите реальные продажи и не вводите паспорта.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if !active || store.status == .denied || store.status == .closed {
                Label("Доступ закрыт", systemImage: "lock.shield").font(.headline)
            } else if store.busy && !retryingRead && !replaying && store.snapshot == nil {
                Text("Получаем данные…").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if let data = store.snapshot {
                Text("Снимок: " + AgencySalesPresentation.moment(data.asOf) + " · версия " + String(data.revision))
                    .font(.caption.monospacedDigit()).foregroundStyle(BusinessDesign.muted)
                if !store.fresh && !store.busy {
                    Text("Обновите реестр перед следующим действием. Остаток мог измениться.")
                        .font(.footnote.weight(.medium))
                }
            }
            if let notice = store.notice {
                Text(notice).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if store.needsResolution {
                Label(store.status == .accepted ? "Запись принята, нужна сверка" :
                      store.status == .blocked ? "Запись заблокирована" : "Результат записи неизвестен",
                      systemImage: "exclamationmark.circle").font(.headline)
                if store.mayReplay || replaying {
                    Button("Повторить исходный запрос") {
                        replaying = true
                        Task { defer { replaying = false }; await store.replaySameRequest() }
                    }.buttonStyle(BusinessActionStyle(primary: false, isLoading: replaying))
                        .disabled(store.busy || replaying)
                }
                if let key = store.requestReference {
                    Text("Ключ операции").font(.caption).foregroundStyle(BusinessDesign.muted)
                    Text(key).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            if active, store.status != .denied, retryingRead || (!store.busy && !store.fresh) {
                Button("Обновить данные") {
                    retryingRead = true
                    Task { defer { retryingRead = false }; await refreshPage(management: management) }
                }.buttonStyle(BusinessActionStyle(primary: false, isLoading: retryingRead))
                    .disabled(store.busy || retryingRead)
            }
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }

    private func header(_ s: Sales.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.isViewer ? "Обзор" : ["Места", "Предложения", "Бронирования", "Клиенты"][section])
                .font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            if store.isViewer || section == 0 {
                if store.managementEnabled {
                    NavigationLink(value: Route.management) {
                        BusinessOperatorRow(title: "Обзор агентства", subtitle: store.isViewer ? "Показатели" : "Календарь, задачи, история" + (store.isManager ? ", финансы" : ""), symbol: "chart.bar.xaxis")
                            .padding(BusinessDesign.Size.controlInset).businessCard()
                    }.buttonStyle(.plain)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    metric("Выезды", s.overview.groups)
                    metric("Удерживается / занято", s.overview.occupied)
                    metric("Активные брони", s.overview.activeBookings)
                    metric("Клиенты", s.overview.clients)
                    if store.isViewer {
                        metric("Открытые задачи", s.overview.openTasks)
                        metric("Документы к обработке", s.overview.pendingDocuments)
                    }
                }
                if let next = s.overview.nextDeparture {
                    Text("Ближайший выезд · " + AgencySalesPresentation.moment(next.at))
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }
                if !store.isViewer {
                    Text("Это реестр Kepler, не подтверждение наличия услуг у поставщиков.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
            }
        }
    }
    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(value)).font(.title2.weight(.bold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(BusinessDesign.muted)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(BusinessDesign.muted)
            TextField(section == 3 ? "Поиск клиента" : "Поиск по выезду и клиенту", text: $search)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
            }
        }.businessInputSurface()
    }
    private func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }
    private func nameList(_ ids: [String], in s: Sales.Snapshot) -> String {
        ids.compactMap { s.person($0)?.name }.joined(separator: ", ")
    }

    @ViewBuilder private func groups(_ s: Sales.Snapshot) -> some View {
        if store.isManager {
            Button { path.append(.newGroup) } label: { Text("Создать операционную группу") }
                .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite)
        }
        let rows = s.groups.filter { matches($0.name + " " + $0.code) }.sorted { $0.start < $1.start }
        if rows.isEmpty { ContentUnavailableView(query.isEmpty ? "Нет операционных групп" : "Ничего не найдено", systemImage: "calendar") }
        ForEach(rows) { g in
            NavigationLink(value: Route.group(g.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    BusinessOperatorRow(title: g.name, subtitle: g.code + " · " + AgencySalesPresentation.day(g.start), symbol: "person.3")
                    AgencySeatsCard(group: g, breakdown: s.seats(g), compact: true)
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
    }
    @ViewBuilder private func offers(_ s: Sales.Snapshot) -> some View {
        Toggle("Только открытые", isOn: $onlyOpen).padding(BusinessDesign.Size.controlInset).businessCard()
        let rows = s.offers.filter { offer in
            (!onlyOpen || offer.state == .open) &&
                matches((s.group(offer.group)?.name ?? "") + " " + nameList(offer.people, in: s))
        }.sorted { $0.created > $1.created }
        if rows.isEmpty { ContentUnavailableView("Нет предложений", systemImage: "doc.text", description: Text("Выберите выезд и запросите цену Kepler.")) }
        ForEach(rows) { o in offerRow(o, in: s) }
    }
    private func offerRow(_ o: Sales.Offer, in s: Sales.Snapshot) -> some View {
        NavigationLink(value: Route.offer(o.id)) {
            VStack(alignment: .leading, spacing: 7) {
                BusinessOperatorRow(title: s.group(o.group)?.name ?? "Выезд",
                                    subtitle: o.state.title + " · версия " + String(o.version), symbol: "doc.text")
                Text(AgencySalesPresentation.money(o.price.total)).font(.title3.weight(.semibold)).monospacedDigit()
                Text(String(o.people.count) + " чел. · " + o.tier.title + " · " + nameList(o.people, in: s))
                    .font(.caption).foregroundStyle(BusinessDesign.muted).lineLimit(2)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }.buttonStyle(.plain)
    }
    @ViewBuilder private func bookings(_ s: Sales.Snapshot) -> some View {
        Toggle("Только активные", isOn: $onlyOpen).padding(BusinessDesign.Size.controlInset).businessCard()
        let rows = s.bookings.filter { b in
            (!onlyOpen || b.status.occupies) && matches(b.snapshot.name + " " + b.snapshot.code + " " + nameList(b.people, in: s))
        }.sorted { $0.created > $1.created }
        if rows.isEmpty { ContentUnavailableView("Нет бронирований", systemImage: "ticket") }
        ForEach(rows) { b in bookingRow(b, in: s) }
    }
    private func bookingRow(_ b: Sales.Booking, in s: Sales.Snapshot) -> some View {
        NavigationLink(value: Route.booking(b.id)) {
            VStack(alignment: .leading, spacing: 6) {
                BusinessOperatorRow(title: b.snapshot.name, subtitle: b.status.title + " · " + b.snapshot.code, symbol: "ticket")
                if let price = b.snapshot.price {
                    Text(AgencySalesPresentation.money(price.total)).font(.headline)
                } else { Text("Тариф не зафиксирован").font(.subheadline) }
                Text(String(b.people.count) + " чел. · " + nameList(b.people, in: s))
                    .font(.caption).foregroundStyle(BusinessDesign.muted).lineLimit(2)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }.buttonStyle(.plain)
    }
    @ViewBuilder private func clients(_ s: Sales.Snapshot) -> some View {
        Button { path.append(.newClient) } label: { Text("Добавить участника") }
            .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite)
        let rows = s.people.filter { matches($0.name + " " + $0.phone + " " + $0.email + " " + $0.id + " " + $0.clientKey) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if rows.isEmpty { ContentUnavailableView("Нет участников", systemImage: "person.crop.circle") }
        ForEach(rows) { p in
            NavigationLink(value: Route.client(p.id)) {
                BusinessOperatorRow(title: p.name, subtitle: p.kind.title, symbol: "person.crop.circle")
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .management:
            page("Обзор агентства", management: true) {
                if store.managementEnabled, let data = store.snapshot {
                    AgencyManagementView(store: store, snapshot: data,
                        openGroup: { path.append(.group($0)) },
                        openTask: { group, task in openWorkspace(group, section: 3, taskID: task) },
                        openBooking: { path.append(.booking($0)) })
                } else { unavailable }
            }
        case .group(let id):
            page("Выезд") {
                if let s = store.snapshot, let group = s.group(id) { groupDetail(group, in: s) }
                else { unavailable }
            }
        case .offer(let id):
            page("Предложение") {
                if let s = store.snapshot, let offer = s.offer(id) { offerDetail(offer, in: s) }
                else { unavailable }
            }
        case .booking(let id):
            page("Бронирование") {
                if let s = store.snapshot, let booking = s.booking(id) { bookingDetail(booking, in: s) }
                else { unavailable }
            }
        case .client(let id):
            page("Участник") {
                if let s = store.snapshot, let person = s.person(id) { personDetail(person, in: s) }
                else { unavailable }
            }
        case .quote(let group, let prior):
            page("Новое предложение") {
                AgencyQuoteForm(store: store, groupID: group, previousID: prior,
                    addPerson: { path.append(.newClient) }, review: propose)
                    .id(group + ":" + (prior ?? "new"))
            }
        case .newForClient(let id):
            page("Новое путешествие") {
                if store.managementEnabled, let s = store.snapshot, let p = s.person(id) { repeatTrip(p, in: s) }
                else { unavailable }
            }
        case .quoteForClient(let group, let person):
            page("Новое предложение") {
                if store.managementEnabled, let s = store.snapshot, s.person(person) != nil {
                    AgencyQuoteForm(store: store, groupID: group, previousID: nil, initialPeople: [person],
                        addPerson: { path.append(.newClient) }, review: propose)
                        .id(group + ":" + person)
                } else { unavailable }
            }
        case .newClient:
            page("Участник") { AgencySalesPersonForm(store: store, review: propose) }
        case .newGroup:
            page("Создать группу") { AgencySalesGroupForm(store: store, review: propose) }
        }
    }
    private var unavailable: some View {
        ContentUnavailableView("Запись не подтверждена", systemImage: "arrow.clockwise",
                               description: Text("Обновите данные выбранной организации."))
    }
    @ViewBuilder private func groupDetail(_ g: Sales.Group, in s: Sales.Snapshot) -> some View {
        Text(g.name).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        Text(g.code + " · " + AgencySalesPresentation.day(g.start) + " — " + AgencySalesPresentation.day(g.end))
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        AgencySeatsCard(group: g, breakdown: s.seats(g), compact: false)
        if KeplerOrganizations.agencyGroupEnabled {
            Button {
                openWorkspace(g.id)
            } label: {
                Text("Рабочее пространство группы")
            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
        }
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Закрытие продаж", value: AgencySalesPresentation.moment(g.cutoff))
            LabeledContent("Условия", value: g.terms)
            Text("Цена запрашивается у Kepler. Свободное место в реестре не является подтверждённой услугой.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        Button { path.append(.quote(group: g.id, previous: nil)) } label: { Text("Подготовить предложение") }
            .buttonStyle(BusinessActionStyle())
            .disabled(!store.canWrite || g.free == 0 || g.cutoff <= (store.serverNow ?? Int.max))
        if g.free == 0 {
            Text("Свободных мест нет. Лист ожидания пока не подключён к Kepler; новый резерв недоступен.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        AgencyChannelsCard()
        Text("Бронирования выезда").font(BusinessDesign.TypeStyle.section)
        let rows = s.bookings.filter { $0.group == g.id }.sorted { $0.created > $1.created }
        if rows.isEmpty { Text("Нет записей").font(.subheadline).foregroundStyle(BusinessDesign.muted) }
        ForEach(rows) { b in bookingRow(b, in: s) }
        Text("Предложения выезда").font(BusinessDesign.TypeStyle.section)
        let proposals = s.offers.filter { $0.group == g.id }.sorted { $0.created > $1.created }
        if proposals.isEmpty { Text("Нет записей").font(.subheadline).foregroundStyle(BusinessDesign.muted) }
        ForEach(proposals) { o in offerRow(o, in: s) }
    }

    @ViewBuilder private func offerDetail(_ o: Sales.Offer, in s: Sales.Snapshot) -> some View {
        Text(o.state.title).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        let groupName: String = s.group(o.group)?.name ?? "Выезд"
        let versionSummary: String = "\(groupName) · предложение v\(o.version) · тариф v\(o.rateVersion)"
        Text(verbatim: versionSummary)
            .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        AgencyPriceCard(price: o.price)
        if store.managementEnabled && store.isManager { AgencyMarginCard(store: store, offer: o).id(o.id) }
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Действует до", value: AgencySalesPresentation.moment(o.until))
            LabeledContent("Режим", value: o.mode.title)
            LabeledContent("Условия", value: o.terms)
            participants(o.people, in: s)
            Text("Предложение не удерживает места. До резерва Kepler проверяет тариф и остаток повторно.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        if o.state == .open {
            let reserve = Sales.Command.reserve(.init(group: o.group, people: o.people, offer: o.id))
            Button {
                propose(reserve, "Оформить временный резерв?",
                        String(o.people.count) + " чел. · " + AgencySalesPresentation.money(o.price.total) +
                        ". Это запрос к Kepler по сохранённому предложению, не списание средств.")
            } label: { Text("Запросить резерв") }
            .buttonStyle(BusinessActionStyle()).disabled(!store.maySubmit(reserve, revision: s.revision))
            Button { path.append(.quote(group: o.group, previous: o.id)) } label: { Text("Запросить новую версию цены") }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite || o.until <= (store.serverNow ?? Int.max))
            let revoke = Sales.Command.voidOffer(o.id)
            Button {
                propose(revoke, "Отозвать предложение?", "Предложение будет закрыто на сервере. Места оно не удерживает.")
            } label: { Text("Отозвать предложение") }.buttonStyle(BusinessActionStyle(primary: false))
                .disabled(!store.maySubmit(revoke, revision: s.revision))
        }
        if o.state == .booked, let id = o.booking, s.booking(id) != nil {
            NavigationLink(value: Route.booking(id)) { BusinessOperatorRow(title: "Открыть бронирование", symbol: "ticket") }
                .buttonStyle(.plain).padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }
    }
    @ViewBuilder private func bookingDetail(_ b: Sales.Booking, in s: Sales.Snapshot) -> some View {
        Text(b.status.title).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        Text(b.snapshot.name + " · " + b.snapshot.code).font(.subheadline).foregroundStyle(BusinessDesign.muted)
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Дата оформления", value: AgencySalesPresentation.moment(b.created))
            if b.status == .held {
                LabeledContent("Резерв до", value: AgencySalesPresentation.moment(b.until))
                Text("Временный резерв не подтверждает оплату или услуги. Срок ограничивается тарифом и сервером.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            LabeledContent("Версия условий", value: b.snapshot.terms)
            participants(b.people, in: s)
            if b.status.confirmedSeat || b.status == .completed {
                LabeledContent("Документы", value: b.documentsReady ? "Готовы по Kepler" : "Требуется обработка")
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        if store.managementEnabled, KeplerOrganizations.agencyGroupEnabled {
            Button { openWorkspace(b.group, section: 2) } label: {
                BusinessOperatorRow(title: "Документы и операции выезда", subtitle: "Рабочее пространство группы", symbol: "doc.text.magnifyingglass")
                    .padding(BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(!store.canWrite)
        }
        if let price = b.snapshot.price { AgencyPriceCard(price: price) }
        else { Text("Исторический резерв без зафиксированного тарифа. Подтверждение недоступно.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
        if b.status == .held {
            let confirm = Sales.Command.confirm(b.id)
            if store.isManager {
                Button {
                    propose(confirm, "Запросить подтверждение?", "Kepler сам проверит юридический статус, подтверждение наличия и оплаты этой брони. Никаких ручных отметок об оплате.")
                } label: { Text("Проверить и подтвердить") }
                    .buttonStyle(BusinessActionStyle()).disabled(!store.maySubmit(confirm, revision: s.revision))
                if store.organization.legal != "verified" {
                    Text("Требуется юридическая проверка организации.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
            }
            let cancel = Sales.Command.cancel(b.id)
            Button {
                propose(cancel, "Отменить временный резерв?", "Сервер освободит места только при допустимом состоянии. Это не возврат оплаты.")
            } label: { Text("Отменить резерв") }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.maySubmit(cancel, revision: s.revision))
        }
        if let id = b.snapshot.offer, s.offer(id) != nil {
            NavigationLink(value: Route.offer(id)) { BusinessOperatorRow(title: "Сохранённое предложение", symbol: "doc.text") }
                .buttonStyle(.plain).padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
        }
    }
    @ViewBuilder private func participants(_ ids: [String], in s: Sales.Snapshot) -> some View {
        Text("Участники · " + String(ids.count)).font(.headline)
        ForEach(ids, id: \.self) { id in
            if let person = s.person(id) {
                NavigationLink(value: Route.client(id)) {
                    BusinessOperatorRow(title: person.name, subtitle: person.kind.title, symbol: "person.crop.circle")
                }.buttonStyle(.plain)
            }
        }
    }
    @ViewBuilder private func personDetail(_ p: Sales.Person, in s: Sales.Snapshot) -> some View {
        Text(p.name).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Тип", value: p.kind.title)
            if let guardian = s.person(p.guardian) { LabeledContent("Ответственный", value: guardian.name) }
            if !p.email.isEmpty { LabeledContent("Email", value: p.email) }
            if !p.phone.isEmpty { LabeledContent("Телефон", value: p.phone) }
            LabeledContent("Язык", value: p.language)
            LabeledContent("Размещение", value: AgencySalesPresentation.room(p.room))
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        if store.managementEnabled {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("ID клиента", value: p.id)
                let dependents = s.people.filter { $0.guardian == p.id }.sorted { $0.id < $1.id }
                if !dependents.isEmpty {
                    Text("Связанные участники").font(.headline)
                    ForEach(dependents) { dependent in
                        NavigationLink(value: Route.client(dependent.id)) {
                            BusinessOperatorRow(title: dependent.name, subtitle: dependent.kind.title + " · назначен ответственный", symbol: "person.2")
                        }.buttonStyle(.plain)
                    }
                }
                Button("Оформить новое путешествие") { path.append(.newForClient(p.id)) }
                    .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite)
                Text("Используется текущая карточка клиента. Старые документы, цены, места и подтверждения не копируются.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
        Text("История бронирований").font(BusinessDesign.TypeStyle.section)
        let history = s.bookings.filter { $0.people.contains(p.id) }.sorted { $0.created > $1.created }
        if history.isEmpty { Text("Нет записей").font(.subheadline).foregroundStyle(BusinessDesign.muted) }
        ForEach(history) { b in bookingRow(b, in: s) }
    }
    @ViewBuilder private func repeatTrip(_ person: Sales.Person, in s: Sales.Snapshot) -> some View {
        Text(person.name).font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
        Text("Выберите будущий выезд, затем сверяйте состав и действующие условия. Для несовершеннолетнего вручную добавьте ответственного взрослого.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
        let occupied = Set(s.bookings.filter { $0.status.occupies && $0.people.contains(person.id) }.map(\.group))
        let rows = s.groups.filter { $0.cutoff > (store.serverNow ?? Int.max) && $0.free > 0 && !occupied.contains($0.id) }.sorted { $0.start < $1.start }
        if rows.isEmpty { ContentUnavailableView("Нет доступных выездов по реестру", systemImage: "calendar") }
        ForEach(rows) { g in
            NavigationLink(value: Route.quoteForClient(group: g.id, client: person.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    BusinessOperatorRow(title: g.name, subtitle: g.code + " · " + AgencySalesPresentation.day(g.start), symbol: "calendar")
                    AgencySeatsCard(group: g, breakdown: s.seats(g), compact: true)
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(!store.canWrite)
        }
    }
    private func openWorkspace(_ group: String, section: Int = 0, taskID: String? = nil) {
        guard let workspace = store.groupWorkspace(group) else { return }
        groupWorkspace = GroupLaunch(workspace: workspace, initialSection: section, taskID: taskID)
    }
    private func propose(_ command: Sales.Command, _ title: String, _ details: String) {
        guard active, let state = store.snapshot, store.maySubmit(command, revision: state.revision) else { return }
        review = Review(command: command, revision: state.revision, title: title, details: details)
    }
    private func navigate(_ result: AgencySalesStore.Outcome) {
        switch result.action {
        case .groups: path = [.group(result.id)]
        case .clients:
            if path.last == .newClient { path.removeLast() }
            if path.isEmpty { path = [.client(result.id)] }
        case .offers: path = [.offer(result.id)]
        case .bookings: path = [.booking(result.id)]
        case .voidOffer, .transition: break
        }
        store.clearOutcome()
    }
    private func finish() {
        groupWorkspace?.workspace.close(); groupWorkspace = nil; review = nil; path = []; search = ""; store.close(); dismiss()
    }
}
