import Foundation

// Both app targets use the same validated public endpoint resource and trust
// policy. The existing production Worker, API paths and compatibility aliases
// stay unchanged. Never put provider tokens in EndpointConfig.json.
enum AppConfig {
    private static let policy = KeplerEndpointPolicy.bundled
    static let unifiedBackendURL = policy.origin
    static let apiBaseURL = unifiedBackendURL
    static let flightHubBaseURL = unifiedBackendURL
    static var isAPIConfigured: Bool { policy.isConfigured }

    static func isUnifiedModulePath(_ path: String) -> Bool {
        KeplerEndpointPolicy.isAPIPath(path)
    }

    static func routedAPIURL(_ url: URL) -> URL? {
        policy.firstPartyRequestURL(url)
    }

    static let appName = "Business"
    static let buildChannel = "TestFlight"

    static func absoluteURL(_ value: String?) -> URL? {
        policy.resourceURL(value)
    }
}
