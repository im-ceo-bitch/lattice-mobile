import Foundation

@main
struct AgencyIdentityChecks {
    static func main() throws {
        let config = Data("""
        {"environment":"production","platform_api_url":"https://iumrah-backend.helloiumrah.workers.dev","backend_api_url":"https://iumrah-backend.helloiumrah.workers.dev","agency_access_enabled":true}
        """.utf8)
        let policy = KeplerEndpointPolicy(data: config)
        precondition(policy.isConfigured)
        let personalRoutes: [AgencyIdentityTransport.Route] = [.login, .registerStart, .registerConfirm, .logout]
        for route in personalRoutes {
            precondition(AgencyIdentityTransport.routeEnabled(route, personal: true, company: false))
            precondition(!AgencyIdentityTransport.routeEnabled(route, personal: false, company: true))
        }
        precondition(!AgencyIdentityTransport.routeEnabled(.access, personal: true, company: false))
        precondition(AgencyIdentityTransport.routeEnabled(.access, personal: true, company: true))
        precondition(AgencyIdentityPolicy.enabled(config: config, trustedEndpoint: true))
        precondition(!AgencyIdentityPolicy.enabled(config: config, trustedEndpoint: false))
        for value in ["{}", #"{"agency_access_enabled":false}"#, #"{"agency_access_enabled":1}"#, #"{"agency_access_enabled":"true"}"#] {
            precondition(!AgencyIdentityPolicy.enabled(config: Data(value.utf8), trustedEndpoint: true))
        }
        precondition(AgencyIdentityPolicy.validCompany(name: "Safa Umrah", slug: "safaumrah"))
        precondition(!AgencyIdentityPolicy.validCompany(name: "Safa Umrah", slug: "admin"))
        precondition(!AgencyIdentityPolicy.validCompany(name: "Safa Umrah", slug: "-safa"))
        precondition(!AgencyIdentityPolicy.validCompany(name: String(repeating: "я", count: 91), slug: "safa"))
        precondition(AgencyIdentityPolicy.validCode("012345"))
        precondition(!AgencyIdentityPolicy.validCode("１２３４５６"))
        precondition(AgencyIdentityPolicy.validPassword("test-only-example"))
        precondition(!AgencyIdentityPolicy.validPassword("1234567"))

        let device = AgencyIdentityTransport.Device(installationID: "test-device-000000000000", secret: String(repeating: "a", count: 43),
            name: "iPhone", model: "iPhone", platform: "ios", osVersion: "17", appVersion: "1", locale: "ru")
        let credential = AgencyIdentityTransport.Credentials(bearer: String(repeating: "b", count: 43), device: device)
        let body = try JSONEncoder().encode(AgencyIdentityTransport.LoginPayload(identifier: "test@example.invalid", password: "test-only-example", device: device))
        let login = try AgencyIdentityTransport.request(.login, body: body, credentials: nil, policy: policy, enabled: true)
        precondition(login.url?.path == AgencyIdentityTransport.Route.login.rawValue)
        precondition(login.value(forHTTPHeaderField: "Authorization") == nil)
        precondition(login.value(forHTTPHeaderField: "Cookie") == nil)
        precondition(!login.httpShouldHandleCookies)
        let access = try AgencyIdentityTransport.request(.access, body: Data("{}".utf8), credentials: credential, policy: policy, enabled: true)
        precondition(access.value(forHTTPHeaderField: "Authorization") == "Bearer " + credential.bearer)
        precondition(access.value(forHTTPHeaderField: "X-Iumrah-Device-ID") == device.installationID)
        do {
            _ = try AgencyIdentityTransport.request(.login, body: body, credentials: nil, policy: policy, enabled: false)
            preconditionFailure("disabled transport accepted credentials")
        } catch AgencyIdentityTransport.Failure.unavailable {}
        do {
            _ = try AgencyIdentityTransport.request(.login, body: body, credentials: credential, policy: policy, enabled: true)
            preconditionFailure("login accepted bearer")
        } catch AgencyIdentityTransport.Failure.invalid {}
        do {
            _ = try AgencyIdentityTransport.request(.access, body: body, credentials: nil, policy: policy, enabled: true)
            preconditionFailure("unauthenticated access")
        } catch AgencyIdentityTransport.Failure.invalid {}
        let reply = try AgencyIdentityTransport.decode(AgencyIdentityTransport.LoginReply.self,
            data: Data("""
            {"ok":true,"account":{"iumrahID":"00001234","displayName":"Fixture","email":"test@example.invalid"},"session":{"token":"\(credential.bearer)","expiresAt":"2027-01-01T00:00:00.000Z"}}
            """.utf8), status: 200)
        precondition(reply.account.iumrahID == "00001234")
        precondition(AgencyIdentityPolicy.serverDate(reply.session.expiresAt) != nil)
        let elevation = try AgencyIdentityTransport.decode(AgencyIdentityTransport.Elevation.self,
            data: Data(#"{"ok":true,"account":{"uid":"server-business-person","until_s":1900}}"#.utf8), status: 200)
        precondition(elevation.account.uid != reply.account.iumrahID)
        let now = Date(timeIntervalSince1970: 1000)
        let sessionEnd = now.addingTimeInterval(3600)
        precondition(AgencyIdentityPolicy.accessExpiry(until: 1900, sessionExpiry: sessionEnd, now: now) == now.addingTimeInterval(900))
        precondition(AgencyIdentityPolicy.accessExpiry(until: 999, sessionExpiry: sessionEnd, now: now) == nil)
        precondition(AgencyIdentityPolicy.accessExpiry(until: 3000, sessionExpiry: sessionEnd, now: now) == nil)
        do {
            _ = try AgencyIdentityTransport.decode(AgencyIdentityTransport.Receipt.self,
                data: Data(#"{"ok":false,"error":"PRIMARY_REQUIRED"}"#.utf8), status: 403)
            preconditionFailure("non-primary accepted")
        } catch AgencyIdentityTransport.Failure.primary {}
        do {
            _ = try AgencyIdentityTransport.decode(AgencyIdentityTransport.Receipt.self,
                data: Data(#"{"ok":false,"error":"BUSINESS_PREVIEW_DISABLED"}"#.utf8), status: 503)
            preconditionFailure("disabled backend accepted")
        } catch AgencyIdentityTransport.Failure.unavailable {}
        print("PASS: offline agency identity wire, release gate, device headers, expiry and validation")
    }
}
