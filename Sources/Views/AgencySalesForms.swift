import SwiftUI
import UIKit

typealias AgencySalesFormContract = AgencySalesContract
typealias AgencySalesReviewAction = @MainActor (AgencySalesFormContract.Command, String, String) -> Void

private struct SalesTextField: View {
    let title, placeholder: String
    @Binding var value: String
    var keyboard = UIKeyboardType.default
    var limit = 256
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(placeholder, text: $value).keyboardType(keyboard).businessInputSurface()
            if value.utf8.count > limit {
                Text("Сократите поле до " + String(limit) + " байт.").font(.caption).foregroundStyle(BusinessDesign.muted)
            }
        }
    }
}

/// Build a real server offer. The price is never entered or estimated here.
/// The party order remains stable through review, write and idempotent recovery.
@MainActor
struct AgencyQuoteForm: View {
    @ObservedObject private var store: AgencySalesStore
    let groupID: String
    let previousID: String?
    let addPerson: @MainActor () -> Void
    let review: AgencySalesReviewAction
    @State private var selected: [String]
    @State private var tier: AgencySalesFormContract.Tier
    @State private var mode: AgencySalesFormContract.Mode
    @State private var rooms: Int
    @State private var search = ""

    init(store: AgencySalesStore, groupID: String, previousID: String?, initialPeople: [String] = [],
         addPerson: @escaping @MainActor () -> Void, review: @escaping AgencySalesReviewAction) {
        self.store = store; self.groupID = groupID; self.previousID = previousID
        self.addPerson = addPerson; self.review = review
        let previous = previousID.flatMap { store.snapshot?.offer($0) }
        _selected = State(initialValue: previous?.people ?? initialPeople.filter { store.snapshot?.person($0) != nil })
        _tier = State(initialValue: previous?.tier ?? .standard)
        _mode = State(initialValue: previous?.mode ?? .individual)
        _rooms = State(initialValue: previous?.price.rooms ?? 1)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            if let s = store.snapshot, let g = s.group(groupID) {
                Text(g.name).font(BusinessDesign.TypeStyle.hero)
                Text(g.code + " · " + AgencySalesPresentation.day(g.start)).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                AgencySeatsCard(group: g, breakdown: s.seats(g), compact: false)
                if let previousID, let old = s.offer(previousID) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Новая версия предложения").font(.headline)
                        Text("Предыдущая цена: " + AgencySalesPresentation.money(old.price.total))
                        Text("После успешной записи предыдущая версия будет заменена. Состав участников фиксирован.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }.padding(BusinessDesign.Size.controlInset).businessCard()
                }
                parameters(s)
                party(s, g: g)
                summary(s)
            } else {
                ContentUnavailableView("Данные выезда недоступны", systemImage: "arrow.clockwise",
                                       description: Text("Обновите данные. Введённый состав остаётся на экране до выхода."))
            }
        }
    }
    private func parameters(_ s: AgencySalesFormContract.Snapshot) -> some View {
        let adults = selected.compactMap { s.person($0) }.filter { $0.kind == .adult }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text("Параметры предложения").font(BusinessDesign.TypeStyle.section)
            Picker("Категория", selection: $tier) { ForEach(AgencySalesFormContract.Tier.allCases) { Text($0.title).tag($0) } }
            Picker("Режим", selection: $mode) { ForEach(AgencySalesFormContract.Mode.allCases) { Text($0.title).tag($0) } }
            Stepper("Количество номеров: " + String(rooms), value: $rooms, in: 1...max(1, adults))
            Text("Kepler проверяет число взрослых и допустимое размещение. Точная стоимость появится после серверного расчёта.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
            .disabled(store.busy || store.needsResolution)
    }
    private func party(_ s: AgencySalesFormContract.Snapshot, g: AgencySalesFormContract.Group) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("Участники · " + String(selected.count)).font(BusinessDesign.TypeStyle.section)
            if previousID == nil {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(BusinessDesign.muted)
                    TextField("Найти существующего клиента", text: $search)
                }.businessInputSurface()
                Button(action: addPerson) { Text("Добавить участника") }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
            }
            let occupied = Set(s.bookings.filter { $0.group == g.id && $0.status.occupies }.flatMap(\.people))
            let rows = (previousID == nil ? s.people : selected.compactMap { s.person($0) }).filter {
                selected.contains($0.id) || search.isEmpty || ($0.name + " " + $0.email + " " + $0.phone).localizedCaseInsensitiveContains(search)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            if rows.isEmpty { Text("Никого не найдено").font(.subheadline).foregroundStyle(BusinessDesign.muted) }
            ForEach(rows) { person in
                Button {
                    if selected.contains(person.id) { selected.removeAll { $0 == person.id } }
                    else if selected.count < 100 { selected.append(person.id) }
                    let adults = selected.compactMap { s.person($0) }.filter { $0.kind == .adult }.count
                    rooms = min(rooms, max(1, adults))
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(person.name).font(.subheadline.weight(.semibold)).foregroundStyle(BusinessDesign.ink)
                            Text(occupied.contains(person.id) ? "Уже в активной брони" :
                                 person.kind.title + (s.person(person.guardian).map { " · " + $0.name } ?? ""))
                                .font(.caption).foregroundStyle(BusinessDesign.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: selected.contains(person.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(BusinessDesign.ink)
                    }.padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected.contains(person.id) ? .isSelected : [])
                    .disabled(previousID != nil || store.busy || store.needsResolution ||
                              (!selected.contains(person.id) && (occupied.contains(person.id) || selected.count >= 100)))
            }
            Text("Для ребёнка и младенца включите назначенного взрослого в то же предложение.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func summary(_ s: AgencySalesFormContract.Snapshot) -> some View {
        let command = AgencySalesFormContract.Command.offer(.init(group: groupID, people: selected, tier: tier, rooms: rooms,
                                               mode: mode, previous: previousID))
        let people = selected.compactMap { s.person($0) }
        let adults = people.filter { $0.kind == .adult }.count
        let children = people.filter { $0.kind == .child }.count
        let infants = people.filter { $0.kind == .infant }.count
        return VStack(alignment: .leading, spacing: 10) {
            Text("Проверка состава").font(BusinessDesign.TypeStyle.section)
            LabeledContent("Взрослые", value: String(adults))
            LabeledContent("Дети", value: String(children))
            LabeledContent("Младенцы", value: String(infants))
            if selected.isEmpty || adults == 0 || people.contains(where: { $0.kind != .adult && !selected.contains($0.guardian) }) {
                Text("Выберите взрослых и сопровождающих для несовершеннолетних.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if mode == .individual && selected.count > 5 {
                Text("Индивидуальный режим поддерживает до пяти участников. Для большего состава выберите группу.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if rooms > adults || rooms * 5 < adults + children {
                Text("Проверьте количество номеров и взрослых.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if let group = s.group(groupID), selected.count > group.free {
                Text("Выбранный состав превышает остаток по реестру.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            Button {
                review(command, previousID == nil ? "Запросить предложение?" : "Заменить версию предложения?",
                       tier.title + " · " + String(selected.count) + " чел. · " + String(rooms) + " ном.\n" +
                       people.prefix(3).map(\.name).joined(separator: ", ") +
                       (people.count > 3 ? " и ещё " + String(people.count - 3) : "") +
                       "\nСостав можно проверить на экране. Стоимость рассчитает Kepler. Места не удерживаются.")
            } label: { Text("Получить цену Kepler") }
                .buttonStyle(BusinessActionStyle()).disabled(!store.maySubmit(command, revision: s.revision))
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
}

/// Minimal API-backed participant registration, not a second CRM database.
/// Passport/OCR and invitations belong to later blocks.
@MainActor
struct AgencySalesPersonForm: View {
    @ObservedObject var store: AgencySalesStore
    let review: AgencySalesReviewAction
    @State private var name = ""
    @State private var kind = AgencySalesFormContract.Kind.adult
    @State private var guardian = ""
    @State private var language = "ru"
    @State private var email = ""
    @State private var phone = ""
    @State private var room = "unspecified"
    @State private var reviewed = false
    @State private var key = UUID().uuidString
    private var normalizedPhone: String {
        phone.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isWhitespace && $0 != "(" && $0 != ")" && $0 != "-" }
    }
    private var input: AgencySalesFormContract.PersonInput {
        .init(name: name.trimmingCharacters(in: .whitespacesAndNewlines), clientKey: key,
              guardian: kind == .adult ? "" : guardian, email: email.trimmingCharacters(in: .whitespacesAndNewlines),
              phone: normalizedPhone, language: language, room: room, kind: kind, reviewed: reviewed)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Карточка участника").font(BusinessDesign.TypeStyle.hero)
            Text("Для теста: вымышленное имя и адрес example.invalid. Не вводите персональные данные реальных паломников.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if let s = store.snapshot {
                VStack(alignment: .leading, spacing: 14) {
                    SalesTextField(title: "Имя", placeholder: "Тестовый участник", value: $name)
                    Picker("Тип участника", selection: $kind) { ForEach(AgencySalesFormContract.Kind.allCases) { Text($0.title).tag($0) } }
                        .onChange(of: kind) { _, value in if value == .adult { guardian = "" }; reviewed = false }
                    if kind != .adult {
                        Picker("Ответственный взрослый", selection: $guardian) {
                            Text("Выберите взрослого").tag("")
                            ForEach(s.people.filter { $0.kind == .adult }) { Text($0.name).tag($0.id) }
                        }
                        if s.people.allSatisfy({ $0.kind != .adult }) {
                            Text("Сначала создайте взрослого участника.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                    }
                    SalesTextField(title: "Email", placeholder: "test@example.invalid", value: $email, keyboard: .emailAddress, limit: 254)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SalesTextField(title: "Телефон", placeholder: "+998…", value: $phone, keyboard: .phonePad)
                    if kind == .adult { Text("Нужен email или номер телефона.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
                    Picker("Язык", selection: $language) {
                        Text("Русский").tag("ru")
                        Text("O‘zbekcha").tag("uz")
                        Text("Ўзбекча").tag("uz-Cyrl")
                        Text("English").tag("en")
                        Text("العربية").tag("ar")
                    }
                    Picker("Предпочтение размещения", selection: $room) {
                        Text("Не указано").tag("unspecified")
                        Text("Вместе").tag("together")
                        Text("Раздельно").tag("separate")
                    }
                    Text("Предпочтение не распределяет номера автоматически.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                    let matching = s.people.filter {
                        (!input.name.isEmpty && $0.name.localizedCaseInsensitiveCompare(input.name) == .orderedSame) ||
                        (!input.email.isEmpty && $0.email.localizedCaseInsensitiveCompare(input.email) == .orderedSame) ||
                        (!input.phone.isEmpty && $0.phone == input.phone)
                    }
                    if !matching.isEmpty {
                        Text("Найдены похожие записи: " + matching.prefix(5).map(\.name).joined(separator: ", ") +
                             ". Проверьте список клиентов, чтобы не создавать дубликат.").font(.footnote.weight(.medium))
                    }
                    Toggle("Я проверил данные и отсутствие ошибочного дубликата", isOn: $reviewed)
                }.padding(BusinessDesign.Size.controlInset).businessCard()
                    .disabled(store.busy || store.needsResolution)
                let command = AgencySalesFormContract.Command.client(input)
                Button {
                    review(command, "Сохранить участника?", input.name + " · " + input.kind.title +
                           "\nЭто синтетическая карточка в выбранной организации, не бронирование.")
                } label: { Text("Сохранить участника") }
                    .buttonStyle(BusinessActionStyle()).disabled(!store.maySubmit(command, revision: s.revision))
            } else {
                ContentUnavailableView("Данные недоступны", systemImage: "arrow.clockwise")
            }
        }
        .onChange(of: name) { _, _ in reviewed = false }
        .onChange(of: email) { _, _ in reviewed = false }
        .onChange(of: phone) { _, _ in reviewed = false }
        .onChange(of: guardian) { _, _ in reviewed = false }
        .onChange(of: language) { _, _ in reviewed = false }
        .onChange(of: room) { _, _ in reviewed = false }
    }
}

/// Explicit handoff from a saved planning draft to the existing ops group API.
/// No automatic linkage, activation, rate insertion, or resource reservation.
@MainActor
struct AgencySalesGroupForm: View {
    @ObservedObject var store: AgencySalesStore
    let review: AgencySalesReviewAction
    @State private var planID: UUID?
    @State private var version: Int?
    @State private var code = ""
    @State private var terms = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var cutoff = Date()
    @State private var checked = false

    private var plan: BusinessDeparturePlan? { store.plans.first { $0.id == planID } }
    private func enough(_ plan: BusinessDeparturePlan) -> Bool {
        !plan.archived && plan.revision > 0 && AgencyPlanningContract.productHints(plan.product).isEmpty &&
        plan.issues.isEmpty && plan.capacityPlan != nil && AgencySalesFormContract.field(plan.displayName) &&
        AgencySalesFormContract.field(plan.responsibleRole)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            Text("Операционная группа").font(BusinessDesign.TypeStyle.hero)
            Text("Создание — отдельная команда Kepler. Черновик программы не считается подтверждённым наличием или включением продаж.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            VStack(alignment: .leading, spacing: 14) {
                Button { Task { await store.loadPlans() } } label: { Text("Получить сохранённые выезды") }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(store.busy || store.needsResolution)
                if store.plans.isEmpty {
                    Text("Нет загруженных неархивных планов.").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                } else {
                    Picker("Черновик выезда", selection: $planID) {
                        Text("Выберите план").tag(Optional<UUID>.none)
                        ForEach(store.plans) { p in Text(p.displayName + " · v" + String(p.revision)).tag(Optional(p.id)) }
                    }
                    .onChange(of: planID) { _, _ in copyDates() }
                    if let p = plan {
                        Text(p.product.displayName + " · " + String(p.maximum) + " мест по плану")
                            .font(.subheadline)
                        if !enough(p) {
                            Text("Заполните программу, ресурсный расчёт и условия в разделе «Туры и выезды». Это только проверка заполнения.")
                                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                        if version != p.revision {
                            Button { copyDates() } label: { Text("Принять актуальную версию плана") }
                                .buttonStyle(BusinessActionStyle(primary: false))
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            DatePicker("Начало", selection: $start)
                            DatePicker("Окончание", selection: $end)
                            DatePicker("Дедлайн продаж", selection: $cutoff)
                            Text("Календарь Riyadh: время можно уточнить в пределах дат выбранной программы.")
                                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }.environment(\.calendar, BusinessPlanningRules.calendar)
                            .environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
                        if groupInput(p) == nil && enough(p) && version == p.revision {
                            Text("Даты должны совпадать с выбранным планом.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                        }
                        SalesTextField(title: "Код выезда из Kepler", placeholder: "Код из утверждённых условий", value: $code)
                            .autocorrectionDisabled()
                        SalesTextField(title: "ID версии условий из Kepler", placeholder: "Ссылка terms тарифа", value: $terms)
                            .autocorrectionDisabled()
                        Text("Код, условия, даты с временем и вместимость должны совпасть с заранее загруженным тарифом Kepler. Тарифы не создаются в приложении.")
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                        Toggle("Я сверил план и тестовый тариф с Kepler", isOn: $checked)
                    }
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
                .disabled(store.busy || store.needsResolution)
            if let s = store.snapshot, let plan, let input = groupInput(plan) {
                let command = AgencySalesFormContract.Command.group(input)
                Button {
                    review(command, "Создать операционную группу?", plan.displayName + " · " + input.code +
                           " · " + String(input.capacity) + " мест по плану.\nУсловия: " + input.terms +
                           "\nЭто тестовая группа, не публикация и не покупка услуг.")
                } label: { Text("Создать в Kepler") }
                    .buttonStyle(BusinessActionStyle()).disabled(!checked || !store.maySubmit(command, revision: s.revision))
            }
        }
        .task { if store.plans.isEmpty { await store.loadPlans() } }
        .onChange(of: code) { _, _ in checked = false }
        .onChange(of: terms) { _, _ in checked = false }
        .onChange(of: start) { _, _ in checked = false }
        .onChange(of: end) { _, _ in checked = false }
        .onChange(of: cutoff) { _, _ in checked = false }
    }
    private func copyDates() {
        guard let plan else { version = nil; checked = false; return }
        start = plan.startDate; end = plan.endDate; cutoff = plan.salesDeadline
        version = plan.revision; code = ""; terms = ""; checked = false
    }
    private func groupInput(_ p: BusinessDeparturePlan) -> AgencySalesFormContract.GroupInput? {
        guard enough(p), version == p.revision,
              BusinessPlanningRules.day(start) == BusinessPlanningRules.day(p.startDate),
              BusinessPlanningRules.day(end) == BusinessPlanningRules.day(p.endDate),
              BusinessPlanningRules.day(cutoff) == BusinessPlanningRules.day(p.salesDeadline),
              let starts = AgencySalesFormContract.timestamp(start), let ends = AgencySalesFormContract.timestamp(end), let cutoff = AgencySalesFormContract.timestamp(cutoff) else { return nil }
        return .init(name: p.displayName, code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                     terms: terms.trimmingCharacters(in: .whitespacesAndNewlines),
                     start: starts, end: ends, cutoff: cutoff, capacity: p.maximum)
    }
}
