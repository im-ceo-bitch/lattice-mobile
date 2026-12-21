import Foundation

/// Shared trust boundary for both Business and the embedded ClientConfigurator.
/// The bundle contains public deployment metadata only. Changing the trusted
/// production origin requires a coordinated release; no arbitrary runtime host
/// or fallback to an older Worker is accepted for authenticated requests.
struct KeplerEndpointPolicy {
    static let productionOrigin = URL(string: "https://iumrah-backend.helloiumrah.workers.dev")!
    static let publicWebsite = URL(string: "https://iumrah.app")!
    private static let compatibilityHosts: Set<String> = [
        "iumrah.app", "www.iumrah.app", "iumrah.uz", "www.iumrah.uz",
        "iumrahproject.com", "www.iumrahproject.com", "iumrah.us", "www.iumrah.us",
        "iumrah-package-api.helloiumrah.workers.dev", "iumrah-flight-hub.helloiumrah.workers.dev"
    ]

    private struct Settings: Decodable {
        let platform_api_url: String
        let backend_api_url: String
        let flight_hub_url: String?
        let environment: String?
    }

    /// Always safe to use as a base for URL construction; authenticated routing
    /// additionally requires isConfigured. A damaged resource fails closed.
    let origin: URL
    let isConfigured: Bool

    init(data: Data?) {
        origin = Self.productionOrigin
        guard let data, let settings = try? JSONDecoder().decode(Settings.self, from: data),
              (settings.environment ?? "production") == "production",
              Self.isDeclaredProductionOrigin(settings.platform_api_url),
              Self.isDeclaredProductionOrigin(settings.backend_api_url),
              settings.flight_hub_url.map(Self.isDeclaredProductionOrigin) ?? true else {
            isConfigured = false
            return
        }
        isConfigured = true
    }

    static let bundled: KeplerEndpointPolicy = {
        let data = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return KeplerEndpointPolicy(data: data)
    }()

    private static func isDeclaredProductionOrigin(_ raw: String) -> Bool {
        guard let parts = URLComponents(string: raw),
              parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == productionOrigin.host,
              parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil, parts.query == nil,
              parts.fragment == nil, ["", "/"].contains(parts.percentEncodedPath) else { return false }
        return true
    }

    static func isFirstPartyHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == productionOrigin.host || compatibilityHosts.contains(host)
    }

    static func isAPIPath(_ path: String) -> Bool {
        path.hasPrefix("/api/") || path == "/v1" || path.hasPrefix("/v1/")
    }

    /// Repeated decoding catches ambiguous dot segments/backslashes without
    /// changing the original percent-encoded URL sent to the server.
    private static func pathIsSafe(_ path: String) -> Bool {
        var value = path
        for _ in 0..<8 {
            guard !value.contains("\\"), !value.hasPrefix("//"),
                  !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
                  !value.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
            else { return false }
            guard let next = value.removingPercentEncoding, next != value else { return true }
            value = next
        }
        return false
    }

    private static func hasAPINamespace(_ path: String) -> Bool {
        var value = path
        for _ in 0..<8 {
            if isAPIPath(value) { return true }
            guard let next = value.removingPercentEncoding, next != value else { return false }
            value = next
        }
        return false
    }

    static func isSafeHTTPS(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil else { return false }
        return true
    }

    func isTrustedOrigin(_ url: URL) -> Bool {
        isConfigured && Self.isSafeHTTPS(url) && url.host?.lowercased() == origin.host
    }

    /// Resolves API compatibility paths to the production worker without
    /// rebuilding path/query components or stripping signed query parameters.
    func apiURL(_ raw: String, query: [URLQueryItem] = [], allowV1: Bool = true) -> URL? {
        guard isConfigured, !raw.isEmpty, !raw.hasPrefix("//"), !raw.contains("\\"),
              var parts = URLComponents(string: raw), parts.user == nil, parts.password == nil,
              parts.fragment == nil else { return nil }
        if let host = parts.host {
            guard Self.isFirstPartyHost(host), parts.scheme?.lowercased() == "https",
                  parts.port == nil || parts.port == 443 else { return nil }
        } else if parts.scheme != nil || parts.port != nil {
            return nil
        }
        var path = parts.percentEncodedPath
        if !path.hasPrefix("/") { path = "/" + path }
        guard Self.pathIsSafe(path),
              path.hasPrefix("/api/") || (allowV1 && Self.isAPIPath(path)) else { return nil }
        parts.scheme = "https"
        parts.host = origin.host
        parts.port = nil
        parts.percentEncodedPath = path
        if !query.isEmpty { parts.queryItems = (parts.queryItems ?? []) + query }
        return parts.url
    }

    /// Non-API paths are allowed only on the current exact first-party origin.
    /// Legacy hosts can be rewritten only within a supported API namespace.
    func firstPartyRequestURL(_ url: URL) -> URL? {
        if let routed = apiURL(url.absoluteString) { return routed }
        guard isTrustedOrigin(url), url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              Self.pathIsSafe(parts.percentEncodedPath),
              !Self.hasAPINamespace(parts.percentEncodedPath) else { return nil }
        return url
    }

    /// Public hyperlinks and images may use HTTPS provider/CDN origins but
    /// never become authenticated first-party requests. An invalid API route
    /// must not fall back to a legacy worker or to an external URL.
    func resourceURL(_ raw: String?, allowV1: Bool = true) -> URL? {
        guard let raw, !raw.isEmpty, !raw.hasPrefix("//"), !raw.contains("\\") else { return nil }
        if let resolved = apiURL(raw, allowV1: allowV1) { return resolved }
        guard let parts = URLComponents(string: raw) else { return nil }
        if let url = parts.url, parts.scheme != nil {
            guard Self.isSafeHTTPS(url) else { return nil }
            if Self.isFirstPartyHost(url.host) {
                guard Self.pathIsSafe(parts.percentEncodedPath),
                      !Self.hasAPINamespace(parts.percentEncodedPath) else { return nil }
                if url.host?.lowercased() == origin.host, !isConfigured { return nil }
                // Legacy Worker names are API-only compatibility aliases.
                if url.host?.lowercased().hasSuffix(".workers.dev") == true,
                   !isTrustedOrigin(url) { return nil }
            }
            return url
        }
        guard isConfigured, parts.host == nil, parts.scheme == nil, parts.port == nil,
              parts.fragment == nil, Self.pathIsSafe(parts.percentEncodedPath),
              !Self.hasAPINamespace(parts.percentEncodedPath.hasPrefix("/") ? parts.percentEncodedPath : "/" + parts.percentEncodedPath),
              let relative = URL(string: raw, relativeTo: origin)?.absoluteURL,
              !Self.isAPIPath(relative.path) else { return nil }
        return firstPartyRequestURL(relative)
    }
}
