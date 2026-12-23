import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// The group context stays fixed while switching internal Connect pages.
@MainActor
struct AgencyConnectView: View {
    typealias Ops = AgencyGroupContract
    typealias Sales = AgencySalesContract
    @ObservedObject var store: AgencyGroupStore
    let snapshot: Ops.Snapshot
    let review: (Ops.Command, String, String) -> Void
    let prepareTask: (String) -> Void
    @Binding var section: Int

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            Text("Group Connect").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            BusinessHeaderPills(labels: ["Подключение", "Group Live", "Журнал", "Объявления"], selected: section) {
                store.clearInvitation(); section = $0
            }
            // The snapshot is temporarily absent during CAS; after the read
            // back the page may be recreated. A fresh QR is shown here only
            // for the exact prior recipient, never a newly selected row.
            if section == 0, store.invitationVisible, let display = store.invitation {
                AgencyPersonalQRCard(store: store, display: display, snapshot: snapshot)
                    .id(display.revision)
            }
            switch section {
            case 0: AgencyConnectRoster(store: store, snapshot: snapshot, review: review, prepareTask: prepareTask)
            case 1: AgencyGroupLiveView(store: store, snapshot: snapshot, review: review, prepareTask: prepareTask)
            case 2: AgencyActivityView(store: store, snapshot: snapshot, review: review)
            default: AgencyAnnouncementView(store: store, snapshot: snapshot, prepareTask: prepareTask)
            }
        }.privacySensitive()
    }
}

@MainActor
private struct AgencyConnectRoster: View {
    @Environment(\.agencyBrand) private var brand
    typealias Ops = AgencyGroupContract
    @ObservedObject var store: AgencyGroupStore
    let snapshot: Ops.Snapshot
    let review: (Ops.Command, String, String) -> Void
    let prepareTask: (String) -> Void
    @State private var filter = 0
    @State private var query = ""
    @State private var selected: String?
    @State private var limit = 50

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                let adults = snapshot.members.filter { snapshot.sales.person($0.client)?.kind == .adult }
                let accepted = adults.filter(\.accepted).count
                Text("Подключение к путешествию").font(BusinessDesign.TypeStyle.section)
                HStack(alignment: .firstTextBaseline) {
                    Text(String(accepted)).font(.largeTitle.weight(.bold)).monospacedDigit()
                    Text("из " + String(adults.count) + " взрослых приняли участие").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    Spacer(minLength: 0)
                }
                ProgressView(value: Double(accepted), total: Double(max(1, adults.count))).tint(brand.hex == nil ? BusinessDesign.ink : brand.tint)
                    .accessibilityLabel("Приняли участие " + String(accepted) + " из " + String(adults.count) + " взрослых")
                LabeledContent("Не подтверждено участие взрослых", value: String(adults.count - accepted))
                LabeledContent("Дети и младенцы", value: String(snapshot.members.count - adults.count))
                Text("Принятие приглашения не означает оплату, наличие телефона, готовность поездки или доставку документов. Отсутствие приложения не блокирует выезд.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                Text("Kepler проверяет токен, личный аккаунт, привязанное устройство и совпадение подтверждённой почты. Общий код группы не предоставляет доступа.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }.padding(BusinessDesign.Size.controlInset).businessCard()

