import SwiftUI

// Local tools share the departure snapshot and only the explicitly selected
// travellers. The real booking queue is never joined by name or travel date.
struct GroupOperationsWorkspace: View {
    typealias Draft = GroupOperationsDraft
    let plan: BusinessDeparturePlan
    let people: [DepartureParty.Member]
    @Binding var work: Draft
    var demo = false
    @State private var day: Date?
    private var days: [Date] {
        Set(work.visits.map { BusinessPlanningRules.day($0.start) }).sorted()
    }
    private var events: [Draft.Visit] {
        guard let day, days.contains(day) else { return work.visits }
        return work.visits.filter { BusinessPlanningRules.day($0.start) == day }
    }
    @State private var edit: Draft.Visit?
    @State private var remove: Draft.Visit?
    private var cities: [Draft.City] { plan.product.madinahNights == 0 ? [.makkah] : [.makkah,.madinah] }
    private func units(_ city: Draft.City) -> [Draft.Unit] {
        guard let capacity = plan.capacityPlan else { return [] }
        return Draft.units(city == .makkah ? capacity.makkah : capacity.madinah)
    }
    private var warnings: [String] {
        var list = people.isEmpty ? ["Состав ещё не выбран"] : []
        let unchecked = people.filter { !$0.reviewed }.count
        if unchecked > 0 { list.append("Не сверены данные · " + String(unchecked)) }
        for city in cities {
            let count = work.roomIssues(city: city, units: units(city), people: people).count
            if count > 0 { list.append(city.rawValue + " · замечаний по размещению " + String(count)) }
        }
        let count = work.documents.exceptions.count + work.documents.preview.filter { $0.reason != nil }.count
        if count > 0 { list.append("Исключения в документах · " + String(count)) }
        if !work.documents.preview.isEmpty { list.append("Завершите сверку импорта") }
        for item in work.visits where !work.visitIssues(item, plan: plan, people: people).isEmpty {
            list.append("Проверьте расписание · " + item.label)
        }
        return list + companionIssues()
    }
    private func companionIssues() -> [String] {
        people.compactMap { person in
            guard person.kind != .adult else { return nil }
            return people.contains { $0.id == person.companion && $0.kind == .adult } ? nil : person.name + " · нужен взрослый"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Подготовка группы").font(.title2.bold())
            Text(demo ? "Учебный состав · вымышленные данные" : "До блокировки или изменения плана. Данные не отправляются поставщикам.").font(.footnote).foregroundStyle(.secondary)
            let checks = warnings
            if people.count > plan.maximum {
                Text("Превышен максимум выезда. Проверьте состав.").foregroundStyle(.orange)
            }
            Text("Данные сверены · " + String(people.filter(\.reviewed).count) + " из " + String(people.count))
                .font(.subheadline)
            if people.count < plan.minimum {
                Text("До планового минимума · " + String(plan.minimum - people.count) + ". Это не подтверждённая загрузка.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if work.visits.isEmpty {
                Text("Рекомендуем добавить время встречи и трансфера.").font(.footnote).foregroundStyle(.secondary)
            }
            if !checks.isEmpty {
                DisclosureGroup("Требуют проверки · " + String(checks.count)) {
                    ForEach(Array(checks.enumerated()), id: \.offset) { _, issue in
                        Text(issue).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                    }
                }
            }
            NavigationLink {
                GroupDocumentReview(plan: plan, people: people, batch: $work.documents, acceptsFiles: !demo)
            } label: {
                BusinessOperatorRow(title: "Документы", subtitle: "Сверено в подборе · " + String(work.documents.approved.count), symbol: "doc.text")
            }.buttonStyle(.plain)
            BusinessInlineDivider()
            ForEach(cities, id: \.self) { city in
                NavigationLink {
                    GroupRoomEditor(city: city, units: units(city), people: people, work: $work)
                } label: {
                    let count = work.stays[city]?.assignments.count ?? 0
                    BusinessOperatorRow(title: "Размещение · " + city.rawValue,
                        subtitle: "Распределено \(count) из \(people.count)", symbol: "bed.double")
                }.buttonStyle(.plain)
                BusinessInlineDivider()
            }
            schedule
            DisclosureGroup("Финансы группы") {
                VStack(alignment: .leading, spacing: 8) {
                    if let price = plan.price, !people.isEmpty, people.count <= plan.maximum,
                       people.allSatisfy({ $0.kind == .adult }) {
                        Text((price * Decimal(people.count)).formatted(.currency(code: plan.product.currency))).font(.title2.bold())
                        Text("Плановая стоимость для выбранных взрослых")
                    } else { Text("Для расчёта нужны состав и тарифы.") }
                    Text("Фактические оплаты и возвраты доступны только в подтверждённых бронированиях.").font(.footnote)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            }
            BusinessInlineDivider()
            NavigationLink { GroupAnnouncement(people: people, work: $work) } label: {
                BusinessOperatorRow(title: "Объявление", subtitle: "Черновик для выбранных участников", symbol: "megaphone")
            }.buttonStyle(.plain)
            DisclosureGroup("Изменения за сеанс · " + String(work.changes.count)) {
                ForEach(Array(work.changes.enumerated()), id: \.offset) { _, change in
                    Text(change).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                }
            }
        }
        .sheet(item: $edit) { item in
            NavigationStack {
                GroupVisitEditor(plan: plan, people: people, work: $work, item: item)
            }
        }
        .confirmationDialog("Убрать из плана?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible, presenting: remove) { item in
            Button("Убрать", role: .destructive) {
                work.visits.removeAll { $0.id == item.id }
                work.record(item.service.rawValue + " · убрано из плана")
            }
        } message: { _ in Text("Услуга у поставщика не отменяется. Проверьте пересадки, размещение и финансовые последствия.") }
    }
    private var schedule: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Расписание группы").font(.headline)
            Text("Время Эр-Рияда · предварительный план").font(.footnote).foregroundStyle(.secondary)
            if !days.isEmpty {
                Picker("День выезда", selection: $day) {
                    Text("Все дни").tag(Date?.none)
                    ForEach(days, id: \.self) { value in
                        Text(BusinessPlanningRules.dateText(value)).tag(Optional(value))
                    }
                }.onChange(of: days) { _, values in
                    if let day, !values.contains(day) { self.day = nil }
                }
            }
            ForEach(events) { item in
                HStack {
                    Button { edit = item } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.service.rawValue + " · " + item.label).font(.headline)
                            Text(item.resource + " · " + String(item.audience(people).count) + " чел.")
                            Text(item.start, style: .date)
                            if BusinessPlanningRules.day(item.start) != BusinessPlanningRules.day(item.end) {
                                Text(item.end, style: .date)
                            }
                            HStack { Text(item.start, style: .time); Text("–"); Text(item.end, style: .time) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    Menu {
                        Button("Изменить") { edit = item }
                        Button("Убрать из плана", role: .destructive) { remove = item }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).businessGlass(in: Circle(), interactive: true)
                    }.accessibilityLabel("Действия с услугой")
                }
                BusinessInlineDivider()
            }
            Button("Добавить услугу в план") {
                let start = BusinessPlanningRules.day(plan.startDate).addingTimeInterval(36000)
                edit = Draft.Visit(start: start, end: start.addingTimeInterval(3600), limit: plan.maximum)
            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(people.isEmpty)
        }.environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
    }
}

