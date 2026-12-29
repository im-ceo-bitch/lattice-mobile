import Foundation

/// Exact Kepler identity wire contract. This transport never reads or sends
/// staff cookies, staff session tokens or payment credentials.
protocol AgencyIdentityServing: Sendable {
    func send<T: Decodable & Sendable, Payload: Encodable & Sendable>(_ route: AgencyIdentityTransport.Route, payload: Payload,
                                               credentials: AgencyIdentityTransport.Credentials?) async throws -> T
    func logout(_ credentials: AgencyIdentityTransport.Credentials) async -> Bool
}

extension AgencyIdentityServing {
    func send<T: Decodable & Sendable, Payload: Encodable & Sendable>(_ route: AgencyIdentityTransport.Route, payload: Payload) async throws -> T {
        try await send(route, payload: payload, credentials: nil)
    }
}

struct AgencyIdentityTransport: AgencyIdentityServing {
    enum Route: String, Sendable {
        case login = "/api/business/v1/auth/login"
        case registerStart = "/api/business/v1/auth/register/start"
        case registerConfirm = "/api/business/v1/auth/register/confirm"
        case recoveryStart = "/api/business/v1/auth/recovery/start"
        case recoveryConfirm = "/api/business/v1/auth/recovery/confirm"
        case access = "/api/business/v1/access"
        case logout = "/api/business/v1/auth/logout"
        case currentSession = "/api/business/v1/auth/session"
        case sessions = "/api/business/v1/auth/sessions"
        case revokeSession = "/api/business/v1/auth/sessions/revoke"
        case revokeOthers = "/api/business/v1/auth/sessions/revoke-others"
    }
    enum Failure: LocalizedError {
        case unavailable, invalid, denied, locked, limited, conflict, login, unconfirmed, primary, emailAlreadyConnected
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Сервис временно недоступен. Повторите позже."
            case .invalid: return "Проверьте данные или код из письма."
            case .denied: return "Не удалось подтвердить доступ. Проверьте почту и пароль."
            case .primary: return "Не удалось подтвердить устройство. Восстановите доступ по электронной почте."
            case .locked: return "Аккаунт временно заблокирован. Повторите позже."
            case .limited: return "Слишком много попыток. Дождитесь окончания ограничения."
            case .emailAlreadyConnected: return "Эта почта уже зарегистрирована. Войдите в свой аккаунт."
            case .conflict: return "Данные уже используются или изменились. Проверьте их перед новой попыткой."
            case .login: return "Не удалось войти. Проверьте почту и пароль."
            case .unconfirmed: return "Сервер не подтвердил результат. Не повторяйте запрос автоматически."
            }
        }
    }
    struct Device: Codable, Sendable {
        let installationID, secret, name, model, platform, osVersion, appVersion, locale: String
    }
    struct Account: Decodable, Sendable {
        let iumrahID, displayName, email: String
    }
    struct LoginReply: Decodable, Sendable {
        struct Session: Decodable, Sendable { let token, expiresAt: String }
        let ok: Bool
        let account: Account
        let session: Session
    }
    struct CurrentSession: Decodable, Sendable {
        let ok: Bool
        let account: Account
        let expiresAt: String
    }
    struct RevokeSession: Encodable, Sendable { let sessionID: String }
    struct Challenge: Decodable, Sendable {
        let ok: Bool
        let challengeID, expiresAt: String
    }
    struct Elevation: Decodable, Sendable {
        struct AccessAccount: Decodable, Sendable { let uid: String; let until_s: Int }
        let ok: Bool
        let account: AccessAccount
    }
    struct Receipt: Decodable, Sendable { let ok: Bool }
    struct Credentials: Sendable {
        let bearer: String
        let device: Device
    }
    struct LoginPayload: Encodable, Sendable { let identifier, password: String; let device: Device }
    struct RegistrationStart: Encodable, Sendable { let email, locale: String }
    struct RecoveryConfirm: Encodable, Sendable { let challengeID, code, newPassword: String }
    struct RegistrationConfirm: Encodable, Sendable {
        let challengeID, code, firstName, lastName, password: String
        let device: Device
    }
    private struct ErrorReply: Decodable { let error: String? }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    static func request(_ route: Route, body: Data?, credentials: Credentials?, policy: KeplerEndpointPolicy,
                        enabled: Bool) throws -> URLRequest {
        guard enabled, policy.isConfigured, let url = policy.apiURL(route.rawValue),
              policy.isTrustedOrigin(url) else { throw Failure.unavailable }
        let needsCredentials = [.access, .logout, .currentSession, .sessions, .revokeSession, .revokeOthers].contains(route)
        guard needsCredentials == (credentials != nil) else { throw Failure.invalid }
        guard (body?.count ?? 0) <= 8_192 else { throw Failure.invalid }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: route == .logout ? 8 : 25)
        request.httpMethod = "POST"
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let credentials {
            guard AgencyIdentityPolicy.validSecret(credentials.bearer),
                  AgencyIdentityPolicy.validSecret(credentials.device.secret),
                  credentials.device.installationID.range(of: "^[a-zA-Z0-9-]{20,80}$", options: .regularExpression) != nil else { throw Failure.invalid }
            request.setValue("Bearer " + credentials.bearer, forHTTPHeaderField: "Authorization")
            request.setValue(credentials.device.installationID, forHTTPHeaderField: "X-Iumrah-Device-ID")
            request.setValue(credentials.device.secret, forHTTPHeaderField: "X-Iumrah-Device-Secret")
        }
        return request
    }
    static func decode<T: Decodable>(_ type: T.Type, data: Data, status: Int) throws -> T {
        guard data.count <= 128 * 1024 else { throw Failure.unconfirmed }
        switch status {
        case 200:
            do { return try JSONDecoder().decode(type, from: data) }
            catch { throw Failure.unconfirmed }
        case 400, 413, 422: throw Failure.invalid
        case 401: throw Failure.login
        case 403:
            let code = try? JSONDecoder().decode(ErrorReply.self, from: data).error
            if code == "PRIMARY_REQUIRED" || code == "DEVICE_REQUIRED" { throw Failure.primary }
            throw Failure.denied
        case 409:
            if (try? JSONDecoder().decode(ErrorReply.self, from: data).error) == "EMAIL_ALREADY_CONNECTED" {
                throw Failure.emailAlreadyConnected
            }
            throw Failure.conflict
        case 423: throw Failure.locked
        case 429: throw Failure.limited
        case 404, 405, 500...599: throw Failure.unavailable
        default: throw Failure.unconfirmed
        }
    }
    static func routeEnabled(_ route: Route, personal: Bool, company: Bool) -> Bool {
        personal && (route != .access || company)
    }
    func send<T: Decodable & Sendable, Payload: Encodable & Sendable>(_ route: Route, payload: Payload, credentials: Credentials? = nil) async throws -> T {
        let body = try JSONEncoder().encode(payload)
        let request = try Self.request(route, body: body, credentials: credentials,
                                       policy: .bundled, enabled: Self.routeEnabled(route,
                                           personal: AgencyIdentityPolicy.isPersonalIdentityEnabled,
                                           company: AgencyIdentityPolicy.isEnabled))
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (data, http) = try await BusinessBoundedResponse.read(session: session, request: request, maximumBytes: 128 * 1024)
            guard http.url == request.url else { throw Failure.unconfirmed }
            return try Self.decode(T.self, data: data, status: http.statusCode)
        } catch is BusinessBoundedResponse.Rejected {
            throw Failure.unconfirmed
        }
    }
    func logout(_ credentials: Credentials) async -> Bool {
        do {
            let receipt: Receipt = try await send(.logout, payload: [String: String](), credentials: credentials)
            return receipt.ok
        } catch Failure.login { return true }
        catch { return false }
    }
}


