import SwiftUI
import UIKit

private struct AgencyPlanningField: View {
    let title: String
    var placeholder: String = ""
    @Binding var value: String
    var multiline = false
    var money = false
    var limit = 4096
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if multiline {
                TextField(placeholder.isEmpty ? title : placeholder, text: $value, axis: .vertical)
                    .lineLimit(3...6).padding(14)
                    .background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: BusinessDesign.Radius.compact, style: .continuous))
            } else {
                TextField(placeholder.isEmpty ? title : placeholder, text: $value)
                    .keyboardType(money ? .decimalPad : .default).businessInputSurface()
            }
            if value.utf8.count > limit {
                Text("Сократите поле до " + String(limit) + " байт.").font(.footnote).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .contain)
    }
}

/// Direct numeric entry as well as native stepper: arbitrary group sizes and
/// quantities do not require hundreds of taps. No authoritative inventory.
private struct AgencyCountField: View {
    let title: String
    @Binding var value: Int
    let bounds: ClosedRange<Int>
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                TextField(title, text: Binding(get: { String(value) }, set: { raw in
                    let digits = String(raw.filter { $0.isASCII && $0.isNumber }.prefix(8))
                    if let number = Int(digits) { value = min(max(number, bounds.lowerBound), bounds.upperBound) }
                    else if digits.isEmpty { value = bounds.lowerBound }
                }))
                .keyboardType(.numberPad).monospacedDigit().businessInputSurface()
                .accessibilityLabel(title)
                Stepper(value: $value, in: bounds) { EmptyView() }
                    .labelsHidden().accessibilityLabel(title)
            }
        }
    }
}

private struct AgencyPlanningSummary: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(BusinessDesign.muted)
            Text(value.isEmpty ? "Не указано" : value).font(.body).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AgencyPlanningHints: View {
    let hints: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Подсказки по заполнению").font(.headline)
            if hints.isEmpty {
                Text("Обязательные поля заполнены. Это не подтверждение поставщиков или цены.")
                    .font(.subheadline).foregroundStyle(BusinessDesign.muted)
            } else {
                ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                    Label(hint, systemImage: "exclamationmark.circle").font(.subheadline)
                        .foregroundStyle(BusinessDesign.muted)
                }
            }
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }
}

