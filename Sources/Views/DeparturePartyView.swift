import SwiftUI

struct DepartureSchedule: View {
    let departure: BusinessDeparturePlan
    var body: some View {
        let product = departure.product
        let change = BusinessPlanningRules.plusDays(product.makkahNights, to: departure.startDate)
        VStack(alignment: .leading, spacing: 14) {
            Label(product.origin + " · " + BusinessPlanningRules.dateText(departure.startDate), systemImage: "airplane.departure")
            stay("Мекка", from: departure.startDate, to: change, hotel: product.makkahHotelPlan)
            if product.madinahNights > 0 {
                stay("Медина", from: change, to: departure.plannedEnd, hotel: product.madinahHotelPlan)
            }
            Label("Возвращение · " + BusinessPlanningRules.dateText(departure.endDate), systemImage: "airplane.arrival")
            if BusinessPlanningRules.day(departure.endDate) != departure.plannedEnd {
                Text("Дата возвращения отличается от конца проживания. Проверьте маршрут.").foregroundStyle(.orange)
            }
            Text("Даты проживания рассчитаны от начала выезда по времени Эр-Рияда. Уточните их по билетам.")
                .font(.footnote).foregroundStyle(.secondary)
            Text("Условия продукта").font(.headline)
            Text(product.conditions.isEmpty ? "Не заполнены" : product.conditions)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }
    private func stay(_ city: String, from: Date, to: Date, hotel: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(city, systemImage: "bed.double").font(.headline)
            Text(BusinessPlanningRules.dateText(from) + " — " + BusinessPlanningRules.dateText(to))
            Text(hotel.isEmpty ? "Отель не указан" : hotel).foregroundStyle(.secondary)
        }
    }
}

@MainActor struct DeparturePartyView: View {
    let departure: BusinessDeparturePlan
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var lock: BusinessAppLockStore
    @ObservedObject var store: BusinessTourPlanningStore
    var contact: PilgrimSummary? = nil
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmClear = false
    private var current: Bool {
        !lock.isLocked && auth.user?.login == store.owner && !departure.archived &&
        store.error == nil && store.departures.contains(departure)
    }
    private var party: DepartureParty {
        get { navigation.selections.party(for: departure.id, login: auth.user?.login) }
        nonmutating set {
            guard current else { return }
            navigation.selections.replace(newValue, for: departure.id, login: store.owner)
        }
    }
    @State private var picking = false
    @State private var scanning = false
    @State private var importedName: String?
    @State private var entering = false
    @State private var name = ""
    @State private var message: String?
    @State private var duplicate: DepartureParty.Member?
    @State private var confirmDuplicate = false
    @State private var expanded: UUID?
    @State private var review = false
    @State private var focusMember: UUID?
    private var full: Bool { party.members.count >= departure.maximum }

