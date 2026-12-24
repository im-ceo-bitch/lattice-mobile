import Foundation

/// The public provider catalog is intentionally separate from the authenticated agency transport.
/// Never attach an employee token, cookie, or tenant ID to supplier discovery.
enum AgencyPlanningCatalog {
    enum Failure: Error { case invalid, unavailable }
    struct Hotel: Decodable, Identifiable {
        let id, name, city, status: String
        let stars: Int?
        var selection: BusinessHotelSelection {
            let raw = city.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normalized = ["mecca","makka","makkah al mukarramah","makkah almukarramah"].contains(raw) ? "makkah" :
                (["medina","madina","medinah","al madinah","al medina","al madina","al medinah","madinah al munawwarah","medina al munawwarah","madina al munawwarah","al madinah al munawwarah","al medina al munawwarah","al madina al munawwarah"].contains(raw) ? "madinah" : raw)
            return BusinessHotelSelection(id: id, name: name, city: normalized)
        }
    }
    private struct Hotels: Decodable { let ok: Bool?; let hotels: [Hotel] }
    private struct LegQuery: Encodable { let origin, destination, departure_date: String }
    private struct FlightQuery: Encodable {
        let legs: [LegQuery]
        let adults = 1
        let children = 0
        let infants_in_seat = 0
        let infants_on_lap = 0
        let cabin_class: String
        let allow_self_transfer = false
    }
    private struct FlightReply: Decodable {
        let ok: Bool; let source, observed_at: String; let itineraries: [Itinerary]
    }
    private struct Itinerary: Decodable {
        let ignav_id, fare_scope: String
        let requires_self_transfer: Bool?
        let legs: [Leg]
    }
    private struct Leg: Decodable {
        let origin, destination, airline, flight_number: String
        let segments: [Segment]
    }
    private struct Segment: Decodable {
        let marketing_carrier_code, flight_number, departure_airport, arrival_airport, departure_time_local, arrival_time_local, departure_time_utc, arrival_time_utc: String
        var summary: String { marketing_carrier_code + " " + flight_number + " · " + departure_airport + " " + departure_time_local + " → " + arrival_airport + " " + arrival_time_local }
    }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    private static func request<T: Decodable>(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> T {
        guard ["/api/catalog/hotels", "/api/package/flights/search"].contains(path),
              let url = KeplerEndpointPolicy.bundled.apiURL(path, query: query),
              KeplerEndpointPolicy.bundled.isTrustedOrigin(url) else { throw Failure.invalid }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false; configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil; configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url); request.timeoutInterval = 35
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { request.httpMethod = "POST"; request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await BusinessBoundedResponse.read(session: session, request: request, maximumBytes: 8_388_608)
        guard (200..<300).contains(response.statusCode) else { throw Failure.unavailable }
        return try JSONDecoder().decode(T.self, from: data)
    }
    static func hotels(city: String) async throws -> [Hotel] {
        guard ["makkah", "madinah"].contains(city) else { throw Failure.invalid }
        let response: Hotels = try await request("/api/catalog/hotels", query: [URLQueryItem(name: "city", value: city)])
        guard response.ok != false else { throw Failure.unavailable }
        var seen = Set<String>()
        return response.hotels.filter { $0.status == "published" && $0.selection.valid && $0.selection.city == city && seen.insert($0.id).inserted }
    }
    static func flights(origin: String, arrival: String, returnOrigin: String, start: Date, end: Date, cabin: String = "economy") async throws -> [BusinessFlightSelection] {
        let startDay = BusinessPlanningRules.wireDay(start), endDay = BusinessPlanningRules.wireDay(end)
        guard ["economy","premium_economy","business","first"].contains(cabin), origin.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil, !["JED","MED"].contains(origin),
              ["JED","MED"].contains(arrival), ["JED","MED"].contains(returnOrigin), endDay > startDay,
              BusinessPlanningRules.day(start) > BusinessPlanningRules.day(Date()) else { throw Failure.invalid }
        let query = FlightQuery(legs: [LegQuery(origin: origin, destination: arrival, departure_date: startDay),
                                       LegQuery(origin: returnOrigin, destination: origin, departure_date: endDay)], cabin_class: cabin)
        let reply: FlightReply = try await request("/api/package/flights/search", body: JSONEncoder().encode(query))
        guard reply.ok, reply.source == "ignav" else { throw Failure.unavailable }
        func date(_ value: String) -> Date? {
            let formatter = ISO8601DateFormatter()
            if let normal = formatter.date(from: value) { return normal }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: value)
        }
        guard date(reply.observed_at) != nil else { throw Failure.unavailable }
        func leg(_ leg: Leg, origin: String, destination: String, day: String) -> Bool {
            guard leg.origin == origin, leg.destination == destination, let first = leg.segments.first, let last = leg.segments.last,
                  first.departure_airport == origin, last.arrival_airport == destination, first.departure_time_local.hasPrefix(day),
                  (1...8).contains(leg.segments.count) else { return false }
            var priorAirport = origin
            var priorArrival: Date?
            for seg in leg.segments {
                guard seg.departure_airport == priorAirport, let d = date(seg.departure_time_utc), let a = date(seg.arrival_time_utc),
                      d < a, priorArrival.map({ $0 <= d }) ?? true else { return false }
                priorAirport = seg.arrival_airport; priorArrival = a
            }
            return true
        }
        var seen = Set<String>()
        return reply.itineraries.compactMap { item in
            guard item.legs.count == 2, item.fare_scope == "total_party", item.requires_self_transfer != true,
                  leg(item.legs[0], origin: origin, destination: arrival, day: startDay),
                  leg(item.legs[1], origin: returnOrigin, destination: origin, day: endDay) else { return nil }
            let value = BusinessFlightSelection(id: item.ignav_id, observedAt: reply.observed_at,
                outbound: item.legs[0].segments.map(\.summary).joined(separator: " / "),
                inbound: item.legs[1].segments.map(\.summary).joined(separator: " / "),
                outboundDay: startDay, inboundDay: endDay)
            return value.valid && seen.insert(value.id).inserted ? value : nil
        }
    }
}