@MainActor
struct AgencyProductPlanForm: View {
    @Binding var plan: BusinessTourPlan
    let step: Int
    private let categories = BusinessPackageCategory.values
    @State private var hotelCity: String?
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            switch step {
            case 0: basics
            case 1: services
            case 2: terms
            default: overview
            }
        }
        .sheet(isPresented: Binding(get: { hotelCity != nil }, set: { if !$0 { hotelCity = nil } })) {
            if let city = hotelCity {
                AgencyHotelCatalogPicker(city: city) { hotel in
                    if city == "makkah" { plan.makkahHotel = hotel; plan.makkahHotelPlan = hotel.name }
                    else { plan.madinahHotel = hotel; plan.madinahHotelPlan = hotel.name }
                    if plan.source == .own { plan.source = .mixed }
                    hotelCity = nil
                }
            }
        }
    }
    private var basics: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Программа тура").font(BusinessDesign.TypeStyle.section)
            AgencyPlanningField(title: "Название продукта", placeholder: "Safa Comfort", value: $plan.name, limit: 2048)
            Picker("Комплектование", selection: $plan.source) {
                ForEach(BusinessPlanningSource.allCases) { option in Text(option.title).tag(option) }
            }
            Picker("Категория", selection: $plan.category) {
                ForEach(categories, id: \.self) { Text(BusinessPackageCategory.title($0)).tag($0) }
                if !categories.contains(plan.category) { Text(plan.category).tag(plan.category) }
            }
            AgencyPlanningField(title: "Город / аэропорт вылета", placeholder: "Ташкент · TAS", value: $plan.origin)
            AgencyCountField(title: "Ночей в Мекке", value: $plan.makkahNights, bounds: 0...90)
            AgencyCountField(title: "Ночей в Медине", value: $plan.madinahNights, bounds: 0...90)
            Text("Всего по программе: " + String(plan.nights) + " ночей").font(.headline)
            Text("Точные даты путешествия и перелёты определяются при создании выезда. Ночи не равны автоматически дням поездки.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
            if plan.source != .own {
                Text("Выбор модели задаёт требования к комплектованию. Подключение поставщика и его доступность ещё не подтверждены.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var services: some View {
        VStack(alignment: .leading, spacing: 16) {
            AgencyPlanningField(title: "Перелёт", placeholder: "Маршрут, рейс, предпочтения, багаж", value: $plan.flightPlan, multiline: true)
            Button { hotelCity = "makkah" } label: { Text("Выбрать отель Мекки из каталога") }.buttonStyle(BusinessActionStyle(primary: false))
            AgencyPlanningField(title: "Отель в Мекке", placeholder: "Категория, расположение, питание, номера", value: $plan.makkahHotelPlan, multiline: true)
                .onChange(of: plan.makkahHotelPlan) { _, value in if let selected = plan.makkahHotel, selected.name != value { plan.makkahHotel = nil } }
            if plan.madinahNights > 0 {
                Button { hotelCity = "madinah" } label: { Text("Выбрать отель Медины из каталога") }.buttonStyle(BusinessActionStyle(primary: false))
                AgencyPlanningField(title: "Отель в Медине", placeholder: "Категория, расположение, питание, номера", value: $plan.madinahHotelPlan, multiline: true)
                    .onChange(of: plan.madinahHotelPlan) { _, value in if let selected = plan.madinahHotel, selected.name != value { plan.madinahHotel = nil } }
            }
            Button { plan.transportPlan = "Групповой автобус · аэропорты, межгород и маршруты" } label: { Text("Групповой автобус") }.buttonStyle(BusinessActionStyle(primary: false))
            AgencyPlanningField(title: "Транспорт", placeholder: "Аэропорты, межгород и маршруты", value: $plan.transportPlan, multiline: true)
            AgencyPlanningField(title: "Виза", placeholder: "Услуга или не включено", value: $plan.visaPlan, multiline: true)
            AgencyPlanningField(title: "Гид", placeholder: "Формат сопровождения и языки", value: $plan.guidePlan, multiline: true)
            AgencyPlanningField(title: "Питание", placeholder: "Завтрак, полупансион, полный пансион", value: Binding(get: { plan.mealPlan ?? "" }, set: { plan.mealPlan = $0.isEmpty ? nil : $0 }))
            AgencyPlanningField(title: "Зияраты", placeholder: "Включённая программа", value: Binding(get: { plan.ziyaratPlan ?? "" }, set: { plan.ziyaratPlan = $0.isEmpty ? nil : $0 }), multiline: true)
            AgencyPlanningField(title: "Дополнительные зияраты", placeholder: "Дополнительная программа", value: Binding(get: { plan.additionalZiyaratPlan ?? "" }, set: { plan.additionalZiyaratPlan = $0.isEmpty ? nil : $0 }), multiline: true)
            AgencyPlanningField(title: "Другие услуги", value: $plan.inclusions, multiline: true)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var terms: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Валюта планирования", selection: $plan.currency) {
                Text("USD").tag("USD")
                if plan.currency != "USD" { Text(plan.currency + " · не поддерживается проверкой").tag(plan.currency) }
            }
            AgencyPlanningField(title: "Плановая цена на человека, " + plan.currency, placeholder: "1500", value: $plan.targetPrice, money: true)
            AgencyPlanningField(title: "Условия", placeholder: "Включённое, исключённое, порядок оплаты и отмены", value: $plan.conditions, multiline: true)
            Text("Это ориентир для планирования. Тарифы по комнатам, оплата, окончательная цена и коммерческие условия требуют подтверждения Kepler.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(plan.displayName.isEmpty ? "Новый продукт" : plan.displayName).font(BusinessDesign.TypeStyle.hero)
            VStack(alignment: .leading, spacing: 12) {
                AgencyPlanningSummary(label: "Тип и категория", value: plan.source.title + " · " + BusinessPackageCategory.title(plan.category))
                AgencyPlanningSummary(label: "Вылет", value: plan.origin)
                AgencyPlanningSummary(label: "Перелёт", value: plan.flightPlan)
                AgencyPlanningSummary(label: "Мекка · " + String(plan.makkahNights) + " ноч.", value: plan.makkahHotelPlan)
                if plan.madinahNights > 0 {
                    AgencyPlanningSummary(label: "Медина · " + String(plan.madinahNights) + " ноч.", value: plan.madinahHotelPlan)
                }
                AgencyPlanningSummary(label: "Транспорт", value: plan.transportPlan)
                AgencyPlanningSummary(label: "Визы", value: plan.visaPlan)
                AgencyPlanningSummary(label: "Гид", value: plan.guidePlan)
                AgencyPlanningSummary(label: "Питание", value: plan.mealPlan ?? "")
                AgencyPlanningSummary(label: "Зияраты", value: plan.ziyaratPlan ?? "")
                AgencyPlanningSummary(label: "Дополнительные зияраты", value: plan.additionalZiyaratPlan ?? "")
                AgencyPlanningSummary(label: "Дополнительно", value: plan.inclusions)
                AgencyPlanningSummary(label: "Плановая цена на человека", value: plan.targetPrice.isEmpty ? "" : plan.targetPrice + " " + plan.currency)
                AgencyPlanningSummary(label: "Условия", value: plan.conditions)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            AgencyPlanningHints(hints: AgencyPlanningContract.productHints(plan))
        }
    }
}

@MainActor
struct AgencyDeparturePlanForm: View {
    @Binding var plan: BusinessDeparturePlan
    let step: Int
    let validation: BusinessServerDepartureValidation?
    @State private var showFlights = false
    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.md) {
            switch step {
            case 0: dates
            case 1: resources
            case 2: terms
            default: overview
            }
        }
        .sheet(isPresented: $showFlights) {
            AgencyFlightCatalogPicker(start: plan.startDate, end: plan.endDate, originHint: plan.product.origin) { flight in
                plan.selectedFlight = flight; plan.flightResource = flight.summary
            }
        }
        .onChange(of: BusinessPlanningRules.wireDay(plan.endDate)) { _, value in
            if let flight = plan.selectedFlight, flight.inboundDay != value { plan.selectedFlight = nil; plan.flightResource = "" }
        }
        .environment(\.calendar, BusinessPlanningRules.calendar)
        .environment(\.timeZone, BusinessPlanningRules.calendar.timeZone)
    }

    private var dates: some View {
        VStack(alignment: .leading, spacing: 15) {
            AgencyPlanningSummary(label: "Программа · версия " + String(plan.product.revision),
                                  value: plan.product.displayName + " · " + String(plan.product.nights) + " ноч.")
            AgencyPlanningField(title: "Название выезда", placeholder: "Safa Comfort · январь", value: $plan.name, limit: 2048)
            DatePicker("Выезд", selection: Binding(get: { plan.startDate }, set: { plan.moveStart(to: $0) }), displayedComponents: .date)
            DatePicker("Возвращение", selection: $plan.endDate, displayedComponents: .date)
            if BusinessPlanningRules.day(plan.endDate) != plan.plannedEnd {
                Button("Вернуть дату по программе · " + BusinessPlanningRules.dateText(plan.plannedEnd)) { plan.endDate = plan.plannedEnd }
                    .font(.footnote.weight(.medium))
            }
            AgencyCountField(title: "Минимум участников", value: $plan.minimum, bounds: 0...1000)
            AgencyCountField(title: "Максимум участников", value: $plan.maximum, bounds: 0...1000)
            if plan.minimum > plan.maximum {
                Text("Минимум больше максимума. Исправьте значения перед проверкой.").font(.footnote).foregroundStyle(.secondary)
            }
            Text("Даты отображаются по календарю Саудовской Аравии. Вместимость — план, а не доступный остаток.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var resources: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Расчёт ресурсов").font(BusinessDesign.TypeStyle.section)
            if plan.capacityPlan != nil {
                AgencyCapacityPlanForm(plan: Binding(get: { plan.capacityPlan ?? BusinessCapacityPlan() },
                                                       set: { plan.capacityPlan = $0 }),
                                       target: plan.maximum, medina: plan.product.madinahNights > 0)
            } else {
                Button("Добавить расчёт вместимости") { plan.capacityPlan = BusinessCapacityPlan() }
                    .buttonStyle(BusinessActionStyle(primary: false))
            }
            VStack(alignment: .leading, spacing: 12) {
                Button { showFlights = true } label: { Text("Подобрать рейсы Ignav") }.buttonStyle(BusinessActionStyle(primary: false))
                if let flight = plan.selectedFlight { Text(flight.summary).font(.footnote).foregroundStyle(BusinessDesign.muted) }
                AgencyPlanningField(title: "Перелёт", placeholder: "План мест туда и обратно", value: $plan.flightResource, multiline: true)
                    .onChange(of: plan.flightResource) { _, value in if let selected = plan.selectedFlight, selected.summary != value { plan.selectedFlight = nil } }
                AgencyPlanningField(title: "Отели", placeholder: "План номерного фонда", value: $plan.hotelResource, multiline: true)
                AgencyPlanningField(title: "Транспорт", placeholder: "Маршруты, автобусы и места", value: $plan.transferResource, multiline: true)
                AgencyPlanningField(title: "Виза", placeholder: "План или не включено", value: $plan.visaResource, multiline: true)
                AgencyPlanningField(title: "Гид", placeholder: "Формат или не включено", value: $plan.guideResource, multiline: true)
                Text("Указывайте только описание требований. Не вводите паспорта, платежные реквизиты или личные данные паломников.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
        }
    }
    private var terms: some View {
        VStack(alignment: .leading, spacing: 15) {
            DatePicker("Дедлайн продаж", selection: $plan.salesDeadline, displayedComponents: .date)
            AgencyPlanningField(title: "Плановая цена на человека, " + plan.product.currency, placeholder: "Новый расчёт", value: $plan.targetPrice, money: true)
            AgencyPlanningField(title: "Ответственная роль", placeholder: "Например, менеджер группы", value: $plan.responsibleRole)
            Toggle("План прямого канала продаж", isOn: $plan.directSales)
            Text("Этот этап задаёт плановые условия. Продажа, лимиты канала, резерв мест, назначение сотрудника и платёж не выполняются.")
                .font(.footnote).foregroundStyle(BusinessDesign.muted)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(plan.displayName.isEmpty ? "Новый выезд" : plan.displayName).font(BusinessDesign.TypeStyle.hero)
            AgencyDepartureValidationCard(plan: plan, validation: validation)
            VStack(alignment: .leading, spacing: 12) {
                AgencyPlanningSummary(label: "Продукт · версия " + String(plan.product.revision), value: plan.product.displayName)
                AgencyPlanningSummary(label: "Даты", value: BusinessPlanningRules.dateText(plan.startDate) + " — " + BusinessPlanningRules.dateText(plan.endDate))
                AgencyPlanningSummary(label: "План вместимости", value: String(plan.minimum) + "–" + String(plan.maximum) + " мест")
                AgencyPlanningSummary(label: "Дедлайн", value: BusinessPlanningRules.dateText(plan.salesDeadline))
                AgencyPlanningSummary(label: "Цена по плану", value: plan.targetPrice.isEmpty ? "" : plan.targetPrice + " " + plan.product.currency)
                AgencyPlanningSummary(label: "Перелёт", value: plan.flightResource)
                AgencyPlanningSummary(label: "Отели", value: plan.hotelResource)
                AgencyPlanningSummary(label: "Транспорт", value: plan.transferResource)
                AgencyPlanningSummary(label: "Виза", value: plan.visaResource)
                AgencyPlanningSummary(label: "Гид", value: plan.guideResource)
                AgencyPlanningSummary(label: "Ответственная роль", value: plan.responsibleRole)
                AgencyPlanningSummary(label: "Канал", value: plan.directSales ? "Прямой (план)" : "Не выбран")
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            if let capacity = plan.capacityPlan, plan.maximum > 0 {
                BusinessCapacitySummary(plan: capacity, target: plan.maximum, medina: plan.product.madinahNights > 0)
            }
            AgencyPlanningHints(hints: AgencyPlanningContract.productHints(plan.product) + plan.scheduleIssues + plan.resourceIssues + plan.salesIssues)
        }
    }
}

private struct AgencyCapacityPlanForm: View {
    @Binding var plan: BusinessCapacityPlan
    let target: Int
    let medina: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Перелёты").font(.headline)
                AgencyCountField(title: "Мест туда", value: $plan.flightSeats, bounds: 0...1_000_000)
                AgencyCountField(title: "Мест обратно", value: $plan.returnSeats, bounds: 0...1_000_000)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            rooms("Мекка", value: $plan.makkah)
            if medina { rooms("Медина", value: $plan.madinah) }
            VStack(alignment: .leading, spacing: 12) {
                Text("Транспорт").font(.headline)
                ForEach($plan.vehicles) { $vehicle in
                    VStack(alignment: .leading, spacing: 8) {
                        AgencyCountField(title: "Машин", value: $vehicle.count, bounds: 0...1000)
                        AgencyCountField(title: "Пассажирских мест в каждой", value: $vehicle.seats, bounds: 1...1000)
                        Button("Удалить тип транспорта", role: .destructive) {
                            let id = vehicle.id; plan.vehicles.removeAll { $0.id == id }
                        }.frame(minHeight: 44)
                    }
                    BusinessInlineDivider()
                }
                Button("Добавить транспорт") { if plan.vehicles.count < 1000 { plan.vehicles.append(BusinessVehiclePlan()) } }
                    .buttonStyle(BusinessActionStyle(primary: false)).disabled(plan.vehicles.count >= 1000)
            }.padding(BusinessDesign.Size.controlInset).businessCard()
            if target > 0 { BusinessCapacitySummary(plan: plan, target: target, medina: medina) }
        }
    }
    private func rooms(_ name: String, value: Binding<BusinessRoomPlan>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name + " · " + String(value.wrappedValue.units) + " ном.").font(.headline)
            AgencyCountField(title: "Одноместные", value: value.single, bounds: 0...1000)
            AgencyCountField(title: "Двухместные", value: value.twin, bounds: 0...1000)
            AgencyCountField(title: "Трёхместные", value: value.triple, bounds: 0...1000)
            AgencyCountField(title: "Четырёхместные", value: value.quad, bounds: 0...1000)
        }.padding(BusinessDesign.Size.controlInset).businessCard()
    }
}

