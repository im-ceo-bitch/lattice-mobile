import SwiftUI

/// A nested agency overview; never an extra permanent product tab.
/// Only the selected organization's server projection is presented.
@MainActor
struct AgencyManagementView: View {
    typealias Sales = AgencySalesContract
    typealias Management = AgencyManagementContract
    @ObservedObject var store: AgencySalesStore
    let snapshot: Sales.Snapshot
    let openGroup: (String) -> Void
    let openTask: (String, String) -> Void
    let openBooking: (String) -> Void
    @State private var section = 0
    @State private var period = 0
    @State private var eventKind = ""
    @State private var archiveFilter = 0
    @State private var query = ""
    @State private var limit = 50
    @State private var retrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            Text("Обзор агентства").font(BusinessDesign.TypeStyle.hero).accessibilityAddTraits(.isHeader)
            if !store.isViewer {
                BusinessHeaderPills(labels: store.isManager ? ["Обзор", "Календарь", "История", "Финансы"] : ["Обзор", "Календарь", "История"], selected: section) {
                    section = $0; limit = 50; query = ""
                    store.clearMargin()
                }
            }
            if !store.fresh || store.needsResolution {
                Label("Требуется свежий снимок Kepler", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                Text("Новые показатели, архив и финансовые оценки появятся после обновления.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                Button("Обновить из Kepler", action: startReload)
                    .buttonStyle(BusinessActionStyle(isLoading: retrying)).disabled(store.busy || store.needsResolution || retrying)
            } else if store.managementEnabled {
                switch section {
                case 1 where !store.isViewer: calendar
                case 2 where !store.isViewer: archive
                case 3 where store.isManager: finance
                default: overview
                }
            }
        }
        .privacySensitive()
        .task {
            if !store.isViewer, store.visibleSchedule == nil, store.fresh { await store.loadManagementSchedule() }
        }
        .onDisappear { store.clearManagementReads() }
    }

