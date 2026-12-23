import SwiftUI

enum AgencySalesPresentation {
    static func money(_ cents: Int) -> String {
        AgencySalesContract.dollars(cents).formatted(.currency(code: "USD"))
    }
    static func day(_ seconds: Int) -> String {
        AgencySalesContract.date(seconds).formatted(date: .abbreviated, time: .omitted)
    }
    static func moment(_ seconds: Int) -> String {
        AgencySalesContract.date(seconds).formatted(date: .abbreviated, time: .shortened)
    }
    static func room(_ raw: String) -> String {
        ["unspecified": "Не указано", "": "Не указано", "together": "Вместе", "separate": "Раздельно"][raw] ?? "Не указано"
    }
    static func service(_ raw: String) -> String {
        ["flight_roundtrip": "Перелёт туда и обратно", "flight_outbound": "Перелёт туда",
         "makkah_hotel": "Отель в Мекке", "madinah_hotel": "Отель в Медине", "visa": "Виза",
         "transfers": "Транспорт", "accompaniment": "Сопровождение", "meals": "Питание",
         "ziyarat_makkah": "Зиярат в Мекке", "ziyarat_madinah": "Зиярат в Медине", "esim": "eSIM",
         "train": "Поезд", "insurance": "Страхование", "care": "Care"][raw] ?? raw
    }
    static func policy(_ raw: String) -> String {
        ["supplier_tariff": "Условия тарифа поставщика", "visa_submission": "Условия после подачи визы",
         "transfer_24h": "Условия трансфера (24 ч)", "full_before_service": "Условия до оказания услуги",
         "service_terms": "Условия услуги"][raw] ?? "Условия Kepler: " + raw
    }
}

struct AgencySeatsCard: View {
    @Environment(\.agencyBrand) private var brand
    let group: AgencySalesContract.Group
    let breakdown: AgencySalesContract.Snapshot.SeatBreakdown?
    let compact: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !compact { Text("Места по реестру").font(BusinessDesign.TypeStyle.section) }
            HStack(alignment: .firstTextBaseline) {
                Text(String(group.free)).font(compact ? .title2.weight(.bold) : .largeTitle.weight(.bold)).monospacedDigit()
                Text("свободно из " + String(group.capacity)).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                Spacer(minLength: 0)
            }
            ProgressView(value: Double(group.occupied), total: Double(group.capacity)).tint(brand.hex == nil ? BusinessDesign.ink : brand.tint)
                .accessibilityLabel("Удерживается или занято " + String(group.occupied) + " из " + String(group.capacity))
            if let breakdown {
                if compact {
                    Text("Подтверждено " + String(breakdown.confirmed) + " · резерв " + String(breakdown.held))
                        .font(.caption).foregroundStyle(BusinessDesign.muted)
                } else {
                    LabeledContent("Подтверждённые места", value: String(breakdown.confirmed))
                    LabeledContent("Временные резервы", value: String(breakdown.held))
                    LabeledContent("Свободно по реестру", value: String(breakdown.free))
                }
            } else {
                Text("Разбивка мест не подтверждена").font(.caption).foregroundStyle(BusinessDesign.muted)
            }
        }
        .modifier(AgencySeatsSurface(compact: compact))
        .accessibilityElement(children: .contain)
    }
    private struct AgencySeatsSurface: ViewModifier {
        let compact: Bool
        func body(content: Content) -> some View {
            if compact { content }
            else { content.padding(BusinessDesign.Size.controlInset).businessCard() }
        }
    }
}

struct AgencyPriceCard: View {
    let price: AgencySalesContract.Price
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Стоимость · Kepler").font(BusinessDesign.TypeStyle.section)
            Text(AgencySalesPresentation.money(price.total)).font(.largeTitle.weight(.bold)).monospacedDigit()
                .minimumScaleFactor(0.8)
            Text(AgencySalesPresentation.money(price.perPerson) + " на человека · " + String(price.travelers) + " чел.")
                .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            LabeledContent("Категория", value: price.tier.title)
            LabeledContent("Размещение", value: String(price.rooms) + " ном. · Мекка " + String(price.makkahNights) + " / Медина " + String(price.madinahNights) + " ноч.")
            Divider()
            ForEach(price.components) { line in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(AgencySalesPresentation.service(line.code), value: AgencySalesPresentation.money(line.amount))
                    Text(AgencySalesPresentation.policy(line.policy)).font(.caption).foregroundStyle(BusinessDesign.muted)
                }
            }
            Divider()
            LabeledContent("Услуги", value: AgencySalesPresentation.money(price.services))
            LabeledContent("Сопровождение платформы", value: AgencySalesPresentation.money(price.support9))
            LabeledContent("Платёжная комиссия", value: AgencySalesPresentation.money(price.payment2))
            if price.rounding != 0 { LabeledContent("Округление", value: AgencySalesPresentation.money(price.rounding)) }
            Text("Суммы получены из сохранённого расчёта сервера. Условия отмены требуют отдельной проверки; возврат здесь не выполняется.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }
}

struct AgencyChannelsCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Каналы продаж").font(.headline)
            LabeledContent("Офис", value: "Тестовый контур")
            LabeledContent("Сайт агентства", value: "Не подключён")
            LabeledContent("Marketplace", value: "Не подключён")
            LabeledContent("Посредники", value: "Не подключены")
            Text("Управление каналами и лист ожидания требуют отдельных серверных контрактов. Здесь нет переключателей, создающих фиктивный остаток.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
}
