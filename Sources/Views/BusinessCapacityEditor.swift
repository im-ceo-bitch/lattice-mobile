import SwiftUI

struct BusinessCapacityEditor: View {
    @Binding var plan: BusinessCapacityPlan
    let target: Int
    let medina: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Вместимость").font(.title2.bold())
            Text("Расчёт на \(target) человек по максимуму группы. Укажите пассажирские места без водителя.").font(.footnote).foregroundStyle(.secondary)
            Stepper("Туда · \(plan.flightSeats)", value: $plan.flightSeats, in: 0...1000)
            Stepper("Обратно · \(plan.returnSeats)", value: $plan.returnSeats, in: 0...1000)
            rooms("Мекка", value: $plan.makkah)
            if medina { rooms("Медина", value: $plan.madinah) }
            Text("Транспорт · \(plan.transportSeats) мест").font(.headline)
            ForEach($plan.vehicles) { $vehicle in
                VStack(alignment: .leading, spacing: 8) {
                    Stepper("Машин · \(vehicle.count)", value: $vehicle.count, in: 1...1000)
                    Stepper("Мест в каждой · \(vehicle.seats)", value: $vehicle.seats, in: 1...100)
                    Button("Удалить тип транспорта", role: .destructive) {
                        let id = vehicle.id
                        plan.vehicles.removeAll { $0.id == id }
                    }
                }.padding(16).businessCard()
            }
            Button("Добавить тип транспорта") { plan.vehicles.append(BusinessVehiclePlan()) }
                .buttonStyle(BusinessActionStyle(primary: false))
            BusinessCapacitySummary(plan: plan, target: target, medina: medina)
        }
    }
    private func rooms(_ title: String, value: Binding<BusinessRoomPlan>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(title) · \(value.wrappedValue.units) ном. · \(value.wrappedValue.seats) мест").font(.headline)
            Stepper("Одноместные · \(value.wrappedValue.single)", value: value.single, in: 0...1000)
            Stepper("Двухместные · \(value.wrappedValue.twin)", value: value.twin, in: 0...1000)
            Stepper("Трёхместные · \(value.wrappedValue.triple)", value: value.triple, in: 0...1000)
            Stepper("Четырёхместные · \(value.wrappedValue.quad)", value: value.quad, in: 0...1000)
        }.padding(16).businessCard()
    }
}

struct BusinessCapacitySummary: View {
    let plan: BusinessCapacityPlan
    let target: Int
    let medina: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Проверка плана").font(.headline)
            ForEach(Array(plan.resources(madinahIncluded: medina).enumerated()), id: \.offset) { _, pair in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(pair.0)
                        Spacer()
                        Text(pair.1 == 0 ? "Нет расчёта" : "\(pair.1) / \(target)").monospacedDigit()
                    }
                    ProgressView(value: Double(min(pair.1, target)), total: Double(max(target, 1)))
                        .tint(pair.1 < target ? Color.orange : BusinessDesign.securityBlue)
                    if pair.1 > 0 && pair.1 < target {
                        Text("Не хватает \(target - pair.1) мест").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            Text("Расчёт учитывает только количество мест. Наличие и совместимость проживания требуют отдельной проверки.").font(.footnote).foregroundStyle(.secondary)
        }.padding(16).businessCard()
    }
}
