import SwiftUI

@MainActor
struct AgencyHotelCatalogPicker: View {
    @Environment(\.dismiss) private var dismiss
    let city: String
    let select: (BusinessHotelSelection) -> Void
    @State private var hotels: [AgencyPlanningCatalog.Hotel] = []
    @State private var search = ""
    @State private var loading = false
    @State private var loadFailed = false
    @State private var reloadKey = UUID()
    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Загружаем отели") }
                else if loadFailed { Button("Повторить загрузку") { reloadKey = UUID() } }
                else {
                    let filtered = hotels.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                    if filtered.isEmpty { ContentUnavailableView("Отели не найдены", systemImage: "building.2") }
                    ForEach(filtered) { hotel in
                        Button {
                            select(hotel.selection); dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hotel.name).font(.headline).foregroundStyle(.primary)
                                if let stars = hotel.stars { Text("\(stars) ★").font(.caption).foregroundStyle(.secondary) }
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $search, prompt: "Название отеля")
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(city == "makkah" ? "Отели Мекки" : "Отели Медины")
            .navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .task(id: reloadKey) {
                loading = true; loadFailed = false
                defer { loading = false }
                do { hotels = try await AgencyPlanningCatalog.hotels(city: city) }
                catch { if !Task.isCancelled { loadFailed = true } }
            }
        }
    }
}

@MainActor
struct AgencyFlightCatalogPicker: View {
    @Environment(\.dismiss) private var dismiss
    let start, end: Date
    let select: (BusinessFlightSelection) -> Void
    @State private var origin: String
    @State private var arrival = "JED"
    @State private var cabin = "economy"
    @State private var returnOrigin = "MED"
    @State private var results: [BusinessFlightSelection] = []
    @State private var loading = false
    @State private var searched = false
    @State private var failed = false
    @State private var job: Task<Void, Never>?
    init(start: Date, end: Date, originHint: String, select: @escaping (BusinessFlightSelection) -> Void) {
        self.start = start; self.end = end; self.select = select
        let parts = originHint.uppercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        _origin = State(initialValue: parts.first(where: { $0.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil }) ?? "")
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Маршрут") {
                    TextField("Аэропорт вылета (IATA)", text: $origin).textInputAutocapitalization(.characters).autocorrectionDisabled().businessInputSurface()
                    Picker("Прилёт", selection: $arrival) { Text("Джидда · JED").tag("JED"); Text("Медина · MED").tag("MED") }
                    Picker("Обратный вылет", selection: $returnOrigin) { Text("Джидда · JED").tag("JED"); Text("Медина · MED").tag("MED") }
                    Picker("Класс", selection: $cabin) { Text("Эконом").tag("economy"); Text("Бизнес").tag("business"); Text("Первый").tag("first") }
                    LabeledContent("Туда", value: BusinessPlanningRules.dateText(start))
                    LabeledContent("Обратно", value: BusinessPlanningRules.dateText(end))
                    Button("Найти рейсы Ignav") { searchFlights() }.disabled(loading)
                }.disabled(loading)
                Section {
                    Text("Поиск на одного взрослого для выбора маршрута. Не подтверждает наличие мест или стоимость для группы.").font(.footnote).foregroundStyle(.secondary)
                    if loading { ProgressView("Ищем рейсы…") }
                    else if failed { Text("Рейсы не получены. Проверьте маршрут, даты и подключение.") }
                    else if searched && results.isEmpty { Text("Подходящих рейсов не найдено.") }
                    ForEach(results) { item in
                        Button { select(item); dismiss() } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(item.outbound).font(.subheadline.weight(.semibold))
                                Text(item.inbound).font(.subheadline)
                                Text("Ignav · план маршрута").font(.caption).foregroundStyle(.secondary)
                            }.foregroundStyle(.primary)
                        }.buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Рейсы на даты группы").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { job?.cancel(); dismiss() } } }
            .onChange(of: origin) { _, _ in results = []; searched = false }
            .onChange(of: arrival) { _, _ in results = []; searched = false }
            .onChange(of: returnOrigin) { _, _ in results = []; searched = false }
            .onChange(of: cabin) { _, _ in results = []; searched = false }
            .onDisappear { job?.cancel() }
        }
    }
    private func searchFlights() {
        guard !loading else { return }
        loading = true; failed = false; searched = false; results = []
        let from = origin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), to = arrival, back = returnOrigin, selectedCabin = cabin
        job = Task {
            defer { loading = false; job = nil }
            do { let values = try await AgencyPlanningCatalog.flights(origin: from, arrival: to, returnOrigin: back, start: start, end: end, cabin: selectedCabin)
                guard !Task.isCancelled else { return }; results = values; searched = true
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
