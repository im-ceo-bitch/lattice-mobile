import SwiftUI

struct BusinessCatalogsView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @State private var catalogFilter = 0
    @State private var flightOpen = false
    @State private var usage: IgnavUsageSnapshot?
    @State private var refreshMessage: String?
    @State private var refreshing = false
    private var owner: Bool { auth.user?.role.lowercased() == "superadmin" }
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BusinessRootMasthead(section: .flights, pills: AnyView(BusinessHeaderPills(labels: ["Все", "Авиабилеты", "Отели", "Услуги"], selected: catalogFilter) { catalogFilter = $0 }), onRefresh: { Task { await refreshCatalog() } })
                VStack(alignment: .leading, spacing: 16) {
                if let refreshMessage { Text(refreshMessage).font(.caption).foregroundStyle(.secondary) }
                LazyVGrid(columns: columns, spacing: 12) {
                    if catalogFilter == 0 || catalogFilter == 1 { NavigationLink { FlightCurationView(tabMode: true, catalogMode: true) } label: { tile("Авиабилеты", "Рейсы и тарифы", "airplane") } }
                    if catalogFilter == 0 || catalogFilter == 2 { NavigationLink { BusinessNuiteeHotelsView() } label: { tile("Отели", "Мекка и Медина", "building.2") } }
                    if catalogFilter == 0 || catalogFilter == 3 {
                    NavigationLink { BusinessTransferCatalogView() } label: { tile("Трансферы", "Транспорт", "car.side") }
                    NavigationLink { ZiyaratsView() } label: { tile("Зияраты", "Экскурсии", "map") }
                    NavigationLink { EmployeesView(guidesOnly: true) } label: { tile("Гиды", "Сопровождение", "person.2") }
                    if owner { NavigationLink { ESIMCenterView() } label: { tile("eSIM Center", "Мобильная связь", "simcard.2") } }
                    }
                }.buttonStyle(.plain)
                Text("Инфраструктура").font(BusinessDesign.TypeStyle.section)
                NavigationLink { BusinessAPIStatusView() } label: {
                    HStack {
                        Image(systemName: "server.rack").font(.title2)
                        VStack(alignment: .leading, spacing: 4) { Text("iUmrah API и Ignav").font(.headline); Text("Статус и лимиты запросов").font(.caption).foregroundStyle(.secondary) }
                        Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.padding(20).businessCard()
                }.buttonStyle(.plain).foregroundStyle(BusinessDesign.ink)
                }.padding(.horizontal, 16).padding(.top, -10).padding(.bottom, 24).businessAdaptiveReadableWidth()
            }
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await refreshCatalog() }
        .navigationDestination(isPresented: $flightOpen) { FlightCurationView(tabMode: true, catalogMode: true) }
        .onAppear { openPendingFlight() }
        .onChange(of: navigation.openFlightCatalog) { _, _ in openPendingFlight() }
    }
    private func refreshCatalog() async {
        guard !refreshing else { return }
        refreshing = true; defer { refreshing = false }
        await APIClient.shared.discardPerformanceCaches()
        do { usage = try await APIClient.shared.ignavUsage(); refreshMessage = "Статус Ignav обновлён. Каталоги обновятся при открытии." }
        catch { refreshMessage = "Не удалось обновить статус Ignav. Повторите попытку." }
    }
    private func openPendingFlight() {
        if navigation.openFlightCatalog || UserDefaults.standard.string(forKey: "iumrah.price.pendingFlightKey") != nil {
            navigation.openFlightCatalog = false; flightOpen = true
        }
    }
    private func tile(_ title: String, _ subtitle: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Image(systemName: symbol).font(.title); Spacer(minLength: 0); Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(BusinessDesign.ink).padding(18).frame(maxWidth: .infinity, minHeight: 144, alignment: .leading).businessCard()
    }
}

private struct BusinessAPIStatusView: View {
    @State private var usage: IgnavUsageSnapshot?
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BusinessPageHeading(title: "Инфраструктура", subtitle: "Рабочие источники авиаданных")
                VStack(alignment: .leading, spacing: 8) {
                    Label("iUmrah API", systemImage: "server.rack").font(.headline)
                    Text(AppConfig.flightHubBaseURL.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    NavigationLink { FlightCurationView(tabMode: true, catalogMode: true) } label: { Text("Открыть авиакаталог") }.buttonStyle(BusinessActionStyle(primary: false))
                }.padding(20).businessCard()
                IgnavUsageCard(usage: usage, loading: loading)
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                Button { Task { await reload() } } label: { Label("Обновить", systemImage: "arrow.clockwise") }.buttonStyle(BusinessActionStyle()).disabled(loading)
            }.padding(16).businessAdaptiveReadableWidth()
        }.background(BusinessDesign.background).navigationTitle("API").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .task { await reload() }.refreshable { await reload() }
    }
    private func reload() async {
        guard !loading else { return }; loading = true; defer { loading = false }
        do { usage = try await APIClient.shared.ignavUsage(); error = nil }
        catch { self.error = "Не удалось обновить статистику Ignav. Показаны последние доступные данные." }
    }
}

private struct BusinessTransferCatalogView: View {
    @EnvironmentObject private var auth: AuthStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BusinessPageHeading(title: "Трансферы", subtitle: "Транспорт в индивидуальной умре")
                ForEach(["Chevrolet Malibu", "Kia Carnival", "GMC Yukon"], id: \.self) { vehicle in
                    VStack(alignment: .leading, spacing: 10) {
                        Image(vehicle == "GMC Yukon" ? "TransferYukon" : vehicle == "Kia Carnival" ? "TransferCarnival" : "TransferMalibu").resizable().scaledToFit().frame(height: 120).frame(maxWidth: .infinity)
                        Text(vehicle).font(.headline)
                    }.padding(20).frame(maxWidth: .infinity, alignment: .leading).businessCard()
                }
                Text("Выбор транспорта и стоимость задаются в существующем конструкторе поездки.").font(.subheadline).foregroundStyle(.secondary)
                NavigationLink { UmrahBuilderView(owner: auth.user?.login ?? "", embedded: true) } label: { Text("Открыть конструктор") }.buttonStyle(BusinessActionStyle())
            }.padding(16).businessAdaptiveReadableWidth()
        }.background(BusinessDesign.background).navigationTitle("Трансферы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
    }
}
