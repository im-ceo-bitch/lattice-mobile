import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if !canImport(Combine)
// Linux has no Combine. All domain, networking and command logic is unchanged.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
#endif

private actor LocalServer {
    let base: URL
    var didDrop = false
    var posts = 0
    init(base: URL) { self.base = base }
    func send(_ input: URLRequest) async throws -> (Data, URLResponse) {
        let target = input.url!
        precondition(target.host == "iumrah-business-sandbox.helloiumrah.workers.dev" && target.scheme == "https")
        precondition(target.path.hasPrefix("/v1/presentation/"))
        precondition(input.value(forHTTPHeaderField: "Cookie") == nil && !input.httpShouldHandleCookies)
        var request = input
        request.url = base.appendingPathComponent(target.path)
        let action = try input.httpBody.map { try JSONDecoder().decode(PresentationCommand.self, from: $0).action }
        if action != nil { posts += 1 }
        let (body, raw) = try await URLSession.shared.data(for: request)
        guard let http = raw as? HTTPURLResponse else { throw PresentationFailure.invalid }
        if !didDrop && action == "pay" && http.statusCode == 200 {
            didDrop = true
            throw URLError(.networkConnectionLost)
        }
        let reply = HTTPURLResponse(url: target, statusCode: http.statusCode, httpVersion: "HTTP/1.1",
                                    headerFields: ["Content-Type": http.mimeType ?? ""])!
        return (body, reply)
    }
}

@main struct Verify {
    @MainActor static func main() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env["PROBE_ORIGIN"], let base = URL(string: raw), base.host == "127.0.0.1",
              base.scheme == "http", base.port != nil, let key = env["PROBE_KEY"] else {
            throw PresentationFailure.invalid
        }
        let server = LocalServer(base: base)
        let access = PresentationAccess(key: key, device: UUID().uuidString.lowercased())
        let client = PresentationClient(access: access, load: { try await server.send($0) })
        let store = try await PresentationStore.load(client) { preconditionFailure("Access lost") }
        for mode in DemoMode.allCases {
            var count = 0
            while let action = store.trip(mode).next {
                let original = store.trip(mode)
                await store.advance(mode, expectedRevision: original.revision)
                if store.uncertain {
                    precondition(action == "pay" && mode == .manual)
                    precondition(store.trip(mode).revision == original.revision)
                    await store.retry()
                    precondition(!store.uncertain)
                }
                precondition(store.message == nil, store.message ?? "")
                let current = store.trip(mode)
                count += 1
                precondition(current.revision == count && current.history.last?.action == action)
                await store.advance(mode, expectedRevision: original.revision)
                precondition(store.trip(mode).revision == count)
                if action == "sale" {
                    let profile = try await store.document(mode, kind: "traveler")
                    precondition(profile.count > 1000)
                }
                if action == "documents" || action == "close" {
                    for kind in ["ticket","voucher","visa"] {
                        let pdf = try await store.document(mode, kind: kind)
                        precondition(pdf.count > 1000)
                    }
                }
            }
            let final = store.trip(mode)
            precondition(final.phase == "closed" && final.profitMinor == [DemoMode.manual:50000,.hybrid:49790,.iumrah:49000][mode])
            print("PASS Swift", mode.rawValue, count, final.profitMinor)
        }
        let resumed = try await PresentationStore.load(client) { preconditionFailure("Session lost") }
        precondition(DemoMode.allCases.allSatisfy {resumed.trip($0).phase == "closed"})
        await resumed.reset(.hybrid)
        precondition(resumed.trip(.hybrid).revision == 0 && resumed.trip(.manual).phase == "closed" && resumed.trip(.iumrah).phase == "closed")
        await store.reset(.hybrid)
        precondition(store.trip(.hybrid).generation == resumed.trip(.hybrid).generation && store.message != nil)
        let posts = await server.posts
        precondition(posts == 43)
        print("PASS Swift 40 actions, lost response replay, 21 PDF reads, resume, reset, stale revision")
    }
}
