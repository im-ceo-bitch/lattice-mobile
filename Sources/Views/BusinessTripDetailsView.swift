import SwiftUI

/// Full component cards, rendered directly in the trip workspace. No detail links.
struct BusinessTripDetailsView: View {
    let snapshot: BusinessTripDetails
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            Text("Состав путешествия").font(BusinessDesign.TypeStyle.section)
            Text("Сохранённый выбор клиента или менеджера. Наличие и цена требуют актуальной проверки.")
                .font(.footnote).foregroundStyle(.secondary)
            if snapshot.cards.isEmpty {
                ContentUnavailableView("Нет данных компонентов", systemImage: "suitcase", description: Text("В этой версии пакета детали не сохранены."))
            }
            ForEach(snapshot.cards) { component in BusinessTripComponentCard(component: component) }
        }
    }
}

private struct BusinessTripComponentCard: View {
    let component: BusinessTripDetails.Component
    private var icon: String {
        switch component.id {
        case "outbound": return "airplane.departure"
        case "inbound": return "airplane.arrival"
        case "roundtrip": return "airplane"
        case "makkah", "madinah": return "bed.double"
        case "transfer": return "car.side"
        case "visa": return "person.text.rectangle"
        case "guide": return "person.2"
        case "esim": return "simcard"
        case "train": return "tram"
        case "meals": return "fork.knife"
        default: return "map"
        }
    }
    private var isHotel: Bool { component.id == "makkah" || component.id == "madinah" }
    private var remoteImage: URL? {
        guard let raw = component.imageURL, let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isHotel, let url = remoteImage {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { ZStack { BusinessDesign.secondarySurface; Image(systemName: "building.2").font(.largeTitle).foregroundStyle(.secondary) } }
                }.frame(height: 164).frame(maxWidth: .infinity).clipped()
            }
            VStack(alignment: .leading, spacing: 14) {
                Label(component.title, systemImage: icon).font(BusinessDesign.TypeStyle.title)
                if !component.subtitle.isEmpty {
                    HStack(alignment: .center, spacing: 12) {
                        if component.route != nil, let url = remoteImage {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFit() }
                                else { Image(systemName: "airplane").foregroundStyle(.secondary) }
                            }.frame(width: 44, height: 38)
                        }
                        Text(component.subtitle).font(.headline).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let route = component.route { routeView(route) }
                if let segments = component.segments, !segments.isEmpty {
                    ForEach(segments.indices, id: \.self) { index in
                        Divider()
                        segmentView(segments[index], index: index)
                    }
                } else if component.route != nil {
                    Text("Подробные сегменты и классы не сохранены в этой версии пакета.").font(.caption).foregroundStyle(.secondary)
                }
                if !component.fields.isEmpty {
                    Divider()
                    ForEach(component.fields.indices, id: \.self) { index in
                        let item = component.fields[index]
                        detailLine(item.label, item.value)
                    }
                }
                if !component.prices.isEmpty {
                    Divider()
                    ForEach(component.prices.indices, id: \.self) { index in
                        let price = component.prices[index]
                        HStack(alignment: .firstTextBaseline) {
                            Text(price.label.isEmpty ? "Стоимость" : price.label).font(.subheadline).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(price.amountUsd, format: .currency(code: "USD")).font(.title3.bold()).monospacedDigit()
                        }
                    }
                } else if component.route == nil && !isHotel && component.fields.isEmpty {
                    Text("Подробности не сохранены.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(18)
        }.frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }
    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(value).font(.subheadline.weight(.medium)).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }
    private func routeView(_ route: BusinessTripDetails.Route) -> some View {
        HStack(alignment: .center, spacing: 12) {
            endpoint(route.origin, time: route.departure, leading: true)
            Image(systemName: "airplane").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            endpoint(route.destination, time: route.arrival, leading: false)
        }.frame(maxWidth: .infinity)
    }
    private func endpoint(_ airport: String, time: String, leading: Bool) -> some View {
        VStack(alignment: leading ? .leading : .trailing, spacing: 5) {
            Text(airport.isEmpty ? "—" : airport).font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text(timeLabel(time, airport: airport)).font(.subheadline.weight(.semibold)).multilineTextAlignment(leading ? .leading : .trailing)
        }.frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
    }
    private func segmentView(_ s: BusinessTripDetails.Segment, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Сегмент \(index + 1) · " + [s.airline, s.flightNumber].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")).font(.subheadline.bold())
            detailLine("Маршрут", [s.origin, s.destination].compactMap { $0 }.joined(separator: " → "))
            if let departure = s.departureAt, !departure.isEmpty { detailLine("Вылет", timeLabel(departure, airport: s.origin ?? "")) }
            if let arrival = s.arrivalAt, !arrival.isEmpty { detailLine("Прилёт", timeLabel(arrival, airport: s.destination ?? "")) }
            if let cabin = s.cabin, !cabin.isEmpty { detailLine("Класс", cabin) }
            if let aircraft = s.aircraft, !aircraft.isEmpty { detailLine("Самолёт", aircraft) }
            if let terminal = s.originTerminal, !terminal.isEmpty { detailLine("Терминал вылета", terminal) }
            if let terminal = s.destinationTerminal, !terminal.isEmpty { detailLine("Терминал прилёта", terminal) }
        }
    }
    private func timeLabel(_ raw: String, airport: String) -> String {
        guard !raw.isEmpty else { return "Время не сохранено" }
        let uz = ["TAS","FEG","NMA","AZN","SKD","BHK","KSQ","TMJ","UGC","NCU"]
        let sa = ["JED","MED","RUH","DMM","TIF","YNB"]
        guard let zone = TimeZone(identifier: uz.contains(airport) ? "Asia/Tashkent" : sa.contains(airport) ? "Asia/Riyadh" : ""), let date = UmrahPackageDraft.date(raw), raw.contains("T"), raw.hasSuffix("Z") || raw.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) != nil else { return raw }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ru_RU"); formatter.timeZone = zone; formatter.dateFormat = "dd MMM, HH:mm"
        return formatter.string(from: date)
    }
}

