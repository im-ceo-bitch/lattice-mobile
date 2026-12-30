import SwiftUI

/// The signed-deal inbox is fetched only when this picker is opened. A new
/// selection checks the current countersigned edition, never a pending offer.
@MainActor
struct SupplyVendorContracts: View {
    let inventory: SupplyVendorInventory
    @Binding var draft: SupplyVendor.Draft
    @Environment(\.scenePhase) private var phase
    @State private var search = ""
    @State private var page = 0
    @State private var more = false
    @State private var cards: [SupplierDesk.Card] = []
    @State private var checking: String?
    @State private var loading = false
    @State private var message: String?
    @State private var generation = UUID()

    private var current: Bool { phase == .active && inventory.mayPublish }
    private var busy: Bool { loading || checking != nil }
    private var ids: [String] { draft.contractIDs ?? [] }
    private var candidates: [SupplierDesk.Card] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return cards.filter {
            eligible($0) && !ids.contains($0.id) && (query.isEmpty ||
                $0.title.localizedStandardContains(query) || $0.agency.name.localizedStandardContains(query) ||
                $0.agency.slug.localizedStandardContains(query))
        }
    }

    private func eligible(_ card: SupplierDesk.Card) -> Bool {
        card.supplier.id == inventory.store.org.id && card.component.rawValue == draft.component &&
        card.state != "ended" && card.activeVersion > 0 && card.agency.verified && card.supplier.verified
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
                Text(draft.label.isEmpty ? "Доступ к услуге" : draft.label).font(BusinessDesign.TypeStyle.section)
                Text(SupplyDesk.unitTitle(draft.unit) + " · " + draft.currency + " · " +
                     SupplyVendor.dayRange(draft.startDay, draft.endDay))
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                if let message { Text(message).font(.subheadline) }
                if !ids.isEmpty {
                    Text("Выбрано · " + String(ids.count) + " из 100").font(.headline)
                    ForEach(ids, id: \.self) { id in
                        let card = cards.first { $0.id == id }
                        Button { draft.removeContract(id) } label: {
                            BusinessOperatorRow(title: card?.agency.name ?? "Сохранённый договор",
                                                subtitle: selectedTitle(id, card), symbol: "checkmark.circle.fill", chevron: false)
                        }
                        .buttonStyle(.plain).disabled(busy)
                        .accessibilityHint("Убрать договор из списка выбранных")
                    }
                }
                Text("Подписанные договоры").font(.headline)
                Text("При выборе проверим версию, валюту, единицу цены и даты.").font(.footnote)
                if candidates.isEmpty && !busy && page > 0 {
                    Text(more ? "Проверьте следующие записи." : "Нет других подходящих договоров.")
                        .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                }
                ForEach(candidates) { card in
                    Button { Task { await add(card) } } label: {
                        BusinessOperatorRow(title: card.agency.name,
                            subtitle: card.title + " · версия " + String(card.activeVersion),
                            symbol: checking == card.id ? "hourglass" : "circle", chevron: false)
                    }.buttonStyle(.plain).disabled(busy || ids.count >= 100)
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                else if more || page == 0 {
                    Button { Task { await load() } } label: {
                        Text(page == 0 ? "Загрузить договоры" : "Показать ещё")
                    }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(busy)
                }
            }.padding(BusinessDesign.Space.page).businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Договоры").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .searchable(text: $search, prompt: "Агентство или договор")
        .scrollDismissesKeyboard(.interactively)
        .task { if page == 0 { await load() } }
        .refreshable { await load(refresh: true) }
        .onDisappear { generation = UUID() }
        .privacySensitive()
        .overlay { if !current { BusinessDesign.background.ignoresSafeArea() } }
    }

    private func selectedTitle(_ id: String, _ card: SupplierDesk.Card?) -> String {
        guard let card else {
            return String(id.prefix(8)) + (more || page == 0 ? " · загрузите остальные записи" : " · недоступен")
        }
        guard eligible(card) else { return card.title + " · неактивен" }
        if let rate = draft.reviewed[id] {
            if !rate.fits(draft) { return card.title + " · условия не совпадают" }
            return "№ " + rate.number + " · " + SupplyVendor.amount(rate.tariffMinor, rate.currency)
        }
        return card.title + " · версия " + String(card.activeVersion)
    }

    private func load(refresh: Bool = false) async {
        guard current, !busy, !Task.isCancelled else { return }
        let index = refresh ? 0 : page
        let key = generation
        let store = inventory.store
        loading = true
        defer { loading = false }
        do {
            let path = index == 0 ? ["suppliers"] : ["suppliers", "page", String(index)]
            let result: SupplierDesk.Page = try await store.client.masterRequest("GET", org: store.org, path: path)
            guard current, key == generation, !Task.isCancelled else { return }
            guard result.ok, result.org == store.org.id, result.uid == store.client.uid,
                  result.owner && result.verified, result.items.count <= 100,
                  Set(result.items.map(\.id)).count == result.items.count,
                  result.items.allSatisfy({ $0.valid(for: result.org) }) else {
                cards = []
                inventory.session.reject(KeplerOrganizations.Fault.denied)
                return
            }
            if refresh { cards = [] }
            let known = Set(cards.map(\.id))
            cards += result.items.filter { $0.supplier.id == result.org && !known.contains($0.id) }
            page = index + 1
            more = result.more
            message = nil
        } catch { if key == generation && current { failure(error) } }
    }

    private func add(_ card: SupplierDesk.Card) async {
        guard current, !busy, eligible(card), !Task.isCancelled else { return }
        let store = inventory.store
        let key = generation
        checking = card.id
        defer { checking = nil }
        do {
            let detail: SupplierDesk.Detail = try await store.client.masterRequest(
                "GET", org: store.org, path: ["suppliers", card.id])
            let org = store.org.id
            let uid = store.client.uid
            let valid = await Task.detached(priority: .userInitiated) {
                detail.valid(for: org, actor: uid, id: card.id, owner: true, verify: {
                    SupplierSigningKey.verify(challenge: $0, key: $1, signature: $2)
                })
            }.value
            guard current, key == generation, !Task.isCancelled else { return }
            guard valid, detail.canNegotiate, eligible(detail.card),
                  detail.card.activeVersion == card.activeVersion, let terms = detail.active?.terms,
                  terms.endDay >= AgencyPartnerRules.day(.now) else {
                message = "Договор изменился или больше не действует. Обновите список."
                return
            }
            let rate = SupplyVendor.Rate(component: card.component.rawValue, unit: terms.unit,
                                         currency: terms.currency, startDay: terms.startDay,
                                         endDay: terms.endDay, number: terms.number, tariffMinor: terms.tariffMinor)
            if draft.allowContract(card.id, rate: rate) { message = nil }
            else { message = "У договора другие сроки, валюта или единица цены." }
        } catch { if key == generation && current { failure(error) } }
    }

    private func failure(_ error: Error) {
        let status = (error as? AgencySalesContract.Rejected)?.status
        let fault = error as? KeplerOrganizations.Fault
        if status == 401 || status == 403 || fault == .login || fault == .denied {
            cards = []
            inventory.session.reject(error)
        } else {
            message = "Не удалось сверить договоры. Обновите список."
        }
    }
}
