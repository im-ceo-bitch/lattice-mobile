import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum AppConfig {
    static let appName = "iUmra"
    // The embedded library reads the same host application bundle resource.
    private static let policy = KeplerEndpointPolicy.bundled
    static let apiBaseURL = policy.origin
    static let publicWebBaseURL = KeplerEndpointPolicy.publicWebsite

    static let flightInventoryConfigured = true
    static let hotelPriceProviderTimeoutSeconds: Double = 17
    static let hotelPriceSearchHardTimeoutSeconds: Double = 46
    static let packageHealthPath = "/api/package/health"
    static let packageBookingPath = "/api/bookings"
    static let usesServerPrimaryHotelResolver = true
    static let usesLocalPrimaryHotelFallback = true

    /// Preserve existing client API contracts while sharing the Business trust boundary.
    static func apiURL(_ rawValue: String, query: [URLQueryItem] = []) -> URL? {
        policy.apiURL(rawValue, query: query, allowV1: false)
    }

    static func isUnifiedAPIOrigin(_ url: URL) -> Bool {
        policy.isTrustedOrigin(url)
    }

    static func isAllowedAPIOrigin(_ url: URL) -> Bool {
        isUnifiedAPIOrigin(url)
    }

    static func absoluteURL(_ rawValue: String?) -> URL? {
        policy.resourceURL(rawValue, allowV1: false)
    }

}

/// Prevent a redirect from silently switching authenticated traffic back to a
/// legacy Worker or to a third-party host.
final class IumrahAPIOriginDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, let original = response.url,
              AppConfig.isAllowedAPIOrigin(url), url.host?.lowercased() == original.host?.lowercased() else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
