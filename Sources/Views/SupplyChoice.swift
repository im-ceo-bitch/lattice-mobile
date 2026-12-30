import SwiftUI

@MainActor
struct SupplyContractChoice: View {
    let items: [AgencyDepartureWork.Contract]
    let choose: @MainActor (AgencyDepartureWork.Contract) -> Void
    @State private var query = ""

    private var visible: [AgencyDepartureWork.Contract] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { term.isEmpty || $0.partnerName.localizedStandardContains(term) || $0.number.localizedStandardContains(term) }
    }

    var body: some View {
        List {
            if visible.isEmpty {
                ContentUnavailableView("Нет договоров", systemImage: "doc.text",
                    description: Text(query.isEmpty ? "Проверьте вид услуги и период договора." : "Проверьте имя или номер."))
            }
            ForEach(visible) { item in
                Button { choose(item) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.partnerName).font(.headline)
                        Text("№ " + item.number + " · " + item.provenance).font(.subheadline)
                        Text(SupplyVendor.amount(item.tariffMinor, item.currency) + " за " + item.unitTitle)
                        Text(SupplyVendor.dayRange(item.startDay, item.endDay))
                            .font(.footnote).foregroundStyle(BusinessDesign.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .searchable(text: $query, prompt: "Поставщик или номер договора")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Договор").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
    }
}

@MainActor
struct SupplyStockChoice: View {
    let client: KeplerOrganizations
    let org: KeplerOrganizations.Organization
    let session: SupplyOrders
    let draft: SupplyPurchaseDraft
    let choose: @MainActor (SupplyDesk.Stock) -> Void
    @State private var query = ""
    @State private var products: [SupplyDesk.Stock] = []
    @State private var page = 0
    @State private var more = false
    @State private var loading = false
    @State private var message: String?

    private var visible: [SupplyDesk.Stock] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return products.filter { value in
            term.isEmpty || [value.code, value.supplierName, value.title].contains { $0.localizedStandardContains(term) }
        }
    }

    var body: some View {
        List {
            Section {
                Text(draft.component.title + " · " + draft.interval)
                if let contract = draft.contract {
                    Text(contract.partnerName + " · " + contract.number).font(.subheadline)
                }
            } footer: { Text("Остаток мест по дням проверим после выбора.") }
            if let message {
                Text(message).font(.subheadline)
                Button("Обновить") { Task { await load(first: true) } }.disabled(loading)
            }
            if !loading && visible.isEmpty && message == nil {
                ContentUnavailableView(more ? "Проверьте следующие позиции" : "Нет подходящих услуг",
                    systemImage: draft.component.symbol,
                    description: Text(query.isEmpty ? "Проверьте даты, поставщика и условия." : "Измените запрос."))
            }
            ForEach(visible) { stock in
                Button {
                    guard session.ready, !loading else { return }
                    choose(stock)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(stock.title).font(.headline)
                        Text(stock.supplierName + " · " + stock.code).font(.subheadline)
                        let rate = draft.contract?.tariffMinor ?? stock.tariffMinor
                        Text(SupplyVendor.amount(rate, stock.currency) + " · " + stock.unitTitle.lowercased())
                        if draft.contract == nil && stock.exceptions.contains(where: {
                            $0.startDay <= draft.lastDay && $0.endDay >= draft.start && $0.tariffMinor != stock.tariffMinor
                        }) { Text("Есть особые тарифы по датам").font(.footnote).foregroundStyle(BusinessDesign.muted) }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(loading || message != nil || !session.ready)
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if more {
                Button("Загрузить ещё") { Task { await load(first: false) } }.disabled(!session.ready)
            }
        }
        .navigationTitle("Каталог iumrah").navigationBarTitleDisplayMode(.large).businessNavigationSurface()
        .searchable(text: $query, prompt: "Услуга, поставщик или код")
        .scrollDismissesKeyboard(.interactively)
        .task { if page == 0 { await load(first: true) } }
        .refreshable { await load(first: true) }
    }

    private func load(first: Bool) async {
        guard session.ready, !loading, first || more else { return }
        let n = first ? 0 : page
        loading = true
        defer { loading = false }
        do {
            let route = n == 0 ? ["supply", "catalog"] : ["supply", "catalog", String(n)]
            let result: SupplyDesk.Catalog = try await client.masterRequest("GET", org: org, path: route)
            guard !Task.isCancelled, session.current else { return }
            guard result.valid(org: org.id, actor: client.uid, owner: org.role == .owner), result.verified else {
                session.reject(KeplerOrganizations.Fault.denied)
                return
            }
            let records = result.items.filter { draft.matches($0, org: org.id) }
            let newIDs = Set(result.items.map(\.id))
            products = (first ? [] : products.filter { !newIDs.contains($0.id) }) + records
            page = n + 1
            more = result.more
            message = nil
        } catch {
            guard !Task.isCancelled, session.current else { return }
            let status = (error as? AgencySalesContract.Rejected)?.status
            let fault = error as? KeplerOrganizations.Fault
            if status == 401 || status == 403 || fault == .denied || fault == .login { session.reject(error) }
            else { message = "Не удалось получить каталог." }
        }
    }
}
