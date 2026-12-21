import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Cookie-free, read-only transport for public catalogues and remote artwork.
/// It cannot send a staff session, provider token or authorization header, even
/// when a public URL happens to point at the same Worker as the Business API.
actor BusinessPublicTransport {
    static let shared = BusinessPublicTransport()
    private let session: URLSession

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: BusinessPublicOriginDelegate(), delegateQueue: nil)
    }

    static func readOnlyRequest(_ source: URLRequest) throws -> URLRequest {
        guard let url = source.url, KeplerEndpointPolicy.isSafeHTTPS(url),
              ["GET", "HEAD"].contains(source.httpMethod ?? "GET"),
              source.httpBody == nil, source.httpBodyStream == nil else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: source.timeoutInterval)
        request.httpMethod = source.httpMethod ?? "GET"
        request.httpShouldHandleCookies = false
        for header in ["Accept", "Accept-Language", "User-Agent", "Referer"] {
            if let value = source.value(forHTTPHeaderField: header) {
                request.setValue(value, forHTTPHeaderField: header)
            }
        }
        return request
    }

    static func allowsRedirect(from source: URL, to target: URL) -> Bool {
        guard KeplerEndpointPolicy.isSafeHTTPS(source), KeplerEndpointPolicy.isSafeHTTPS(target),
              let from = source.host?.lowercased(), let to = target.host?.lowercased() else { return false }
        func bookingHost(_ host: String) -> Bool {
            host == "booking.com" || host.hasSuffix(".booking.com")
        }
        return from == to || (bookingHost(from) && bookingHost(to))
    }

    func data(for source: URLRequest) async throws -> (Data, URLResponse) {
        let request = try Self.readOnlyRequest(source)
        try Task.checkCancellation()
        let result = try await session.data(for: request)
        try Task.checkCancellation()
        return result
    }
}

private final class BusinessPublicOriginDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let source = response.url, let target = request.url,
              BusinessPublicTransport.allowsRedirect(from: source, to: target) else {
            completionHandler(nil)
            return
        }
        completionHandler(try? BusinessPublicTransport.readOnlyRequest(request))
    }
}