private struct GroupRoomEditor: View {
    typealias Draft = GroupOperationsDraft
    let city: Draft.City
    let units: [Draft.Unit]
    let people: [DepartureParty.Member]
    @Binding var work: Draft
    @State private var search = ""
    @State private var onlyFree = false
    @State private var proposal: [UUID:String]?
    @State private var showProposal = false
    private var stay: Draft.Stay { work.stays[city] ?? Draft.Stay() }
    private var visible: [DepartureParty.Member] {
        people.filter { (!onlyFree || stay.assignments[$0.id] == nil) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Условные комнаты · " + city.rawValue).font(.title2.bold())
                Text("Номер отеля не назначается. Проверьте у отеля доступность, правила размещения семей, детей и гостей разного пола.").font(.footnote).foregroundStyle(.secondary)
                if units.isEmpty { Text("Укажите номерной фонд в ресурсах выезда.") }
                if people.isEmpty { Text("Добавьте паломников в подбор.") }
                let issues = work.roomIssues(city: city, units: units, people: people)
                DisclosureGroup("Замечания · " + String(issues.count)) {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Text(issue).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                    }
                }
                if !units.isEmpty && !people.isEmpty {
                    Button("Предложить размещение") { proposal = work.propose(city: city, units: units, people: people) }
                        .buttonStyle(BusinessActionStyle(primary: false))
                        .confirmationDialog("Добавить в план · " + String(proposal?.count ?? 0) + " чел.?", isPresented: $showProposal, titleVisibility: .visible) {
                            Button("Применить к свободным комнатам") {
                                guard let current = proposal, current == work.propose(city: city, units: units, people: people) else { proposal = nil; return }
                                work.stays[city, default: Draft.Stay()].assignments.merge(current) { old, _ in old }
                                work.record(city.rawValue + " · предварительное размещение " + String(current.count) + " чел.")
                                proposal = nil
                            }
                            Button("Отмена", role: .cancel) {}
                        } message: { Text("Заполненные комнаты сохраняются. Проверьте состав и ограничения вручную.") }
                    if let proposal {
                        Text("Предложено · " + String(proposal.count)).font(.headline)
                        ForEach(people.filter { proposal[$0.id] != nil }) { person in
                            Text(person.name + " · " + (units.first { $0.id == proposal[person.id] }?.label ?? ""))
                        }
                        if !proposal.isEmpty {
                            Button("Проверить предложение") { showProposal = true }.buttonStyle(BusinessActionStyle())
                        }
                        Button("Закрыть предложение") { self.proposal = nil }.frame(minHeight: 44)
                    }
                }
                TextField("Найти паломника", text: $search).businessInputSurface()
                Toggle("Только без комнаты", isOn: $onlyFree)
                ForEach(visible) { person in
                    room(person).disabled(proposal != nil)
                    BusinessInlineDivider()
                }
            }.businessAdaptiveReadableWidth().padding(18)
        }.privacySensitive()
        .navigationTitle(city.rawValue).navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }
    private func room(_ person: DepartureParty.Member) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(person.name).font(.headline)
            if let other = people.first(where: { $0.id == person.companion }) {
                Text("Едет с " + other.name).font(.subheadline)
            }
            let assigned = stay.assignments[person.id]
            Picker("Комната", selection: Binding<String?>(get: { stay.assignments[person.id] }, set: { key in
                let impacted = stay.assignments.filter { $0.value == assigned || $0.value == key }.keys
                work.stays[city, default: Draft.Stay()].assignments[person.id] = key
                work.stays[city, default: Draft.Stay()].sharingChecked.subtract(impacted)
                work.stays[city, default: Draft.Stay()].sharingChecked.remove(person.id)
                work.record(city.rawValue + " · изменено размещение")
            })) {
                Text("Без комнаты").tag(String?.none)
                ForEach(units) { unit in
                    let count = stay.assignments.values.filter { $0 == unit.id }.count
                    Text(unit.label + " · " + String(count) + "/" + String(unit.size))
                        .tag(Optional(unit.id)).disabled(count >= unit.size && assigned != unit.id)
                }
            }
            DisclosureGroup("Условия размещения") {
                Toggle("Нужна доступная комната", isOn: Binding(get: { work.needsAccess.contains(person.id) }, set: { flag in
                    if flag { work.needsAccess.insert(person.id) } else { work.needsAccess.remove(person.id) }
                }))
                if let assigned {
                    Toggle("Комната доступна для маломобильных", isOn: Binding(get: { stay.accessible.contains(assigned) }, set: { flag in
                        if flag { work.stays[city, default: Draft.Stay()].accessible.insert(assigned) }
                        else { work.stays[city, default: Draft.Stay()].accessible.remove(assigned) }
                    }))
                    Toggle("Проверены правила проживания с соседями", isOn: Binding(get: { stay.sharingChecked.contains(person.id) }, set: { flag in
                        if flag { work.stays[city, default: Draft.Stay()].sharingChecked.insert(person.id) }
                        else { work.stays[city, default: Draft.Stay()].sharingChecked.remove(person.id) }
                    }))
                }
            }
        }
    }
}