    var body: some View {
        ScrollViewReader { reader in
            content.onChange(of: focusMember) { _, value in
                if let value { reader.scrollTo(value, anchor: .top); focusMember = nil }
            }
        }
    }
    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(departure.displayName).font(.title.bold())
                Text("Подбор для расчёта. Список доступен во вкладке «Туры» до блокировки или выхода из аккаунта. Места не удерживаются.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !current {
                    Text("Выезд изменился или недоступен. Вернитесь к списку и откройте его снова.").foregroundStyle(.orange)
                }
                if let contact, !full, !party.members.contains(where: { $0.clientID == contact.id }) {
                    Button("Добавить · " + contact.displayName) {
                        propose(DepartureParty.Member(clientID: contact.id, name: contact.displayName, phone: contact.phone, email: contact.email))
                    }.buttonStyle(BusinessActionStyle())
                }
                Text("Выбрано · " + String(party.members.count)).font(.headline)
                if let message { Text(message).foregroundStyle(.orange).font(.subheadline) }
                ForEach(party.members) { person in
                    memberRow(person).id(person.id)
                    BusinessInlineDivider()
                }
                if full {
                    Label("Достигнут плановый максимум", systemImage: "person.3")
                } else {
                    Button("Выбрать из клиентов") { picking = true }.buttonStyle(BusinessActionStyle())
                    if !entering {
                        Button { scanning = true } label: { Text("Имя из паспорта") }
                            .buttonStyle(BusinessActionStyle(primary: false))
                    }
                    if entering {
                        TextField("Имя и фамилия", text: $name).textContentType(.name).businessInputSurface()
                        Button("Добавить в расчёт") {
                            let candidate = DepartureParty.Member(clientID: nil, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
                            name = ""
                            entering = false
                            propose(candidate)
                        }.buttonStyle(BusinessActionStyle(primary: false)).disabled(DepartureParty.normalized(name).isEmpty)
                    }
                    Button(entering ? "Отменить ввод" : "Ввести имя вручную") { name = ""; entering.toggle() }
                        .frame(minHeight: 44)
                }
                if !party.members.isEmpty {
                    summary
                    Button("Очистить подбор", role: .destructive) { confirmClear = true }.frame(minHeight: 44)
                        .confirmationDialog("Убрать всех из подбора?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Очистить", role: .destructive) { party = DepartureParty(); clear() }
                            Button("Отмена", role: .cancel) {}
                        }
                }
            }.businessAdaptiveReadableWidth().padding(18)
        }
        .disabled(!current)
        .privacySensitive()
        .onAppear { store.reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { store.reload() } }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Паломники").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .sheet(isPresented: $picking, onDismiss: { confirmDuplicate = duplicate != nil }) {
            BusinessCustomerPicker(planning: true, excludedIDs: Set(party.members.compactMap(\.clientID))) { person in
                propose(DepartureParty.Member(clientID: person.id, name: person.displayName, phone: person.phone, email: person.email))
            }
        }
        .sheet(isPresented: $scanning, onDismiss: {
            defer { importedName = nil }
            if let importedName, !lock.isLocked { propose(DepartureParty.Member(clientID: nil, name: importedName)) }
        }) {
            PassportNameImport { importedName = $0 }
        }
        .confirmationDialog("Такое имя уже есть. Это другой человек?", isPresented: $confirmDuplicate, titleVisibility: .visible) {
            Button("Добавить другого человека") { if let duplicate { insert(duplicate) }; duplicate = nil }
            Button("Отмена", role: .cancel) { duplicate = nil }
        }
        .onChange(of: lock.isLocked) { _, locked in if locked { clear() } }
        .onChange(of: auth.user?.login) { _, _ in clear() }
    }

    private func clear() {
        importedName = nil; scanning = false
        confirmClear = false
        name = ""; message = nil; duplicate = nil; expanded = nil
        picking = false; confirmDuplicate = false; entering = false; review = false
    }
    private func propose(_ candidate: DepartureParty.Member) {
        guard !lock.isLocked, auth.user != nil else { return }
        duplicate = nil
        if let key = candidate.clientID, party.members.contains(where: { $0.clientID == key }) {
            message = "Клиент с этим ID уже выбран."
        } else if party.matchingName(candidate.name) {
            duplicate = candidate
            if !picking { confirmDuplicate = true }
        } else { insert(candidate) }
    }
    private func insert(_ candidate: DepartureParty.Member) {
        guard !lock.isLocked, auth.user != nil else { return }
        if party.add(candidate, limit: departure.maximum) {
            expanded = candidate.id
            focusMember = candidate.id
            message = nil
        } else { message = "Не удалось добавить. Проверьте имя, ID и вместимость." }
    }
    private func field<T>(_ person: DepartureParty.Member, _ key: WritableKeyPath<DepartureParty.Member,T>) -> Binding<T> {
        Binding(get: { (party.members.first { $0.id == person.id } ?? person)[keyPath: key] },
                set: { value in
                    guard var updated = party.members.first(where: { $0.id == person.id }) else { return }
                    updated[keyPath: key] = value
                    if updated.kind != .adult && !party.members.contains(where: { $0.id == updated.companion && $0.kind == .adult }) {
                        updated.companion = nil
                    }
                    party.update(updated)
                })
    }
    private func memberRow(_ person: DepartureParty.Member) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { expanded == person.id }, set: { expanded = $0 ? person.id : nil })) {
            VStack(alignment: .leading, spacing: 10) {
                if let id = person.clientID {
                    NavigationLink("Открыть карточку клиента") { PilgrimDetailView(pilgrimID: id) }
                        .frame(minHeight: 44)
                } else {
                    TextField("Имя и фамилия", text: field(person, \.name)).businessInputSurface()
                }
                Picker("Пассажир", selection: field(person, \.kind)) {
                    ForEach(DepartureParty.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker(person.kind == .adult ? "Едет с" : "Сопровождает", selection: field(person, \.companion)) {
                    Text("Не выбрано").tag(UUID?.none)
                    ForEach(party.members.filter { $0.id != person.id && (person.kind == .adult || $0.kind == .adult) }) { other in
                        Text(other.name).tag(Optional(other.id))
                    }
                }
                Picker("Размещение", selection: field(person, \.room)) {
                    ForEach(DepartureParty.Room.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                contactFields(person)
                Button("Убрать из расчёта", role: .destructive) {
                    party.remove(person.id); expanded = nil; message = nil
                }.frame(minHeight: 44)
            }.padding(.vertical, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(person.name.isEmpty ? "Укажите имя" : person.name).font(.headline)
                Text(person.kind.rawValue + " · " + (person.clientID.map { "ID " + $0 } ?? "Ручной ввод"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private func contactFields(_ person: DepartureParty.Member) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Контакты для этой поездки").font(.headline)
            TextField("Телефон", text: field(person, \.phone))
                .keyboardType(.phonePad).textContentType(.telephoneNumber).businessInputSurface()
            TextField("Электронная почта", text: field(person, \.email))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.emailAddress).textContentType(.emailAddress).businessInputSurface()
            Picker("Язык общения", selection: field(person, \.language)) {
                Text("Уточнить").tag("")
                Text("Русский").tag("ru")
                Text("O‘zbekcha").tag("uz")
                Text("Ўзбекча").tag("uz-cyrl")
                Text("English").tag("en")
                Text("العربية").tag("ar")
                Text("Другой").tag("other")
            }
            if let issue = person.contactIssue {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
            }
            Toggle("Данные сверены", isOn: field(person, \.reviewed))
                .disabled(person.contactIssue != nil || DepartureParty.normalized(person.name).isEmpty)
            Text("Изменения доступны только в этом подборе. Карточка клиента не изменится.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Проверка состава").font(.title2.bold())
            let reviewed = party.members.filter(\.reviewed).count
            Text("Данные сверены · " + String(reviewed) + " из " + String(party.members.count))
            if let next = party.members.first(where: { !$0.reviewed }) {
                Button("Проверить · " + (next.name.isEmpty ? "Паломник" : next.name)) {
                    expanded = next.id
                    focusMember = next.id
                }.buttonStyle(BusinessActionStyle(primary: false))
            }
            if party.members.count > departure.maximum {
                Text("Превышен максимум выезда. Сократите состав.").foregroundStyle(.orange)
            } else if let total = party.estimate(at: departure.price) {
                Text(total.formatted(.currency(code: departure.product.currency))).font(.title.bold())
                Text("Ориентир по плановой цене для взрослых. Доступность и тарифы не подтверждены.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Для итога нужны цена выезда и тариф для каждой категории пассажиров.").font(.subheadline)
            }
            ForEach(Array(party.issues.enumerated()), id: \.offset) { _, issue in
                Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
            }
            Text("Для бронирования нужны подтверждение мест, тарифов и документов от сервера. Оплата недоступна.")
                .font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("Проверить выезд · " + String(departure.issues.count), isExpanded: $review) {
                ForEach(Array(departure.issues.enumerated()), id: \.offset) { _, issue in
                    Text(issue).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                }
                DepartureSchedule(departure: departure)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).businessCard()
    }
}
