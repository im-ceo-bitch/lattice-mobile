import Foundation
import SwiftUI


private enum BookingListFilter: String, CaseIterable, Identifiable {
    case all, availability, payment, confirmed, ready, inTrip, active, completed, cancelled
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Все"
        case .availability: return "Проверка"
        case .payment: return "Оплата и данные"
        case .confirmed: return "Подтверждено"
        case .ready: return "К поездке"
        case .inTrip: return "В поездке"
        case .active: return "Активные"
        case .completed: return "Завершено"
        case .cancelled: return "Отменено"
        }
    }
    func matches(_ status: TripStatus) -> Bool {
        switch self {
        case .all: return true
        case .availability: return status == .availabilityCheck
        case .payment: return status == .paymentPending
        case .confirmed: return status == .bookingConfirmed
        case .ready: return status == .readyToTravel
        case .inTrip: return status == .inTrip
        case .active: return [.bookingConfirmed, .readyToTravel, .inTrip].contains(status)
        case .completed: return status == .completed
        case .cancelled: return status == .cancelled
        }
    }
}

/// Groups/products are local planning drafts. Existing individual sales retain their authoritative API.
struct BookingsView: View {
    @Environment(\.businessAdaptiveLayout) private var layout
    @EnvironmentObject private var navigation: BusinessNavigationStore
    @EnvironmentObject private var auth: AuthStore
    @State private var create = false
    @State private var planningSection: BusinessTourPlanningSection = .groups
    @State private var showPlanning = true

    @State private var showOffers = false
    @State private var showRequests = false
    @State private var archiveOnly = false
    @State private var bookings: [BookingSummary] = []
    @State private var loading = true
    @State private var hasLoadedBookings = false
    @State private var error: String?
    @State private var filter: BookingListFilter = .all
    @State private var taskFilter: String?
    @State private var expandQueue = false
    @State private var mineOnly = false
    @State private var myMemberID: String?
    @State private var search = ""
    @State private var pendingBookingID: String?
    @State private var selectedBooking: BookingSummary?
    @State private var loadGeneration = UUID()
    @Environment(\.scenePhase) private var scenePhase