    private func startReload() {
        guard !store.busy, !retrying else { return }
        retrying = true
        Task { defer { retrying = false }; await reload() }
    }
    private func reload() async {
        await store.refresh()
        if !store.isViewer { await store.loadManagementSchedule() }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
    }
    private func hint(_ title: String) -> some View {
        Text(title).font(.footnote).foregroundStyle(BusinessDesign.muted).fixedSize(horizontal: false, vertical: true)
    }
    private func metric(_ label: String, _ number: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(number)).font(.title2.weight(.bold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                metric("Группы в реестре", snapshot.overview.groups)
                metric("Клиенты", snapshot.overview.clients)
                metric("Активные брони", snapshot.overview.activeBookings)
                metric("Резерв / занято", snapshot.overview.occupied)
                metric("Открытые задачи", snapshot.overview.openTasks)
                metric("Требования к документам", snapshot.overview.pendingDocuments)
                if !store.isViewer {
                    metric("Группы с активными бронями", Set(snapshot.bookings.filter { $0.status.occupies }.map(\.group)).count)
                    metric("Свободные места до закрытия продаж", snapshot.groups.filter { $0.cutoff > snapshot.asOf }.reduce(0) { $0 + $1.free })
                }
            }
            if let next = snapshot.overview.nextDeparture {
                heading("Ближайший выезд")
                if let group = snapshot.group(next.id) {
                    Button { openGroup(group.id) } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            BusinessOperatorRow(title: group.name, subtitle: group.code + " · " + AgencySalesPresentation.moment(group.start), symbol: "airplane.departure")
                            AgencySeatsCard(group: group, breakdown: snapshot.seats(group), compact: true)
                            let active = snapshot.bookings.filter { $0.group == group.id && $0.status.occupies }
                            let readyCount: Int = active.filter { $0.documentsReady }.count
                            let documentsSummary: String = "Документы готовы: \(readyCount) / \(active.count) броней"
                            Text(verbatim: documentsSummary)
                                .font(.caption).foregroundStyle(BusinessDesign.muted)
                        }.padding(BusinessDesign.Size.controlInset).businessCard()
                    }.buttonStyle(.plain)
                } else {
                    Text(AgencySalesPresentation.moment(next.at)).font(.headline).padding(BusinessDesign.Size.controlInset).businessCard()
                }
            } else { hint("В реестре нет следующего запланированного выезда.") }
            if !store.isViewer {
                heading("Требует внимания")
                let overdue = Management.outcomes(in: snapshot).filter(\.needsCompletionReview)
                ForEach(overdue.prefix(10)) { item in
                    Button { openGroup(item.id) } label: {
                        BusinessOperatorRow(title: item.group.name, subtitle: "Дата окончания прошла · активных броней " + String(item.active.count), symbol: "exclamationmark.circle")
                            .padding(BusinessDesign.Size.controlInset).businessCard()
                    }.buttonStyle(.plain)
                }
                if overdue.count > 10 {
                    Button("Открыть все в истории") { section = 2; archiveFilter = 1; limit = 50 }
                        .buttonStyle(BusinessActionStyle(primary: false))
                }
                if let schedule = store.visibleSchedule {
                    let tasks = schedule.tasks.filter { !$0.done }.sorted { $0.due == $1.due ? $0.id < $1.id : $0.due < $1.due }
                    if tasks.isEmpty && overdue.isEmpty { hint("В этом снимке нет открытых задач или выездов с прошедшей датой окончания и активными бронями.") }
                    ForEach(tasks.prefix(12)) { task in
                        taskRow(task)
                    }
                    if tasks.count > 12 {
                        Button("Все задачи в календаре") { section = 1; eventKind = "task"; period = 2; limit = 50 }
                            .buttonStyle(BusinessActionStyle(primary: false))
                    }
                } else { scheduleUnavailable }
                hint("Не все исключения поставщиков, связи и доставки входят в текущий контракт Kepler.")
            }
        }
    }

    private var scheduleUnavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            hint(store.managementNotice ?? "Снимок календаря и задач ещё не подтверждён.")
            Button("Обновить и получить календарь", action: startReload)
                .buttonStyle(BusinessActionStyle(primary: false, isLoading: retrying))
                .disabled(!store.fresh || store.busy || retrying)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private func taskRow(_ task: AgencyGroupContract.GroupTask) -> some View {
        Button { openTask(task.group, task.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                BusinessOperatorRow(title: task.title, subtitle: snapshot.group(task.group)?.name ?? "", symbol: "checklist")
                Text((task.due < snapshot.asOf ? "Срок истёк · " : "Срок · ") + AgencySalesPresentation.moment(task.due))
                    .font(.caption).foregroundStyle(BusinessDesign.muted)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }.buttonStyle(.plain).disabled(!store.canWrite)
    }

    @ViewBuilder private var calendar: some View {
        heading("Календарь")
        hint("Время устройства: " + TimeZone.current.identifier + ". Kepler отдаёт даты в UTC; часовые пояса рейсов и проживания пока не подтверждены.")
        if let schedule = store.visibleSchedule {
            BusinessHeaderPills(labels: ["Предстоящие", "Прошедшие", "Все"], selected: period) { period = $0; limit = 50 }
            Picker("Тип события", selection: $eventKind) {
                Text("Все события").tag("")
                ForEach(Management.Event.Kind.allCases, id: \.rawValue) { kind in Text(kind.title).tag(kind.rawValue) }
            }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading).businessInputSurface()
                .onChange(of: eventKind) { _, _ in limit = 50 }
            let rows = schedule.events.filter { e in
                (eventKind.isEmpty || e.type.rawValue == eventKind) &&
                (period == 2 || (period == 0 ? e.at >= snapshot.asOf : e.at < snapshot.asOf))
            }
            let ordered = period == 1 ? Array(rows.reversed()) : rows
            if ordered.isEmpty { ContentUnavailableView("Нет событий по фильтру", systemImage: "calendar") }
            ForEach(ordered.prefix(limit)) { e in
                if e.type == .task, let task = schedule.task(e.target) { taskRow(task) }
                else if let group = schedule.group(for: e), let item = snapshot.group(group) {
                    Button { openGroup(group) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            BusinessOperatorRow(title: e.type.title, subtitle: item.name + " · " + item.code, symbol: e.type.symbol)
                            Text(AgencySalesPresentation.moment(e.at)).font(.caption).foregroundStyle(BusinessDesign.muted)
                        }.padding(BusinessDesign.Size.controlInset).businessCard()
                    }.buttonStyle(.plain)
                }
            }
            more(ordered.count)
            hint("Показаны календарные даты выезда и открытые задачи, не расписание фактических перелётов, трансферов или платежей.")
        } else { scheduleUnavailable }
    }

    @ViewBuilder private var archive: some View {
        heading("История поездок")
        BusinessHeaderPills(labels: ["Завершённые", "На сверке", "Все выезды"], selected: archiveFilter) {
            archiveFilter = $0; limit = 50
        }
        TextField("Найти выезд", text: $query).businessInputSurface().onChange(of: query) { _, _ in limit = 50 }
        let all = Management.outcomes(in: snapshot)
        let rows = all.filter {
            (archiveFilter == 2 || (archiveFilter == 0 ? $0.isHistorical : $0.needsCompletionReview)) &&
            (query.isEmpty || ($0.group.name + " " + $0.group.code).localizedCaseInsensitiveContains(query))
        }
        if rows.isEmpty { ContentUnavailableView("Нет выездов по фильтру", systemImage: "archivebox") }
        ForEach(rows.prefix(limit)) { item in
            Button { openGroup(item.id) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    BusinessOperatorRow(title: item.group.name,
                        subtitle: AgencySalesPresentation.day(item.group.start) + " — " + AgencySalesPresentation.day(item.group.end),
                        symbol: item.isHistorical ? "archivebox" : "calendar")
                    LabeledContent("Статус по броням", value: item.isHistorical ? "Есть завершённые, нет активных" :
                                   item.needsCompletionReview ? "Требуется сверка" : item.unresolved ? "Есть активные" : !item.completed.isEmpty ? "Проверить дату окончания" : "Нет активных / завершённых")
                    LabeledContent("Завершённые записи", value: String(item.completed.count))
                    LabeledContent("Участия в завершённых бронях", value: String(item.completedParticipants))
                    LabeledContent("Активные брони", value: String(item.active.count))
                    LabeledContent("Отменены / истекли", value: String(item.cancelledOrExpired.count))
                    if store.isManager { hint("Финансовое закрытие: нет данных Payments") }
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
        more(rows.count)
        hint("История не удаляет записи. Это проекция статусов броней, не факт физического присутствия и не закрытие группы в Payments. Повтор тура — в разделе «Туры и выезды».")
    }

    @ViewBuilder private var finance: some View {
        heading("Финансовое состояние")
        VStack(alignment: .leading, spacing: 12) {
            Label("Данные расчётов не подключены", systemImage: "lock.shield").font(.headline)
            ForEach(["Поступления", "Остатки к оплате", "Прямые расходы", "Возвраты и обязательства", "Признанная выручка", "Валовая прибыль и маржа", "Финансовое закрытие"], id: \.self) { label in
                LabeledContent(label, value: "Нет данных")
            }
            hint("Не ноль. Фактические деньги и закрытие подтверждает отдельный Payments / Kepler, не Business.")
        }.padding(BusinessDesign.Size.controlInset).businessCard()
        heading("Зафиксированные цены броней")
        TextField("Найти выезд или ID брони", text: $query).businessInputSurface().onChange(of: query) { _, _ in limit = 50 }
        let rows = snapshot.bookings.filter {
            query.isEmpty || ($0.snapshot.name + " " + $0.snapshot.code + " " + $0.id).localizedCaseInsensitiveContains(query)
        }.sorted { $0.created == $1.created ? $0.id < $1.id : $0.created > $1.created }
        if rows.isEmpty { ContentUnavailableView("Нет записей", systemImage: "doc.text") }
        ForEach(rows.prefix(limit)) { booking in
            Button { openBooking(booking.id) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    BusinessOperatorRow(title: booking.snapshot.name, subtitle: booking.status.title + " · " + booking.id, symbol: "ticket")
                    LabeledContent("Цена по условиям", value: booking.snapshot.price.map { AgencySalesPresentation.money($0.total) } ?? "Нет тарифа")
                    hint("Не полученная выручка. Оценку по тарифу можно открыть через сохранённое предложение.")
                }.padding(BusinessDesign.Size.controlInset).businessCard()
            }.buttonStyle(.plain)
        }
        more(rows.count)
    }
    @ViewBuilder private func more(_ count: Int) -> some View {
        if count > limit {
            Button("Показать ещё · " + String(count - limit)) { limit = min(count, limit + 50) }
                .buttonStyle(BusinessActionStyle(primary: false))
        }
    }
}

