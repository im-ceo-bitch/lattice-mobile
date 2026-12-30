import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum PresentationFailure: Error, LocalizedError {
    case unauthorized, stale, invalid, unavailable, busy, missingDocument, vault
    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Код доступа недействителен. Введите действующий код демонстрации."
        case .stale: return "Выезд изменился. Проверьте его текущее состояние."
        case .invalid: return "Ответ стенда не прошёл проверку. Обновите выезд."
        case .unavailable: return "Не удалось связаться со стендом. Проверьте подключение и повторите попытку."
        case .busy: return "Стенд занят. Попробуйте ещё раз через несколько секунд."
        case .missingDocument: return "Документ недоступен для этого выезда."
        case .vault: return "Разблокируйте iPhone и повторите подключение."
        }
    }
}

/// Only synthetic data and a presentation-specific credential cross this boundary.
/// Neither business cookies nor the personal or agency authorization are used.
private final class PresentationRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct PresentationClient: Sendable {
    private static let base = URL(string: "https://iumrah-business-sandbox.helloiumrah.workers.dev/v1/presentation/")!
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 40
        return URLSession(configuration: config, delegate: PresentationRedirectGuard(), delegateQueue: nil)
    }()
    let access: PresentationAccess
    typealias Load = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let fetch: Load

    init(access: PresentationAccess) {
        self.access = access
        self.fetch = { try await Self.session.data(for: $0) }
    }
    #if DEBUG
    init(access: PresentationAccess, load: @escaping Load) {
        self.access = access
        self.fetch = load
    }
    #endif

    private func read(_ mode: DemoMode, command: PresentationCommand? = nil, file: String? = nil) async throws -> Data {
        guard access.isValid else { throw PresentationFailure.unauthorized }
        var url = Self.base.appendingPathComponent(mode.rawValue)
        if let file {
            guard ["ticket", "visa", "voucher", "traveler"].contains(file) else { throw PresentationFailure.missingDocument }
            url.appendPathComponent("documents")
            url.appendPathComponent(file)
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + access.key, forHTTPHeaderField: "Authorization")
        request.setValue(access.device, forHTTPHeaderField: "X-Presentation-ID")
        request.httpShouldHandleCookies = false
        if let command {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(command)
        }
        let (data, raw) = try await fetch(request)
        guard let response = raw as? HTTPURLResponse, response.url == url else { throw PresentationFailure.invalid }
        switch response.statusCode {
        case 200: break
        case 401, 403: throw PresentationFailure.unauthorized
        case 409: throw PresentationFailure.stale
        case 429: throw PresentationFailure.busy
        case 404 where file != nil: throw PresentationFailure.missingDocument
        default: throw PresentationFailure.unavailable
        }
        guard response.mimeType == "application/json", data.count <= (file == nil ? 65536 : 1_048_576) else {
            throw PresentationFailure.invalid
        }
        return data
    }

    func trip(_ mode: DemoMode, command: PresentationCommand? = nil) async throws -> DemoTrip {
        let data = try await read(mode, command: command)
        guard let trip = try? JSONDecoder().decode(DemoTrip.self, from: data), trip.valid(for: mode) else {
            throw PresentationFailure.invalid
        }
        if let command {
            if command.action == "reset" {
                guard trip.generation != command.generation else { throw PresentationFailure.invalid }
            } else {
                guard trip.generation == command.generation,
                      trip.history.indices.contains(command.revision),
                      trip.history[command.revision].id == command.id,
                      trip.history[command.revision].action == command.action else { throw PresentationFailure.invalid }
            }
        }
        return trip
    }

    func document(_ mode: DemoMode, kind: String, generation: String) async throws -> Data {
        struct File: Decodable { let generation, kind: String; let pdf: Data; let sandbox: Bool }
        let data = try await read(mode, file: kind)
        guard let file = try? JSONDecoder().decode(File.self, from: data),
              file.sandbox, file.kind == kind, file.generation == generation, file.pdf.starts(with: "%PDF-".utf8)
        else { throw PresentationFailure.invalid }
        return file.pdf
    }
}

