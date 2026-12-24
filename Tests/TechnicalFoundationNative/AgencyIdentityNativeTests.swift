import Foundation
import XCTest

final class AgencyIdentityNativeTests: XCTestCase {
    private let config = Data("""
    {"environment":"production","platform_api_url":"https://iumrah-backend.helloiumrah.workers.dev","backend_api_url":"https://iumrah-backend.helloiumrah.workers.dev","agency_access_enabled":true}
    """.utf8)

    func testReleaseGateFailsClosed() {
        XCTAssertTrue(AgencyIdentityPolicy.enabled(config: config, trustedEndpoint: true))
        XCTAssertFalse(AgencyIdentityPolicy.enabled(config: nil, trustedEndpoint: true))
        XCTAssertFalse(AgencyIdentityPolicy.enabled(config: config, trustedEndpoint: false))
        for raw in ["{}", #"{"agency_access_enabled":false}"#, #"{"agency_access_enabled":1}"#, #"{"agency_access_enabled":"true"}"#] {
            XCTAssertFalse(AgencyIdentityPolicy.enabled(config: Data(raw.utf8), trustedEndpoint: true))
        }
    }

    func testPersonalRoutesDoNotDependOnCompanyRelease() {
        let personalRoutes: [AgencyIdentityTransport.Route] = [.login, .registerStart, .registerConfirm, .logout]
        for route in personalRoutes {
            XCTAssertTrue(AgencyIdentityTransport.routeEnabled(route, personal: true, company: false))
            XCTAssertFalse(AgencyIdentityTransport.routeEnabled(route, personal: false, company: true))
        }
        XCTAssertFalse(AgencyIdentityTransport.routeEnabled(.access, personal: true, company: false))
        XCTAssertTrue(AgencyIdentityTransport.routeEnabled(.access, personal: true, company: true))
    }

    func testAnonymousLoginAndDisabledTransport() throws {
        let policy = KeplerEndpointPolicy(data: config)
        let request = try AgencyIdentityTransport.request(.login, body: Data("{}".utf8), credentials: nil,
                                                          policy: policy, enabled: true)
        XCTAssertEqual(request.url?.path, "/api/business/v1/auth/login")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Iumrah-Business-Session"))
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertThrowsError(try AgencyIdentityTransport.request(.login, body: nil, credentials: nil, policy: policy, enabled: false))
        XCTAssertThrowsError(try AgencyIdentityTransport.request(.access, body: nil, credentials: nil, policy: policy, enabled: true))
    }

    func testCompanyAndOTPValidation() {
        XCTAssertTrue(AgencyIdentityPolicy.validCompany(name: "Safa Umrah", slug: "safa-umrah"))
        for slug in ["admin", "www", "API", "-safa", "safa-", "safa.umrah", "safa/umrah"] {
            XCTAssertFalse(AgencyIdentityPolicy.validCompany(name: "Safa Umrah", slug: slug))
        }
        XCTAssertFalse(AgencyIdentityPolicy.validCompany(name: String(repeating: "я", count: 91), slug: "safa"))
        XCTAssertTrue(AgencyIdentityPolicy.validCode("012345"))
        XCTAssertFalse(AgencyIdentityPolicy.validCode("１２３４５６"))
    }

    func testManagedDomainLabel() {
        XCTAssertEqual(AgencyIdentityPolicy.normalizedDomainLabel("Safari Travel"), "safaritravel")
        XCTAssertTrue(AgencyIdentityPolicy.validDomainLabel("safari-2026"))
        XCTAssertTrue(AgencyIdentityPolicy.validDomainLabel(String(repeating: "a", count: 63)))
        for label in ["id", "pay", "api", "www", "chat.iumrah.uz", "safari-", "-safari", String(repeating: "a", count: 64), "сафари"] {
            XCTAssertFalse(AgencyIdentityPolicy.validDomainLabel(label))
        }
    }

    func testAccessUsesServerUIDAndBoundedExpiry() throws {
        let reply = try AgencyIdentityTransport.decode(AgencyIdentityTransport.Elevation.self,
            data: Data(#"{"ok":true,"account":{"uid":"opaque-kepler-person","until_s":1900}}"#.utf8), status: 200)
        XCTAssertEqual(reply.account.uid, "opaque-kepler-person")
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(AgencyIdentityPolicy.accessExpiry(until: 1900, sessionExpiry: now.addingTimeInterval(600), now: now), now.addingTimeInterval(600))
        XCTAssertNil(AgencyIdentityPolicy.accessExpiry(until: 999, sessionExpiry: now.addingTimeInterval(3600), now: now))
        XCTAssertNil(AgencyIdentityPolicy.accessExpiry(until: 3000, sessionExpiry: now.addingTimeInterval(3600), now: now))
    }

    func testIdentityResponseValidationAndErrorMapping() {
        XCTAssertTrue(AgencyIdentityPolicy.validEmail("test@example.com"))
        XCTAssertFalse(AgencyIdentityPolicy.validEmail("test@example.com\n"))
        XCTAssertTrue(AgencyIdentityPolicy.matchesEmail("TEST@example.com", expected: "test@example.com"))
        XCTAssertFalse(AgencyIdentityPolicy.matchesEmail("other@example.com", expected: "test@example.com"))
        XCTAssertFalse(AgencyIdentityPolicy.matchesEmail("test@example.com\n", expected: "test@example.com"))
        XCTAssertTrue(AgencyIdentityPolicy.validIdentityID("uid-123"))
        XCTAssertFalse(AgencyIdentityPolicy.validIdentityID("uid 123"))
        XCTAssertFalse(AgencyIdentityPolicy.validIdentityID(String(repeating: "x", count: 101)))
        for status in [400, 401, 403, 404, 409, 423, 429, 500, 503] {
            XCTAssertThrowsError(try AgencyIdentityTransport.decode(AgencyIdentityTransport.Receipt.self,
                                 data: Data(#"{"ok":false}"#.utf8), status: status))
        }
        XCTAssertThrowsError(try AgencyIdentityTransport.decode(AgencyIdentityTransport.Receipt.self,
                             data: Data(repeating: 65, count: 128 * 1024 + 1), status: 200))
        XCTAssertThrowsError(try AgencyIdentityTransport.decode(AgencyIdentityTransport.Receipt.self,
                             data: Data("not-json".utf8), status: 200))
    }

    func testPersonalSessionRoutesRequireDeviceProofWithoutStaffHeaders() throws {
        let policy = KeplerEndpointPolicy(data: config)
        let credentials = AgencyIdentityTransport.Credentials(bearer: String(repeating: "s", count: 43),
            device: .init(installationID: "installation-01234567890", secret: String(repeating: "d", count: 43),
            name: "Fixture", model: "Fixture", platform: "ios", osVersion: "26.0", appVersion: "1.0", locale: "ru"))
        for route in [AgencyIdentityTransport.Route.currentSession, .sessions, .revokeSession, .revokeOthers] {
            XCTAssertThrowsError(try AgencyIdentityTransport.request(route, body: nil, credentials: nil, policy: policy, enabled: true))
            let request = try AgencyIdentityTransport.request(route, body: nil, credentials: credentials, policy: policy, enabled: true)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + credentials.bearer)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Iumrah-Device-ID"), credentials.device.installationID)
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Iumrah-Business-Session"))
            XCTAssertFalse(request.httpShouldHandleCookies)
        }
    }
}