            BusinessHeaderPills(labels: ["Все", "Приняли", "Не приняли"], selected: filter) {
                filter = $0; selected = nil; limit = 50; store.clearInvitation()
            }
            TextField("Найти участника", text: $query).businessInputSurface()
                .onChange(of: query) { _, _ in limit = 50; selected = nil; store.clearInvitation() }
            let rows = snapshot.members.filter { row in
                guard let person = snapshot.sales.person(row.client) else { return false }
                let match = query.isEmpty || person.name.localizedCaseInsensitiveContains(query) || row.client.localizedCaseInsensitiveContains(query)
                return match && (filter == 0 || (filter == 1 && row.accepted) || (filter == 2 && !row.accepted))
            }.sorted {
                let a = snapshot.sales.person($0.client)?.name ?? $0.id
                let b = snapshot.sales.person($1.client)?.name ?? $1.id
                return a == b ? $0.id < $1.id : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
            }
            if rows.isEmpty { ContentUnavailableView("Нет подходящих участников", systemImage: "person.2") }
            ForEach(Array(rows.prefix(limit))) { row in
                if let person = snapshot.sales.person(row.client) {
                    VStack(alignment: .leading, spacing: 9) {
                        Button {
                            store.clearInvitation()
                            selected = selected == row.id ? nil : row.id
                        } label: {
                            BusinessOperatorRow(title: person.name,
                                subtitle: person.kind.title + " · " + (row.accepted ? "Участие принято" : "Не подтверждено"),
                                symbol: row.accepted ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                        }.buttonStyle(.plain).disabled(store.busy || store.pending)
                        if selected == row.id { participant(row, person) }
                    }.padding(BusinessDesign.Size.controlInset).businessCard()
                }
            }
            if rows.count > limit {
                Button("Показать ещё " + String(min(50, rows.count - limit))) { limit += 50 }
                    .buttonStyle(BusinessActionStyle(primary: false))
            }
            Text("Персональный QR предназначен для одного взрослого. Данные представительства детей, восстановление принятого членства и история пропусков потребуют отдельного контракта.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }

    @ViewBuilder private func participant(_ member: Ops.Member, _ person: AgencySalesContract.Person) -> some View {
        LabeledContent("Бронь", value: member.status.title)
        Text("ID брони: " + member.booking).font(.caption).foregroundStyle(BusinessDesign.muted)
        if person.kind != .adult {
            Text("Личный пропуск ребёнку или представителю не выдаётся этим API. Уточните сопровождение менеджером.")
                .font(.footnote)
        } else if member.accepted {
            Label("Участие принято Kepler", systemImage: "checkmark.circle").font(.subheadline.weight(.medium))
            Text("Текущий API не позволяет отозвать уже принятое членство. Не создавайте новое бронирование для повторного входа.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        } else {
            if !person.email.isEmpty { LabeledContent("Почта участника", value: person.email) }
            else { Text("Для персонального пропуска требуется почта клиента.").font(.footnote) }
            let issue = Ops.Command.invite(member)
            let withdraw = Ops.Command.withdraw(member)
            Text("Kepler не показывает, есть ли сейчас неиспользованный пропуск. Новая выдача заменяет прежний. Нужна явная сверка личности и почты.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            Button("Выдать или заменить приглашение") {
                store.clearInvitation()
                review(issue, "Выдать персональное приглашение?",
                    person.name + " · " + person.email + "\nБронь " + member.booking +
                    "\nПодтвердите, что это нужный участник. Предыдущий непринятый пропуск заменится. QR только для тестового контура.")
            }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(issue, revision: snapshot.revision))
            Button("Отозвать непринятый пропуск") {
                store.clearInvitation()
                review(withdraw, "Отозвать персональный пропуск?", person.name + " · бронь " + member.booking +
                    "\nKepler проверит, не принято ли участие. Членство принятого участника этот API не отзывает.")
            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.permits(withdraw, revision: snapshot.revision))
        }
        Button("Подготовить задачу связи") {
            store.clearInvitation()
            prepareTask("Уточнить подключение участника " + member.client)
        }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
    }
}

/// No external QR service or URL, clipboard, share action or persistent
/// rendering. Screenshot notifications clear the code AFTER capture; iOS
/// cannot guarantee prevention of a screenshot or photo of the screen.
@MainActor
private struct AgencyPersonalQRCard: View {
    @ObservedObject var store: AgencyGroupStore
    let display: AgencyGroupStore.InvitationDisplay
    let snapshot: AgencyGroupContract.Snapshot
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Персональный тестовый QR", systemImage: "qrcode").font(BusinessDesign.TypeStyle.section)
            if let person = snapshot.sales.person(display.payload.client) {
                Text(person.name).font(.headline)
                Text("Бронь " + display.payload.booking).font(.caption).foregroundStyle(BusinessDesign.muted)
            }
            if store.invitationVisible, let image {
                HStack {
                    Spacer(minLength: 0)
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: 230).padding(16).background(Color.white)
                        .accessibilityLabel("QR персонального одноразового приглашения")
                    Spacer(minLength: 0)
                }
            } else {
                Text("Код закрыт или недоступен.").font(.subheadline)
            }
            Text("Код автоматически скрывается не позднее чем через 30 секунд. Это срок отображения, не срок серверного пропуска. Для резерва он ограничен окончанием резерва, после подтверждения — не более суток на момент выдачи.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            Text("Показывайте только нужному тестовому участнику. Не фотографируйте и не пересылайте QR. Формат сканирования ещё нужно принять в iUmrah Client.")
                .font(.footnote.weight(.medium))
            Button("Скрыть QR") { image = nil; store.clearInvitation() }
                .buttonStyle(BusinessActionStyle(primary: false))
        }.padding(BusinessDesign.Size.controlInset).businessCard().privacySensitive()
            .task {
                guard store.invitationVisible, !UIScreen.main.isCaptured,
                      let bytes = try? display.payload.encode() else { store.clearInvitation(); return }
                let filter = CIFilter.qrCodeGenerator()
                filter.message = bytes; filter.correctionLevel = "M"
                guard let code = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
                      let cg = CIContext().createCGImage(code, from: code.extent) else {
                    store.clearInvitation(); return
                }
                image = UIImage(cgImage: cg)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                if UIScreen.main.isCaptured { image = nil; store.clearInvitation() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
                image = nil; store.clearInvitation()
            }
            .onDisappear { image = nil }
    }
}

@MainActor
private struct AgencyGroupLiveView: View {
    typealias Ops = AgencyGroupContract
    typealias Sales = AgencySalesContract
    @ObservedObject var store: AgencyGroupStore
    let snapshot: Ops.Snapshot
    let review: (Ops.Command, String, String) -> Void
    let prepareTask: (String) -> Void
    @State private var onlyTraveling = false
    @State private var search = ""
    @State private var limit = 50
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Фактические статусы Kepler").font(BusinessDesign.TypeStyle.section)
                let traveling = snapshot.members.filter { $0.status == .traveling }
                HStack(alignment: .firstTextBaseline) {
                    Text(String(traveling.count)).font(.largeTitle.weight(.bold)).monospacedDigit()
                    Text("в поездке по бронированиям").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                    Spacer(minLength: 0)
                }
                LabeledContent("Подтверждённые / документы готовы",
                    value: String(snapshot.members.filter { $0.status == .confirmed || $0.status == .documentsReady }.count))
                LabeledContent("Временный резерв", value: String(snapshot.members.filter { $0.status == .held }.count))
                LabeledContent("Завершённые брони", value: String(snapshot.bookings.filter { $0.status == .completed }.count))
                LabeledContent("Дата начала по плану", value: AgencySalesPresentation.moment(snapshot.group.start))
                LabeledContent("Дата окончания по плану", value: AgencySalesPresentation.moment(snapshot.group.end))
                Text("Не определяем аэропорт, город, совершение умры или присутствие по времени, QR или локальному расписанию. Это состояния броней, не геолокация паломников.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                Button("Подготовить задачу сопровождения") { prepareTask("Проверить состояние группы и исключения по поездке") }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
            }.padding(BusinessDesign.Size.controlInset).businessCard()

