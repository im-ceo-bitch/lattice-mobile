import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ephemeral proof, unrelated to the device's signed-in account.
/// The public identifier used by SwiftUI must never be the invite itself.
struct TripInvite: Identifiable, Equatable, Sendable {
    let id = UUID()
    fileprivate let secret: String

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.percentEncodedHost?.lowercased() == "iumrah.app",
              parts.percentEncodedPath == "/connect", parts.port == nil, parts.user == nil,
              parts.password == nil, parts.query == nil, let fragment = parts.percentEncodedFragment,
              fragment.hasPrefix("invite=") else { return nil }
        let value = String(fragment.dropFirst(7))
        guard Self.isKey(value) else { return nil }
        secret = value
    }

    func sameLink(as other: Self) -> Bool { secret == other.secret }

    static func isKey(_ value: String) -> Bool {
        value.utf8.count == 43 && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

/// iOS can deliver the same invitation as both an activity and a URL.
/// Queue at most one other link. A duplicate must never reset a challenge.
struct TripInvitationQueue {
    private(set) var current: TripInvite?
    private(set) var pending: TripInvite?

    mutating func receive(_ url: URL) {
        guard let candidate = TripInvite(url: url) else { return }
        if let current {
            guard !current.sameLink(as: candidate),
                  pending?.sameLink(as: candidate) != true else { return }
            pending = candidate
        } else {
            current = candidate
        }
    }

    mutating func dismissed() {
        current = pending
        pending = nil
    }
}

struct TripPreview: Decodable, Sendable {
    let title, category, state: String
    let startDay, party, expires: Int
}
struct TripChallenge: Decodable, Hashable, Sendable {
    fileprivate let challenge: String
    let expires: Int
}
struct TripAccess: Decodable, Hashable, Sendable {
    fileprivate let access: String
    let expires: Int
}
struct TripDocument: Decodable, Identifiable, Equatable, Sendable {
    let kind: String
    let version, pages, issuedAt: Int
    var id: String { "\(kind)-\(version)" }
}
struct TripJourney: Decodable, Equatable, Sendable {
    let group, bus, meeting, program, guideName, guidePhone: String
    let meetingAt: Int?
    let makkahHotel, makkahRoom, madinahHotel, madinahRoom: String
    let documents: [TripDocument]
}
struct TripStatus: Decodable, Equatable, Sendable {
    let totalMinor, paidMinor, dueMinor, expires: Int
    let currency: String
    let journey: TripJourney?

    var valid: Bool {
        let docs = journey?.documents ?? []
        return currency == "USD" && totalMinor > 0 && paidMinor >= 0 && paidMinor <= totalMinor
            && dueMinor == totalMinor - paidMinor && Set(docs.map(\.kind)).count == docs.count
            && docs.allSatisfy { ["ticket", "visa", "voucher"].contains($0.kind) && $0.version > 0
                && (1...4).contains($0.pages) && $0.issuedAt > 0 }
    }
}

enum TripNotificationAction: String, Sendable { case status, telegram, disconnect }

struct TripNotifications: Decodable, Sendable {
    let telegramReady: Bool
    let telegramPaired: Bool
    let telegramURL: String?

    // A server reply must not be able to redirect a guest into another app,
    // an arbitrary site or a link containing additional tracking parameters.
    var pairingURL: URL? {
        guard let raw = telegramURL, raw.utf8.count <= 128,
              raw.range(of: #"\Ahttps://t\.me/[A-Za-z0-9_]{2,29}[Bb][Oo][Tt]\?start=[A-Za-z0-9_-]{43}\z"#,
                        options: .regularExpression) != nil else { return nil }
        return URL(string: raw)
    }

    func valid(for action: TripNotificationAction) -> Bool {
        switch action {
        case .status: return telegramURL == nil
        case .telegram: return telegramReady && !telegramPaired && pairingURL != nil
        case .disconnect: return !telegramPaired && telegramURL == nil
        }
    }
}

protocol TripServing: Sendable {
    func preview(_ invite: TripInvite) async throws -> TripPreview
    func challenge(_ invite: TripInvite, firstName: String, lastName: String, passport: String, channel: String) async throws -> TripChallenge
    func verify(_ invite: TripInvite, challenge: TripChallenge, code: String) async throws -> TripAccess
    func status(_ access: TripAccess) async throws -> TripStatus
    func document(_ access: TripAccess, item: TripDocument) async throws -> Data
    func notifications(_ access: TripAccess, action: TripNotificationAction) async throws -> TripNotifications
    func logout(_ access: TripAccess) async
}

enum TripError: LocalizedError {
    case inactive, locked, wrongCode, unavailable, invalid, mismatch, later, channel, document, telegram
    var errorDescription: String? {
        switch self {
        case .inactive: return "Ссылка больше не действует. Попросите менеджера прислать новую."
        case .locked: return "Подтвердите доступ к поездке заново."
        case .wrongCode: return "Код неверный или истёк. Проверьте его или запросите новый."
        case .unavailable: return "Поездка временно недоступна. Проверьте подключение и повторите попытку."
        case .invalid: return "Проверьте введённые данные."
        case .mismatch: return "Сверьте имя, фамилию и номер с паспортом. Если всё верно, обратитесь к менеджеру."
        case .later: return "Слишком много запросов. Подождите перед повторной попыткой."
        case .channel: return "Не удалось отправить код. Попробуйте другой способ или обратитесь к менеджеру."
        case .document: return "Документ изменился или отозван. Обновите поездку."
        case .telegram: return "Telegram временно недоступен."
        }
    }
}

private final class TripRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class TripAPI: TripServing {
    private struct Receipt: Decodable { let ok: Bool; let error: String? }
    private struct File: Decodable { let pdf: String; let version, pages: Int }
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        session = URLSession(configuration: config, delegate: TripRedirectPolicy(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    private func post<T: Decodable & Sendable>(_ path: String, key: String, body: Data = Data("{}".utf8)) async throws -> T {
        guard let url = URL(string: "https://iumrah.app/api/business/v1/trip-access/" + path),
              TripInvite.isKey(key), body.count <= 2048 else { throw TripError.invalid }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = body
        let limit = path == "document" ? 1_750_000 : 64_000
        do {
            #if canImport(FoundationNetworking)
            let (bytes, response) = try await session.data(for: request)
            #else
            let (stream, response) = try await session.bytes(for: request)
            guard response.expectedContentLength <= Int64(limit) else {
                stream.task.cancel()
                throw TripError.unavailable
            }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < limit else {
                    stream.task.cancel()
                    throw TripError.unavailable
                }
                bytes.append(byte)
            }
            #endif
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url == url, bytes.count <= limit,
                  http.mimeType == "application/json" else { throw TripError.unavailable }
            if http.statusCode == 401 { throw TripError.locked }
            if http.statusCode == 410 { throw TripError.inactive }
            let decoder = JSONDecoder()
            let receipt = try decoder.decode(Receipt.self, from: bytes)
            guard http.statusCode == 200, receipt.ok else {
                switch receipt.error {
                case "INVITATION_INACTIVE": throw TripError.inactive
                case "VERIFICATION_REQUIRED": throw TripError.locked
                case "INVALID_CODE": throw TripError.wrongCode
                case "IDENTITY_MISMATCH": throw TripError.mismatch
                case "TRY_LATER": throw TripError.later
                case "CHANNEL_UNAVAILABLE", "CODE_UNAVAILABLE": throw TripError.channel
                case "DOCUMENT_UNAVAILABLE": throw TripError.document
                case "TELEGRAM_UNAVAILABLE", "TELEGRAM_LINK_UNAVAILABLE": throw TripError.telegram
                case "INVALID_REQUEST": throw TripError.invalid
                default: throw TripError.unavailable
                }
            }
            return try decoder.decode(T.self, from: bytes)
        } catch let error as TripError { throw error }
          catch { try Task.checkCancellation(); throw TripError.unavailable }
    }

    func preview(_ invite: TripInvite) async throws -> TripPreview {
        let value: TripPreview = try await post("preview", key: invite.secret)
        guard value.state == "reserved", (1...20).contains(value.party),
              (1...100000).contains(value.startDay), !value.title.isEmpty else { throw TripError.unavailable }
        guard value.expires > Int(Date().timeIntervalSince1970) else { throw TripError.inactive }
        return value
    }
    func challenge(_ invite: TripInvite, firstName: String, lastName: String, passport: String, channel: String) async throws -> TripChallenge {
        guard ["sms","email"].contains(channel) else { throw TripError.channel }
        let payload = ["firstName":firstName, "lastName":lastName, "passport":passport, "channel":channel]
        let value: TripChallenge = try await post("challenge", key: invite.secret, body: JSONEncoder().encode(payload))
        guard TripInvite.isKey(value.challenge) else { throw TripError.unavailable }
        return value
    }
    func verify(_ invite: TripInvite, challenge: TripChallenge, code: String) async throws -> TripAccess {
        guard code.utf8.count == 6, code.utf8.allSatisfy({(48...57).contains($0)}),
              challenge.expires > Int(Date().timeIntervalSince1970) else { throw TripError.wrongCode }
        let payload = ["challenge": challenge.challenge, "code": code]
        let value: TripAccess = try await post("verify", key: invite.secret, body: JSONEncoder().encode(payload))
        guard TripInvite.isKey(value.access), value.access != invite.secret else { throw TripError.unavailable }
        return value
    }
    func status(_ access: TripAccess) async throws -> TripStatus {
        let value: TripStatus = try await post("status", key: access.access)
        guard value.valid, value.expires <= access.expires else { throw TripError.unavailable }
        return value
    }
    func document(_ access: TripAccess, item: TripDocument) async throws -> Data {
        struct Selection: Encodable { let kind: String; let version: Int }
        guard ["ticket", "visa", "voucher"].contains(item.kind), item.version > 0 else { throw TripError.document }
        let payload = Selection(kind: item.kind, version: item.version)
        let file: File = try await post("document", key: access.access, body: JSONEncoder().encode(payload))
        guard file.version == item.version, file.pages == item.pages, (1...4).contains(item.pages),
              let data = Data(base64Encoded: file.pdf), data.count <= 1_250_000, data.starts(with: Data("%PDF-".utf8)) else {
            throw TripError.document
        }
        return data
    }
    func notifications(_ access: TripAccess, action: TripNotificationAction) async throws -> TripNotifications {
        let body = try JSONEncoder().encode(["action": action.rawValue])
        let reply: TripNotifications = try await post("notifications", key: access.access, body: body)
        guard reply.valid(for: action) else { throw TripError.unavailable }
        return reply
    }
    func logout(_ access: TripAccess) async {
        let _: Receipt? = try? await post("logout", key: access.access)
    }
}