private struct AgencyDepartureValidationCard: View {
    let plan: BusinessDeparturePlan
    let validation: BusinessServerDepartureValidation?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if plan.archived {
                Label("В архиве", systemImage: "archivebox").font(.headline)
            } else if let validation {
                Label(validation.readyForReview ? "План прошёл проверку Kepler" : "Требуется доработка плана",
                      systemImage: validation.readyForReview ? "checkmark.circle" : "exclamationmark.circle").font(.headline)
                Text("Последняя проверка версии " + String(plan.revision) + ". Статус продаж доступен при выборе выезда для брони.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
                ForEach(Array(validation.issues.enumerated()), id: \.offset) { _, code in
                    Text(issueText(code)).font(.subheadline)
                }
                ForEach(Array((validation.gaps ?? []).enumerated()), id: \.offset) { _, gap in
                    LabeledContent(resourceText(gap.resource), value: "Не хватает " + String(gap.missing) + " мест")
                        .font(.subheadline)
                }
            } else {
                Label("Серверная проверка не получена", systemImage: "clock").font(.headline)
                Text("Сохраните и проверьте конкретную версию выезда на Kepler. Расчёт на экране не подтверждает доступность.")
                    .font(.footnote).foregroundStyle(BusinessDesign.muted)
            }
        }.padding(BusinessDesign.Size.controlInset).frame(maxWidth: .infinity, alignment: .leading).businessCard()
    }
    private func resourceText(_ code: String) -> String {
        ["flight": "Перелёт туда", "makkah": "Мекка", "madinah": "Медина", "transport": "Транспорт", "return": "Перелёт обратно"][code] ?? "Ресурс"
    }
    private func issueText(_ code: String) -> String {
        let mapped = [
            "product.name": "Название продукта", "product.origin": "Город вылета", "product.flightPlan": "План перелёта",
            "product.makkahHotelPlan": "Отель в Мекке", "product.madinahHotelPlan": "Отель в Медине",
            "product.transportPlan": "Транспорт продукта", "product.visaPlan": "Виза продукта", "product.guidePlan": "Гид продукта",
            "product.conditions": "Условия продукта", "product.nights": "Длительность", "product.targetPrice": "Цена продукта",
            "product.currency": "Валюта продукта", "product.archived": "Продукт в архиве",
            "targetPrice": "Цена выезда", "name": "Название выезда", "flightResource": "Ресурс перелёта",
            "hotelResource": "Ресурс отелей", "transferResource": "Ресурс транспорта", "visaResource": "Ресурс виз",
            "guideResource": "Ресурс гида", "responsibleRole": "Ответственная роль", "directSales": "Канал продаж",
            "capacity.range": "Минимум и максимум", "dates": "Даты по программе", "salesDeadline": "Дедлайн продаж",
            "INVALID_CAPACITY": "Расчёт вместимости", "INVALID_QUANTITY": "Количество мест или даты"
        ]
        return mapped[code].map { "Проверьте: " + $0 } ?? "Проверка Kepler: " + code
    }
}
