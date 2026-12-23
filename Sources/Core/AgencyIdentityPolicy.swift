import Foundation

/// Public release metadata, never a server authorization claim. The default
/// company access flag does not gate the deployed personal account service.
enum AgencyIdentityPolicy {
    static func enabled(config: Data?, trustedEndpoint: Bool) -> Bool {
        struct Release: Decodable { let agency_access_enabled: Bool }
        guard trustedEndpoint, let config,
              let release = try? JSONDecoder().decode(Release.self, from: config) else { return false }
        return release.agency_access_enabled
    }

    // The bundled release resource cannot change during this process; avoid
    // synchronous file I/O on every SwiftUI body pass or button validation.
    static let isEnabled: Bool = {
        let config = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return enabled(config: config, trustedEndpoint: KeplerEndpointPolicy.bundled.isConfigured)
    }()

    // The deployed personal account service is independent of the company API.
    // Both still require the bundled, trusted HTTPS origin.
    static var isPersonalIdentityEnabled: Bool { KeplerEndpointPolicy.bundled.isConfigured }

    // Identifiers are opaque, but must not contain whitespace or controls.
    static func validIdentityID(_ value: String) -> Bool {
        (1...100).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func validEmail(_ value: String) -> Bool {
        value.utf8.count <= 254 &&
        !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        value.range(of: #"^[^\s@,<>]+@[^\s@,<>]+\.[^\s@,<>]+$"#, options: .regularExpression) != nil
    }

    static func matchesEmail(_ returned: String, expected: String) -> Bool {
        validEmail(returned) &&
        returned.lowercased() == expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func validCompany(name: String, slug: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.utf8.count <= 180 && !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
            slug.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil &&
            !["www", "admin", "api", "mail", "auth", "support", "business"].contains(slug)
    }

    static func validCompanyName(_ value: String) -> Bool {
        validCompany(name: value, slug: "agency")
    }
    static func validDomainLabel(_ value: String) -> Bool {
        validCompany(name: "Domain", slug: value) &&
        !["id", "pay", "cdn", "static", "assets", "app", "status", "account", "accounts", "login", "docs", "help", "internal", "root", "www2", "payments", "dashboard", "console", "dev", "test", "staging", "smtp", "ftp", "ns1", "ns2"].contains(value)
    }
    static func normalizedDomainLabel(_ value: String) -> String {
        String(value.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(63))
    }

    static func validPassword(_ value: String) -> Bool { (8...128).contains(value.utf16.count) }
    static func validCode(_ value: String) -> Bool {
        value.utf8.count == 6 && value.utf8.allSatisfy { (48...57).contains($0) }
    }
    static func validName(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        value.utf16.count <= 120 && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
    static func validSecret(_ value: String) -> Bool {
        (32...180).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
    static func serverDate(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: value)
    }
    // Company role is bound to the already-authenticated personal session.
    // Server authorization is rechecked for each tenant request, not by a local flag.
    static func companySessionExpiry(until: Int, sessionExpiry: Date, now: Date = Date()) -> Date? {
        let serverEnd = Date(timeIntervalSince1970: Double(until))
        let end = min(serverEnd, sessionExpiry)
        guard serverEnd <= sessionExpiry.addingTimeInterval(1), end > now,
              end <= now.addingTimeInterval(90 * 24 * 60 * 60 + 60) else { return nil }
        return end
    }
    static func accessExpiry(until: Int, sessionExpiry: Date, now: Date = Date()) -> Date? {
        let end = min(Date(timeIntervalSince1970: Double(until)), sessionExpiry)
        guard end > now, end <= now.addingTimeInterval(15 * 60 + 15) else { return nil }
        return min(end, now.addingTimeInterval(15 * 60))
    }
}
