import Foundation

struct BusinessRoomPlan: Codable, Equatable {
    var single = 0
    var twin = 0
    var triple = 0
    var quad = 0
    var seats: Int { single + twin * 2 + triple * 3 + quad * 4 }
    var units: Int { single + twin + triple + quad }
}

struct BusinessVehiclePlan: Codable, Equatable, Identifiable {
    var id = UUID()
    var count = 1
    var seats = 1
    var capacity: Int { count * seats }
}

struct BusinessCapacityPlan: Codable, Equatable {
    var makkah = BusinessRoomPlan()
    var madinah = BusinessRoomPlan()
    var vehicles: [BusinessVehiclePlan] = []
    var flightSeats = 0
    var returnSeats = 0
    var transportSeats: Int { vehicles.reduce(0) { $0 + $1.capacity } }
    func resources(madinahIncluded: Bool) -> [(String, Int)] {
        var values = [("Перелёт туда", flightSeats), ("Мекка", makkah.seats)]
        if madinahIncluded { values.append(("Медина", madinah.seats)) }
        values.append(("Транспорт", transportSeats))
        values.append(("Обратный рейс", returnSeats))
        return values
    }
    func gaps(target: Int, madinahIncluded: Bool) -> [String] {
        resources(madinahIncluded: madinahIncluded).compactMap { label, places in
            if places == 0 { return label + " · нет расчёта" }
            if places < target { return label + " · не хватает \(target - places) мест" }
            return nil
        }
    }
}
