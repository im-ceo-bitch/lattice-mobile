import SwiftUI

/// Finance stays inside the authenticated agency navigation stack. Local sections
/// share a single revision of the journal and never request individual bookings.
@MainActor
struct AgencyFinanceView: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let valid: () -> Bool
    let saleID: String?
    let groupID: String?
    let fromClose: Bool
    let onMutation: () -> Void
    private let tabVisible: Bool
    private let onDetailChange: ((Bool) -> Void)?

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, valid: @escaping () -> Bool,
         saleID: String? = nil, groupID: String? = nil, startsInSettings: Bool = false, fromClose: Bool = false,
         tabVisible: Bool = true, onDetailChange: ((Bool) -> Void)? = nil,
         onMutation: @escaping () -> Void = {}) {
        self.client = client
        self.org = org
        self.valid = valid
        self.saleID = saleID
        self.groupID = groupID
        self.fromClose = fromClose
        self.tabVisible = tabVisible
        self.onDetailChange = onDetailChange
        self.onMutation = onMutation
        _section = State(initialValue: startsInSettings ? Section.settings : Section.overview)
    }

    @Environment(\.scenePhase) private var phase
    @Environment(\.agencyBrand) private var brand
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var data: AgencyFinance?
    @State private var firstPage: AgencyFinance?
    @State private var section: Section
    @State private var period = 0
    @State private var page = 0
    @State private var query = ""
    @State private var onlyDue = false
    @State private var draft: FinanceDraft?
    // Keep just the operation ID in this signed-in view if the sheet is interrupted.
    @State private var pendingID: String?
    @State private var selectedSale: String?
    @State private var collectionOpen = false
    @State private var payablesOpen = false
    @State private var refreshing = false
    @State private var needsRefresh = true
    @State private var error: String?
    @State private var notice: String?
    @State private var generation = UUID()
    @State private var visible = false
    @State private var dirtyAfterSheet = false
    @StateObject private var cadence = AgencyPollingCadence(interval: 15)

    private enum Section: String {
        case overview = "Обзор", cash = "Касса", groups = "Выезды", sales = "Брони", pending = "Заявки"
        case history = "Журнал", settings = "Настройки"
    }

    private var historyOnly: Bool {
        (firstPage ?? data)?.closed(group: groupID, sale: saleID) == true
    }
    private var title: String {
        if saleID != nil { return historyOnly ? "История брони" : "Оплата брони" }
        if groupID != nil { return "Финансы выезда" }
        return data?.owner == true && !fromClose ? "Финансы" : "Касса"
    }
    private var sections: [Section] {
        if saleID != nil { return [.overview, .history] }
        if groupID != nil { return historyOnly ? [.overview, .sales, .history] : [.overview, .sales, .pending, .history] }
        if data?.owner == true && !fromClose { return [.overview, .cash, .pending, .groups, .sales, .history, .settings] }
        return [.cash, .pending, .sales, .history]
    }
    private var current: Section { sections.contains(section) ? section : sections[0] }
    private var hasAccess: Bool { valid() && org.showsFinance && !org.isPendingOwner }
    private var active: Bool { hasAccess && phase == .active && visible && tabVisible }
    private var watchesQueue: Bool { !historyOnly && (saleID != nil || current == .pending || current == .cash) }

    private var ledger: some View {
        ScrollView {
            if data != nil {
                BusinessHeaderPills(labels: sections.map(\.rawValue), selected: sections.firstIndex(of: current) ?? 0) { index in
                    guard sections.indices.contains(index) else { return }
                    select(sections[index])
                }.disabled(refreshing)
            }
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    Button("Обновить") { Task { await load(0) } }
                        .buttonStyle(BusinessActionStyle(primary: false)).disabled(refreshing)
                }
                if let notice { Label(notice, systemImage: "checkmark.circle").font(.subheadline) }
                if let data {
                    if let pendingID, draft == nil {
                        interrupted(pendingID)
                    }
                    content(data).disabled(pendingID != nil && draft == nil && current != .history)
                    Text("Учёт в USD · " + org.name + " · " + timestamp(data.now))
                        .font(.caption).foregroundStyle(.secondary)
                } else if error == nil {
                    ProgressView("Загружаем реестр").frame(maxWidth: .infinity).padding(.top, 44)
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveDetailWidth()
        }
        .id(current.rawValue + String(page))
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load(page) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if current == .groups || current == .sales {
                ledger.searchable(text: $query, prompt: current == .groups ? "Выезд или номер" : "Название или номер на странице")
            } else {
                ledger
            }
        }
        .background(BusinessDesign.background)
        .navigationTitle(title).navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .toolbar(onDetailChange != nil && selectedSale == nil ? .visible : .hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load(0) } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Обновить реестр").disabled(refreshing)
            }
        }
        .navigationDestination(item: $selectedSale) { id in
            nextScreen(sale: id)
        }
        .onChange(of: selectedSale) { _, id in onDetailChange?(id != nil) }
        .navigationDestination(isPresented: $payablesOpen) {
            PayablesView(client: client, org: org, departureID: groupID, valid: { valid() && payablesOpen }) {
                needsRefresh = true
                onMutation()
            }
        }
        .navigationDestination(isPresented: $collectionOpen) {
            if let saleID {
                PayCollectionView(client: client, org: org, saleID: saleID, valid: { valid() && collectionOpen }) {
                    needsRefresh = true
                    onMutation()
                }
            }
        }
        .sheet(item: $draft, onDismiss: {
            if dirtyAfterSheet {
                dirtyAfterSheet = false
                Task { await load(0) }
            }
        }) { item in
            if let data {
                AgencyFinanceOperation(client: client, org: org, snapshot: data, draft: item, valid: valid, pendingID: $pendingID) { message in
                    notice = message
                    if message == nil { self.data = nil; firstPage = nil }
                    needsRefresh = true
                    dirtyAfterSheet = true
                    onMutation()
                    draft = nil
                }.agencyBrand(brand)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; invalidateRead() }
        .task(id: active) { await monitor() }
        .onChange(of: phase) { _, next in
            if next == .background { purge() }
        }
        .onChange(of: tabVisible) { _, shown in
            if !shown { invalidateRead() }
        }
        .onChange(of: hasAccess) { _, current in
            if !current && phase == .active { purge() }
        }
        .privacySensitive()
        .allowsHitTesting(active)
        .accessibilityHidden(!active)
        .overlay {
            if phase != .active { BusinessDesign.background.ignoresSafeArea() }
            else if !hasAccess {
                ContentUnavailableView("Нет доступа", systemImage: "lock",
                    description: Text("Вернитесь в рабочее пространство и проверьте свой сеанс."))
                    .background(BusinessDesign.background)
            }
        }
    }

    private func interrupted(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Проверьте операцию в журнале", systemImage: "exclamationmark.circle").font(.headline)
            Text("Связь прервалась. Сверьте номер и остаток перед новой операцией. Повторно вводить деньги до проверки нельзя.")
            Text(id).font(.caption.monospaced()).textSelection(.enabled)
            if current != .history {
                Button("Открыть журнал") { select(.history) }
            } else {
                Button("Я сверил журнал и остаток") { pendingID = nil }
                    .disabled(needsRefresh || refreshing)
            }
        }
    }

    @ViewBuilder private func content(_ state: AgencyFinance) -> some View {
        switch current {
        case .overview:
            if let saleID { focusedSale(saleID, state) }
            else if let groupID { focusedGroup(groupID, state) }
            else if let totals = state.totals, state.owner { overview(totals, state) }
        case .cash: cash(state)
        case .groups: groups(state)
        case .sales: sales(state)
        case .pending: pending(state)
        case .history: history(state)
        case .settings: if state.owner { settings(state) }
        }
    }

    private func timestamp(_ seconds: Int) -> String {
        Date(timeIntervalSince1970: Double(seconds)).formatted(date: .abbreviated, time: .shortened)
    }

    private func hero(_ label: String, _ value: Int, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.subheadline.weight(.medium))
            Text(ActiveSale.money(value)).font(BusinessDesign.TypeStyle.hero)
                .monospacedDigit().minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(BusinessDesign.onPrimaryControl)
        .padding(BusinessDesign.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BusinessDesign.primaryControl, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.card))
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
    }
    private func metric(_ label: String, _ cents: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(ActiveSale.money(cents)).font(.headline).monospacedDigit().minimumScaleFactor(0.75)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.compact))
        .accessibilityElement(children: .combine)
    }
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 250 : 142), spacing: 10, alignment: .top)]
    }

    private func operation(_ intent: FinanceDraft, _ symbol: String, subtitle: String? = nil) -> some View {
        Button { draft = intent } label: {
            BusinessOperatorRow(title: intent.action.title, subtitle: subtitle, symbol: symbol)
        }.buttonStyle(.plain).disabled(refreshing || needsRefresh)
    }

    private func select(_ next: Section) {
        guard next != current else { return }
        // Sales, pending items and the journal have independent page lengths.
        // Switching sections restores the already loaded first page with no new request.
        if let firstPage {
            data = firstPage
            self.firstPage = nil
            page = 0
        }
        section = next
        query = ""
        onlyDue = false
        notice = nil
    }

    private func jump(_ destination: Section, _ label: String, _ symbol: String, subtitle: String? = nil) -> some View {
        Button { select(destination) } label: {
            BusinessOperatorRow(title: label, subtitle: subtitle, symbol: symbol)
        }.buttonStyle(.plain)
    }

    private var payablesLink: some View {
        Button { payablesOpen = true } label: {
            BusinessOperatorRow(title: "Расчёты с поставщиками", subtitle: "Заказы, счета и авансы",
                                symbol: "doc.text", symbolColor: brand.tint)
        }.buttonStyle(.plain).disabled(needsRefresh || refreshing || pendingID != nil)
    }

    // This projection belongs to the signed-in person, not the whole team.
    // Keep it read-only, distinct from the ledger and outside closing flows.
    @ViewBuilder private func sandboxBreakdown(_ state: AgencyFinance) -> some View {
        if !fromClose, saleID == nil, groupID == nil, let summary = state.sandbox, summary.bookings > 0 {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                    LabeledContent("Бронирования", value: String(summary.bookings))
                    LabeledContent("Закрыто", value: String(summary.closed))
                    LabeledContent("Сумма броней", value: ActiveSale.money(summary.totalMinor))
                    BusinessInlineDivider()
                    Text("Оплата клиентов").font(.subheadline.weight(.semibold))
                    LabeledContent("Наличными", value: ActiveSale.money(summary.cashMinor))
                    LabeledContent("Онлайн", value: ActiveSale.money(summary.onlineMinor))
                    LabeledContent("К получению", value: ActiveSale.money(summary.dueMinor))
                    BusinessInlineDivider()
                    Text("Расчёты с поставщиками").font(.subheadline.weight(.semibold))
                    LabeledContent("Напрямую", value: ActiveSale.money(summary.directMinor))
                    LabeledContent("Через iumrah", value: ActiveSale.money(summary.platformMinor))
                    LabeledContent("Комиссия", value: ActiveSale.money(summary.feeMinor))
                    Text("Эти суммы учитываются отдельно от кассы и смены.")
                        .font(.footnote).foregroundStyle(BusinessDesign.muted)
                }
                .monospacedDigit().padding(.top, BusinessDesign.Space.sm)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Мои примеры выездов").font(.headline)
                    Text("Получено " + ActiveSale.money(summary.totalMinor - summary.dueMinor))
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            .padding(BusinessDesign.Size.controlInset).businessCard()
        }
    }

    @ViewBuilder private func overview(_ totals: AgencyFinance.Totals, _ state: AgencyFinance) -> some View {
        hero("Остаток по учёту", totals.cashMinor + totals.bankMinor,
             detail: "Наличные " + ActiveSale.money(totals.cashMinor) + " · На счёте " + ActiveSale.money(totals.bankMinor))
        sandboxBreakdown(state)
        if totals.openingMinor > 0 {
            LabeledContent("Остаток на начало учёта", value: ActiveSale.money(totals.openingMinor))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if !state.pending.isEmpty {
            jump(.pending, "Открытые заявки", "tray.full", subtitle: "Платежи, передачи и счета поставщиков")
        }
        LazyVGrid(columns: columns, spacing: 10) {
            metric("Продажи", totals.salesMinor)
            metric("Поступления", totals.receivedMinor)
            metric("К получению", totals.dueMinor)
            metric("Поставщикам", totals.payableMinor)
            metric("Возвраты", totals.refundedMinor)
            metric("Расходы", totals.expenseMinor)
        }
        payablesLink
        if state.pockets != nil { treasury(totals, state) }
        heading("Поступления за период")
        Picker("Период", selection: $period) {
            Text("24 часа").tag(0)
            Text("7 дней").tag(1)
            Text("30 дней").tag(2)
        }.pickerStyle(.segmented)
        Text(ActiveSale.money([totals.dayMinor, totals.weekMinor, totals.monthMinor][period]))
            .font(.title2.bold()).monospacedDigit()
        Text("До вычета возвратов. Платежи iumrah Pay учитываются после сверки.")
            .font(.footnote).foregroundStyle(.secondary)
        if let days = state.recentDays, !days.isEmpty { dayBreakdown(days) }
        BusinessInlineDivider()
        jump(.groups, "Оплата выездов", "person.3", subtitle: "Полностью оплачено · \(totals.paidGroups)\nЧастично · \(totals.partialGroups)  ·  Без оплаты · \(totals.unpaidGroups)")
        jump(.sales, "Принять оплату по брони", "banknote")
        operation(FinanceDraft(.invoice), "doc.badge.plus")
        operation(FinanceDraft(.expense), "arrow.up.right.circle")
    }

    private func dayBreakdown(_ days: [AgencyFinance.Day]) -> some View {
        DisclosureGroup("По дням за последние 30 дней") {
            VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                Text("Календарные дни по UTC. Дни без операций скрыты.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(days, id: \.day) { row in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(AgencyFinance.day(row.day)).font(.headline)
                        LabeledContent("Поступления", value: ActiveSale.money(row.receivedMinor))
                        LabeledContent("Возвраты", value: ActiveSale.money(row.refundedMinor))
                        LabeledContent("Расходы", value: ActiveSale.money(row.expenseMinor))
                        if let returns = row.supplierRefundMinor, returns > 0 {
                            LabeledContent("От поставщиков", value: ActiveSale.money(returns))
                        }
                        let net = row.receivedMinor - row.refundedMinor - row.expenseMinor + (row.supplierRefundMinor ?? 0)
                        LabeledContent("После расходов и возвратов", value: ActiveSale.money(net)).font(.headline)
                    }.font(.subheadline).monospacedDigit()
                    BusinessInlineDivider()
                }
            }.padding(.top, 10)
        }
    }

    @ViewBuilder private func treasury(_ totals: AgencyFinance.Totals, _ state: AgencyFinance) -> some View {
        let held = state.accounts.reduce(0) { $0 + $1.pendingMinor }
        let bank = state.checks?.first { $0.account == "bank" }
        let verified = bank?.changed != nil && bank?.balanced == true && bank?.dirty == false
        let detail = verified ? "Остаток сверен с выпиской" : "Проверьте остаток по выписке"
        jump(.cash, "На счёте · " + ActiveSale.money(totals.bankMinor), "building.columns", subtitle: detail)
        if held > 0 {
            LabeledContent("Наличные в передаче", value: ActiveSale.money(held)).font(.subheadline)
        }
        if totals.bankGap > 0 {
            Text("Если оплатить все открытые счета поставщиков через банк, по учёту не хватает " +
                 ActiveSale.money(totals.bankGap) + ". Расчёт в USD без обмена валют.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        let differences = state.checks?.filter { $0.changed != nil && !$0.balanced }.count ?? 0
        if differences > 0 {
            jump(.cash, "Есть расхождения · \(differences)", "exclamationmark.circle",
                 subtitle: "Посмотреть последние сверки")
        }
    }

    @ViewBuilder private func balances(_ account: String, _ state: AgencyFinance) -> some View {
        let rows = state.balances(for: account)
        if rows.contains(where: { $0.currency != "USD" }) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.currency) { row in
                    if row.amountMinor > 0 {
                        LabeledContent(FinanceAmount.display(row.amountMinor, in: row.currency),
                                       value: ActiveSale.money(row.bookMinor))
                        if row.pendingMinor > 0 {
                            Text("В передаче · " + FinanceAmount.display(row.pendingMinor, in: row.currency))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }.font(.subheadline).monospacedDigit()
        }
    }

    private func differences(_ rows: [AgencyFinance.Discrepancy]) -> some View {
        ForEach(rows, id: \.currency) { row in
            let difference = row.actualMinor - row.expectedMinor
            LabeledContent("По учёту", value: FinanceAmount.display(row.expectedMinor, in: row.currency))
            LabeledContent("Фактически", value: FinanceAmount.display(row.actualMinor, in: row.currency))
            LabeledContent("Разница", value: FinanceAmount.display(difference, in: row.currency))
                .font(.subheadline.weight(.semibold))
        }
    }

    @ViewBuilder private func reconciliation(_ account: String, _ state: AgencyFinance) -> some View {
        if let check = state.checks?.first(where: { $0.account == account }), let changed = check.changed {
            VStack(alignment: .leading, spacing: 6) {
                Label((check.balanced ? "Сверено" : "Есть расхождения") + " · " + timestamp(changed),
                      systemImage: check.balanced ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.subheadline.weight(.medium))
                differences(check.discrepancies)
                if !check.note.isEmpty { Text(check.note).foregroundStyle(.secondary) }
                if check.dirty {
                    Text("После сверки были операции. Проверьте новый остаток.").foregroundStyle(.secondary)
                }
            }.font(.footnote).monospacedDigit()
        } else if state.checks != nil {
            Text("Сверки ещё не было").font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func bank(_ account: AgencyFinance.Account, _ state: AgencyFinance) -> some View {
        BusinessInlineDivider()
        heading("Счёт компании")
        Text(ActiveSale.money(account.balanceMinor)).font(.title2.bold()).monospacedDigit()
        balances(account.id, state)
        reconciliation(account.id, state)
        if state.checks != nil {
            operation(FinanceDraft(.bankCheck), "checklist", subtitle: "По каждой валюте счёта")
        }
        opening(account, state)
    }

    @ViewBuilder private func opening(_ account: AgencyFinance.Account, _ state: AgencyFinance) -> some View {
        if account.canOpen && state.owner && [state.uid, "bank"].contains(account.id) {
            Button("Ввести начальный остаток") { draft = FinanceDraft(.opening, target: account.id) }
                .frame(minHeight: BusinessDesign.Size.tap).disabled(refreshing || needsRefresh)
        }
    }

    @ViewBuilder private func cash(_ state: AgencyFinance) -> some View {
        if let mine = state.personalCash {
            hero("Моя касса", mine.balanceMinor, detail: AgencyFinance.modeTitle(state.mode))
            sandboxBreakdown(state)
            balances(mine.id, state)
            opening(mine, state)
            if mine.pendingMinor > 0 {
                LabeledContent("В передаче", value: ActiveSale.money(mine.pendingMinor))
                LabeledContent("Доступно", value: ActiveSale.money(mine.available))
            }
            if state.servesQueue || !state.pending.isEmpty {
                jump(.pending, "Заявки", "tray", subtitle: state.pending.isEmpty ? "Новых заявок нет" : "Посмотреть ожидающие операции")
            }
            if state.canCollect || state.canRequest { jump(.sales, "Оплата по брони", "banknote") }
            if !state.recipients.isEmpty && mine.available > 0 {
                operation(FinanceDraft(.handover), "arrow.left.arrow.right")
            }
            if state.owner && mine.available > 0 { operation(FinanceDraft(.deposit), "building.columns") }
            BusinessInlineDivider()
            heading("Моя смена")
            Text(state.shift.since.map { "После сверки · " + timestamp($0) } ?? "С начала учёта")
                .font(.footnote).foregroundStyle(.secondary)
            LabeledContent("Начальный остаток", value: ActiveSale.money(state.shift.openingMinor))
            LabeledContent("Приход", value: ActiveSale.money(state.shift.incomingMinor))
            LabeledContent("Расход", value: ActiveSale.money(state.shift.outgoingMinor))
            LabeledContent("На конец смены по учёту", value: ActiveSale.money(state.shift.expectedMinor))
                .font(.headline)
            reconciliation(mine.id, state)
            operation(FinanceDraft(.count), "checklist", subtitle: "Пересчёт по валютам. Выезд останется открытым.")
        }
        if state.owner {
            if let account = state.accounts.first(where: { $0.id == "bank" }) {
                bank(account, state)
            }
            let team = state.accounts.filter { $0.id != state.uid && $0.id != "bank" }
            if !team.isEmpty {
                BusinessInlineDivider()
                heading("Кассы сотрудников")
            }
            ForEach(team) { account in
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(state.label(account.id), value: ActiveSale.money(account.balanceMinor))
                        .monospacedDigit()
                    balances(account.id, state)
                    reconciliation(account.id, state)
                    if account.pendingMinor > 0 {
                        Text("Ожидает передачи · " + ActiveSale.money(account.pendingMinor)).font(.footnote).foregroundStyle(.secondary)
                    }
                    if account.canRecover && account.available > 0 {
                        operation(FinanceDraft(.recoverCash, former: account), "person.crop.circle.badge.checkmark",
                                  subtitle: "Сотрудник больше не имеет доступа · " + ActiveSale.money(account.available))
                    }
                }
            }
        }
    }

    @ViewBuilder private func settings(_ state: AgencyFinance) -> some View {
        operation(FinanceDraft(.policy), "slider.horizontal.3", subtitle: AgencyFinance.modeTitle(state.mode))
        BusinessInlineDivider()
        heading("Кассиры компании")
        let team = state.members.filter { $0.id != state.uid }
        if team.isEmpty {
            Text("Пригласите сотрудника в разделе «Команда».").foregroundStyle(.secondary)
        }
        ForEach(team) { member in
            Button { draft = FinanceDraft(member.cashier ? .revoke : .grant, target: member.id) } label: {
                BusinessOperatorRow(title: member.label,
                                    subtitle: member.cashier ? "Кассир · Снять полномочия" : "Назначить кассиром",
                                    symbol: member.cashier ? "checkmark.circle.fill" : "person.crop.circle.badge.plus")
            }.buttonStyle(.plain).disabled(refreshing || needsRefresh)
        }
        Text("Полный список обязанностей каждого сотрудника доступен в разделе «Команда и полномочия».")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func matches(_ name: String, _ code: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || code.localizedCaseInsensitiveContains(query)
    }

    private func nextScreen(sale: String? = nil, group: String? = nil) -> AgencyFinanceView {
        AgencyFinanceView(client: client, org: org, valid: valid, saleID: sale, groupID: group, fromClose: fromClose,
                          onMutation: { needsRefresh = true; onMutation() })
    }

    @ViewBuilder private func groups(_ state: AgencyFinance) -> some View {
        Toggle("Только с задолженностью", isOn: $onlyDue)
        let rows = state.groups.filter { matches($0.title, $0.id) && (!onlyDue || $0.dueMinor > 0) }
        if rows.isEmpty { Text("Подходящих выездов с бронями нет.").foregroundStyle(.secondary) }
        ForEach(rows) { row in
            NavigationLink { nextScreen(group: row.id) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    BusinessOperatorRow(title: row.title, subtitle: AgencyFinance.day(row.startDay) + " · \(row.party) чел.", symbol: "person.3")
                    ProgressView(value: Double(row.paidCount), total: Double(max(1, row.count))).tint(brand.tint)
                    Text("Оплачено броней · \(row.paidCount) из \(row.count)").font(.subheadline)
                    if row.phase == "closed" {
                        Label("Расчёты закрыты", systemImage: "lock").font(.headline)
                    } else {
                        Text("К получению · " + ActiveSale.money(row.dueMinor)).font(.headline)
                    }
                }.padding(.bottom, 10).contentShape(Rectangle())
            }.buttonStyle(.plain)
            BusinessInlineDivider()
        }
    }

    private var closedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Расчёты закрыты", systemImage: "lock").font(.headline)
            Text("Доступна история операций. Возобновить расчёты может владелец в разделе «Проведение выезда».")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func focusedGroup(_ id: String, _ state: AgencyFinance) -> some View {
        let group = state.groups.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame })
        if let row = group {
            Text(row.title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            Text(AgencyFinance.day(row.startDay) + " · \(row.party) чел.").font(.subheadline).foregroundStyle(BusinessDesign.muted)
            hero("К получению", row.dueMinor, detail: "Оплачено броней · \(row.paidCount) из \(row.count)")
            LazyVGrid(columns: columns, spacing: 10) {
                metric("Продажи", row.totalMinor)
                metric("За вычетом возвратов", row.paidMinor)
                metric("Расходы", row.expenseMinor)
                metric("После расходов", row.paidMinor - row.expenseMinor)
            }
            if historyOnly { closedNotice }
            if state.owner && (row.manual == true || row.hybrid == true || row.iumrah == true) && !fromClose {
                NavigationLink {
                    DepartureCloseView(client: client, org: org, id: id, fromFinance: true, onMutation: {
                        needsRefresh = true
                        onMutation()
                    }, valid: valid)
                } label: {
                    BusinessOperatorRow(title: historyOnly ? "Проведение выезда" : "Сверка и закрытие выезда",
                                        subtitle: historyOnly ? "Посмотреть итог или возобновить расчёты" :
                                            "Проверить маршрут, долги и подтверждения", symbol: "checklist")
                }.buttonStyle(.plain)
            }
        } else if state.sales.isEmpty {
            ContentUnavailableView("Нет доступных броней", systemImage: "ticket",
                                   description: Text("Резервы появятся после оформления продаж."))
        }
        if state.owner { payablesLink }
        jump(.sales, "Брони выезда", "ticket")
        if historyOnly { jump(.history, "Журнал операций", "clock") }
        else { jump(.pending, "Открытые заявки", "tray") }
        if state.owner && !historyOnly && (group != nil || fromClose) {
            if fromClose {
                // Shift, bank and handover events have no departure ID. Use their full journal
                // for confirmation after an interrupted write and avoid reopening the close screen.
                NavigationLink {
                    AgencyFinanceView(client: client, org: org, valid: valid, fromClose: true,
                                      onMutation: { needsRefresh = true; onMutation() })
                } label: {
                    BusinessOperatorRow(title: "Сверить кассу и счёт",
                                        subtitle: "Остатки по всей компании", symbol: "building.columns")
                }.buttonStyle(.plain)
            }
            operation(FinanceDraft(.invoice, group: id), "doc.badge.plus")
            operation(FinanceDraft(.expense, group: id), "arrow.up.right.circle")
        }
    }

    @ViewBuilder private func sales(_ state: AgencyFinance) -> some View {
        Toggle("Только с задолженностью", isOn: $onlyDue)
        let rows = state.sales.filter { matches($0.title, $0.id) && (!onlyDue || $0.dueMinor > 0) }
        if rows.isEmpty { Text("На этой странице нет подходящих броней.").foregroundStyle(.secondary) }
        ForEach(rows) { sale in
            Button { selectedSale = sale.id } label: {
                BusinessOperatorRow(title: sale.title + " · " + code(sale.id),
                    subtitle: AgencyFinance.day(sale.startDay) + " · \(sale.party) чел.\n" + saleStatus(sale),
                    symbol: sale.phase == "closed" ? "lock" : (sale.dueMinor == 0 ? "checkmark.circle" : "ticket"))
            }.buttonStyle(.plain)
            BusinessInlineDivider()
        }
        pager(state.moreSales)
    }

    private func saleStatus(_ sale: AgencyFinance.Sale) -> String {
        if sale.phase == "closed" { return "Расчёты закрыты" }
        if let amount = sale.requestedMinor { return "Запрос в кассу · " + ActiveSale.money(amount) }
        if sale.totalMinor == 0 { return "Оплата не требуется" }
        if sale.dueMinor == 0 { return "Оплачено полностью" }
        return (sale.paidMinor == 0 ? "Не оплачено · " : "Осталось · ") + ActiveSale.money(sale.dueMinor)
    }
    private func code(_ id: String) -> String { String(id.suffix(8)).uppercased() }

    @ViewBuilder private func focusedSale(_ id: String, _ state: AgencyFinance) -> some View {
        if let sale = state.sales.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) {
            Text(sale.title).font(BusinessDesign.TypeStyle.section).accessibilityAddTraits(.isHeader)
            Text("Бронь " + code(id) + " · \(sale.party) чел. · " + AgencyFinance.day(sale.startDay))
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            hero("К получению", sale.dueMinor, detail: saleStatus(sale))
            LabeledContent("К оплате по брони", value: ActiveSale.money(sale.totalMinor))
            LabeledContent("Получено за вычетом возвратов", value: ActiveSale.money(sale.paidMinor))
            if !org.isPendingOwner && org.showsFinance {
                Button { collectionOpen = true } label: {
                    BusinessOperatorRow(title: "iumrah Pay", subtitle: historyOnly ? "История онлайн-платежей" : "Платёжная ссылка, QR и статус зачисления", symbol: "qrcode")
                }.buttonStyle(.plain).disabled(refreshing || needsRefresh)
            }
            if historyOnly {
                closedNotice
                jump(.history, "Журнал операций", "clock")
            } else if sale.requestID != nil {
                if org.canCollect && state.servesQueue {
                    operation(FinanceDraft(.collect, sale: sale), "banknote", subtitle: "По заявке")
                }
                if state.canRequest && (state.owner || state.pending.contains(where: { $0.id == sale.requestID && $0.actor == state.uid })) {
                    operation(FinanceDraft(.cancel, sale: sale), "xmark.circle")
                }
            } else {
                if sale.dueMinor > 0 {
                    if state.owner || (org.canSell && state.canCollect && sale.actor == state.uid && ["managers", "hybrid"].contains(state.mode)) {
                        operation(FinanceDraft(.collect, sale: sale), "banknote",
                                  subtitle: state.owner && state.pockets != nil ? "Можно добавить перевод на счёт" : nil)
                    }
                    if state.canRequest && (state.owner || (org.canSell && sale.actor == state.uid)) {
                        operation(FinanceDraft(.request, sale: sale), "tray.and.arrow.down")
                    }
                    if state.owner { operation(FinanceDraft(.bankReceipt, sale: sale), "building.columns") }
                }
                if state.owner && sale.paidMinor > 0 {
                    operation(FinanceDraft(.refund, sale: sale), "arrow.uturn.backward.circle")
                }
            }
        } else if page > 0 {
            Button("Вернуться к оплате брони") { Task { await load(0) } }.buttonStyle(BusinessActionStyle())
        } else {
            ContentUnavailableView("Бронь недоступна", systemImage: "ticket",
                                   description: Text("Обновите данные. Заявка могла быть обработана другим сотрудником."))
        }
    }

    @ViewBuilder private func pending(_ state: AgencyFinance) -> some View {
        if state.pending.isEmpty { Text("На этой странице нет открытых заявок.").foregroundStyle(.secondary) }
        ForEach(state.pending) { entry in
            VStack(alignment: .leading, spacing: 8) {
                if entry.kind == "request", let sale = entry.saleID {
                    Button { selectedSale = sale } label: {
                        BusinessOperatorRow(title: "Бронь " + code(sale) + " · " + ActiveSale.money(entry.amountMinor),
                                            subtitle: state.label(entry.actor) + " · " + timestamp(entry.created),
                                            symbol: "banknote")
                    }.buttonStyle(.plain)
                } else {
                    Text(entry.kind == "invoice" ? "Осталось по счёту" : "Передача наличных").font(.headline)
                    Text(ActiveSale.money(entry.amountMinor)).font(.title2.bold()).monospacedDigit()
                    if let currency = entry.currency, currency != "USD", let native = entry.nativeMinor {
                        Text(FinanceAmount.display(native, in: currency)).font(.headline).monospacedDigit()
                    }
                    if entry.kind == "invoice" {
                        Text(entry.note)
                        if let group = entry.groupID, let row = state.groups.first(where: { $0.id == group }) {
                            Text(row.title + " · " + AgencyFinance.day(row.startDay)).font(.subheadline)
                        }
                        if state.closed(group: entry.groupID, sale: entry.saleID) {
                            Label("Расчёты закрыты", systemImage: "lock").font(.subheadline)
                        } else if state.owner {
                            operation(FinanceDraft(.settle, entry: entry), "doc.badge.checkmark")
                        }
                    } else if entry.kind == "handover", let recipient = entry.target {
                        Text(state.label(entry.actor) + " → " + state.label(recipient))
                        if recipient == state.uid && (state.owner || state.cashier) {
                            operation(FinanceDraft(.accept, entry: entry), "checkmark.circle")
                        }
                    }
                }
                if canCancel(entry, state) {
                    Button("Отменить заявку", role: .destructive) { draft = FinanceDraft(.cancel, entry: entry) }
                        .frame(minHeight: BusinessDesign.Size.tap).disabled(needsRefresh || refreshing)
                }
            }
            BusinessInlineDivider()
        }
        pager(state.morePending)
    }

    private func canCancel(_ item: AgencyFinance.Entry, _ state: AgencyFinance) -> Bool {
        if state.closed(group: item.groupID, sale: item.saleID) { return false }
        if item.kind == "invoice" { return state.owner && item.expectedMinor == item.amountMinor }
        if item.kind == "handover" { return state.owner || item.actor == state.uid || item.target == state.uid }
        return item.kind == "request" && state.canRequest && (state.owner || item.actor == state.uid)
    }

    private func entryTitle(_ kind: String) -> String {
        switch kind {
        case "supplierPayment": return "Платёж поставщику"
        case "supplierRefund": return "Возврат от поставщика"
        default: return FinanceAction(rawValue: kind)?.journalTitle ?? "Операция"
        }
    }

    @ViewBuilder private func history(_ state: AgencyFinance) -> some View {
        if state.entries.isEmpty { Text("На этой странице нет операций.").foregroundStyle(.secondary) }
        ForEach(state.entries) { item in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Text("№ " + item.id).font(.caption.monospaced()).textSelection(.enabled)
                    if let sale = item.saleID { LabeledContent("Бронь", value: code(sale)) }
                    if let group = item.groupID {
                        LabeledContent("Выезд", value: state.groups.first { $0.id == group }?.title ?? code(group))
                    }
                    if let from = item.source { LabeledContent("Откуда", value: state.label(from)) }
                    if let to = item.target {
                        LabeledContent("Назначение", value: item.kind == "policy" ? AgencyFinance.modeTitle(to) : state.label(to))
                    }
                    if let ref = item.reference { LabeledContent("Заявка", value: code(ref)) }
                    if let ref = item.bankReference, !ref.isEmpty {
                        LabeledContent("Номер перевода", value: ref).textSelection(.enabled)
                    }
                    if let split = item.splitID {
                        LabeledContent("Смешанная оплата", value: code(split))
                    }
                    if let currency = item.currency, currency != "USD", let rate = item.rateMicros {
                        Text(FinanceAmount.rateLabel(rate, in: currency))
                    }
                    if let expected = item.expectedMinor, ["count", "bankCheck"].contains(item.kind) {
                        LabeledContent("Итого по учёту", value: ActiveSale.money(expected))
                        if let rows = item.discrepancies {
                            if rows.isEmpty { Label("Совпадает", systemImage: "checkmark.circle") }
                            else { differences(rows) }
                        } else {
                            LabeledContent("Расхождение", value: ActiveSale.money(item.amountMinor - expected))
                        }
                    }
                    if !item.note.isEmpty { Text(item.note) }
                }.font(.subheadline).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(entryTitle(item.kind)).font(.headline)
                    if let currency = item.currency, currency != "USD", let native = item.nativeMinor {
                        Text(FinanceAmount.display(native, in: currency)).monospacedDigit()
                    }
                    if !["count", "bankCheck"].contains(item.kind) && item.amountMinor > 0 {
                        Text(ActiveSale.money(item.amountMinor)).monospacedDigit()
                    }
                    Text(timestamp(item.created) + " · " + state.label(item.actor)).font(.footnote).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }
            BusinessInlineDivider()
        }
        pager(state.moreEntries)
    }

    @ViewBuilder private func pager(_ more: Bool) -> some View {
        if page > 0 || more {
            HStack {
                if page > 0 {
                    Button { Task { await load(page - 1) } } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }
                        .accessibilityLabel("Предыдущая страница")
                }
                Spacer()
                Text("Страница \(page + 1)").font(.subheadline)
                Spacer()
                if more {
                    Button { Task { await load(page + 1) } } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44) }
                        .accessibilityLabel("Следующая страница")
                }
            }.disabled(refreshing)
        }
    }

    // One cancellable read at a time. While the cashier watches the queue,
    // check only the version, skip covered screens and back off on failures.
    private func monitor() async {
        guard active else { return }
        if needsRefresh { await load(0) }
        while active && !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(watchesQueue ? 15 : 60)) } catch { return }
            guard hasAccess else { purge(); return }
            guard active, draft == nil, !refreshing, let data, cadence.begin(force: false) else { continue }
            let token = generation
            do {
                let versions = try await client.financeRevision(org)
                guard token == generation, !Task.isCancelled, active, draft == nil else { continue }
                // Older databases and cashier-only seats omit this projection.
                // A non-zero sales clock alone must not cause repeated full reads.
                let salesChanged = page == 0 && saleID == nil && groupID == nil && !fromClose &&
                    (current == .overview || current == .cash) && data.sandbox != nil &&
                    versions.sandboxRevision != nil && versions.sandboxRevision != data.sandbox?.revision
                if versions.revision != data.revision || salesChanged || error != nil { await load(0) }
                else { cadence.succeed() }
            } catch {
                if token == generation && !Task.isCancelled && active && draft == nil { handle(error) }
            }
        }
    }

    private func load(_ index: Int) async {
        guard active, !refreshing, draft == nil, index >= 0 else { return }
        let token = UUID()
        generation = token
        refreshing = true
        defer { if generation == token { refreshing = false } }
        do {
            var loaded = try await client.finance(org, saleID: saleID, groupID: groupID, page: index)
            guard active, token == generation, !Task.isCancelled else { return }
            var displayedPage = index
            if index > 0, data?.revision != loaded.revision {
                // A concurrent posting invalidates offsets. Do not mix roles or pages.
                data = nil
                firstPage = nil
                loaded = try await client.finance(org, saleID: saleID, groupID: groupID, page: 0)
                guard active, token == generation, !Task.isCancelled else { return }
                displayedPage = 0
                notice = "Реестр изменился. Открыта первая страница."
            }
            if displayedPage == 0 { firstPage = nil }
            else if page == 0 { firstPage = data }
            if let id = pendingID, loaded.entries.contains(where: { $0.id == id && $0.actor == loaded.uid }) {
                pendingID = nil
                notice = "Операция подтверждена в журнале."
            }
            if data != loaded { data = loaded }
            page = displayedPage
            needsRefresh = false
            error = nil
            cadence.succeed()
        } catch {
            if active && token == generation && !Task.isCancelled { handle(error) }
        }
    }

    private func handle(_ failure: Error) {
        let denied: Bool
        if let fault = failure as? KeplerOrganizations.Fault {
            switch fault { case .login, .denied: denied = true; default: denied = false }
        } else if let rejected = failure as? AgencySalesContract.Rejected {
            denied = [401, 403, 404].contains(rejected.status)
        } else { denied = false }
        needsRefresh = true
        cadence.fail(accessLost: denied)
        if denied {
            firstPage = nil
            data = nil
            notice = nil
            error = "Нет доступа к этому разделу. Проверьте полномочия и сеанс."
        } else {
            error = data == nil ? "Не удалось загрузить реестр." : "Показаны последние полученные данные. Обновите их перед операцией."
        }
    }

    private func invalidateRead() {
        generation = UUID()
        refreshing = false
    }
    private func purge() {
        invalidateRead()
        firstPage = nil
        data = nil
        notice = nil
        draft = nil
        error = nil
        query = ""
        needsRefresh = true
        cadence.reset()
    }
}
