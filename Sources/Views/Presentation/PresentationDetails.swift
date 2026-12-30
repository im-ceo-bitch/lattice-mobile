import SwiftUI

struct PresentationDetails: View {
    let trip: DemoTrip
    @Binding var preview: PresentationDocument?
    @Environment(\.agencyBrand) private var brand

    var body: some View {
        switch trip.next {
        case "plan": itinerary
        case "sale":
            passenger
            itinerary
        case "advance", "balance": payment
        case "order":
            request
            payment
        case "approve", "pay", "reconcile":
            supplierSummary
            services
        case "documents", "gather", "depart", "return":
            meeting
            documents
            if !trip.orders.isEmpty { disclosure }
        case "audit", "close", nil:
            financialResult
            accounts
            disclosure
            documents
        default:
            Text("Воспользуйтесь меню выезда для обновления.").foregroundStyle(BusinessDesign.muted)
        }
    }

    private var itinerary: some View {
        panel {
            Label("Ташкент — Джидда", systemImage: "airplane.departure")
                .font(.headline)
            field("Мекка", "2 ночи")
            field("Медина", "1 ночь")
            Label("Медина — Ташкент", systemImage: "airplane.arrival")
                .font(.headline)
            if trip.startDay > 0 {
                field("Отправление", PresentationCopy.date(trip.startDay))
                field("Возвращение", PresentationCopy.date(trip.endDay))
            }
            BusinessInlineDivider()
            field("Мест в группе", "50")
            field("За одного гостя", PresentationCopy.usd(PresentationCopy.packageMinor), emphasis: true)
        }
    }

    private var passenger: some View {
        panel {
            Label("Aziz Karimov", systemImage: "person.crop.rectangle").font(BusinessDesign.TypeStyle.title)
            field("Учебный паспорт", "DEMO12567")
            field("Дата рождения", "10 марта 1985")
            field("Гражданство", "Узбекистан")
            field("Действителен до", "18 февраля 2036")
        }
    }

    private var payment: some View {
        panel {
            guest
            BusinessInlineDivider()
            field("Стоимость пакета", PresentationCopy.usd(PresentationCopy.packageMinor))
            field("Получено", PresentationCopy.usd(trip.paidMinor))
            field("Осталось внести", PresentationCopy.usd(PresentationCopy.packageMinor - trip.paidMinor), emphasis: true)
        }
    }

    @ViewBuilder private var guest: some View {
        Text("Aziz Karimov").font(BusinessDesign.TypeStyle.title)
        if !trip.reference.isEmpty {
            Text("Комфорт · Бронь " + trip.reference)
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            Button { preview = .traveler } label: {
                Label("Анкета клиента · PDF", systemImage: "person.text.rectangle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(brand.tint)
                    .frame(minHeight: BusinessDesign.Size.tap)
            }
            .buttonStyle(.plain).accessibilityIdentifier("demo.pdf.traveler")
        }
    }

    private var request: some View {
        panel {
            Text("Услуги для группы").font(BusinessDesign.TypeStyle.title)
            Text("Перелёт, отели в Мекке и Медине, виза, автобус, гид, завтраки и зиярат.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
                .fixedSize(horizontal: false, vertical: true)
            BusinessInlineDivider()
            if trip.mode == .iumrah {
                field("Лимит владельца", PresentationCopy.usd(110_000))
            }
            if trip.mode == .hybrid {
                field("Напрямую", PresentationCopy.usd(79_000))
                field("Через iUmrah", PresentationCopy.usd(21_000))
            }
            field("Стоимость услуг", PresentationCopy.usd(100_000), emphasis: true)
        }
    }

    private var supplierSummary: some View {
        let direct = trip.orders.filter { $0.route == "manual" }.reduce(0) { $0 + $1.amountMinor }
        let platform = trip.orders.filter { $0.route == "iumrah" }.reduce(0) { $0 + $1.amountMinor }
        let fee = trip.heldMinor > 0 ? trip.heldMinor - platform : (platform + 99) / 100
        return panel {
            if trip.next == "approve" {
                Label("Hijaz Services", systemImage: "building.2").font(BusinessDesign.TypeStyle.title)
                field("Заказчик", "Safa Umrah")
                field("Получено заказов", String(trip.orders.filter { $0.status == "pending" }.count))
                field("К подтверждению", PresentationCopy.usd(platform), emphasis: true)
            } else {
                if direct > 0 {
                    field(trip.heldMinor > 0 ? "Уже оплачено напрямую" : "Напрямую", PresentationCopy.usd(direct))
                }
                if platform > 0 {
                    field("iUmrah Pay", PresentationCopy.usd(platform))
                    field(trip.heldMinor > 0 ? "Комиссия" : "Комиссия 1%", PresentationCopy.usd(fee))
                }
                BusinessInlineDivider()
                if trip.heldMinor > 0 {
                    field("В резерве", PresentationCopy.usd(trip.heldMinor), emphasis: true)
                    field("Свободно на счёте", PresentationCopy.usd(trip.bankMinor - trip.heldMinor))
                } else {
                    field("Итого", PresentationCopy.usd(platform + direct + fee), emphasis: true)
                    field("На счёте", PresentationCopy.usd(trip.bankMinor))
                }
            }
        }
    }

    private var services: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            ForEach(trip.orders) { order in
                if order.component != trip.orders.first?.component { BusinessInlineDivider() }
                service(order)
            }
        }
        .padding(.vertical, BusinessDesign.Space.xs)
    }