/// Owner/admin only, opt-in read per offer. Never rendered as realized profit
/// nor used to mark a booking paid or post a financial transaction.
@MainActor
struct AgencyMarginCard: View {
    @ObservedObject var store: AgencySalesStore
    let offer: AgencySalesContract.Offer
    @State private var showComponents = false
    @State private var fetching = false
    var body: some View {
        if store.managementEnabled && store.isManager {
            VStack(alignment: .leading, spacing: 10) {
                Text("Расчёт тарифа").font(BusinessDesign.TypeStyle.section)
                Text("Внутренний прогноз по этому предложению. Не отчёт о фактических расходах или доходах.").font(.footnote).foregroundStyle(BusinessDesign.muted)
                if let reply = store.visibleMargin(for: offer) {
                    let data = reply.data
                    LabeledContent("Цена предложения", value: AgencySalesPresentation.money(offer.price.total))
                    LabeledContent("Расчётные затраты", value: AgencySalesPresentation.money(data.supplier))
                    LabeledContent("Расчётная комиссия оплаты", value: AgencySalesPresentation.money(offer.price.payment2))
                    LabeledContent("Оценочная маржа тарифа", value: AgencySalesPresentation.money(data.estimatedMargin))
                    DisclosureGroup("Компоненты расчёта", isExpanded: $showComponents) {
                        ForEach(data.components) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(AgencySalesPresentation.service(line.code)).font(.subheadline.weight(.medium))
                                LabeledContent("Стоимость", value: AgencySalesPresentation.money(line.cost))
                                LabeledContent("Розничная цена", value: AgencySalesPresentation.money(line.retail))
                                LabeledContent("Разница по тарифу", value: AgencySalesPresentation.money(line.margin))
                            }.padding(.vertical, 6)
                        }
                    }
                    Text("Снимок Kepler · " + AgencySalesPresentation.moment(reply.asOf))
                        .font(.caption).foregroundStyle(BusinessDesign.muted)
                } else {
                    if let notice = store.managementNotice { Text(notice).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                    Button("Получить расчёт из Kepler") {
                        fetching = true
                        Task { defer { fetching = false }; await store.loadManagementMargin(offer) }
                    }.buttonStyle(BusinessActionStyle(primary: false, isLoading: fetching))
                        .disabled(!store.fresh || store.busy || store.needsResolution || fetching)
                }
            }.padding(BusinessDesign.Size.controlInset).businessCard().privacySensitive()
                .onDisappear { store.clearMargin() }
        }
    }
}
