import SwiftUI

@MainActor
struct SupplyPurchase: View {
    typealias D = SupplyDesk
    typealias Draft = SupplyPurchaseDraft

    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let plan: AgencyDepartureWork.Detail
    let session: SupplyOrders
    let complete: @MainActor (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft: Draft
    @State private var preview: Review?
    @State private var checking = false
    @State private var notice: String?
    @State private var showContracts = false
    @State private var showStock = false
    @State private var discard = false
    private let first: Int
    private let initial: Draft

    struct Review: Identifiable {
        let id = UUID()
        let spec: D.Spec
        let quote: D.Quote
    }

    init(client: KeplerOrganizations, org: KeplerOrganizations.Organization, plan: AgencyDepartureWork.Detail,
         session: SupplyOrders, focus: Draft.Focus? = nil, complete: @escaping @MainActor (String) -> Void) {
        self.client = client
        self.org = org
        self.plan = plan
        self.session = session
        self.complete = complete
        let today = AgencyPartnerRules.day(Date(timeIntervalSince1970: Double(session.serverNow())))
        first = min(plan.departure.endDay, max(plan.departure.startDay, today))
        let new = Draft(plan: plan, today: today, verified: session.verified, focus: focus)
        initial = new
        _draft = State(initialValue: new)
    }

    private var group: String { plan.groups.first { $0.id == draft.groupID }?.name ?? "Выберите группу" }
    private var last: Int { plan.departure.endDay }
    private var firstLimit: Int { max(first, last - (draft.component == .hotel ? 1 : 0)) }
    private var minEnd: Int { draft.start + (draft.component == .hotel ? 1 : 0) }
    private var spec: D.Spec? { draft.specification(plan: plan, org: org.id, verified: session.verified, today: first) }
    private var contracts: [AgencyDepartureWork.Contract] {
        plan.contracts.filter { item in
            draft.matches(item) && (session.verified || item.supplierOrg == nil) &&
                (plan.departure.mode != .iumrah || (item.supplierOrg != nil && item.currency == "USD"))
        }
    }
    private var choices: [Draft.Source] {
        plan.departure.mode == .iumrah ? [.contract, .catalog] :
            Draft.Source.allCases.filter { session.verified || $0 != .catalog }
    }
    private var frozen: Bool { checking || session.busy || session.retryable || phase != .active || !session.current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
                    selection
                    source
                    quantity
                    if let notice { Text(notice).font(.subheadline) }
                    if let message = session.message, session.needsReload || session.retryable {
                        Text(message).font(.subheadline)
                        recovery
                    }
                    Button(draft.requiresListing ? "Проверить наличие" : "Сверить условия") {
                        Task { await check() }
                    }.buttonStyle(BusinessActionStyle(isLoading: checking))
                        .disabled(frozen || spec == nil || !session.ready)
                }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BusinessDesign.background)
            .navigationTitle("Новый заказ").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        if draft != initial || session.retryable { discard = true } else { dismiss() }
                    }.disabled(checking || session.busy)
                }
            }
            .confirmationDialog("Закрыть оформление?", isPresented: $discard, titleVisibility: .visible) {
                Button("Закрыть", role: .destructive) { dismiss() }
            } message: {
                Text(session.retryable ? "Статус отправки неизвестен. Обновите список заказов перед новой попыткой." :
                        "Введённые данные не сохранятся.")
            }
            .navigationDestination(isPresented: $showContracts) {
                SupplyContractChoice(items: contracts) { item in
                    draft.contract = item
                    draft.listing = nil
                    showContracts = false
                }
            }
            .navigationDestination(isPresented: $showStock) {
                SupplyStockChoice(client: client, org: org, session: session, draft: draft) { stock in
                    draft.listing = stock
                    showStock = false
                }
            }
            .navigationDestination(isPresented: showingReview) {
                if let preview {
                    SupplyAssessment(session: session, review: preview, groupName: group,
                                     supplierName: counterparty, complete: complete, adjust: adjust)
                }
            }
        }
        .onChange(of: draft) { _, _ in notice = nil }
        .onChange(of: phase) { _, next in if next == .background { dismiss() } }
        .onChange(of: session.current) { _, value in if !value { dismiss() } }
        .interactiveDismissDisabled(draft != initial || session.busy || checking || session.retryable)
        .sensoryFeedback(.success, trigger: session.feedback)
        .privacySensitive()
        .overlay { if phase != .active || !session.current { BusinessDesign.background.ignoresSafeArea() } }
    }

    private var showingReview: Binding<Bool> {
        Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })
    }

    private var counterparty: String {
        draft.listing?.supplierName ?? draft.contract?.partnerName ?? draft.supplier.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder private var selection: some View {
        VendorSection(title: "Группа и услуга") {
            Picker("Группа", selection: $draft.groupID) {
                ForEach(plan.groups) { item in Text(item.name).tag(item.id) }
            }
            Picker("Услуга", selection: Binding(get: { draft.component }, set: { kind in
                if kind == .hotel { draft.start = min(draft.start, max(first, last - 1)) }
                draft.select(kind, last: last)
            })) {
                ForEach(AgencyPartner.Kind.allCases, id: \.self) { kind in
                    if kind != .hotel || first < last { Text(kind.title).tag(kind) }
                }
            }
            VendorDate(draft.component == .hotel ? "Заезд" : "Дата", day: Binding(get: { draft.start }, set: { next in
                draft.start = next
                draft.clampEnd(last: last)
                clearIneligible()
            }), range: first...firstLimit)
            if draft.component != .flight {
                VendorDate(draft.component == .hotel ? "Выезд" : "По дату включительно",
                    day: Binding(get: { draft.end }, set: { draft.end = $0; clearIneligible() }),
                    range: minEnd...max(minEnd, min(last, minEnd + 30)))
            }
            if draft.component == .hotel {
                hint("Ночей в отеле · " + String(draft.end - draft.start) + ". День выезда не оплачивается.")
            }
        }.disabled(frozen)
    }

    @ViewBuilder private var source: some View {
        VendorSection(title: "Поставщик") {
            Picker("Источник", selection: Binding(get: { draft.source }, set: { choice in
                draft.source = choice
                draft.resetSelection()
            })) {
                ForEach(choices, id: \.self) { item in Text(item.title).tag(item) }
            }.pickerStyle(.segmented)
            if plan.departure.mode == .iumrah {
                hint("Для оформления через iumrah выберите предложение в USD от подключённого поставщика. Владелец отправит заказ из раздела «Оформление группы».")
            }
            if draft.source == .manual {
                VendorInput("Компания", $draft.supplier, hint: "Название поставщика")
                Picker("Тариф", selection: $draft.unit) {
                    ForEach(AgencyPartnerContract.Unit.allCases, id: \.self) { unit in
                        if D.unitAllowed(unit.rawValue, component: draft.component.rawValue) {
                            Text(unit.title).tag(unit.rawValue)
                        }
                    }
                }
                Picker("Валюта", selection: $draft.currency) {
                    ForEach(AgencyDepartureWork.currencies, id: \.self) { currency in Text(currency).tag(currency) }
                }
                VendorInput("Цена за единицу", $draft.price, keyboard: .decimalPad, hint: "0,00")
                if !draft.price.isEmpty, SupplyVendor.price(draft.price) == nil { hint("Цена от 0,01 до 10 000 000. До двух знаков после запятой.") }
                hint("Для услуги, которую уже подтвердили вне iumrah. Потребуется номер подтверждения.")
            }
            if draft.source == .contract {
                Button { showContracts = true } label: {
                    BusinessOperatorRow(title: draft.contract?.partnerName ?? "Выбрать договор",
                        subtitle: draft.contract.map { $0.number + " · " + $0.provenance }, symbol: "doc.text")
                }.buttonStyle(.plain)
                if contracts.isEmpty { hint("На эти даты нет подходящих договоров. Проверьте даты или выберите другой источник.") }
                if let contract = draft.contract {
                    let amount = SupplyVendor.amount(contract.tariffMinor, contract.currency)
                    hint(amount + " за " + contract.unitTitle)
                    if contract.supplierOrg == nil {
                        hint("Договор загружен вручную. Сверьте наличие у поставщика и укажите номер его подтверждения.")
                    } else if contract.kind == "price" {
                        hint("В договоре согласована цена. Наличие нужно запросить у поставщика.")
                    }
                }
            }
            if draft.requiresListing {
                Button { showStock = true } label: {
                    BusinessOperatorRow(title: draft.listing?.title ?? listingPrompt,
                        subtitle: draft.listing.map { $0.supplierName + " · " + $0.code }, symbol: draft.component.symbol)
                }.buttonStyle(.plain)
                if let item = draft.listing, draft.source == .catalog {
                    hint(SupplyVendor.amount(item.tariffMinor, item.currency) + " · " + item.unitTitle.lowercased() +
                         ". Точную цену по дням покажем при проверке.")
                }
            }
        }.disabled(frozen)
    }

    private var listingPrompt: String {
        switch draft.component {
        case .hotel: "Выбрать тип номера"
        case .flight: "Выбрать рейс"
        default: "Выбрать услугу"
        }
    }

    private var quantity: some View {
        let caption: String = switch draft.effectiveUnit {
        case "room_night": "Сколько номеров каждую ночь"
        case "person": "Сколько человек"
        default: "Количество услуг"
        }
        return VendorSection(title: caption) {
            VendorInput("Количество", $draft.count, keyboard: .numberPad, hint: "1–1 000")
            if !(1...1000).contains(Int(draft.count) ?? 0) {
                hint("Укажите целое число от 1 до 1 000.")
            }
        }.disabled(frozen)
    }

    private func hint(_ value: String) -> some View {
        Text(value).font(.footnote).foregroundStyle(BusinessDesign.muted)
    }

    @ViewBuilder private var recovery: some View {
        if let id = session.retryID {
            Button("Повторить отправку") { Task { if await session.retry() { complete(id) } } }
                .buttonStyle(BusinessActionStyle(primary: false)).disabled(!session.retryable)
        }
        Button("Обновить заказы") {
            Task { if await session.load(force: true) { draft.listing = nil } }
        }.disabled(session.busy)
    }

    private func clearIneligible() {
        if let contract = draft.contract, !draft.matches(contract) { draft.resetSelection() }
        if let listing = draft.listing, !draft.matches(listing, org: org.id) { draft.listing = nil }
    }

    private func adjust(_ quantity: Int, _ day: Int?) {
        preview = nil
        draft.count = String(quantity)
        if let day {
            draft.start = day
            draft.end = day + (draft.component == .hotel ? 1 : 0)
        }
    }

    private func check() async {
        guard !frozen, session.ready, let spec else { return }
        checking = true
        notice = nil
        defer { checking = false }
        do {
            let value: D.Preview = try await client.masterRequest("POST", org: org, path: ["supply", "preview"],
                                                                  body: JSONEncoder().encode(spec))
            guard session.current, phase == .active, spec == self.spec, !Task.isCancelled else { return }
            guard value.valid(org: org.id, actor: client.uid, spec: spec) else {
                notice = "Не удалось сверить даты или сумму. Проверьте условия ещё раз."
                return
            }
            preview = Review(spec: spec, quote: value.quote)
        } catch {
            guard session.current, !Task.isCancelled else { return }
            let status = (error as? AgencySalesContract.Rejected)?.status
            let fault = error as? KeplerOrganizations.Fault
            if status == 401 || status == 403 || status == 404 || fault == .denied || fault == .login { session.reject(error) }
            else if status == 409 {
                draft.listing = nil
                notice = "Данные изменились. Выберите услугу заново. Если изменился договор или выезд, обновите план работ."
            } else if status == 422 { notice = "Проверьте даты, объём услуги и цену." }
            else { notice = "Не удалось проверить условия. Повторите попытку." }
        }
    }
}
