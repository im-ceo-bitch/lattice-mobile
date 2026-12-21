import Foundation
import XCTest

final class BusinessTechnicalFoundationTests: XCTestCase {
    private func policy() throws -> KeplerEndpointPolicy {
        let base = KeplerEndpointPolicy.productionOrigin.absoluteString
        return KeplerEndpointPolicy(data: try JSONSerialization.data(withJSONObject: [
            "environment": "production", "platform_api_url": base, "backend_api_url": base
        ]))
    }

    func testLegacyAPIURLPreservesEncodedQuery() throws {
        let policy = try policy()
        let path = "/api/admin/media/one%20two?v=A%2BB%2F%3D"
        XCTAssertEqual(policy.apiURL("https://iumrah.uz" + path)?.absoluteString,
                       KeplerEndpointPolicy.productionOrigin.absoluteString + path)
        XCTAssertNil(policy.apiURL("https://untrusted.example/api/admin"))
        XCTAssertNil(policy.apiURL("/api/admin/%252e%252e/auth"))
    }

    func testInvalidResourceDoesNotFallback() throws {
        let policy = try policy()
        XCTAssertNil(policy.resourceURL("https://iumrah.app/api/admin/../auth"))
        XCTAssertNil(policy.resourceURL("https://iumrah-flight-hub.helloiumrah.workers.dev/no-api"))
        XCTAssertNil(KeplerEndpointPolicy(data: nil).apiURL("/api/auth/staff/session"))
    }

    func testPublicTransportStripsAllCredentials() throws {
        var request = URLRequest(url: URL(string: "https://cdn.example.test/image")!)
        for field in ["Authorization", "Cookie", "Proxy-Authorization", "X-Iumrah-Business-Session", "X-Iumrah-Device-Secret"] {
            request.setValue("test", forHTTPHeaderField: field)
        }
        request.setValue("image/jpeg", forHTTPHeaderField: "Accept")
        let clean = try BusinessPublicTransport.readOnlyRequest(request)
        XCTAssertEqual(clean.value(forHTTPHeaderField: "Accept"), "image/jpeg")
        XCTAssertFalse(clean.httpShouldHandleCookies)
        for field in ["Authorization", "Cookie", "Proxy-Authorization", "X-Iumrah-Business-Session", "X-Iumrah-Device-Secret"] {
            XCTAssertNil(clean.value(forHTTPHeaderField: field))
        }
        request.httpMethod = "POST"
        XCTAssertThrowsError(try BusinessPublicTransport.readOnlyRequest(request))
    }

    func testPublicRedirectCompatibilityAndIsolation() {
        let source = URL(string: "https://booking.com/share-abc")!
        XCTAssertTrue(BusinessPublicTransport.allowsRedirect(from: source, to: URL(string: "https://www.booking.com/hotel/sa/abc")!))
        XCTAssertFalse(BusinessPublicTransport.allowsRedirect(from: source, to: URL(string: "https://booking.com.example.test")!))
        XCTAssertFalse(BusinessPublicTransport.allowsRedirect(from: source, to: KeplerEndpointPolicy.productionOrigin))
    }

    func testSessionCacheCannotReusePreviousSession() {
        var cache = BusinessSessionMemoryCache<String>(maxEntries: 2, maxCost: 20, ttl: 10)
        let now = Date(timeIntervalSince1970: 100)
        cache.insert("first", for: "a", token: "staff-A", cost: 5, now: now)
        XCTAssertEqual(cache.value(for: "a", token: "staff-A", now: now), "first")
        XCTAssertNil(cache.value(for: "a", token: "staff-B", now: now))
        XCTAssertNil(cache.value(for: "a", token: "staff-A", now: now))
        cache.insert("late", for: "b", token: "staff-A", cost: 5, now: now)
        XCTAssertNil(cache.value(for: "b", token: "staff-A", now: now.addingTimeInterval(10)))
    }
}
