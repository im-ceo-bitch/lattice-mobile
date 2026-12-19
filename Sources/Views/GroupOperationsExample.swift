import SwiftUI

// Synthetic records never enter the authenticated group store or network.
struct GroupOperationsExample: View {
    let capacity: BusinessCapacityPlan
    @State private var work = GroupOperationsDraft()
    @State private var people = GroupOperationsExample.sample()
    @State private var group = UUID()
    @State private var kind = "visa"
    @State private var notice = ""
    @State private var guide = "Гид А"
    @State private var current = 0
    @State private var absent = Set<UUID>()

    private static func sample() -> [DepartureParty.Member] {
        var people: [DepartureParty.Member] = []
        people.reserveCapacity(50)
        for index in 1...50 {
            let clientID = "D\(index)"
            let name: String = index >= 49 ? "Алия · \(clientID)" : "Паломник \(index)"
            var person = DepartureParty.Member(clientID: clientID, name: name)
            if index == 2 {
                person.kind = DepartureParty.Kind.child
            }
            person.room = DepartureParty.Room.together
            person.language = "ru"
            person.reviewed = true
            people.append(person)
        }
        for index in people.indices {
            let partner = people[index ^ 1].id
            people[index].companion = partner
        }
        return people
    }
    private var plan: BusinessDeparturePlan {
        var product = BusinessTourPlan()
        product.name = "Safa Comfort · #0021"
        var value = BusinessDeparturePlan(product: product)
        value.id = group
        value.capacityPlan = capacity
        value.targetPrice = "1250"
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Учебный выезд · 50 человек").font(.title2.bold())
            Picker("Пакет", selection: $kind) {
                Text("Визы").tag("visa")
                Text("Билеты").tag("ticket")
            }.pickerStyle(.segmented)
            Button("Подготовить 50 записей") { prepare(repair: false) }
                .buttonStyle(BusinessActionStyle()).disabled(!work.documents.preview.isEmpty)
            Button("Подготовить исправления для 49 и 50") { prepare(repair: true) }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(!work.documents.preview.isEmpty)
            if !work.documents.preview.isEmpty {
                Text("Откройте «Документы» ниже. Сверьте совпадения и проверьте исключения.").font(.subheadline)
            }
            DisclosureGroup("Гид, трансфер и перенос рейса") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Тестовый гид", selection: $guide) {
                        Text("Гид А").tag("Гид А")
                        Text("Гид Б").tag("Гид Б")
                    }
                    Button("Применить учебное назначение") { assign() }.buttonStyle(BusinessActionStyle(primary: false))
                    Button("Перенести рейс на два часа") { shift() }
                        .buttonStyle(BusinessActionStyle(primary: false)).disabled(!work.visits.contains { $0.service == .flight })
                    if !notice.isEmpty { Text(notice).font(.subheadline) }
                }
            }
            DisclosureGroup("Сопровождение · пример событий") {
                let titles = ["Ожидается вылет","Группа прибыла","Заселение","Обряд завершён","Возвращение"]
                VStack(alignment: .leading, spacing: 10) {
                    Text(titles[current]).font(.headline)
                    Text("В группе · " + String(people.count - absent.count) + " из " + String(people.count))
                    DisclosureGroup("Отметить отклонения") {
                        ForEach(people) { person in
                            Toggle(person.name + " · отсутствует", isOn: Binding(get: { absent.contains(person.id) }, set: { flag in
                                if flag { absent.insert(person.id) } else { absent.remove(person.id) }
                                work.record(person.name + (flag ? " · отсутствует" : " · вернулся"))
                            }))
                        }
                    }
                    if current == 3 { Text("Поездка продолжается до возвращения.") }
                    if current < titles.count - 1 {
                        Button("Показать следующее событие") {
                            guard current + 1 < titles.count else { return }
                            current += 1
                            work.record("Демо · " + titles[current])
                        }.buttonStyle(BusinessActionStyle(primary: false))
                    }
                }
            }
            GroupOperationsWorkspace(plan: plan, people: people, work: $work, demo: true)
        }
    }
    private func prepare(repair: Bool) {
        let range = repair ? 49...50 : 1...50
        let records = range.map { n -> GroupDocumentBatch.Candidate in
            let id = !repair && n == 49 ? "unknown" : "D" + String(n)
            let scope = !repair && n == 50 ? UUID() : group
            return GroupDocumentBatch.parse([scope.uuidString,id,kind,"ref-" + String(n)].joined(separator: ","))
        }
        work.documents.prepare(records, group: group, members: people)
    }
    private func assign() {
        let start = BusinessPlanningRules.day(plan.startDate).addingTimeInterval(36000)
        if !work.visits.contains(where: { $0.service == .flight }) {
            work.apply(.init(service: .flight, label: "Ташкент — Джидда", start: start,
                end: start.addingTimeInterval(18000), limit: 50, resource: "DEMO-1"))
            work.apply(.init(service: .transport, label: "Джидда — Мекка", start: start.addingTimeInterval(21600),
                end: start.addingTimeInterval(28800), limit: 50, resource: "Автобус А"))
        }
        let previous = work.visits.first { $0.service == .guide }
        work.apply(.init(id: previous?.id ?? UUID(), service: .guide, label: "Встреча",
            start: start.addingTimeInterval(18000), end: start.addingTimeInterval(28800), limit: 50, resource: guide))
        notice = "Учебный план обновлён. Доступ к данным не выдаётся."
    }
    private func shift() {
        guard var flight = work.visits.first(where: { $0.service == .flight }) else { return }
        flight.start = flight.start.addingTimeInterval(7200)
        flight.end = flight.end.addingTimeInterval(7200)
        work.apply(flight)
        notice = "Проверьте время встречи, трансфер, заселение и расходы. В расписании можно изменить услугу."
    }
}
