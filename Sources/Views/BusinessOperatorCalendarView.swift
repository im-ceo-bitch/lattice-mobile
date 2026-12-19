import Foundation
import SwiftUI

/// Calendar based on the current authorized booking dates. These are planned
/// dates, not confirmed flight times or group departure events.
struct BusinessOperatorCalendarView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var bookings: [BookingSummary] = []
    @State private var selected = 0
    @State private var loading = false
    @State private var error: String?
    @State private var loaded = false
    @State private var generation = UUID()

    private struct Event: Identifiable {
        let booking: BookingSummary
        let date: String
        let outbound: Bool
        var id: String { booking.id + (outbound ? ":start" : ":end") }
    }

    private var visibleEvents: [Event] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        let result = bookings.filter {
            $0.status != .cancelled && $0.operationStatus != TripStatus.cancelled.rawValue
        }.flatMap { booking -> [Event] in
            [Event(booking: booking, date: String(booking.startDate.prefix(10)), outbound: true),
             Event(booking: booking, date: String(booking.endDate.prefix(10)), outbound: false)]
        }.filter { event in
            guard formatter.date(from: event.date) != nil else { return false }
            return selected == 0 ? event.date >= today : event.date < today
        }
        return result.sorted { selected == 0 ? $0.date < $1.date : $0.date > $1.date }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BusinessPageHeading(title: "Календарь", subtitle: "Плановые даты по бронированиям")
                    .padding(.horizontal, BusinessDesign.Space.page)
                BusinessHeaderPills(labels: ["Предстоящие", "История"], selected: selected) { selected = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    if loading && !loaded { ProgressView().frame(maxWidth: .infinity).padding() }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                        Button("Повторить") { Task { await reload() } }.padding(.bottom, 10)
                    }
                    if loaded && visibleEvents.isEmpty {
                        ContentUnavailableView("Нет поездок на эти даты", systemImage: "calendar")
                    }
                    ForEach(visibleEvents) { event in
                        NavigationLink {
                            BookingDetailView(bookingID: event.booking.id, initialSummary: event.booking, openingSection: 1)
                        } label: {
                            BusinessOperatorRow(
                                title: (event.outbound ? "Начало поездки" : "Возвращение") + " · " + event.date,
                                subtitle: (event.booking.clientName ?? "") + " · " +
                                    event.booking.originCode + " – " + event.booking.outboundDestination,
                                symbol: event.outbound ? "airplane.departure" : "airplane.arrival", chevron: false
                            )
                        }.buttonStyle(.plain)
                        BusinessInlineDivider()
                    }
                }
                .padding(.horizontal, BusinessDesign.Space.page)
            }
            .padding(.vertical, 18)
            .businessAdaptiveReadableWidth()
        }
        .background(BusinessDesign.background)
        .navigationTitle("Календарь").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
        .task { await reload() }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("iumrah.business.bookingOperationsChanged"))) { _ in
            Task { await reload() }
        }
    }

    @MainActor private func reload() async {
        let account = auth.user?.login
        guard account != nil else { return }
        let request = UUID()
        generation = request; loading = true
        defer { if generation == request { loading = false } }
        do {
            let result = try await APIClient.shared.bookings()
            guard !Task.isCancelled, generation == request, auth.user?.login == account else { return }
            bookings = result; loaded = true; error = nil
        } catch {
            guard !Task.isCancelled, generation == request, auth.user?.login == account else { return }
            self.error = loaded ? "Не удалось обновить календарь." : error.localizedDescription
        }
    }
}
