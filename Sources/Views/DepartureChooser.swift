import SwiftUI

@MainActor struct DepartureChooser: View {
    let contact: PilgrimSummary?
    @StateObject private var store: BusinessTourPlanningStore
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""

    init(owner: String, contact: PilgrimSummary?) {
        self.contact = contact
        _store = StateObject(wrappedValue: BusinessTourPlanningStore(owner: owner))
    }

    private var choices: [BusinessDeparturePlan] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.departures.filter { plan in
            !plan.archived && (query.isEmpty || [plan.displayName, plan.product.displayName,
                BusinessPlanningRules.dateText(plan.startDate)].contains { $0.localizedCaseInsensitiveContains(query) })
        }.sorted { $0.startDate < $1.startDate }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                TextField("Выезд, продукт или дата", text: $search).businessInputSurface()
                if let error = store.error {
                    Text(error).foregroundStyle(.red)
                    Button("Повторить") { store.reload() }.buttonStyle(BusinessActionStyle())
                } else if choices.isEmpty {
                    ContentUnavailableView(search.isEmpty ? "Нет активных планов" : "Ничего не найдено",
                        systemImage: "person.3", description: Text(search.isEmpty
                            ? "Создайте и сохраните выезд в разделе «Туры»." : "Измените запрос."))
                } else if auth.user?.login == store.owner && !lock.isLocked {
                    Text("Выберите выезд для расчёта. Подбор не резервирует места.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(choices) { plan in
                        NavigationLink {
                            DeparturePartyView(departure: plan, store: store, contact: contact)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(plan.displayName).font(.headline)
                                Text(BusinessPlanningRules.dateText(plan.startDate) + " — " + BusinessPlanningRules.dateText(plan.endDate))
                                let count = navigation.selections.party(for: plan.id, login: store.owner).members.count
                                Text("В подборе · " + String(count) + "   План · " + String(plan.maximum))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(16).businessCard()
                        }.buttonStyle(.plain)
                    }
                }
            }.businessAdaptiveReadableWidth().padding(18)
        }
        .background(BusinessDesign.background)
        .navigationTitle("Выбор группы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .onAppear { store.reload() }
        .refreshable { store.reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { store.reload() } }
    }
}

struct DepartureReadiness: View {
    let departure: BusinessDeparturePlan
    let open: (Int) -> Void

    var body: some View {
        let sections = [departure.scheduleIssues, departure.resourceIssues, departure.salesIssues]
        let titles = ["Выезд", "Ресурсы", "Продажи"]
        let ready = sections.filter { $0.isEmpty }.count
        VStack(alignment: .leading, spacing: 12) {
            Text("План выезда").font(.title2.bold())
            ProgressView(value: Double(ready), total: 3) {
                Text("Заполнено разделов · " + String(ready) + " из 3")
            }
            ForEach(sections.indices, id: \.self) { index in
                let issues = sections[index]
                if !issues.isEmpty {
                    Button { open(index) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(titles[index] + " · " + String(issues.count)).font(.headline)
                            ForEach(issues, id: \.self) { issue in
                                Text(issue).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }.buttonStyle(.plain).accessibilityHint("Перейти к исправлению")
                }
            }
            ForEach(departure.product.issues, id: \.self) { issue in
                Text("Продукт · " + issue).font(.footnote).foregroundStyle(.orange)
            }
            Text("Заполнение плана не открывает продажи. Остатки поставщиков требуют подтверждения.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Only links that the operator explicitly made in the open session.
/// A room preference or matching phone number never establishes a family link.
@MainActor struct ClientSessionGroups: View {
    let clientID: String
    @StateObject private var store: BusinessTourPlanningStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore

    init(owner: String, clientID: String) {
        self.clientID = clientID
        _store = StateObject(wrappedValue: BusinessTourPlanningStore(owner: owner))
    }
    private var groups: [BusinessDeparturePlan] {
        guard !lock.isLocked, auth.user?.login == store.owner else { return [] }
        return store.departures.filter { plan in
            !plan.archived && navigation.selections.party(for: plan.id, login: store.owner)
                .members.contains { $0.clientID == clientID }
        }
    }
    var body: some View {
        Group {
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("В подборе").font(.headline)
                    Text("Только этот сеанс · без бронирования").font(.footnote).foregroundStyle(.secondary)
                    ForEach(groups) { plan in
                        NavigationLink {
                            DeparturePartyView(departure: plan, store: store)
                        } label: {
                            BusinessOperatorRow(title: plan.displayName,
                                subtitle: BusinessPlanningRules.dateText(plan.startDate), symbol: "person.3")
                        }.buttonStyle(.plain)
                        let people = navigation.selections.party(for: plan.id, login: store.owner).members
                        if let member = people.first(where: { $0.clientID == clientID }) {
                            ForEach(people.filter { $0.id != member.id && ($0.id == member.companion || $0.companion == member.id) }) { other in
                                Text("Едет вместе · " + other.name).font(.subheadline)
                            }
                        }
                    }
                }.privacySensitive()
            }
        }.onAppear { store.reload() }
    }
}