struct BusinessOfferCustomerView: View {
    let detail: BusinessOfferDetail
    @State private var booking: BookingDetailResponse?
    @State private var loading = false
    @State private var error: String?
    private var staffDraft: UmrahPackageDraft? {
        guard !detail.offer.isClientSaved, !detail.editorDraft.isEmpty else { return nil }
        return try? JSONDecoder().decode(UmrahPackageDraft.self, from: Data(detail.editorDraft.utf8))
    }
    private var contactName: String {
        if let pilgrim = booking?.pilgrim { return pilgrim.displayName }
        if let name = booking?.booking.clientName, !name.isEmpty { return name }
        if let draft = staffDraft { return [draft.clientName, draft.lastName ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
        return ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            VStack(alignment: .leading, spacing: 14) {
                Label(contactName.isEmpty ? "Контакты не предоставлены" : contactName, systemImage: "person.crop.circle").font(BusinessDesign.TypeStyle.title)
                if detail.offer.isClientSaved && booking == nil {
                    Text("Сохранение пакета не требует регистрации. Личность владельца не подтверждена; имя и телефон не были сохранены вместе с этим пакетом.").font(.subheadline).foregroundStyle(.secondary)
                } else if booking == nil && staffDraft != nil {
                    Text("Контакты из черновика менеджера, если были внесены.").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                line("Имя", contactName)
                line("Телефон", booking?.pilgrim?.phone ?? staffDraft?.phone ?? "")
                line("Email", booking?.pilgrim?.email ?? staffDraft?.email ?? "")
                line("iumrah ID", booking?.checkout?.iumrahID ?? "")
                if let pilgrim = booking?.pilgrim { line("ID паломника", pilgrim.id) }
                line("Язык", ["ru":"Русский","uz":"O‘zbekcha","uz-cyrl":"Ўзбекча","en":"English","tr":"Türkçe"][detail.offer.lang] ?? detail.offer.lang)
                if let pilgrim = booking?.pilgrim { line("Всего поездок", String(pilgrim.totalTrips)) }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if let error { Text(error).font(.caption).foregroundStyle(.red); Button("Повторить") { Task { await load() } }.buttonStyle(BusinessActionStyle(primary: false)) }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).businessCard()
            VStack(alignment: .leading, spacing: 12) {
                Label("Паломники", systemImage: "person.2").font(BusinessDesign.TypeStyle.title)
                line("Всего", String(detail.offer.travelers))
                if let snapshot = detail.tripDetails {
                    if let n = snapshot.adults { line("Взрослые", String(n)) }
                    if let n = snapshot.children { line("Дети", String(n)) }
                    if let n = snapshot.infants { line("Младенцы", String(n)) }
                    if let n = snapshot.rooms { line("Номеров", String(n)) }
                }
                if let travelers = booking?.checkout?.travelers, !travelers.isEmpty {
                    ForEach(travelers) { person in
                        Divider()
                        line("Паломник \(person.position)", [person.firstName, person.lastName].filter { !$0.isEmpty }.joined(separator: " "))
                        line("Телефон", person.phone)
                        line("Email", person.email)
                    }
                } else { Text("Персональные данные пассажиров не предоставлены в этом пакете.").font(.caption).foregroundStyle(.secondary) }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading).businessCard()
        }.task(id: detail.offer.bookingID) { await load() }
    }
    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary); Spacer(minLength: 10)
            Text(value.isEmpty ? "Не предоставлено" : value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.subheadline)
    }
    @MainActor private func load() async {
        guard let id = detail.offer.bookingID else { return }; loading = true; defer { loading = false }
        do { booking = try await APIClient.shared.bookingDetail(id: id); error = nil }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
