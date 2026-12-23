import SwiftUI

/// Internal logistics pages in the already-selected group. Session worksheet
/// and provider observations are visually and semantically separate.
@MainActor
struct AgencyLogisticsView: View {
    typealias Draft = AgencyLogisticsDraft
    @ObservedObject var store: AgencyGroupStore
    let snapshot: AgencyGroupContract.Snapshot
    let prepareTask: (String) -> Void
    @State private var section = 0
    @State private var reset = false
    @State private var selectedBooking = ""

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            Text("Логистика группы").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            BusinessHeaderPills(labels: ["Размещение", "Транспорт", "Гиды", "Поставщики"], selected: section) {
                section = $0
                if $0 != 3 { selectedBooking = ""; store.clearProvider() }
            }
            if section == 3 { providers }
            else {
                worksheetStatus
                if let draft = store.logistics, draft.matches(snapshot) {
                    switch section {
                    case 0: AgencyStayWorkspace(store: store, draft: draft).id(draft.id)
                    case 1: AgencyLogisticsEvents(store: store, draft: draft, kind: .transfer).id(draft.id.uuidString + ":transfers")
                    default: AgencyLogisticsEvents(store: store, draft: draft, kind: .guide).id(draft.id.uuidString + ":guides")
                    }
                    Button("Подготовить задачу сверки") {
                        let titles = ["Проверить гостиницы и размещение группы", "Проверить трансферы и вместимость", "Проверить доступность и назначение гида"]
                        prepareTask(titles[min(section, 2)])
                    }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
                    Button("Очистить черновик") { reset = true }
                        .buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
                }
            }
        }
        .confirmationDialog("Начать новый черновик?", isPresented: $reset, titleVisibility: .visible) {
            Button("Очистить и начать заново", role: .destructive) { store.startLogistics(reset: true) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Будут удалены только локальные назначения этой сессии. Бронирования Kepler и задания поставщиков не изменятся.")
        }.privacySensitive()
    }
    @ViewBuilder private var worksheetStatus: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Рабочий черновик").font(BusinessDesign.TypeStyle.section)
            Text("Только подготовка на синтетических данных. Комнаты, транспорт и гиды не резервируются; назначения не отправляются в Client или поставщикам.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if let scope = Draft.Scope(snapshot) {
                LabeledContent("Подтверждённый состав", value: String(scope.guests.count))
                LabeledContent("Временный резерв (не в плане)", value: String(snapshot.members.filter { $0.status == .held }.count))
                if store.logistics == nil {
                    Button("Начать подготовку") { store.startLogistics() }
                        .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite || scope.guests.isEmpty)
                } else if store.logistics?.matches(snapshot) != true {
                    Label("Состав или условия выезда изменились", systemImage: "exclamationmark.circle").font(.headline)
                    Text("Старые назначения скрыты и заблокированы. Начните заново по актуальному реестру; перенос между составами не выполняется автоматически.")
                        .font(.footnote)
                    Button("Начать по новому составу") { reset = true }
                        .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite)
                }
            } else {
                Text("Состав превышает предел черновика (1000) или не прошёл проверку. Разделите работу на группы на сервере.")
                    .font(.subheadline)
            }
            if !store.fresh {
                Text("Снимок мог устареть. Локальное редактирование не подтверждает доступность; обновите группу перед серверными действиями.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if let notice = store.logisticsNotice { Text(notice).font(.footnote.weight(.medium)) }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var providers: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Задания Kepler").font(BusinessDesign.TypeStyle.section)
            Text("Отдельный тестовый снимок по одной активной брони. Статус задания не подтверждает конкретный номер, рейс, автобус или назначение гида.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            Picker("Бронирование", selection: $selectedBooking) {
                Text("Выбрать").tag("")
                ForEach(snapshot.activeBookings.sorted { $0.created > $1.created }) { b in
                    Text(b.status.title + " · " + String(b.people.count) + " чел. · " + b.id).tag(b.id)
                }
            }.pickerStyle(.menu).onChange(of: selectedBooking) { _, _ in store.clearProvider() }
                .disabled(store.busy || store.pending)
            Button("Прочитать задания") { Task { await store.loadProviders(selectedBooking) } }
                .buttonStyle(BusinessActionStyle()).disabled(!store.canWrite || !snapshot.activeBookings.contains { $0.id == selectedBooking })
            if let error = store.providerNotice { Text(error).font(.subheadline) }
            if let result = store.providerRead, result.bookingID == selectedBooking, result.matches(snapshot) {
                Text("Получено на устройстве: " + result.receivedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(BusinessDesign.muted)
                if !store.providerCurrent {
                    Text("Снимок устарел. Обновите группу и перечитайте задания.").font(.footnote.weight(.semibold))
                }
                let jobs = result.jobs.filter { $0.service != .payments }
                if jobs.isEmpty { Text("Нет связанных заданий услуг в ответе. Это не подтверждение готовности.").font(.subheadline) }
                ForEach(jobs.sorted { $0.service.rawValue < $1.service.rawValue }) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        BusinessOperatorRow(title: job.service.title, subtitle: job.state.title, symbol: "tray", chevron: false)
                        LabeledContent("Адаптер", value: job.provider)
                        LabeledContent("Попытка", value: String(job.attempt))
                        if let until = job.valid_until {
                            LabeledContent("Срок из задания", value: AgencyLogisticsDate.text(until))
                            if let now = store.now, until <= now { Text("Срок в записи уже истёк.").font(.footnote.weight(.medium)) }
                        } else { Text("Срок действия не указан.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
                        Text("Sandbox · без подтверждения исполнения у реального поставщика.").font(.caption).foregroundStyle(BusinessDesign.muted)
                    }
                    BusinessInlineDivider()
                }
            }
            if snapshot.activeBookings.isEmpty { Text("Нет активных бронирований для запроса.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
}

private enum AgencyLogisticsDate {
    static let zone = TimeZone(identifier: "Asia/Riyadh") ?? TimeZone(secondsFromGMT: 10800)!
    static func text(_ timestamp: Int) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.timeZone = zone
        f.dateStyle = .medium; f.timeStyle = .short
        return f.string(from: AgencySalesContract.date(timestamp))
    }
    static func timestamp(_ date: Date) -> Int { AgencySalesContract.timestamp(date) ?? 0 }
}

@MainActor
private struct AgencyStayWorkspace: View {
    @ObservedObject var store: AgencyGroupStore
    let draft: AgencyLogisticsDraft
    @State private var city = AgencyLogisticsDraft.City.makkah
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            BusinessHeaderPills(labels: ["Мекка", "Медина"], selected: city == .makkah ? 0 : 1) {
                city = $0 == 0 ? .makkah : .madinah
            }
            AgencyStayEditor(store: store, draft: draft, city: city).id(city.rawValue)
        }
    }
}

