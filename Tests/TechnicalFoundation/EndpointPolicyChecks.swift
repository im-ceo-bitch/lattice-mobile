import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Offline executable tests of the actual source files. No production
/// network, credentials, app process, or provider services are required.
@main
struct EndpointPolicyChecks {
    static func main() throws {
        var passed = 0
        func check(_ condition: @autoclosure () -> Bool, _ label: String) {
            guard condition() else { fatalError(label) }
            passed += 1
        }

        let base = KeplerEndpointPolicy.productionOrigin.absoluteString
        func configuration(_ platform: String, _ backend: String,
                           environment: String = "production", flight: String? = nil) throws -> Data {
            var value = ["platform_api_url": platform, "backend_api_url": backend, "environment": environment]
            if let flight { value["flight_hub_url"] = flight }
            return try JSONSerialization.data(withJSONObject: value)
        }
        let policy = KeplerEndpointPolicy(data: try configuration(base, base))
        check(policy.isConfigured, "production config")
        check(KeplerEndpointPolicy(data: try! configuration(base + "/", base, flight: base)).isConfigured, "root trailing slash")
        check(!KeplerEndpointPolicy(data: nil).isConfigured, "missing resource")
        check(!KeplerEndpointPolicy(data: Data("{}".utf8)).isConfigured, "missing fields")
        check(!KeplerEndpointPolicy(data: Data("not json".utf8)).isConfigured, "bad JSON")
        for bad in ["http://iumrah-backend.helloiumrah.workers.dev", "https://example.test", base + ":8443", base + "/api", base + "?x=1", base + "#fragment"] {
            let data = try configuration(bad, base)
            check(!KeplerEndpointPolicy(data: data).isConfigured, "unapproved configuration origin")
        }
        check(!KeplerEndpointPolicy(data: try! configuration(base, base, environment: "staging")).isConfigured, "unprovisioned environment blocked")
        check(!KeplerEndpointPolicy(data: try! configuration(base, base, flight: "https://example.test")).isConfigured, "split worker blocked")
        let signed = "/api/admin/media/item%20one?v=A%2BB%2F%3D"
        check(policy.apiURL(signed)?.absoluteString == base + signed, "signed path and query preserved")
        check(policy.apiURL("api/package/health")?.absoluteString == base + "/api/package/health", "relative client route")
        for alias in ["iumrah.app", "www.iumrah.uz", "iumrah-package-api.helloiumrah.workers.dev", "iumrah-flight-hub.helloiumrah.workers.dev"] {
            check(policy.apiURL("https://" + alias + signed)?.absoluteString == base + signed, "legacy API route")
        }
        check(policy.apiURL("/v1/public/status")?.absoluteString == base + "/v1/public/status", "flight endpoint")
        check(policy.apiURL("/v1/public/status", allowV1: false) == nil, "configurator API namespace")
        let query = policy.apiURL("/api/package/items", query: [URLQueryItem(name: "q", value: "a b")])
        check(URLComponents(url: query!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "a b", "appended query")
        for bad in ["//evil.test/api/admin", "https://evil.test/api/admin", "http://iumrah.app/api/admin", "https://iumrah.app:8443/api/admin",
                    "https://x@y@iumrah.app/api/admin", "/api/admin/../auth", "/api/admin/%2e%2e/auth", "/api/admin/%252e%252e/auth",
                    "/api/admin/%5Cadmin", "/api/admin/%00", "/api/admin#fragment", "/%61pi/admin", "/api/admin\\bad"] {
            check(policy.apiURL(bad) == nil, "unsafe API path rejected: " + bad)
        }
        check(policy.resourceURL("https://iumrah.app/api/admin/../auth") == nil, "invalid API cannot fall back")
        check(policy.resourceURL(base + "/%61pi/admin") == nil, "encoded namespace cannot fall back")
        check(policy.resourceURL("https://iumrah-flight-hub.helloiumrah.workers.dev/other") == nil, "retired worker cannot receive non-API traffic")
        check(policy.resourceURL("https://cdn.example.test/media?token=abc")?.host == "cdn.example.test", "signed external image preserved")
        check(policy.resourceURL("/assets/logo.png")?.absoluteString == base + "/assets/logo.png", "relative first party public resource")
        check(policy.resourceURL("http://cdn.example.test/media") == nil, "insecure external resource blocked")
        check(KeplerEndpointPolicy(data: nil).apiURL("/api/auth/staff/session") == nil, "bad config fails closed")

        var request = URLRequest(url: URL(string: "https://cdn.example.test/photo")!)
        for field in ["Cookie", "Authorization", "Proxy-Authorization", "X-Iumrah-Business-Session", "X-Iumrah-Device-Secret"] {
            request.setValue("not-a-real-secret", forHTTPHeaderField: field)
        }
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let publicRequest = try BusinessPublicTransport.readOnlyRequest(request)
        check(!publicRequest.httpShouldHandleCookies, "no cookie handling")
        check(publicRequest.value(forHTTPHeaderField: "Accept") == "image/*", "public media accept preserved")
        for field in ["Cookie", "Authorization", "Proxy-Authorization", "X-Iumrah-Business-Session", "X-Iumrah-Device-Secret"] {
            check(publicRequest.value(forHTTPHeaderField: field) == nil, "secret header removed")
        }
        request.httpMethod = "POST"
        check((try? BusinessPublicTransport.readOnlyRequest(request)) == nil, "public transport cannot mutate")
        check(BusinessPublicTransport.allowsRedirect(from: URL(string: "https://booking.com/share-link")!,
                                                      to: URL(string: "https://www.booking.com/hotel/sa/example")!), "Booking compatibility redirect")
        check(!BusinessPublicTransport.allowsRedirect(from: URL(string: "https://booking.com/share-link")!,
                                                       to: URL(string: "https://booking.com.evil.test/hotel")!), "provider lookalike blocked")
        check(!BusinessPublicTransport.allowsRedirect(from: URL(string: "https://cdn.example.test/photo")!,
                                                       to: URL(string: base)!), "redirect into API blocked")
        print("Technical Foundation endpoint and public transport: \(passed) checks passed")
    }
}