            Text("Участники и состояние броней").font(BusinessDesign.TypeStyle.section)
            Toggle("Только брони в поездке", isOn: $onlyTraveling).font(.subheadline)
                .onChange(of: onlyTraveling) { _, _ in limit = 50 }
            TextField("Найти участника", text: $search).businessInputSurface()
                .onChange(of: search) { _, _ in limit = 50 }
            let books = snapshot.bookings.filter { b in
                (!onlyTraveling || b.status == .traveling) && (search.isEmpty || b.id.localizedCaseInsensitiveContains(search) ||
                    b.people.contains { snapshot.sales.person($0)?.name.localizedCaseInsensitiveContains(search) == true })
            }.sorted { $0.created > $1.created }
            if books.isEmpty { ContentUnavailableView("Нет подходящих бронирований", systemImage: "ticket") }
            ForEach(Array(books.prefix(limit))) { b in
                VStack(alignment: .leading, spacing: 10) {
                    BusinessOperatorRow(title: b.status.title, subtitle: String(b.people.count) + " чел. · " + b.id, symbol: "ticket", chevron: false)
                    LabeledContent("Документы по Kepler", value: b.documentsReady ? "Готовы" : "Не готовы")
                    let rows = snapshot.members.filter { $0.booking == b.id }
                    if b.status.occupies {
                        LabeledContent("Приняли приглашение", value: String(rows.filter(\.accepted).count) + " / " + String(rows.count))
                    } else { Text("Закрытая бронь; активный реестр не раскрывает её пропуска.").font(.footnote).foregroundStyle(BusinessDesign.muted) }
                    DisclosureGroup("Участники") {
                        ForEach(b.people, id: \.self) { id in
                            Text(snapshot.sales.person(id)?.name ?? id).font(.subheadline)
                        }
                    }
                    if store.manager && b.status == .documentsReady {
                        let cmd = Ops.Command.transition(booking: b.id, status: .traveling)
                        Button("Запросить начало поездки") {
                            review(cmd, "Перевести эту бронь в поездку?", "Kepler проверит дату начала и документы. Это не подтверждение физического прибытия.")
                        }.buttonStyle(BusinessActionStyle()).disabled(!store.permits(cmd, revision: snapshot.revision))
                    }
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }
            if books.count > limit {
                Button("Показать следующие брони") { limit += 50 }.buttonStyle(BusinessActionStyle(primary: false))
            }
            if store.logisticsEnabled, let draft = store.logistics, draft.matches(snapshot) {
                AgencyLogisticsSchedule(draft: draft)
            }
            Text("Отметки присутствия, индивидуальные события маршрута, права гида и синхронизация состояния в Client ещё не доступны по текущему контракту.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }
    }
}

@MainActor
private struct AgencyActivityView: View {
    typealias Ops = AgencyGroupContract
    @ObservedObject var store: AgencyGroupStore
    let snapshot: Ops.Snapshot
    let review: (Ops.Command, String, String) -> Void
    @State private var unreadOnly = false
    @State private var limit = 50

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            VStack(alignment: .leading, spacing: 9) {
                Text("Журнал событий группы").font(BusinessDesign.TypeStyle.section)
                Text("Показываем только события, принадлежность которых подтверждается группой, бронью, предложением или задачей. Документы и CRM без однозначной связи не включены. Это не журнал доставки клиентам.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                if let activity = snapshot.activity {
                    LabeledContent("Непрочитанные для вашего аккаунта", value: String(activity.filter { !$0.read }.count))
                    Toggle("Только непрочитанные", isOn: $unreadOnly).font(.subheadline)
                        .onChange(of: unreadOnly) { _, _ in limit = 50 }
                } else { Text("Журнал не подтверждён.").font(.subheadline) }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            if let activity = snapshot.activity {
                let visible = activity.filter { !unreadOnly || !$0.read }
                if visible.isEmpty { ContentUnavailableView("Нет событий в выбранной выборке", systemImage: "clock") }
                ForEach(Array(visible.prefix(limit))) { event in
                    VStack(alignment: .leading, spacing: 8) {
                        BusinessOperatorRow(title: event.title, subtitle: AgencySalesPresentation.moment(event.at),
                            symbol: event.read ? "checkmark.circle" : "clock", chevron: false)
                        Text("Объект " + event.target).font(.caption).foregroundStyle(BusinessDesign.muted)
                        if !event.read {
                            let cmd = Ops.Command.readActivity(event)
                            Button("Отметить прочитанным") {
                                review(cmd, "Отметить событие прочитанным?", "Отметка относится только к вашему аккаунту. Она не подтверждает прочтение участниками.")
                            }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.permits(cmd, revision: snapshot.revision))
                        } else { Text("Прочитано вашим аккаунтом").font(.footnote).foregroundStyle(BusinessDesign.muted) }
                    }.padding(BusinessDesign.Size.controlInset).businessCard()
                }
                if visible.count > limit {
                    Button("Показать ещё") { limit += 50 }.buttonStyle(BusinessActionStyle(primary: false))
                }
            }
        }
    }
}