@MainActor
private struct AgencyStayEditor: View {
    @Environment(\.agencyBrand) private var brand
    typealias Draft = AgencyLogisticsDraft
    @ObservedObject var store: AgencyGroupStore
    let draft: Draft
    let city: Draft.City
    @State private var coverage: Draft.Coverage
    @State private var hotel: String
    @State private var start: Date
    @State private var end: Date
    @State private var roomCount = 1
    @State private var capacity = 2
    @State private var accessible = false
    @State private var roomCategory = Draft.RoomCategory.unspecified
    @State private var roomID: UUID?
    @State private var members = Set<String>()
    @State private var accessGuests = Set<String>()
    @State private var checked = false
    @State private var removeRoom = false
    @State private var editingAccess = false
    init(store: AgencyGroupStore, draft: Draft, city: Draft.City) {
        self.store = store; self.draft = draft; self.city = city
        let s = draft.stay(city)
        _coverage = State(initialValue: s.coverage); _hotel = State(initialValue: s.hotel)
        _start = State(initialValue: AgencySalesContract.date(s.start))
        _end = State(initialValue: AgencySalesContract.date(s.end))
        _accessGuests = State(initialValue: s.needsAccessible)
    }
    private var stay: Draft.Stay { draft.stay(city) }
    private var range: ClosedRange<Date> { AgencySalesContract.date(draft.scope.start)...AgencySalesContract.date(draft.scope.end) }
    private var selectionRoom: Draft.Room? { stay.rooms.first { $0.id == roomID } }
    private func roomName(_ guest: Draft.Guest) -> String {
        stay.rooms.first { $0.guests.contains(guest.id) }?.title ?? "Без комнаты"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            configCard
            if stay.coverage == .included {
                summary
                inventory
                access
                assignment
            }
        }
        .disabled(!store.logisticsEditable)
        .environment(\.timeZone, AgencyLogisticsDate.zone)
        .confirmationDialog("Убрать пустую комнату из черновика?", isPresented: $removeRoom, titleVisibility: .visible) {
            Button("Убрать", role: .destructive) {
                if let roomID { store.editLogistics { $0.removeRoom(city, id: roomID) } }
                self.roomID = nil; members = []; checked = false
            }
            Button("Отмена", role: .cancel) {}
        }
    }
    private var configCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Пребывание · " + city.title).font(BusinessDesign.TypeStyle.section)
            Picker("Включение в план", selection: $coverage) {
                ForEach(Draft.Coverage.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.menu)
            if coverage == .included {
                TextField("Гостиница по плану", text: $hotel).businessInputSurface()
                DatePicker("Заселение", selection: $start, in: range)
                DatePicker("Выезд", selection: $end, in: range)
                Text("Время Эр-Рияда (UTC+3). Укажите фактические рамки из плана, не считайте их подтверждением отеля.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
            if stay.coverage != .unspecified {
                Text("В черновике: " + stay.coverage.title + (stay.hotel.isEmpty ? "" : " · " + stay.hotel))
                    .font(.subheadline)
                if stay.coverage == .included { Text(AgencyLogisticsDate.text(stay.start) + " — " + AgencyLogisticsDate.text(stay.end)).font(.caption) }
            }
            Button("Применить к черновику") {
                store.editLogistics { $0.configure(city, coverage: coverage, hotel: hotel.trimmingCharacters(in: .whitespacesAndNewlines),
                    start: AgencyLogisticsDate.timestamp(start), end: AgencyLogisticsDate.timestamp(end)) }
                checked = false
            }.buttonStyle(BusinessActionStyle(primary: false))
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var summary: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Номерной фонд · план").font(BusinessDesign.TypeStyle.section)
            HStack(alignment: .firstTextBaseline) {
                Text(String(stay.assigned.count)).font(.largeTitle.weight(.bold)).monospacedDigit()
                Text("из " + String(draft.scope.guests.count) + " в черновике").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                Spacer(minLength: 0)
            }
            ProgressView(value: Double(stay.assigned.count), total: Double(max(1, draft.scope.guests.count))).tint(brand.hex == nil ? BusinessDesign.ink : brand.tint)
                .accessibilityLabel("В черновике " + String(stay.assigned.count) + " из " + String(draft.scope.guests.count))
            LabeledContent("Введённые комнаты", value: String(stay.rooms.count))
            LabeledContent("Места в черновом фонде", value: String(stay.seats))
            LabeledContent("Свободно в черновике", value: String(max(0, stay.seats - stay.assigned.count)))
            let issues = draft.stayIssues(city, stay)
            if issues.isEmpty {
                Text("Локальная сверка без найденных замечаний. Подтверждение Kepler и отеля отсутствует.").font(.footnote)
            } else {
                ForEach(issues, id: \.self) { issue in
                    Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                }
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var inventory: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Добавить условные комнаты").font(BusinessDesign.TypeStyle.section)
            Stepper("Количество: " + String(roomCount), value: $roomCount, in: 1...100)
            Stepper("Мест в комнате: " + String(capacity), value: $capacity, in: 1...4)
            Picker("Категория", selection: $roomCategory) {
                ForEach(Draft.RoomCategory.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.menu)
            Toggle("Доступная комната по плану", isOn: $accessible)
            Button("Добавить в номерной фонд") {
                store.editLogistics { $0.addRooms(city, count: roomCount, capacity: capacity, accessible: accessible, category: roomCategory) }
            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(stay.rooms.count + roomCount > Draft.maximumRooms)
            Text("Комната — условная единица. Номера, выданные отелем, не придумываются.").font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var access: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Требования к доступности").font(BusinessDesign.TypeStyle.section)
            Text("Отмечайте только явно известные тестовые требования. Медицинские детали не вводятся.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            LabeledContent("Требуется доступная комната", value: String(stay.needsAccessible.count))
            Button(editingAccess ? "Закрыть список" : "Уточнить участников") {
                accessGuests = stay.needsAccessible; editingAccess.toggle()
            }.buttonStyle(BusinessActionStyle(primary: false))
            if editingAccess {
                AgencyLogisticsGuestPicker(guests: draft.scope.guests, selection: $accessGuests, detail: { _ in "" }, allowAll: false)
                Button("Сохранить в черновике") {
                    store.editLogistics { $0.setAccessibility(city, guests: accessGuests) }
                    editingAccess = false; checked = false
                }.buttonStyle(BusinessActionStyle())
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    @ViewBuilder private var assignment: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Распределение участников").font(BusinessDesign.TypeStyle.section)
            if stay.rooms.isEmpty {
                Text("Сначала добавьте условные комнаты.").font(.footnote).foregroundStyle(BusinessDesign.muted)
            } else {
                Picker("Комната", selection: $roomID) {
                    Text("Без комнаты / снять назначение").tag(UUID?.none)
                    ForEach(stay.rooms) { room in
                        Text(room.title + " · " + String(room.guests.count) + "/" + String(room.capacity)).tag(Optional(room.id))
                    }
                }.pickerStyle(.menu).onChange(of: roomID) { _, _ in members = []; checked = false }
                if let room = selectionRoom {
                    LabeledContent("Состав", value: String(room.guests.count) + " / " + String(room.capacity))
                    Picker("Категория комнаты", selection: Binding(get: { room.category }, set: { value in
                        store.editLogistics { $0.categorize(city, id: room.id, category: value) }; checked = false
                    })) {
                        ForEach(Draft.RoomCategory.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu)
                    ForEach(draft.scope.guests.filter { room.guests.contains($0.id) }) { guest in
                        BusinessOperatorRow(title: guest.name, subtitle: guest.kind.title + " · " + AgencySalesPresentation.room(guest.preference), symbol: "person.crop.circle", chevron: false)
                    }
                    ForEach(draft.roomIssues(room, in: stay), id: \.self) { issue in Text(issue).font(.footnote.weight(.medium)) }
                    if room.guests.isEmpty {
                        Button("Убрать пустую комнату") { removeRoom = true }.buttonStyle(BusinessActionStyle(primary: false))
                    } else {
                        Text(room.reviewed ? "Состав сверён вручную" : "Состав не сверён").font(.subheadline.weight(.semibold))
                        if room.reviewed {
                            Button("Вернуть на сверку") { store.editLogistics { $0.reviewRoom(city, id: room.id, checked: false) }; checked = false }
                                .buttonStyle(BusinessActionStyle(primary: false))
                        } else {
                            Toggle("Я сверил связи, пожелания, правила проживания, категорию и доступность", isOn: $checked)
                                .font(.subheadline)
                            Button("Отметить локальную сверку") {
                                store.editLogistics { $0.reviewRoom(city, id: room.id, checked: true) }; checked = false
                            }.buttonStyle(BusinessActionStyle(primary: false))
                                .disabled(!checked || room.category == .unspecified || !draft.roomIssues(room, in: stay).isEmpty)
                        }
                    }
                }
                Text("Выберите точных участников для перемещения. Система не угадывает родство или пол по имени. Выбирайте ребёнка вместе с его ответственным взрослым.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                AgencyLogisticsGuestPicker(guests: draft.scope.guests, selection: $members, detail: roomName, allowAll: false)
                let canMove = previewMove()
                if !members.isEmpty && !canMove { Text("Выбранный перенос создаёт конфликт состава, мест или доступности.").font(.footnote.weight(.medium)) }
                Button(roomID == nil ? "Снять выбранные назначения" : "Переместить в выбранную комнату") {
                    store.editLogistics { $0.move(city, members: members, to: roomID) }; members = []; checked = false
                }.buttonStyle(BusinessActionStyle()).disabled(!canMove)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func previewMove() -> Bool {
        var copy = draft
        return copy.move(city, members: members, to: roomID)
    }
}

/// Stable booking/person IDs; no joining by human-readable name. Search does
/// not change an existing selection and selection across filters stays visible.
private struct AgencyLogisticsGuestPicker: View {
    let guests: [AgencyLogisticsDraft.Guest]
    @Binding var selection: Set<String>
    let detail: (AgencyLogisticsDraft.Guest) -> String
    let allowAll: Bool
    @State private var query = ""
    @State private var onlySelected = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            LabeledContent("Выбрано", value: String(selection.count))
            TextField("Найти участника", text: $query).businessInputSurface()
            Toggle("Только выбранные", isOn: $onlySelected).font(.subheadline)
            if allowAll {
                Button("Выбрать весь состав") { selection = Set(guests.map(\.id)) }.font(.subheadline.weight(.semibold))
            }
            if !selection.isEmpty { Button("Снять выбор") { selection = [] }.font(.subheadline) }
            let rows = guests.filter { (!onlySelected || selection.contains($0.id)) &&
                (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.client.localizedCaseInsensitiveContains(query)) }
            if rows.isEmpty { Text("Нет подходящих участников.").font(.footnote) }
            LazyVStack(alignment: .leading, spacing: 3) {
                ForEach(rows) { guest in
                    Toggle(isOn: Binding(get: { selection.contains(guest.id) }, set: { value in
                        if value { selection.insert(guest.id) } else { selection.remove(guest.id) }
                    })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(guest.name).font(.subheadline.weight(.medium))
                            Text(guest.kind.title + " · " + guest.client).font(.caption).foregroundStyle(BusinessDesign.muted)
                            if let tier = guest.tier, let m = guest.makkahNights, let d = guest.madinahNights {
                                let staySummary: String = "\(tier.title) · Мекка \(m) / Медина \(d) ноч."
                                Text(verbatim: staySummary).font(.caption)
                            }
                            let note = detail(guest)
                            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(BusinessDesign.muted) }
                            if guest.kind != .adult, let adult = guests.first(where: { $0.booking == guest.booking && $0.client == guest.guardian }) {
                                Text("Ответственный: " + adult.name).font(.caption)
                            }
                        }
                    }.frame(minHeight: BusinessDesign.Size.tap)
                    BusinessInlineDivider()
                }
            }
        }
    }
}

@MainActor
private struct AgencyLogisticsEvents: View {
    typealias Draft = AgencyLogisticsDraft
    @ObservedObject var store: AgencyGroupStore
    let draft: Draft
    let kind: Draft.Kind
    @State private var edit: Draft.Event?
    @State private var remove: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                Text(kind == .transfer ? "Маршруты и машины" : "План сопровождения").font(BusinessDesign.TypeStyle.section)
                Text(kind == .transfer ?
                     "Отдельная запись на машину и маршрут. Вместимость учитывает сопровождающих." :
                     "Кандидат на сопровождение и время работы. Проверка занятости между группами и выдача прав гиду требуют Kepler.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                Text("Время Эр-Рияда (UTC+3).").font(.caption)
                Button(kind == .transfer ? "Добавить маршрут и машину" : "Добавить план сопровождения") {
                    edit = Draft.Event(kind: kind, start: draft.scope.start, end: min(draft.scope.end, draft.scope.start + 3600))
                }.buttonStyle(BusinessActionStyle()).disabled(draft.events.count >= Draft.maximumEvents)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            if let edit {
                AgencyLogisticsEventEditor(item: edit, draft: draft, save: { changed in
                    store.editLogistics { $0.saveEvent(changed) }; self.edit = nil
                }, cancel: { self.edit = nil }).id(edit.id)
            }
            let rows = draft.events.filter { $0.kind == kind }
            if rows.isEmpty { Text("Нет записей в черновике.").font(.subheadline).foregroundStyle(BusinessDesign.muted) }
            ForEach(rows) { event in
                VStack(alignment: .leading, spacing: 10) {
                    BusinessOperatorRow(title: event.title, subtitle: event.contactLabel + " · " + event.resource,
                                        symbol: kind == .transfer ? "bus" : "person.badge.clock", chevron: false)
                    Text(AgencyLogisticsDate.text(event.start) + " — " + AgencyLogisticsDate.text(event.end)).font(.subheadline)
                    if kind == .transfer {
                        LabeledContent("Маршрут", value: event.from + " — " + event.to)
                        LabeledContent("Пассажиры", value: String(event.guests.count))
                        LabeledContent("Сопровождающие", value: String(event.escortSeats))
                        LabeledContent("Свободно в плане", value: String(event.capacity - event.guests.count - event.escortSeats))
                    } else {
                        LabeledContent("Языки", value: event.languages)
                        LabeledContent("Участники", value: String(event.guests.count))
                    }
                    LabeledContent("Место сбора", value: event.meeting)
                    DisclosureGroup("Список участников · " + String(event.guests.count)) {
                        ForEach(draft.scope.guests.filter { event.guests.contains($0.id) }) { guest in
                            Text(guest.name + " · " + guest.client).font(.subheadline)
                        }
                    }
                    let issues = draft.eventIssues(event)
                    ForEach(issues, id: \.self) { Text($0).font(.footnote.weight(.medium)) }
                    Button(event.reviewed ? "Снять отметку сверки" : "Сверил черновой маршрут, состав и ресурс") {
                        store.editLogistics { $0.reviewEvent(event.id, checked: !event.reviewed) }
                    }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!event.reviewed && !issues.isEmpty)
                    Text(event.reviewed ? "Сверено вручную · не подтверждено Kepler" : "Ожидает ручной сверки").font(.footnote).foregroundStyle(BusinessDesign.muted)
                    Button("Изменить черновик") { edit = event }.buttonStyle(BusinessActionStyle(primary: false))
                    Button("Убрать из черновика", role: .destructive) { remove = event.id }.font(.subheadline)
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }
        }.disabled(!store.logisticsEditable)
            .confirmationDialog("Убрать запись из черновика?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible) {
                Button("Убрать", role: .destructive) {
                    if let remove { store.editLogistics { $0.removeEvent(remove); return true }; if edit?.id == remove { edit = nil } }
                    remove = nil
                }
                Button("Отмена", role: .cancel) {}
            } message: { Text("Это не отмена услуги у поставщика.") }
    }
}

@MainActor
private struct AgencyLogisticsEventEditor: View {
    typealias Draft = AgencyLogisticsDraft
    let draft: Draft
    let save: (Draft.Event) -> Void
    let cancel: () -> Void
    @State private var item: Draft.Event
    init(item: Draft.Event, draft: Draft, save: @escaping (Draft.Event) -> Void, cancel: @escaping () -> Void) {
        self.draft = draft; self.save = save; self.cancel = cancel; _item = State(initialValue: item)
    }
    private var range: ClosedRange<Date> { AgencySalesContract.date(draft.scope.start)...AgencySalesContract.date(draft.scope.end) }
    private var candidate: Draft.Event {
        var c = item
        c.resource = c.resource.trimmingCharacters(in: .whitespacesAndNewlines)
        return c
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Редактор · " + item.kind.title).font(BusinessDesign.TypeStyle.section)
            TextField("Название записи", text: $item.title).businessInputSurface()
            TextField(item.kind == .transfer ? "Перевозчик / машина по плану" : "Имя гида по плану", text: $item.contactLabel).businessInputSurface()
            TextField("Уникальный код ресурса", text: $item.resource).textInputAutocapitalization(.never).businessInputSurface()
            Text("Один и тот же код для одного ресурса в этом черновике. Код не является назначением в Kepler.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if item.kind == .transfer {
                TextField("Откуда", text: $item.from).businessInputSurface()
                TextField("Куда", text: $item.to).businessInputSurface()
                Stepper("Всего мест: " + String(item.capacity), value: $item.capacity, in: 1...1000)
                Stepper("Места сопровождающих: " + String(item.escortSeats), value: $item.escortSeats, in: 0...1000)
            } else { TextField("Языки сопровождения", text: $item.languages).businessInputSurface() }
            TextField("Точка сбора", text: $item.meeting).businessInputSurface()
            DatePicker("Начало", selection: Binding(get: { AgencySalesContract.date(item.start) }, set: { item.start = AgencyLogisticsDate.timestamp($0) }), in: range)
            DatePicker("Окончание", selection: Binding(get: { AgencySalesContract.date(item.end) }, set: { item.end = AgencyLogisticsDate.timestamp($0) }), in: range)
            AgencyLogisticsGuestPicker(guests: draft.scope.guests, selection: $item.guests, detail: { _ in "" }, allowAll: true)
            let issues = draft.eventIssues(candidate)
            ForEach(issues, id: \.self) { Text($0).font(.footnote.weight(.medium)) }
            Button("Сохранить в черновике") { save(candidate) }.buttonStyle(BusinessActionStyle()).disabled(!issues.isEmpty)
            Button("Отмена", action: cancel).buttonStyle(BusinessActionStyle(primary: false))
        }.padding(BusinessDesign.Size.controlInset).businessCard().environment(\.timeZone, AgencyLogisticsDate.zone)
    }
}

struct AgencyLogisticsSchedule: View {
    let draft: AgencyLogisticsDraft
    private struct Row: Identifiable {
        let id, title, subtitle, symbol: String
        let start: Int
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Черновой план логистики").font(BusinessDesign.TypeStyle.section)
            Text("Время Эр-Рияда (UTC+3). Локальные записи ниже не являются событиями Kepler и не опубликованы участникам.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            let rooms = AgencyLogisticsDraft.City.allCases.compactMap { city -> Row? in
                let stay = draft.stay(city)
                guard stay.coverage == .included else { return nil }
                return Row(id: city.rawValue, title: city.title + " · " + stay.hotel,
                           subtitle: AgencyLogisticsDate.text(stay.start) + " — " + AgencyLogisticsDate.text(stay.end),
                           symbol: "bed.double", start: stay.start)
            }
            let events = draft.events.map { event in
                Row(id: event.id.uuidString, title: event.kind.title + " · " + event.title,
                    subtitle: AgencyLogisticsDate.text(event.start) + " — " + AgencyLogisticsDate.text(event.end),
                    symbol: event.kind == .transfer ? "bus" : "person.crop.circle", start: event.start)
            }
            let rows = (rooms + events).sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
            if rows.isEmpty { Text("Нет локальных событий.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
            ForEach(rows) { row in
                BusinessOperatorRow(title: row.title, subtitle: row.subtitle, symbol: row.symbol, chevron: false)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard().privacySensitive()
    }
}
