import Foundation

/// The host supplies a trusted origin and credentials tied to a single personal sign-in.
/// The credentials provider must fail after logout or rotation of that session.
struct KeplerOrganizations {
    struct Identity {
        let uid, bearer, deviceID, deviceSecret: String
    }
    let origin: URL
    let uid: String
    let sessionID: UUID
    let workspaceLogin: String
    let identity: @Sendable () async throws -> Identity

    enum Fault: Error { case invalid, login, denied, conflict, limited, unavailable }
    enum Role: String, Codable, CaseIterable {
        case owner, admin, operatorRole = "operator", viewer
        var title: String {
            switch self {
            case .owner: return "Владелец"
            case .admin: return "Администратор"
            case .operatorRole: return "Оператор"
            case .viewer: return "Наблюдатель"
            }
        }
    }
    struct Organization: Decodable, Identifiable {
        let id, name, slug, legal: String
        let role: Role
        let version: Int
    }
    struct Member: Decodable, Identifiable {
        let id, recipient: String
        let member: String?
        let role: Role
        let expiry, version: Int
    }
    struct Draft: Decodable {
        struct Contents: Decodable { let name, country: String }
        let version: Int
        let payload: Contents
    }
    struct Creation: Encodable {
        let name, slug: String
        let requestID: UUID
    }
    struct Transfer: Encodable {
        let name, country, legalName, email, phone, slug, origins, currency, capacity: String
        let family, separate, shared, telegram, whatsapp: Bool
        let versionID: UUID?
        init(_ value: OperatorSetup) {
            name = value.trimmedName
            country = value.country
            legalName = value.legalName
            email = value.email
            phone = value.phone
            slug = value.slug
            origins = value.origins
            currency = value.currency
            capacity = value.capacity
            family = value.family
            separate = value.separate
            shared = value.shared
            telegram = value.telegram
            whatsapp = value.whatsapp
            versionID = value.versionID
        }
    }
    private struct Save: Encodable { let version: Int; let draft: Transfer }
    private struct Edit: Encodable { let version: Int; let name, slug: String }
    private struct Update: Encodable { let version: Int; let role: Role? }
    private struct Access: Decodable {
        struct Account: Decodable { let uid: String; let until_s: Int }
        let ok: Bool
        let account: Account
    }
    private struct ListReply<T: Decodable>: Decodable {
        let ok: Bool
        let items: [T]
        let invitationToken: String?
    }
    private struct Receipt: Decodable { let version: Int; let id, org: String?; let role: Role? }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private func send<T: Decodable>(_ method: String, _ path: [String], _ body: Data? = nil) async throws -> T {
        guard origin.scheme == "https", origin.host != nil, origin.user == nil, origin.password == nil,
              origin.query == nil, origin.fragment == nil, ["", "/"].contains(origin.path),
              path.allSatisfy({ $0.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil }) else { throw Fault.invalid }
        let account = try await identity()
        guard !uid.isEmpty, account.uid == uid,
              [account.bearer, account.deviceID, account.deviceSecret].allSatisfy({
                  !$0.isEmpty && $0.unicodeScalars.allSatisfy { (33...126).contains($0.value) }
              }) else { throw Fault.login }
        var url = origin.appending(path: "api/business/v1")
        for part in path { url.appendPathComponent(part) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + account.bearer, forHTTPHeaderField: "Authorization")
        request.setValue(account.deviceID, forHTTPHeaderField: "X-Iumrah-Device-ID")
        request.setValue(account.deviceSecret, forHTTPHeaderField: "X-Iumrah-Device-Secret")
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode(T.self, from: data)
        case 401: throw Fault.login
        case 403: throw Fault.denied
        case 400, 413, 422: throw Fault.invalid
        case 409: throw Fault.conflict
        case 429: throw Fault.limited
        default: throw Fault.unavailable
        }
    }
    private func list<T: Decodable>(_ path: [String]) async throws -> [T] {
        let reply: ListReply<T> = try await send("GET", path)
        guard reply.ok else { throw Fault.unavailable }
        return reply.items
    }
    private func write<T: Encodable>(_ method: String, _ path: [String], _ body: T,
                                      id: String? = nil, after: Int = 0, role: Role? = nil) async throws -> String? {
        let reply: ListReply<Receipt> = try await send(method, path, JSONEncoder().encode(body))
        guard reply.ok, reply.items.count == 1, let item = reply.items.first,
              item.version > after, id == nil || item.id == id, role == nil || item.role == role,
              path.last == "draft" || item.id?.isEmpty == false else { throw Fault.unavailable }
        return reply.invitationToken
    }
    // Organization planning is explicit, versioned storage, not a sync of local
    // staff drafts under an inferred organization. The caller supplies the
    // selected organization and must retain local drafts on any failure.
    struct RemotePlans: Decodable {
        let ok: Bool
        let products: [BusinessTourPlan]
        let departures: [BusinessDeparturePlan]
    }
    struct RemotePlanReceipt<T: Decodable>: Decodable {
        let ok: Bool
        let plan: T
        let validation: BusinessServerDepartureValidation?
    }
    private struct RemotePlanWrite<T: Encodable>: Encodable {
        let expectedRevision: Int
        let plan: T
    }
    func remotePlans(in organization: Organization) async throws -> RemotePlans {
        guard organization.role != .viewer else { throw Fault.denied }
        let reply: RemotePlans = try await send("GET", ["organizations", organization.id, "planning"])
        guard reply.ok else { throw Fault.unavailable }
        return reply
    }
    func saveProductPlan(_ plan: BusinessTourPlan, in organization: Organization) async throws -> BusinessTourPlan {
        guard organization.role != .viewer, plan.revision >= 0, plan.revision < 1_000_000_000 else { throw Fault.denied }
        let result: RemotePlanReceipt<BusinessTourPlan> = try await send("PUT",
            ["organizations", organization.id, "planning", "product", plan.id.uuidString],
            JSONEncoder().encode(RemotePlanWrite(expectedRevision: plan.revision, plan: plan)))
        guard result.ok, result.plan.id == plan.id, result.plan.revision == plan.revision + 1 else { throw Fault.conflict }
        return result.plan
    }
    func saveDeparturePlan(_ plan: BusinessDeparturePlan, in organization: Organization) async throws -> RemotePlanReceipt<BusinessDeparturePlan> {
        guard organization.role != .viewer, plan.revision >= 0, plan.revision < 1_000_000_000 else { throw Fault.denied }
        let result: RemotePlanReceipt<BusinessDeparturePlan> = try await send("PUT",
            ["organizations", organization.id, "planning", "departure", plan.id.uuidString],
            JSONEncoder().encode(RemotePlanWrite(expectedRevision: plan.revision, plan: plan)))
        guard result.ok, result.plan.id == plan.id, result.plan.revision == plan.revision + 1,
              let validation = result.validation, !validation.bookingAllowed else { throw Fault.conflict }
        return result
    }
    /// Import copies rather than deleting or overwriting any local plan. A
    /// duplicate ID returns a version conflict; caller must ask which to retain.
    func importProductDraft(_ local: BusinessTourPlan, in organization: Organization) async throws -> BusinessTourPlan {
        var candidate = local
        candidate.revision = 0
        return try await saveProductPlan(candidate, in: organization)
    }
    func importDepartureDraft(_ local: BusinessDeparturePlan, remoteProduct: BusinessTourPlan,
                              in organization: Organization) async throws -> RemotePlanReceipt<BusinessDeparturePlan> {
        var expected = local.product
        expected.revision = remoteProduct.revision
        expected.updatedAt = remoteProduct.updatedAt
        guard expected == remoteProduct else { throw Fault.conflict }
        var candidate = local
        candidate.revision = 0
        candidate.product = remoteProduct
        return try await saveDeparturePlan(candidate, in: organization)
    }
    func unlock(_ password: String) async throws -> Date {
        let reply: Access = try await send("POST", ["access"], JSONEncoder().encode(["password": password]))
        guard reply.ok, reply.account.uid == uid else { throw Fault.login }
        return Date(timeIntervalSince1970: Double(reply.account.until_s))
    }
    func organizations() async throws -> [Organization] {
        let values: [Organization] = try await list(["organizations"])
        guard Set(values.map(\.id)).count == values.count else { throw Fault.unavailable }
        return values
    }
    func create(_ value: Creation) async throws {
        _ = try await write("POST", ["organizations"], value)
    }
    func edit(_ org: Organization, name: String, slug: String) async throws {
        guard org.role == .owner || org.role == .admin else { throw Fault.denied }
        _ = try await write("PATCH", ["organizations", org.id], Edit(version: org.version, name: name, slug: slug), id: org.id, after: org.version)
    }
    private func owned(_ org: Organization, _ action: String) throws -> [String] {
        guard org.role == .owner else { throw Fault.denied }
        return ["organizations", org.id, action]
    }
    func team(_ org: Organization) async throws -> [Member] {
        let values: [Member] = try await list(owned(org, "team"))
        guard Set(values.map(\.id)).count == values.count else { throw Fault.unavailable }
        return values
    }
    func draft(_ org: Organization) async throws -> Draft? {
        let values: [Draft] = try await list(owned(org, "draft"))
        guard values.count <= 1, values.allSatisfy({ $0.version > 0 }) else { throw Fault.unavailable }
        return values.first
    }
    func transfer(_ profile: OperatorSetup, to org: Organization, version: Int) async throws {
        guard profile.issues.isEmpty, version >= 0 else { throw Fault.invalid }
        _ = try await write("PUT", owned(org, "draft"), Save(version: version, draft: Transfer(profile)), after: version)
    }
    func invite(_ org: Organization, email: String, role: Role) async throws -> String {
        guard role != .owner, let token = try await write("POST", owned(org, "invites"),
              ["email": email, "role": role.rawValue], role: role), !token.isEmpty else { throw Fault.unavailable }
        return token
    }
    func accept(_ token: String) async throws {
        _ = try await write("POST", ["accept"], ["token": token])
    }
    func update(_ member: Member, in org: Organization, role: Role?) async throws {
        guard member.role != .owner, role != .owner else { throw Fault.denied }
        let path = try owned(org, "team") + [member.id] + (role == nil ? ["revoke"] : [])
        _ = try await write(role == nil ? "POST" : "PATCH", path, Update(version: member.version, role: role),
                            id: member.id, after: member.version, role: role)
    }
}
