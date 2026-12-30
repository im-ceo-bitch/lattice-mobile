import SwiftUI

@MainActor
struct GroupFulfillmentView: View {
    typealias S = GroupFulfillment
    typealias Work = AgencyDepartureWork

    private enum Route: Hashable {
        case orders(SupplyPurchaseDraft.Focus)
        case documents(String?, JourneyWork.Filter)
        case payments(String?)
        case close
    }

    private let client: KeplerOrganizations
    private let org: KeplerOrganizations.Organization
    private let plan: Work.Detail
    private let planSession: AgencyWorkSession<Work.Detail>
    private let save: @MainActor (Work.Plan) async -> Bool
    private let changed: @MainActor () async -> Void

    @State private var session: GroupFulfillmentSession
    @State private var route: Route?
    @State private var decision: FulfillmentDecision?
    @State private var editing = false
    @State private var focusedTask: Work.Item?
    @State private var dirty = false
    @State private var selectedGroup: String?
    @State private var onlyOpen = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, plan: Work.Detail,
         planSession: AgencyWorkSession<Work.Detail>, save: @escaping @MainActor (Work.Plan) async -> Bool,
         valid: @escaping @MainActor () -> Bool, changed: @escaping @MainActor () async -> Void) {
        self.client = client
        self.org = org
        self.plan = plan
        self.planSession = planSession
        self.save = save
        self.changed = changed
        _session = State(initialValue: GroupFulfillmentSession(client: client, org: org,
            departure: plan.departure.id, valid: valid))
    }

    private var active: Bool { phase == .active && route == nil && !editing && decision == nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if !session.current {
                    ContentUnavailableView("Доступ к оформлению закрыт", systemImage: "lock")
                } else {
                    if let message = session.message { recovery(message) }
                    if let data = session.snapshot {
                        contents(data).disabled(!session.ready || dirty)
                    } else if session.busy {
                        ProgressView("Проверяем заказы").frame(maxWidth: .infinity)
                    }
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Оформление группы").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Обновить оформление").disabled(!session.current || session.busy || !active)
            }
        }
        .task(id: active) {
            guard active else { return }
            if dirty { await reload() }
            else { await session.load() }
        }
        .refreshable { if active { await reload() } }
        .navigationDestination(item: $route) { target in destination(target) }
        .sheet(item: $decision) { selection in
            if let snapshot = session.snapshot, session.current {
                FulfillmentReview(selection: selection, data: snapshot, session: session).agencyBrand(brand)
            }
        }
        .sheet(isPresented: $editing) {
            if let draft = Work.Plan(plan), session.current {
                AgencyWorkPlanEditor(data: plan, plan: draft, session: planSession, initialTask: focusedTask) { value in
                    guard await save(value) else { return false }
                    dirty = true
                    return true
                }.agencyBrand(brand)
            }
        }
        .onChange(of: session.current) { _, current in if !current { reset() } }
        .onChange(of: phase) { _, next in if next == .background { reset() } }
        .onChange(of: session.snapshot?.witness) { _, _ in
            if session.snapshot?.services.contains(where: { $0.groupID == selectedGroup }) != true { selectedGroup = nil }
        }
        .sensoryFeedback(.success, trigger: session.feedback)
        .privacySensitive().allowsHitTesting(phase == .active).accessibilityHidden(phase != .active)
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func reset() {
        decision = nil
        editing = false
        route = nil
        dirty = false
        session.clear()
    }

    private func reload() async {
        if await session.load(force: true) {
            if session.snapshot?.phase.rawValue != (plan.departure.phase ?? "planned") {
                await changed()
            }
            dirty = false
        }
    }

    private func modified() {
        dirty = true
    }

    @ViewBuilder private func destination(_ target: Route) -> some View {
        let valid: @MainActor () -> Bool = { session.current && route == target }
        if session.current {
            switch target {
            case .orders(let focus):
                SupplyBuyerWorkspace(client: client, org: org, plan: plan, focus: focus,
                                     valid: valid, changed: modified)
            case .documents(let group, let filter):
                JourneyWorkView(client: client, org: org, id: plan.departure.id, plan: plan,
                                initialGroup: group, initialFilter: filter, invalidatePlan: modified,
                                valid: valid).toolbar(.hidden, for: .tabBar)
            case .payments(let order):
                PayablesView(client: client, org: org, departureID: plan.departure.id, orderID: order,
                             valid: valid, onMutation: modified)
            case .close:
                DepartureCloseView(client: client, org: org, id: plan.departure.id, plan: plan.departure,
                                   onMutation: modified, valid: valid).toolbar(.hidden, for: .tabBar)
            }
        }
    }

    @ViewBuilder private func recovery(_ message: String) -> some View {
        Text(message).font(.subheadline)
        if let key = session.retryID {
            Text(key).font(.caption.monospaced()).textSelection(.enabled)
            Button("Повторить запрос") { Task { await session.retry() } }
                .buttonStyle(BusinessActionStyle(primary: false))
        }
        Button("Обновить данные") { Task { await reload() } }
            .frame(minHeight: 44).disabled(session.busy)
    }

    @ViewBuilder private func contents(_ data: S) -> some View {
        let group = selectedGroup
        let visible = data.services.filter { (group == nil || group == $0.groupID) && (!onlyOpen || !$0.complete) }
        Text(data.name.isEmpty ? plan.departure.title : data.name).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
        Text(plan.departure.dates).foregroundStyle(BusinessDesign.muted)
        overview(data)
        if data.canDecide && !data.eligible.isEmpty {
            Button("Проверить перед отправкой · \(data.eligible.count)") { decision = .run }
                .buttonStyle(BusinessActionStyle()).disabled(data.limitMinor == 0)
        }
        serviceFilter(data)
        if visible.isEmpty {
            Text(onlyOpen ? "Нет услуг, требующих внимания." : "Распределите участников и добавьте задачи в плане выезда.")
                .foregroundStyle(BusinessDesign.muted)
        }
        ForEach(visible) { item in
            FulfillmentServiceCard(item: item, data: data, canEdit: plan.canEditPlan,
                edit: { edit(item) }, approve: { decision = .approve($0) },
                documents: { route = .documents(item.groupID, $0) },
                order: { id in
                    route = .orders(.init(groupID: item.groupID, component: item.component.rawValue,
                                          people: item.people, orderID: id))
                }, payment: { route = .payments($0) })
        }
    }

    private func edit(_ service: S.Service) {
        guard plan.canEditPlan, session.ready, session.snapshot?.phase == .planned else { return }
        let matching = plan.tasks.filter { task in
            task.component == service.component && (task.groupID == service.groupID ||
                (task.groupID == nil && (service.component != .guide || plan.groups.count == 1)))
        }
        focusedTask = nil
        if matching.count == 1, var task = matching.first {
            if task.component == .guide && task.groupID == nil {
                task.groupID = service.groupID
                task.status = .todo
            }
            focusedTask = task
        } else if matching.isEmpty, plan.tasks.count < 100,
                  let owner = plan.members.first(where: { $0.id == plan.actor }) {
            let start = plan.departure.startDay
            focusedTask = Work.Item(title: service.component.title, component: service.component, route: .iumrah,
                                    dueDay: start, serviceDay: start, assigneeID: owner.id,
                                    memberToken: owner.token, groupID: service.groupID)
        }
        editing = true
    }

    private func overview(_ data: S) -> some View {
        let required = data.services.filter(\.required)
        return VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text(data.ready ? "Услуги и документы готовы" : "Подготовка выезда")
                .font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            LabeledContent("Услуги подтверждены", value: "\(required.filter(\.confirmed).count) из \(required.count)")
            Button { route = .documents(nil, data.assigned < data.people ? .unassigned : .all) } label: {
                BusinessOperatorRow(title: "Участники и документы", subtitle: "В группах · \(data.assigned) из \(data.people)",
                                    symbol: "person.3", symbolColor: brand.tint)
            }.buttonStyle(.plain)
            BusinessInlineDivider()
            DisclosureGroup {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                    LabeledContent("Бюджет", value: Work.amount(data.budgetMinor, data.currency))
                    LabeledContent("Обязательства", value: Work.amount(data.committedMinor, "USD"))
                    LabeledContent("Нужно на оплату", value: Work.amount(data.neededMinor, "USD"))
                    LabeledContent("Доступно на счёте", value: Work.amount(data.bankMinor, "USD"))
                    Text("Учитываются и платежи по другим выездам через iumrah.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    Button("Счета и авансы") { route = .payments(nil) }.frame(minHeight: 44)
                }.font(.subheadline).padding(.top, BusinessDesign.Space.sm)
            } label: {
                LabeledContent("Лимит на выезд", value: Work.amount(data.limitMinor, "USD"))
                    .frame(minHeight: 44)
            }.tint(brand.tint)
            if data.neededMinor > data.bankMinor {
                Text("Не хватает " + Work.amount(data.neededMinor - data.bankMinor, "USD"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.orange)
            }
            if data.canDecide {
                Button(data.limitMinor == 0 ? "Установить лимит" : "Изменить лимит") { decision = .limit }
                    .buttonStyle(BusinessActionStyle(primary: data.limitMinor == 0))
                    .disabled(data.budgetMinor == 0)
                if data.budgetMinor == 0 {
                    Text("Сначала укажите бюджет в плане выезда.").font(.footnote)
                }
            } else if data.currency != "USD" {
                Text("Для отправки заказов укажите бюджет в USD.").font(.footnote)
            }
            BusinessInlineDivider()
            Menu {
                if plan.canEditPlan && data.phase == .planned {
                    Button { focusedTask = nil; editing = true } label: {
                        Label("План и ответственные", systemImage: "person.crop.circle")
                    }
                }
                Button { route = .payments(nil) } label: {
                    Label("Расчёты с поставщиками", systemImage: "creditcard")
                }
                Button { route = .close } label: {
                    Label("Проведение выезда", systemImage: "airplane.departure")
                }
            } label: {
                LabeledContent("Действия с выездом") {
                    Label(data.phase.title, systemImage: "chevron.up.chevron.down")
                }.frame(minHeight: 44)
            }
        }.monospacedDigit().padding(BusinessDesign.Size.controlInset).businessCard()
    }

    private func serviceFilter(_ data: S) -> some View {
        var keys = Set<String>()
        let groups = data.services.filter { keys.insert($0.groupID).inserted }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Услуги").font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            if groups.count > 1 {
                Picker("Группа", selection: $selectedGroup) {
                    Text("Все группы").tag(String?.none)
                    ForEach(groups) { item in Text(item.groupName).tag(Optional(item.groupID)) }
                }.pickerStyle(.menu)
            }
            Toggle("Требуют внимания", isOn: $onlyOpen).tint(brand.tint).frame(minHeight: 44)
        }
    }
}