/// Bounded response body: reject oversize Content-Length when present, then enforce
/// the same cap on the actual stream (including chunked/decompressed responses).
/// The caller owns the ephemeral session and invalidates it on every exit.
enum BusinessBoundedResponse {
    enum Rejected: Error { case tooLarge, unexpectedResponse }

    struct Accumulator {
        let maximumBytes: Int
        private(set) var data = Data()

        init(maximumBytes: Int, expectedLength: Int64) throws {
            guard maximumBytes > 0, expectedLength <= Int64(maximumBytes) else { throw Rejected.tooLarge }
            self.maximumBytes = maximumBytes
            if expectedLength > 0 { data.reserveCapacity(Int(expectedLength)) }
        }

        mutating func append(_ byte: UInt8) throws {
            guard data.count < maximumBytes else { throw Rejected.tooLarge }
            data.append(byte)
        }
    }

    static func read(session: URLSession, request: URLRequest, maximumBytes: Int) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Rejected.unexpectedResponse }
        var body = try Accumulator(maximumBytes: maximumBytes, expectedLength: http.expectedContentLength)
        for try await byte in bytes {
            // Do not accumulate more than the accepted payload limit.
            try body.append(byte)
            if body.data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
        }
        try Task.checkCancellation()
        return (body.data, http)
    }
}