    private var filteredBookings: [BookingSummary] {
        bookings.filter { booking in
            if let taskFilter, !(booking.operationTasks ?? []).contains(where: { $0.key == taskFilter }) { return false }
            if mineOnly && (myMemberID == nil || booking.managerID != myMemberID) { return false }
            let state = operationalStatus(booking)
            guard archiveOnly == state.isCompleted, filter.matches(state) else { return false }
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            return query.isEmpty || [booking.id, booking.clientName ?? "", booking.pilgrimID ?? "", booking.bookingDisplayNumber ?? "", booking.bookingNumber.map { String($0) } ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted { a,b in
            let at = a.operationTasks ?? [], bt = b.operationTasks ?? []
            let ap = at.map(\.priority).min() ?? 99, bp = bt.map(\.priority).min() ?? 99
            if ap != bp { return ap < bp }
            let ad = at.compactMap(\.dueAt).min() ?? "9999", bd = bt.compactMap(\.dueAt).min() ?? "9999"
            return ad == bd ? a.createdAt > b.createdAt : ad < bd
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showPlanning, let owner = auth.user?.login {
                BusinessTourPlanningView(owner: owner, section: $planningSection, openIndividual: openIndividual)
                    .id(owner)
            } else if showRequests { ConciergeRequestsView(embedded: true, externalSearch: search, rootPills: AnyView(rootPills)) }
            else if showOffers { BusinessOffersView(rootPills: AnyView(rootPills), search: search) }
            else if layout.supportsTwoPaneWorkspace { desktopWorkspace }
            else { compactList }
        }
        .background(BusinessDesign.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selectedBooking) { booking in
            if !layout.supportsTwoPaneWorkspace && !showPlanning { BookingDetailView(bookingID: booking.id, initialSummary: booking) }
        }
        .onAppear { applyFilterRequest(); applyRequests() }
        .onChange(of: navigation.openRequests) { _, _ in applyRequests() }
        .onChange(of: navigation.bookingFilterRequest) { _, _ in applyFilterRequest() }
        .task { if BusinessNotificationRoute.pendingOffer != nil { showPlanning = false; showRequests = false; showOffers = true }; myMemberID = (try? await APIClient.shared.businessProfile())?.id; await load(); openPendingBooking() }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingOpen)) { notification in
            showPlanning = false; showRequests = false; showOffers = false
            pendingBookingID = notification.object as? String
            Task { await load(); openPendingBooking() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessOfferOpen)) { _ in showPlanning = false; showRequests = false; showOffers = true; search = "" }
        .onChange(of: scenePhase) { _, phase in if phase == .active { if BusinessNotificationRoute.pendingOffer != nil { showPlanning = false; showRequests = false; showOffers = true }; openPendingBooking() } }
        .onReceive(NotificationCenter.default.publisher(for: .iumrahBusinessBookingChanged)) { _ in Task { await load() } }
        .refreshable { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .onChange(of: taskFilter) { _, _ in if layout.supportsTwoPaneWorkspace { selectedBooking = filteredBookings.first } }
        .onChange(of: mineOnly) { _, _ in if layout.supportsTwoPaneWorkspace { selectedBooking = filteredBookings.first } }
        .onChange(of: archiveOnly) { _, _ in
            if layout.supportsTwoPaneWorkspace { selectedBooking = filteredBookings.first }
        }
        .onChange(of: filter) { _, _ in
            guard layout.supportsTwoPaneWorkspace else { return }
            if let selectedBooking,
               !filteredBookings.contains(where: { $0.id == selectedBooking.id }) {
                self.selectedBooking = filteredBookings.first
            }
        }

    }

    private var rootPills: some View {
        VStack(spacing: 12) {
            Button { showPlanning = true; selectedBooking = nil } label: {
                Label("Группы и продукты", systemImage: "chevron.left").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).padding(.horizontal, BusinessDesign.Space.page)
            BusinessHeaderPills(labels: ["Поездки", "Предложения", "Заявки", "Архив"],
                                selected: showOffers ? 1 : showRequests ? 2 : archiveOnly ? 3 : 0) { value in
                showOffers = value == 1; showRequests = value == 2; archiveOnly = value == 3
                filter = .all; taskFilter = nil; mineOnly = false; search = ""; selectedBooking = nil
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(BusinessDesign.muted)
                TextField("Имя, номер, iumrah ID", text: $search).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
                }
            }
            .businessInputSurface().padding(.horizontal, BusinessDesign.Space.page)
        }
    }
    private func openIndividual(_ archive: Bool) {
        showPlanning = false; showOffers = false; showRequests = false; archiveOnly = archive
        filter = .all; taskFilter = nil; mineOnly = false; search = ""; selectedBooking = layout.supportsTwoPaneWorkspace ? filteredBookings.first : nil
    }
    private func applyRequests() { if navigation.openRequests { showPlanning = false; showRequests = true; showOffers = false; archiveOnly = false; search = ""; navigation.openRequests = false } }
    private func applyFilterRequest() {
        guard let raw = navigation.bookingFilterRequest else { return }
        navigation.bookingFilterRequest = nil
        showPlanning = false; search = ""; showRequests = false; showOffers = false; taskFilter = nil; mineOnly = false; filter = BookingListFilter(rawValue: raw) ?? .all
        archiveOnly = filter == .completed || filter == .cancelled
    }
    private func openPendingBooking() {
        guard let id = pendingBookingID ?? BusinessNotificationRoute.pendingBooking,
              let booking = bookings.first(where: { $0.id == id }) else { return }
        showPlanning = false; showRequests = false; showOffers = false; archiveOnly = operationalStatus(booking).isCompleted; filter = .all; taskFilter = nil; mineOnly = false; search = ""; selectedBooking = booking
        pendingBookingID = nil; BusinessNotificationRoute.pendingBooking = nil
    }

    private var compactList: some View {
        bookingsList(showsChevron: true)
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
    }

