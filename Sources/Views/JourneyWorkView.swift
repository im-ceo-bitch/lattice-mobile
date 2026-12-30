import SwiftUI

@MainActor
struct JourneySaleLink: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let sale: ActiveSale
    let valid: @MainActor () -> Bool
    @Binding var isOpen: Bool
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        if sale.state == "reserved", !client.uid.isEmpty, valid(), org.managesDepartureWork || org.role == .operatorRole {
            Section {
                Button { isOpen = true } label: {
                    BusinessOperatorRow(title: "Сопровождение поездки", subtitle: "Документы и размещение участников",
                        symbol: "person.2", symbolColor: brand.tint)
                }.buttonStyle(.plain)
            }
        }
    }
}

@MainActor
struct JourneyWorkView: View {
    typealias Work = JourneyWork
    private let saleID: String?
    private let plan: AgencyDepartureWork.Detail?
    private let invalidatePlan: @MainActor () -> Void
    @State private var session: JourneySession
    @State private var groupID: String?
    @State private var query = ""
    @State private var filter = Work.Filter.all
    @State private var selection: Selection?
    @State private var changed = false
    @State private var openedAt = 0
    @Environment(\.agencyBrand) private var brand
    @Environment(\.scenePhase) private var phase

    private enum Selection: Identifiable {
        case group(Work.Group), person(Work.Person)
        func unchanged(in list: Work.Roster) -> Bool {
            switch self {
            case .group(let g): return list.groups.contains(g)
            case .person(let p): return list.items.contains(p)
            }
        }
        var id: String {
            switch self {
            case .group(let g): return g.id
            case .person(let p): return p.id
            }
        }
    }

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, id: String,
         saleID: String? = nil, guide: Bool = false, plan: AgencyDepartureWork.Detail? = nil,
         initialGroup: String? = nil, initialFilter: Work.Filter = .all,
         invalidatePlan: @escaping @MainActor () -> Void = {},
         valid: @escaping @MainActor () -> Bool) {
        _groupID = State(initialValue: initialGroup)
        _filter = State(initialValue: initialFilter)
        self.invalidatePlan = invalidatePlan
        self.saleID = saleID
        self.plan = plan
        _session = State(initialValue: JourneySession(client: client, org: org, id: id, guide: guide,
                                                     fallbackPhase: plan?.departure.phase, valid: valid))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let message = session.message {
                    Text(message).font(.subheadline)
                    if !session.denied {
                        Button("Обновить") { Task { await session.load() } }.disabled(session.loading)
                    }
                }
                if changed {
                    Text("Данные изменились на другом устройстве. Проверьте обновлённый список.")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }
                if let roster = session.roster, session.current {
                    contents(roster)
                } else if session.loading { ProgressView().frame(maxWidth: .infinity) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle("Сопровождение").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .searchable(text: $query, prompt: "Имя участника")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { if selection == nil { changed = false; await session.load() } }
        .sensoryFeedback(.success, trigger: session.feedback)
        .task(id: phase) {
            guard phase == .active else { return }
            if session.roster == nil && session.message == nil { await session.load() }
            while session.current && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard session.roster != nil, !session.needsReload else { continue }
                await session.load(ifChanged: true)
            }
        }
        .onChange(of: session.current) { _, current in
            if !current { selection = nil; query = ""; session.clear() }
        }
        .onChange(of: phase) { _, value in
            if value == .inactive { session.suspendReads() }
            if value == .background {
                selection = nil
                query = ""
                session.clear()
            }
        }
        .onChange(of: session.feedback) { _, _ in invalidatePlan() }
        .onChange(of: session.denied) { _, denied in
            if denied { invalidatePlan() }
        }
        .onChange(of: session.roster?.phase) { previous, next in
            if let next, let plan, next != plan.departure.phase { invalidatePlan() }
            if previous != nil && previous != next {
                changed = selection != nil
                selection = nil
            }
        }
        .onChange(of: session.roster?.revision) { old, new in
            if old != nil && old != new {
                // A check-in by a different group must not erase a scan in progress.
                // Drop a draft if its own record changed or the user lost access.
                if let selection {
                    if let list = session.roster, session.feedback == openedAt {
                        if !selection.unchanged(in: list) {
                            changed = true
                            self.selection = nil
                        }
                    } else { self.selection = nil }
                }
                if !((session.roster?.groups ?? []).contains { $0.id == groupID }) { groupID = nil }
            }
        }
        .sheet(item: $selection, onDismiss: { session.clearValidationError() }) { target in
            if let list = session.roster, session.current {
                NavigationStack {
                    Group {
                        switch target {
                        case .group(let group):
                            JourneyGroupView(session: session, roster: list, group: group)
                        case .person(let person):
                            JourneyPersonView(session: session, roster: list, person: person)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Закрыть") { selection = nil }.disabled(session.writing)
                        }
                    }
                }
                .interactiveDismissDisabled(session.writing).agencyBrand(brand).privacySensitive()
                .overlay { if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() } }
            }
        }
        .overlay { if phase != .active { BusinessDesign.background.ignoresSafeArea() } }
    }

    @ViewBuilder private func contents(_ roster: Work.Roster) -> some View {
        let all = roster.filtered(saleID: saleID, groupID: nil, query: "", filter: .all)
        let groups = roster.groups.filter { group in saleID == nil || all.contains(where: { $0.groupID == group.id }) }
        let people = roster.filtered(saleID: saleID, groupID: groupID, query: query, filter: filter)
        if query.isEmpty {
            if let title = plan?.departure.title { Text(title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader) }
            if !roster.canEdit {
                Text("Группа вернулась. Программа и список участников доступны для просмотра.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            } else if roster.phase == "departed" {
                Text("Группа в пути").font(.headline)
            }
            summary(roster, all)
            if groups.isEmpty && saleID == nil && roster.role == .manager && roster.canAssign {
                Text("Добавьте группы в план выезда, чтобы назначить гидов и распределить участников.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
            ForEach(groups) { group in
                Button { changed = false; openedAt = session.feedback; selection = .group(group) } label: {
                    BusinessOperatorRow(title: group.name, subtitle: groupSummary(group, roster: roster),
                        symbol: "bus", symbolColor: brand.tint)
                        .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                }.buttonStyle(.plain).disabled(!session.ready)
            }
        }
        HStack {
            Text("Участники · \(people.count)").font(BusinessDesign.TypeStyle.section)
            Spacer()
            Menu {
                Picker("Показать", selection: $filter) {
                    ForEach(Work.Filter.allCases.filter { visible($0, roster.role) }, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                if !groups.isEmpty {
                    Picker("Группа", selection: $groupID) {
                        Text("Все группы").tag(String?.none)
                        ForEach(groups) { g in Text(g.name).tag(Optional(g.id)) }
                    }
                }
            } label: {
                Image(systemName: filter == .all && groupID == nil ? "line.3.horizontal.decrease.circle" :
                    "line.3.horizontal.decrease.circle.fill").font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("Фильтр участников")
        }
        if filter != .all || groupID != nil {
            let group = groups.first(where: { $0.id == groupID })
            Button([group?.name, filter == .all ? nil : filter.rawValue, "Сбросить"].compactMap { $0 }.joined(separator: " · ")) {
                filter = .all; groupID = nil
            }.font(.subheadline).frame(minHeight: 44)
        }
        if people.isEmpty {
            ContentUnavailableView("Нет участников", systemImage: "person.2", description: Text(
                all.isEmpty ? "Здесь появятся участники подтверждённых бронирований." : "Измените поиск или фильтр."))
        }
        ForEach(people) { p in
            Button { changed = false; openedAt = session.feedback; selection = .person(p) } label: {
                BusinessOperatorRow(title: p.display, subtitle: subtitle(p, roster),
                    symbol: !p.issue.isEmpty ? "exclamationmark.circle" : p.attendance == .present ? "checkmark.circle" : "person",
                    symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(!session.ready)
        }
    }

    @ViewBuilder private func summary(_ roster: Work.Roster, _ people: [Work.Person]) -> some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if roster.role != .operator {
                    LabeledContent("На месте", value: "\(people.filter { $0.attendance == .present }.count) из \(people.count)")
                    LabeledContent("Проблемы", value: "\(people.filter { !$0.issue.isEmpty }.count)")
                }
                if roster.role != .guide {
                    ForEach(Work.Kind.allCases, id: \.self) { kind in
                        let issued = people.filter { $0.document(kind) != nil }.count
                        LabeledContent(kind.title, value: "Выдано \(issued) из \(people.count)")
                        if issued < people.count, roster.canEdit, let plan, plan.canManage {
                            let component: AgencyDepartureWork.Component = kind == .visa ? .visa : kind == .ticket ? .flight : .hotel
                            ForEach(plan.tasks.filter { $0.component == component && $0.status != .done }) { task in
                                let owner = task.assignedMember(in: plan.members)?.label ?? "Назначьте сотрудника"
                                Text("\(task.title) · \(owner) · до \(AgencyDepartureWork.dateText(task.dueDay))")
                                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                            }
                        }
                    }
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
    }

    private func groupSummary(_ group: Work.Group, roster: Work.Roster) -> String {
        var pieces = [String]()
        if saleID == nil { pieces.append("\(group.assigned) из \(group.seats) мест") }
        if !group.bus.isEmpty { pieces.append("Автобус " + group.bus) }
        if !group.meeting.isEmpty { pieces.append(group.meeting) }
        if roster.canAssign && roster.role == .manager && !group.guideAssigned { pieces.append("Назначьте гида в плане") }
        return pieces.isEmpty ? "Программа и сбор" : pieces.joined(separator: " · ")
    }

    private func visible(_ option: Work.Filter, _ role: Work.Role) -> Bool {
        switch role {
        case .guide: return [.all, .issue, .missing].contains(option)
        case .operator: return ![.issue, .missing].contains(option)
        case .manager: return true
        }
    }

    private func subtitle(_ p: Work.Person, _ list: Work.Roster) -> String {
        let group = list.groups.first { $0.id == p.groupID }?.name ?? "Без группы"
        var parts = [group]
        if list.role != .operator { parts.append(p.attendance.title) }
        if list.role != .guide { parts.append(p.verified ? "Документы \(p.documents.count)/3" : "Проверьте анкету") }
        if !p.issue.isEmpty { parts.append("Проблема") }
        return parts.joined(separator: " · ")
    }
}
