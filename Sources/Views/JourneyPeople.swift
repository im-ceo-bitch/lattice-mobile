import SwiftUI

@MainActor
struct JourneySave: View {
    let session: JourneySession
    let title: String
    let enabled: Bool
    let change: @MainActor () throws -> JourneyWork.Change
    @State private var localError = false
    @Environment(\.scenePhase) private var phase
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = session.message {
                Text(error).font(.subheadline)
                if session.needsReload {
                    Text("Закройте карточку и обновите список.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
            } else if localError {
                Text("Проверьте заполненные поля и повторите.").font(.subheadline)
            }
            Button(title) {
                guard enabled, session.ready, phase == .active else { return }
                do {
                    let input = try change()
                    localError = false
                    Task { _ = await session.save(input) }
                } catch { localError = true }
            }
            .buttonStyle(BusinessActionStyle(isLoading: session.writing))
            .disabled(!enabled || !session.ready || phase != .active)
        }
    }
}

@MainActor
struct JourneyGroupView: View {
    let session: JourneySession
    let roster: JourneyWork.Roster
    @State var group: JourneyWork.Group
    @State private var consent = false
    @State private var zone = TimeZone.current.identifier
    @Environment(\.agencyBrand) private var brand

    private var normalized: JourneyWork.Group {
        var item = group
        item.guidePhone = ActiveSaleContact.normalizedPhone(group.guidePhone)
        return item
    }
    private var valid: Bool {
        normalized.validDetails && (group.guidePhone.isEmpty || !normalized.guidePhone.isEmpty)
            && (!normalized.hasContact || consent)
    }
    private var timeZone: TimeZone { TimeZone(identifier: zone) ?? .current }
    private var zones: [String] { Array(Set(["Asia/Riyadh", "Asia/Tashkent", TimeZone.current.identifier])).sorted() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text(group.name).font(BusinessDesign.TypeStyle.hero)
                if roster.role == .manager && roster.canEdit {
                    schedule
                    guide
                    if group.meetingAt != nil && group.meeting.isEmpty {
                        Text("Укажите место сбора.").font(.footnote)
                    } else if !group.guidePhone.isEmpty && normalized.guidePhone.isEmpty {
                        Text("Укажите телефон с кодом страны, начиная с +.").font(.footnote)
                    } else if !normalized.validDetails {
                        Text("В каждом поле допустимо до 100 символов, в программе до 1800.").font(.footnote)
                    }
                    JourneySave(session: session, title: "Сохранить для группы",
                        enabled: valid && !roster.groups.contains(normalized)) {
                        try .group(normalized, consent: consent, in: roster)
                    }
                } else { instructions }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
                .disabled(session.writing)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle("Программа группы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }

    @ViewBuilder private var schedule: some View {
        Text("Сбор и транспорт").font(BusinessDesign.TypeStyle.section)
        TextField("Автобус", text: $group.bus).businessInputSurface()
        TextField("Место сбора", text: $group.meeting).businessInputSurface()
        Toggle("Указать время сбора", isOn: Binding(get: { group.meetingAt != nil }, set: { enabled in
            group.meetingAt = enabled ? Int(Date().timeIntervalSince1970 / 60) * 60 : nil
        }))
        if let stamp = group.meetingAt {
            Picker("Часовой пояс", selection: $zone) {
                ForEach(zones, id: \.self) { id in
                    Text(id == "Asia/Riyadh" ? "Мекка и Медина" : id == "Asia/Tashkent" ? "Ташкент" : id).tag(id)
                }
            }
            DatePicker("Встреча", selection: Binding(get: { Date(timeIntervalSince1970: Double(stamp)) },
                set: { group.meetingAt = Int($0.timeIntervalSince1970) }))
                .environment(\.timeZone, timeZone)
        }
        Text("Программа").font(BusinessDesign.TypeStyle.section)
        TextField("Маршрут и расписание", text: $group.program, axis: .vertical)
            .textFieldStyle(.plain).lineLimit(3...10).padding(BusinessDesign.Size.controlInset)
            .background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.compact))
        Text("\(group.program.unicodeScalars.count) из 1800 · Группа увидит программу после сохранения.")
            .font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    @ViewBuilder private var guide: some View {
        Text("Гид").font(BusinessDesign.TypeStyle.section)
        if group.guideAssigned {
            TextField("Как обращаться", text: $group.guideName).businessInputSurface()
            TextField("Номер с кодом страны", text: $group.guidePhone).keyboardType(.phonePad).businessInputSurface()
            if group.hasContact {
                Toggle("Гид разрешил показать свои данные участникам этой группы", isOn: $consent)
                    .onChange(of: group.guideName) { _, _ in consent = false }
                    .onChange(of: group.guidePhone) { _, _ in consent = false }
            }
        } else {
            Text("Назначьте гида в плане выезда. В задаче «Гид» укажите именно эту группу.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private var instructions: some View {
        if !group.meeting.isEmpty { Label(group.meeting, systemImage: "mappin.and.ellipse").font(.headline) }
        if let stamp = group.meetingAt {
            let date = Date(timeIntervalSince1970: Double(stamp))
            Text(date.formatted(date: .long, time: .shortened) + " · " + TimeZone.current.identifier)
        }
        if !group.bus.isEmpty { LabeledContent("Автобус", value: group.bus) }
        if !group.program.isEmpty { Text(group.program).font(.body) }
        if group.meeting.isEmpty && group.program.isEmpty && group.bus.isEmpty {
            Text("Сведения о встрече и расписание ещё не опубликованы.").foregroundStyle(BusinessDesign.muted)
        }
        if roster.canEdit && group.hasContact {
            Text(group.guideName.isEmpty ? "Гид" : group.guideName).font(.headline)
            if JourneyWork.phone(group.guidePhone), let url = URL(string: "tel:" + group.guidePhone) {
                Link(group.guidePhone, destination: url).frame(minHeight: 44).foregroundStyle(brand.tint)
            }
        }
    }
}

@MainActor
struct JourneyPersonView: View {
    let session: JourneySession
    let roster: JourneyWork.Roster
    @State var person: JourneyWork.Person
    @Environment(\.agencyBrand) private var brand
    private var original: JourneyWork.Person? { roster.items.first { $0.id == person.id } }
    private var groupName: String { roster.groups.first { $0.id == person.groupID }?.name ?? "Без группы" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text(person.display).font(BusinessDesign.TypeStyle.hero)
                Text(groupName).foregroundStyle(BusinessDesign.muted)
                if let number = person.phone, roster.role != .guide || person.sharePhone,
                   JourneyWork.phone(number), let url = URL(string: "tel:" + number) {
                    Link(destination: url) { Label(number, systemImage: "phone").frame(minHeight: 44) }
                        .foregroundStyle(brand.tint)
                }
                if roster.canEdit && person.canCheck(roster.role) { check }
                if roster.role != .guide, roster.canEdit, let original {
                    NavigationLink {
                        JourneyStayEditor(session: session, roster: roster, person: original)
                    } label: {
                        BusinessOperatorRow(title: "Группа и размещение", subtitle: groupName,
                            symbol: "bed.double", symbolColor: brand.tint)
                            .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
                    }.buttonStyle(.plain).disabled(original != person)
                } else {
                    stay("Мекка", person.makkahHotel, person.makkahRoom)
                    stay("Медина", person.madinahHotel, person.madinahRoom)
                }
                if roster.role != .guide, let original {
                    documents(original).disabled(original != person)
                }
            }
            .padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth().disabled(session.writing)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(BusinessDesign.background).privacySensitive()
        .navigationTitle("Участник").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }

    @ViewBuilder private func stay(_ city: String, _ hotel: String, _ room: String) -> some View {
        if !hotel.isEmpty { LabeledContent(city, value: room.isEmpty ? hotel : "\(hotel) · № \(room)") }
    }

    @ViewBuilder private var check: some View {
        Text("Перекличка").font(BusinessDesign.TypeStyle.section)
        Picker("Присутствие", selection: $person.attendance) {
            ForEach(JourneyWork.Attendance.allCases, id: \.self) { state in Text(state.title).tag(state) }
        }.pickerStyle(.segmented)
        if roster.role == .guide && !person.issue.isEmpty && original?.issue.isEmpty == false {
            Text("Передано руководителю").font(.headline)
            Text(person.issue).foregroundStyle(BusinessDesign.muted)
        } else {
            TextField("Сообщить о проблеме", text: $person.issue).businessInputSurface()
            Text("До 300 символов. Не указывайте паспортные или медицинские данные.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if roster.role == .manager && original?.issue.isEmpty == false {
                Button("Отметить проблему решённой") { person.issue = "" }.frame(minHeight: 44)
            }
        }
        if let original, original != person {
            Button("Сбросить изменения") { person = original }.frame(minHeight: 44)
        }
        JourneySave(session: session, title: person.issue.isEmpty ? "Сохранить отметку" : "Сохранить и передать",
                    enabled: original != person && JourneyWork.text(person.issue, length: 300, lines: true)) {
            try .check(person, in: roster)
        }
    }

    @ViewBuilder private func documents(_ source: JourneyWork.Person) -> some View {
        Text("Документы").font(BusinessDesign.TypeStyle.section)
        if roster.canEdit && !source.verified { Text("Перед выдачей подтвердите анкету в продаже.").font(.subheadline) }
        if !roster.canEdit {
            Text("Выезд завершён. Выданный документ можно открыть или отозвать.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
        ForEach(JourneyWork.Kind.allCases, id: \.self) { kind in
            let doc = source.document(kind)
            let reason = source.groupID == nil ? "Сначала укажите группу" : "Ожидается подтверждение услуги"
            let missing = source.allowsIssue(kind) ? "Не выдан" : reason
            NavigationLink {
                JourneyDocumentView(session: session, roster: roster, person: source, kind: kind)
            } label: {
                BusinessOperatorRow(title: kind.title,
                    subtitle: doc.map { "Выдан · \($0.pages) стр. · версия \($0.version)" } ?? missing,
                    symbol: kind.symbol, symbolColor: brand.tint)
                    .padding(.horizontal, BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain).disabled(doc == nil && (!roster.canEdit || !source.verified || !source.allowsIssue(kind)))
        }
    }
}

@MainActor
private struct JourneyStayEditor: View {
    let session: JourneySession
    let roster: JourneyWork.Roster
    @State var person: JourneyWork.Person
    private var original: JourneyWork.Person? { roster.items.first { $0.id == person.id } }
    private var fixed: Bool {
        !person.issue.isEmpty || (roster.role == .operator && person.attendance != .unknown)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text(person.display).font(BusinessDesign.TypeStyle.section)
                Picker("Группа", selection: $person.groupID) {
                    Text("Без группы").tag(String?.none)
                    ForEach(roster.groups) { g in
                        Text("\(g.name) · \(g.assigned)/\(g.seats)").tag(Optional(g.id))
                            .disabled(g.seats == g.assigned && g.id != original?.groupID)
                    }
                }.disabled(fixed || !roster.canAssign)
                .onChange(of: person.groupID) { old, new in
                    if old != new { person.sharePhone = false }
                }
                if !roster.canAssign {
                    Text("После отправления состав групп зафиксирован. Размещение можно уточнить.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                } else if fixed {
                    Text("Для перевода в другую группу обратитесь к руководителю и закройте открытые проблемы.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                if person.phone != nil && person.groupID != nil {
                    Toggle("Клиент разрешил показать контактный телефон гиду группы", isOn: $person.sharePhone)
                }
                Text("Мекка").font(BusinessDesign.TypeStyle.section)
                TextField("Отель в Мекке", text: $person.makkahHotel).businessInputSurface()
                TextField("Номер комнаты в Мекке", text: $person.makkahRoom).businessInputSurface()
                Text("Медина").font(BusinessDesign.TypeStyle.section)
                TextField("Отель в Медине", text: $person.madinahHotel).businessInputSurface()
                TextField("Номер комнаты в Медине", text: $person.madinahRoom).businessInputSurface()
                if !person.validStay {
                    Text("Для номера комнаты укажите отель. В каждом поле до 100 символов.").font(.footnote)
                }
                JourneySave(session: session, title: "Сохранить размещение",
                    enabled: original != person && person.validStay) { try .stay(person, in: roster) }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth().disabled(session.writing)
        }
        .navigationTitle("Группа и размещение").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .scrollDismissesKeyboard(.interactively).background(BusinessDesign.background).privacySensitive()
    }
}