    private func service(_ order: DemoOrder) -> some View {
        let component = AgencyDepartureWork.Component(rawValue: order.component)
        let title = component == .hotel ? "Отели" : (component?.title ?? "Услуга")
        let route = order.route == "manual" ? "Напрямую" : "iUmrah"
        return VStack(alignment: .leading, spacing: 4) {
            field(title, PresentationCopy.usd(order.amountMinor), emphasis: true)
            Text(route + " · " + status(order.status))
                .font(.subheadline)
                .foregroundStyle(order.status == "pending" ? brand.tint : BusinessDesign.muted)
                .fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    private func status(_ value: String) -> String {
        switch value {
        case "recorded": return "Счёт внесён"
        case "pending": return "Ожидает ответа"
        case "confirmed": return "Подтверждено"
        case "reserved": return "Деньги в резерве"
        case "paid": return "Оплачено"
        default: return "Уточняется"
        }
    }

    private var disclosure: some View {
        DisclosureGroup {
            services
        } label: {
            Text("Расходы по услугам").font(.headline)
        }
        .padding(BusinessDesign.Size.controlInset)
        .businessCard()
    }

    private var meeting: some View {
        panel {
            guest
            BusinessInlineDivider()
            if trip.next == "documents" {
                field("Мекка", "Номер 101")
                field("Медина", "Номер 201")
                field("Оплачено услуг", String(trip.orders.filter { $0.status == "paid" }.count))
            } else {
                field("Место сбора", "Ташкент, терминал 2")
                field("Автобус", "01")
                field("Явка", trip.attended ? "1 из 1" : "Не отмечена")
            }
            BusinessInlineDivider()
            field("Дата в демо", PresentationCopy.date(trip.day))
            field("Вылет", PresentationCopy.date(trip.startDay), emphasis: trip.next == "depart")
            field("Возвращение", PresentationCopy.date(trip.endDay), emphasis: trip.next == "return")
        }
    }

    private var documents: some View {
        panel {
            Text("Документы · \(trip.documents) из 3").font(.headline)
            ForEach(PresentationDocument.travel) { file in
                if trip.documents == PresentationDocument.travel.count {
                    Button { preview = file } label: {
                        HStack(spacing: BusinessDesign.Space.sm) {
                            Label(file.title, systemImage: file.symbol)
                            Spacer(minLength: 0)
                            Text("PDF").font(.subheadline).foregroundStyle(BusinessDesign.muted)
                            Image(systemName: "chevron.forward").font(.subheadline)
                                .foregroundStyle(BusinessDesign.muted).accessibilityHidden(true)
                        }
                        .frame(minHeight: BusinessDesign.Size.tap)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Открыть учебный документ")
                    .accessibilityIdentifier("demo.pdf." + file.rawValue)
                } else {
                    Label(file.title, systemImage: file.symbol)
                        .foregroundStyle(BusinessDesign.muted)
                }
            }
        }
    }

    private var financialResult: some View {
        panel {
            if !trip.reference.isEmpty {
                Text("Бронь " + trip.reference + " · Aziz Karimov")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            }
            Text(PresentationCopy.usd(trip.profitMinor))
                .font(BusinessDesign.TypeStyle.hero)
                .accessibilityLabel("Прибыль " + PresentationCopy.usd(trip.profitMinor))
            Text("Прибыль за выезд").foregroundStyle(BusinessDesign.muted).accessibilityHidden(true)
            BusinessInlineDivider()
            field("Получено", PresentationCopy.usd(trip.paidMinor))
            field("Стоимость услуг", PresentationCopy.usd(trip.expenseMinor - trip.feeMinor))
            field("Комиссия", PresentationCopy.usd(trip.feeMinor))
            field("Всего расходов", PresentationCopy.usd(trip.expenseMinor), emphasis: true)
        }
    }

    private var accounts: some View {
        panel {
            Label(trip.next == "audit" ? "Перед сверкой" : "Остатки сверены",
                  systemImage: trip.next == "audit" ? "checklist" : "checkmark.circle")
                .font(.headline)
            field("Наличные", PresentationCopy.usd(trip.cashMinor))
            field("Банковский счёт", PresentationCopy.usd(trip.bankMinor))
            Text("Начальный остаток на счёте " + PresentationCopy.usd(200_000) + " не входит в прибыль.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .monospacedDigit()
            .padding(BusinessDesign.Space.lg)
            .businessCard()
    }

    private func field(_ label: String, _ value: String, emphasis: Bool = false) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: BusinessDesign.Space.sm) {
                Text(label).fixedSize()
                Spacer(minLength: 0)
                Text(value).fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label).foregroundStyle(BusinessDesign.muted)
                Text(value)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(emphasis ? .headline : .body)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}
