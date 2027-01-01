import SwiftUI

private extension AgencyDepartureWork.Summary {
    var lifecycleTitle: String? {
        guard revision > 0, let phase else { return nil }
        return DepartureClose.Phase(rawValue: phase)?.title
    }
}

@MainActor
struct AgencyDepartureCalendar: View {
    typealias Work = AgencyDepartureWork
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: @MainActor () -> Bool
    var tabVisible = true
    var onDetailChange: ((Bool) -> Void)? = nil
    @Environment(\.agencyBrand) private var brand
    @Environment(\.scenePhase) private var phase
    @State private var session = AgencyWorkSession<Work.Index>()
    @State private var selected: String?
    @State private var query = ""
    @State private var filter = Filter.upcoming
    private enum Filter: String, CaseIterable { case upcoming = "Ближайшие", all = "Все даты", archive = "Архив" }

    private struct Month: Identifiable {
        let id: Date
        let items: [Work.Summary]
        var title: String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "ru_RU")
            f.timeZone = BusinessPlanningRules.calendar.timeZone
            f.dateFormat = "LLLL yyyy"
            return f.string(from: id).capitalized
        }
    }
    private func months(_ value: Work.Index) -> [Month] {
        let today = Work.day(Date())
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = value.items.filter { item in
            let show = filter == .archive ? item.archived : !item.archived && (filter == .all || item.endDay >= today)
            return show && (search.isEmpty || (item.title + " " + item.productName).localizedCaseInsensitiveContains(search))
        }.sorted { ($0.startDay, $0.id) < ($1.startDay, $1.id) }
        let calendar = BusinessPlanningRules.calendar
        let grouped = Dictionary(grouping: visible) { item in
            let date = Work.date(item.startDay)
            return calendar.dateInterval(of: .month, for: date)?.start ?? date
        }
        return grouped.keys.sorted().map { Month(id: $0, items: grouped[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Picker("Показать", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.pickerStyle(.segmented)
                if let message = session.message {
                    WorkNotice(message: message, canRetry: !session.denied) { Task { await reload() } }
                }
                if let index = session.value, valid() {
                    let sections = months(index)
                    if sections.isEmpty {
                        ContentUnavailableView("Нет выездов", systemImage: "calendar", description: Text(
                            !query.isEmpty ? "Попробуйте другое название." :
                            index.canManage ? "Проверьте фильтр или создайте выезд во вкладке «Пакеты»." :
                                "Здесь появятся выезды, в которых вам назначили задачи."))
                    }
                    ForEach(sections) { month in
                        Text(month.title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
                        ForEach(month.items) { item in
                            Button { selected = item.id } label: {
                                BusinessOperatorRow(title: item.title, subtitle: subtitle(item),
                                    symbol: item.stale ? "exclamationmark.circle" : "calendar", symbolColor: brand.tint)
                                .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                            }.buttonStyle(.plain)
                        }
                    }
                } else if session.busy { ProgressView().frame(maxWidth: .infinity) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .searchable(text: $query, prompt: "Выезд или пакет")
        .scrollDismissesKeyboard(.interactively)
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle("Календарь и задачи").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .task(id: tabVisible) {
            if tabVisible && session.value == nil && session.message == nil { await reload() }
        }
        .onChange(of: tabVisible) { _, shown in
            // A quick return must be able to start a new initial read while
            // cancellation of the previous transport is still in progress.
            if !shown && session.busy && session.value == nil { session.clear() }
        }
        .onChange(of: selected) { _, id in onDetailChange?(id != nil) }
        .refreshable { await reload() }
        .navigationDestination(item: $selected) { id in
            AgencyDepartureWorkView(client: client, org: org, id: id, valid: { valid() && selected == id },
                onUpdate: reconcile).toolbar(.hidden, for: .tabBar)
        }
        .onChange(of: phase) { _, next in
            if next == .background { session.clear(); selected = nil }
            if next == .active && tabVisible && session.value == nil && valid() { Task { await reload() } }
        }
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func subtitle(_ item: Work.Summary) -> String {
        let text = item.stale ? "Проверьте изменения программы" : item.revision == 0 ? "Составить план" :
            "Выполнено \(item.doneTasks) из \(item.totalTasks)"
        let status = item.lifecycleTitle.map { $0 + " · " } ?? ""
        return item.dates + "\n" + status + text
    }

    private func reload() async {
        guard tabVisible, org.seesDepartureWork else { return }
        await session.run(valid: valid) {
            let index: Work.Index = try await client.masterRequest("GET", org: org, path: ["departures"])
            guard index.valid, !index.canManage || org.managesDepartureWork else { throw KeplerOrganizations.Fault.denied }
            return index
        }
    }

    private func reconcile(_ update: Work.Summary?) {
        guard let selected else { return }
        session.replaceSummary(id: selected, value: update)
    }
}

@MainActor
struct AgencyDepartureWorkView: View {
    typealias Work = AgencyDepartureWork
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let id: String
    let valid: @MainActor () -> Bool
    var onUpdate: @MainActor (Work.Summary?) -> Void = { _ in }
    @State private var session = AgencyWorkSession<Work.Detail>()
    @State private var editing = false
    @State private var journey = false
    @State private var closing = false
    @State private var ordering = false
    @State private var fulfilling = false
    @State private var planDirty = false
    @State private var feedback = 0
    @Environment(\.agencyBrand) private var brand
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let message = session.message {
                    WorkNotice(message: message, canRetry: !session.denied) { Task { await load() } }
                }
                if let data = session.value, valid() {
                    overview(data).disabled(planDirty)
                    if !data.tasks.isEmpty {
                        Text(data.canManage ? "Задачи" : "Мои задачи")
                            .font(BusinessDesign.TypeStyle.section)
                        ForEach(data.tasks.sorted { $0.dueDay < $1.dueDay }) { item in
                            taskRow(item, data).disabled(planDirty)
                        }
                    }
                } else if session.busy { ProgressView().frame(maxWidth: .infinity) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle("План работ").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar { if session.busy { ToolbarItem(placement: .primaryAction) { ProgressView() } } }
        // A whole nested visit, even with several successful changes, costs
        // at most one targeted plan read. Tab switches do not invalidate it.
        .task(id: !closing && !journey && !ordering && !fulfilling && phase == .active) {
            guard !closing, !journey, !ordering, !fulfilling, phase == .active else { return }
            if planDirty || (session.value == nil && session.message == nil) { await load() }
        }
        .refreshable { if !editing && !journey && !closing && !ordering && !fulfilling { await load() } }
        .navigationDestination(isPresented: $fulfilling) {
            if let data = session.value, data.canManage, org.role == .owner, data.departure.mode == .iumrah {
                GroupFulfillmentView(client: client, org: org, plan: data, planSession: session,
                                     save: save, valid: { valid() && fulfilling && !session.denied }, changed: {
                    planDirty = true
                    await load()
                })
            }
        }
        .onChange(of: session.value?.departure.mode) { _, next in
            if next != .iumrah { fulfilling = false }
        }
        .navigationDestination(isPresented: $ordering) {
            if let data = session.value, data.canManage {
                SupplyBuyerWorkspace(client: client, org: org, plan: data,
                                     valid: { valid() && ordering }, changed: { planDirty = true })
                    .toolbar(.hidden, for: .tabBar)
            }
        }
        .navigationDestination(isPresented: $closing) {
            DepartureCloseView(client: client, org: org, id: id, plan: session.value?.departure,
                               onMutation: { planDirty = true }, valid: { valid() && closing })
                .toolbar(.hidden, for: .tabBar)
        }
        .navigationDestination(isPresented: $journey) {
            JourneyWorkView(client: client, org: org, id: id, guide: !org.managesDepartureWork,
                plan: session.value, invalidatePlan: { planDirty = true }, valid: { valid() && journey })
                .toolbar(.hidden, for: .tabBar)
        }
        .sensoryFeedback(.success, trigger: feedback)
        .sheet(isPresented: $editing) {
            if let data = session.value, let plan = Work.Plan(data), valid() {
                AgencyWorkPlanEditor(data: data, plan: plan, session: session, save: save)
                    .agencyBrand(brand)
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                editing = false
                journey = false
                closing = false
                ordering = false
                fulfilling = false
                planDirty = false
                session.clear()
            }
        }
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    @ViewBuilder private func overview(_ data: Work.Detail) -> some View {
        let info = data.departure
        Text(info.title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
        Text(info.dates).foregroundStyle(BusinessDesign.muted)
        if let title = info.lifecycleTitle {
            Text(title).font(.headline).foregroundStyle(brand.tint)
        }
        if info.stale {
            Text("Программа изменилась. Сверьте даты, места и ответственных. До сохранения нового плана задачи скрыты от команды.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        }
        if data.canManage {
            if info.revision > 0 {
                let budget = Work.amount(data.budgetMinor ?? 0, data.currency ?? "USD")
                BusinessOperatorRow(title: info.mode.title, subtitle: "Плановый бюджет · " + budget,
                    symbol: "list.bullet.clipboard", symbolColor: brand.tint, chevron: false)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }
            if data.canEditPlan {
                let title = data.repairOnly ? "Заменить сотрудников" : info.revision == 0 ? "Составить план" : "Изменить план"
                Button(title) { editing = true }
                    .buttonStyle(BusinessActionStyle()).disabled(session.busy || session.needsReload)
                if info.revision == 0 {
                    Text("Подготовим задачи по программе пакета. Вы сможете проверить сроки и распределить работу.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
            }
        }
        if data.canManage && org.managesDepartureWork && info.revision > 0 {
            if info.mode == .iumrah && org.role == .owner && !info.archived {
                Button { fulfilling = true } label: {
                    BusinessOperatorRow(title: "Оформление группы", subtitle: "Лимит, подтверждения и документы",
                                        symbol: "checklist", symbolColor: brand.tint)
                        .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain).disabled(session.busy || session.needsReload || info.stale)
            }
            Button { ordering = true } label: {
                BusinessOperatorRow(title: "Заказы поставщикам", subtitle: "Каталог, договоры и наличие на даты групп",
                                    symbol: "shippingbox", symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(session.busy || session.needsReload)
        }
        let assignedGuide = (org.canGuide || !org.hasExplicitDuties) && data.tasks.contains {
            $0.component == .guide && $0.groupID != nil && $0.assignmentValid && $0.assigneeID == client.uid
        }
        if !info.stale && !info.archived && info.revision > 0 && (data.canManage || (assignedGuide && info.allowsGuide)) {
            Button { journey = true } label: {
                BusinessOperatorRow(title: data.canManage ? "Сопровождение поездки" : "Мои группы в поездке",
                    subtitle: data.canManage ? "Участники, документы и программа" : "Сбор, расписание и перекличка",
                    symbol: "person.3", symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(session.busy || session.needsReload)
        } else if !data.canManage && !assignedGuide && info.allowsGuide && data.tasks.contains(where: { $0.component == .guide }) {
            Text("Чтобы открыть список участников, попросите руководителя указать группу в задаче гида.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        if data.canManage && org.managesDepartureWork && info.revision > 0 &&
            (info.mode == .manual || info.mode == .hybrid || info.mode == .iumrah) {
            Button { closing = true } label: {
                BusinessOperatorRow(title: "Проведение выезда",
                    subtitle: org.role == .owner ? "Сбор, отправление, возвращение и расчёты" : "Сбор, отправление и возвращение",
                    symbol: "airplane.departure", symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(session.busy || session.needsReload)
        }
        if !data.groups.isEmpty {
            Text(data.canManage ? "Группы" : "Мои группы").font(BusinessDesign.TypeStyle.section)
            ForEach(data.groups) { group in
                LabeledContent(group.name, value: "\(group.seats) мест")
            }
        }
    }

    private func taskRow(_ item: Work.Item, _ data: Work.Detail) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(item.title, systemImage: item.component.symbol).font(.headline)
            let group = data.groups.first { $0.id == item.groupID }?.name ?? "Весь выезд"
            Text(group + " · " + item.route.title).font(.subheadline).foregroundStyle(BusinessDesign.muted)
            if data.canManage {
                Text(item.assignedMember(in: data.members)?.label ?? "Назначьте сотрудника заново").font(.subheadline)
            }
            if let contract = item.tariff {
                Text(contract.partnerName + " · " + contract.number + " · " + Work.amount(contract.tariffMinor, contract.currency) + " за " + contract.unitTitle)
                    .font(.subheadline)
                Label(contract.provenance, systemImage: contract.editionDigest == nil ? "doc.text" : "signature")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                if contract.kind != "price" {
                    Text("Снятие квоты · " + Work.dateText(item.serviceDay - contract.releaseDays))
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                Text("Оплата до " + Work.dateText(item.serviceDay - contract.paymentDays))
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            Text("Срок · " + Work.dateText(item.dueDay) + "   Услуга · " + Work.dateText(item.serviceDay))
                .font(.footnote)
                .foregroundStyle(item.status != .done && item.dueDay < Work.day(Date()) ? Color.orange : BusinessDesign.muted)
            if data.departure.allowsStatus(item) {
                Menu {
                    ForEach(Work.Status.allCases, id: \.self) { status in
                        Button {
                            Task { await update(item, data, status) }
                        } label: { Label(status.title, systemImage: status.symbol) }.disabled(status == item.status)
                    }
                } label: {
                    Label(item.status.title, systemImage: item.status.symbol).font(.headline)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .disabled(session.busy || session.needsReload)
            } else {
                Label(item.status.title, systemImage: item.status.symbol).font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func load() async { _ = await perform() }

    private func update(_ item: Work.Item, _ data: Work.Detail, _ status: Work.Status) async {
        guard !planDirty, session.value == data, data.departure.allowsStatus(item), item.status != status else { return }
        let body = Work.Update(expectedRevision: data.departure.revision, planRevision: data.departure.planRevision, status: status)
        guard let bytes = try? JSONEncoder().encode(body) else { return }
        _ = await perform(bytes, taskID: item.id)
    }

    private func save(_ plan: Work.Plan) async -> Bool {
        guard !planDirty, let data = session.value, data.canEditPlan, plan.issue(for: data) == nil, let body = try? JSONEncoder().encode(plan.command) else { return false }
        return await perform(body)
    }

    private func perform(_ body: Data? = nil, taskID: String? = nil) async -> Bool {
        let path = ["departures", id] + (taskID.map { ["tasks", $0] } ?? [])
        let ok = await session.run(writing: body != nil, valid: valid) {
            let next: Work.Detail = try await client.masterRequest(body == nil ? "GET" : "PUT", org: org, path: path, body: body)
            guard next.valid(id: id, uid: client.uid), !next.canManage || org.managesDepartureWork else {
                throw KeplerOrganizations.Fault.denied
            }
            return next
        }
        if ok {
            planDirty = false
            onUpdate(session.value?.departure)
            if body != nil { feedback += 1 }
        } else if session.denied {
            editing = false
            onUpdate(nil)
        }
        return ok
    }
}

private struct WorkNotice: View {
    let message: String
    let canRetry: Bool
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading) {
            Text(message).font(.subheadline)
            if canRetry { Button("Обновить", action: retry).frame(minHeight: 44) }
        }
    }
}