private struct GroupVisitEditor: View {
    typealias Draft = GroupOperationsDraft
    let plan: BusinessDeparturePlan
    let people: [DepartureParty.Member]
    @Binding var work: Draft
    @State var item: Draft.Visit
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var confirm = false
    private var previous: Draft.Visit? { work.visits.first { $0.id == item.id } }
    private var replacing: Bool { previous != nil }
    @ViewBuilder private var impact: some View {
        if let previous {
            let removed = previous.audience(people).subtracting(item.audience(people))
            let added = item.audience(people).subtracting(previous.audience(people))
            VStack(alignment: .leading, spacing: 8) {
                Text("Последствия изменения").font(.headline)
                if previous.resource != item.resource {
                    Text("Прежний ресурс · " + previous.resource)
                    Text("Новый ресурс · " + item.resource)
                }
                if previous.start != item.start || previous.end != item.end {
                    Text("Было").font(.footnote)
                    Text(previous.start, style: .date)
                    HStack { Text(previous.start, style: .time); Text("–"); Text(previous.end, style: .time) }
                    Text("Проверьте связанные услуги").font(.headline)
                    ForEach(work.visits.filter { $0.id != item.id && !$0.audience(people).isDisjoint(with: item.audience(people).union(previous.audience(people))) }) { other in
                        Text(other.service.rawValue + " · " + other.label)
                    }
                }
                Text("Добавлено · " + String(added.count) + "   Убрано · " + String(removed.count))
                Text("Стоимость изменения не получена.").font(.footnote).foregroundStyle(.secondary)
            }.padding(16).businessCard()
        }
    }
    private var issues: [String] { work.visitIssues(item, plan: plan, people: people) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Услуга", selection: $item.service) {
                    ForEach(Draft.Service.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.disabled(replacing)
                TextField("Маршрут или задача", text: $item.label).businessInputSurface()
                TextField("Рейс, отель, транспорт или гид", text: $item.resource).businessInputSurface()
                Text("Время Эр-Рияда").font(.footnote)
                DatePicker("Начало", selection: $item.start)
                DatePicker("Окончание", selection: $item.end)
                Stepper("Вместимость · " + String(item.limit), value: $item.limit, in: 1...1000)
                Toggle("Весь подбор", isOn: $item.all)
                if !item.all { GroupAudience(people: people, selected: $item.participants) }
                ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in Text(issue).foregroundStyle(.orange) }
                Text("Участников · " + String(item.audience(people).count)).font(.headline)
                impact
                Text("Проверьте договор, пересадки, доступность исполнителя и расходы. Свободное время вне этого плана не проверено.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(replacing ? "Проверить замену" : "Проверить план") { confirm = true }
                    .buttonStyle(BusinessActionStyle()).disabled(!issues.isEmpty || lock.isLocked || previous == item)
            }.businessAdaptiveReadableWidth().padding(18)
        }.scrollDismissesKeyboard(.interactively)
        .environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
        .navigationTitle("План услуги").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        .confirmationDialog("Сохранить в плане выезда?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Сохранить в плане") {
                guard !lock.isLocked, issues.isEmpty else { return }
                work.apply(item)
                dismiss()
            }
        } message: {
            Text("Изменение только в черновике. Бронирование, оплата, разрешения прежнего гида и уведомления не изменятся.")
        }
    }
}