    private var desktopWorkspace: some View {
        HStack(spacing: 0) {
            bookingsList(showsChevron: false)
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .frame(width: layout.listPaneWidth)
                .background(BusinessDesign.background)

            Divider()

            Group {
                if let selectedBooking {
                    BusinessAdaptivePaneHost {
                        BookingDetailView(bookingID: selectedBooking.id, initialSummary: selectedBooking)
                    }
                    .id(selectedBooking.id)
                } else if !filteredBookings.isEmpty {
                    ContentUnavailableView(
                        "Выберите бронирование",
                        systemImage: "suitcase.rolling",
                        description: Text("Детали поездки откроются здесь, не закрывая список.")
                    )
                } else {
                    ContentUnavailableView(
                        "Бронирований нет",
                        systemImage: "suitcase.rolling",
                        description: Text("В этой категории сейчас нет поездок.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(BusinessDesign.background)
        }
    }

    private func bookingsList(showsChevron: Bool) -> some View {
        List {
            BusinessRootMasthead(section: .bookings, pills: AnyView(rootPills), onRefresh: { Task { await load() } })
                .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
            if !archiveOnly {
                Section {
                    Button { navigation.showConfigurator() } label: { Text("Новое бронирование") }
                        .buttonStyle(BusinessActionStyle()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    NavigationLink { UmrahBuilderView(owner: auth.user?.login ?? "", embedded: true) } label: {
                        BusinessOperatorRow(title: "Черновики и конструктор", subtitle: "Индивидуальные пакеты", symbol: "tray")
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 18))
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
            }
            filterBar
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 8, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if loading && bookings.isEmpty { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden) }
            if let error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("Повторить") { Task { await load() } }
                }
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }

            if filteredBookings.isEmpty && hasLoadedBookings && !loading {
                ContentUnavailableView("Бронирований нет", systemImage: "suitcase.rolling", description: Text("В этой категории сейчас нет поездок."))
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            ForEach(filteredBookings) { booking in
                Button { selectedBooking = booking } label: {
                  VStack(alignment: .leading, spacing: 4) {
                    BookingRow(booking: booking, showsChevron: showsChevron, showsTask: true)
                  }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(layout.supportsTwoPaneWorkspace && selectedBooking?.id == booking.id ? .isSelected : [])
                    .listRowInsets(EdgeInsets(top: 7, leading: 18, bottom: 7, trailing: 18))
                    .listRowBackground(
                        layout.supportsTwoPaneWorkspace && selectedBooking?.id == booking.id
                            ? BusinessDesign.secondarySurface.opacity(0.72)
                            : Color.clear
                    )
                    .listRowSeparator(.hidden)
                    .contextMenu { Button("Открыть") { selectedBooking = booking } }
            }
        }
    }

    private var operationsQueue: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Требуют внимания").font(.headline); Spacer(); if taskFilter != nil { Button("Все задачи") { taskFilter = nil; filter = .all } } }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(expandQueue ? ["availability","receipt","payment","documents","ticket_purchase","departure","trip","cancellation","refund","finance_close","unassigned"] : ["availability","receipt","payment","documents"], id: \.self) { key in
                    let count = bookings.filter { (!mineOnly || (myMemberID != nil && $0.managerID == myMemberID)) && ($0.operationTasks ?? []).contains { $0.key == key } }.count
                    Button { taskFilter = taskFilter == key ? nil : key; filter = .all; search = "" } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hasLoadedBookings ? "\(count)" : "—").font(.title2.bold()).monospacedDigit()
                            Text(BookingOperationTask(key: key, priority: 0, dueAt: nil).title).font(.caption).lineLimit(2)
                        }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(10)
                            .foregroundStyle(taskFilter == key ? BusinessDesign.onAccent : BusinessDesign.ink)
                            .background(taskFilter == key ? BusinessDesign.accent : BusinessDesign.card, in: RoundedRectangle(cornerRadius: 22))
                    }.buttonStyle(.plain).accessibilityAddTraits(taskFilter == key ? .isSelected : [])
                }
            }
            Button {
                expandQueue.toggle()
                if !expandQueue, let taskFilter, !["availability", "receipt", "payment", "documents"].contains(taskFilter) { self.taskFilter = nil }
            } label: { Text(expandQueue ? "Свернуть задачи" : "Все категории задач") }.buttonStyle(BusinessActionStyle(primary: false))
            Toggle("Только мои бронирования", isOn: $mineOnly).font(.caption).disabled(myMemberID == nil)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BookingListFilter.allCases.filter { item in
                    archiveOnly ? [.all, .completed, .cancelled].contains(item) : ![.completed, .cancelled].contains(item)
                }) { item in
                    Button {
                        withAnimation(.snappy(duration: 0.24)) { filter = item; taskFilter = nil }
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.title)
                            let count = bookings.filter { archiveOnly == operationalStatus($0).isCompleted && item.matches(operationalStatus($0)) }.count
                            if item != .all && count > 0 {
                                Text("\(count)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .frame(height: 20)
                                    .background(BusinessDesign.secondarySurface, in: Capsule())
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BusinessDesign.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(filter == item ? BusinessDesign.secondarySurface : Color.clear, in: Capsule())
                        .overlay { Capsule().strokeBorder(BusinessDesign.line, lineWidth: 0.7) }
                        .accessibilityAddTraits(filter == item ? .isSelected : [])
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func operationalStatus(_ booking: BookingSummary) -> TripStatus {
        if let raw = booking.operationStatus, let value = TripStatus(rawValue: raw) { return value }
        switch booking.status {
        case .availabilityCheck: return .availabilityCheck
        case .paymentPending: return .paymentPending
        case .bookingConfirmed: return .bookingConfirmed
        case .readyToTravel: return .readyToTravel
        case .inTrip: return .inTrip
        case .completed: return .completed
        case .cancelled: return .cancelled
        }
    }

    @MainActor private func load() async {
        let generation = UUID()
        loadGeneration = generation
        if bookings.isEmpty { loading = true }
        defer { if loadGeneration == generation { loading = false } }
        error = nil
        do {
            let incoming = try await APIClient.shared.bookings()
            guard !Task.isCancelled, loadGeneration == generation else { return }
            bookings = incoming
            hasLoadedBookings = true
            if layout.supportsTwoPaneWorkspace && !showPlanning {
                if let selectedBooking,
                   bookings.contains(where: { $0.id == selectedBooking.id }) {
                    self.selectedBooking = bookings.first(where: { $0.id == selectedBooking.id })
                } else {
                    selectedBooking = filteredBookings.first
                }
            }
        } catch {
            guard !Task.isCancelled, loadGeneration == generation else { return }
            self.error = error.localizedDescription
        }
    }

}