@MainActor
private struct AgencyAnnouncementView: View {
    typealias Ops = AgencyGroupContract
    @ObservedObject var store: AgencyGroupStore
    let snapshot: Ops.Snapshot
    let prepareTask: (String) -> Void
    @State private var askReset = false
    @State private var showPreview = false
    @State private var query = ""
    @State private var limit = 50

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Официальное объявление · черновик").font(BusinessDesign.TypeStyle.section)
                Text("Текст и выбранные участники остаются только в памяти сессии. Отправка в Client, Telegram, WhatsApp, APNs или чат не подключена.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                if store.announcement == nil {
                    Button("Подготовить объявление") { store.startAnnouncement() }.buttonStyle(BusinessActionStyle())
                        .disabled(!store.canWrite || snapshot.members.isEmpty)
                } else if store.announcement?.matches(snapshot) != true {
                    Text("Состав или состояние участия изменились. Старый черновик скрыт.").font(.subheadline.weight(.medium))
                    Button("Начать по новому составу") { askReset = true }.buttonStyle(BusinessActionStyle())
                        .disabled(!store.canWrite)
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            if let draft = store.announcement, draft.matches(snapshot) {
                editor(draft)
            }
        }
        .confirmationDialog("Очистить локальный черновик?", isPresented: $askReset, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) { store.startAnnouncement(reset: true); showPreview = false; query = ""; limit = 50 }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Ничего не отправлено паломникам.") }
    }
    private func editor(_ draft: AgencyConnectContract.AnnouncementDraft) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Заголовок", text: Binding(get: { draft.title }, set: { text in
                store.editAnnouncement { $0.title = String(text.prefix(120)) }; showPreview = false
            })).businessInputSurface()
            TextEditor(text: Binding(get: { draft.text }, set: { text in
                store.editAnnouncement { $0.text = String(text.prefix(2000)) }; showPreview = false
            })).scrollContentBackground(.hidden)
                .frame(minHeight: 120).padding(12).background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.control))
                .accessibilityLabel("Текст объявления")
            Text(String(draft.text.utf8.count) + " / 2000 байт").font(.caption).foregroundStyle(BusinessDesign.muted)
            Picker("Язык", selection: Binding(get: { draft.language }, set: { value in
                store.editAnnouncement { $0.language = value }; showPreview = false
            })) {
                Text("Русский").tag("ru"); Text("O‘zbekcha").tag("uz"); Text("Ўзбекча").tag("uz-Cyrl")
                Text("English").tag("en"); Text("العربية").tag("ar")
            }.pickerStyle(.menu)
            Text("Аудитория черновика").font(BusinessDesign.TypeStyle.section)
            LabeledContent("Выбрано", value: String(draft.audience.count))
            LabeledContent("Из них участие принято", value: String(draft.acceptedAudienceCount))
            Button("Выбрать всю активную группу") {
                store.editAnnouncement { $0.audience = Set($0.roster.map(\.id)) }; showPreview = false
            }.font(.subheadline.weight(.medium))
            Button("Снять выбор") { store.editAnnouncement { $0.audience = [] }; showPreview = false }
                .font(.subheadline)
            TextField("Найти адресата", text: $query).businessInputSurface().onChange(of: query) { _, _ in limit = 50 }
            let rows = draft.roster.filter { row in
                query.isEmpty || snapshot.sales.person(row.client)?.name.localizedCaseInsensitiveContains(query) == true
            }
            ForEach(Array(rows.prefix(limit))) { row in
                Toggle(isOn: Binding(get: { draft.audience.contains(row.id) }, set: { on in
                    store.editAnnouncement { if on { $0.audience.insert(row.id) } else { $0.audience.remove(row.id) } }
                    showPreview = false
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(snapshot.sales.person(row.client)?.name ?? row.client).font(.subheadline)
                        Text(row.accepted ? "Участие принято" : "Подключение не подтверждено")
                            .font(.caption).foregroundStyle(BusinessDesign.muted)
                    }
                }.frame(minHeight: BusinessDesign.Size.tap)
            }
            if rows.count > limit { Button("Показать ещё") { limit += 50 }.buttonStyle(BusinessActionStyle(primary: false)) }
            Button("Проверить черновик") { showPreview = true }.buttonStyle(BusinessActionStyle()).disabled(!draft.valid)
            if showPreview && draft.valid {
                BusinessInlineDivider()
                Text(draft.title).font(.headline)
                Text(draft.text).font(.body)
                Text("Предпросмотр · " + String(draft.audience.count) + " адресатов · не отправлено")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                Button("Подготовить задачу согласования") {
                    prepareTask("Согласовать официальное объявление группы")
                }.buttonStyle(BusinessActionStyle(primary: false)).disabled(!store.canWrite)
            }
            Button("Очистить черновик") { askReset = true }.buttonStyle(BusinessActionStyle(primary: false))
                .disabled(!store.canWrite)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
            .disabled(store.busy || store.pending || store.status != .ready)
    }
}
