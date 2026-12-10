import Foundation

/// Staff-only, additive snapshot projection; older server versions may omit it.
struct BusinessTripDetails: Decodable {
    struct Field: Decodable { let label: String; let value: String }
    struct Price: Decodable { let label: String; let amountUsd: Double }
    struct Route: Decodable { let origin: String; let destination: String; let departure: String; let arrival: String }
    struct Segment: Decodable {
        let airline: String?; let flightNumber: String?; let origin: String?; let destination: String?
        let departureAt: String?; let arrivalAt: String?; let cabin: String?; let aircraft: String?
        let originTerminal: String?; let destinationTerminal: String?
    }
    struct Component: Decodable, Identifiable {
        let id: String; let title: String; let subtitle: String
        let fields: [Field]; let prices: [Price]
        let imageURL: String?; let route: Route?; let segments: [Segment]?
    }
    let cards: [Component]
    let adults: Int?; let children: Int?; let infants: Int?; let rooms: Int?; let nights: Int?
    let perPilgrimUsd: Double?
}