private struct GroupAudience: View {
    let people: [DepartureParty.Member]
    @Binding var selected: Set<UUID>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(selected.count == people.count ? "Снять выбор" : "Выбрать всех") {
                selected = selected.count == people.count ? [] : Set(people.map(\.id))
            }.frame(minHeight: 44)
            ForEach(people) { person in
                Button {
                    if !selected.insert(person.id).inserted { selected.remove(person.id) }
                } label: {
                    BusinessOperatorRow(title: person.name, subtitle: person.clientID ?? person.kind.rawValue,
                        symbol: selected.contains(person.id) ? "checkmark.circle.fill" : "circle", chevron: false)
                }.buttonStyle(.plain)
            }
        }
    }
}

private struct GroupAnnouncement: View {
    let people: [DepartureParty.Member]
    @Binding var work: GroupOperationsDraft
    private var recipients: [DepartureParty.Member] {
        people.filter { work.language.isEmpty || work.language == $0.language }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Черновик объявления").font(.title2.bold())
                Text("Только общая информация о поездке. Не добавляйте паспортные, визовые или платёжные данные.").font(.footnote)
                Picker("Язык", selection: $work.language) {
                    Text("Все").tag("")
                    ForEach(Set(people.map(\.language)).sorted().filter { !$0.isEmpty }, id: \.self) { language in
                        Text(language).tag(language)
                    }
                }
                TextField("Место и время встречи", text: $work.announcement, axis: .vertical)
                    .lineLimit(3...8).businessInputSurface()
                GroupAudience(people: recipients, selected: $work.audience)
                Toggle("Согласия проверены вручную", isOn: $work.consentChecked)
                if !work.audience.isEmpty && !work.announcement.isEmpty {
                    Text("Предпросмотр · " + String(work.audience.count) + " чел.").font(.headline)
                    Text(work.announcement)
                }
                Text("Каналы доставки не подключены. Сообщение не отправляется.").font(.footnote).foregroundStyle(.secondary)
            }.businessAdaptiveReadableWidth().padding(18)
        }.privacySensitive().scrollDismissesKeyboard(.interactively)
        .navigationTitle("Объявление").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .onChange(of: work.language) { _, _ in work.audience.removeAll(); work.consentChecked = false }
        .onChange(of: work.audience) { _, _ in work.consentChecked = false }
        .onChange(of: work.announcement) { _, _ in work.consentChecked = false }
    }
}
