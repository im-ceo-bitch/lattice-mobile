import Foundation

/// The host supplies a trusted origin and credentials tied to a single personal sign-in.
/// The credentials provider must fail after logout or rotation of that session.
struct KeplerOrganizations: Sendable {
    struct Identity: Sendable, Equatable {
        let uid, bearer, deviceID, deviceSecret: String
    }
    let origin: URL
    let uid: String
    let sessionID: UUID
    let workspaceLogin: String
    let identity: @Sendable () async throws -> Identity
    private let transport: LeaseTransport

    init(origin: URL, uid: String, sessionID: UUID, workspaceLogin: String,
         identity: @escaping @Sendable () async throws -> Identity) {
        self.origin = origin; self.uid = uid; self.sessionID = sessionID
        self.workspaceLogin = workspaceLogin; self.identity = identity
        self.transport = LeaseTransport()
    }

    func closeTransport() {
        transport.session.invalidateAndCancel()
        let reads = transport.reads
        Task { await reads.close() }
    }
    func invalidateOrganizationReads(_ id: String) async {
        await transport.reads.invalidateOrganization(id)
    }

    enum Fault: Error { case invalid, login, denied, conflict, limited, unavailable }
    enum Role: String, Codable, CaseIterable {
        case owner, admin, operatorRole = "operator", viewer
        var title: String {
            switch self {
            case .owner: return "Владелец"
            case .admin: return "Администратор"
            case .operatorRole: return "Менеджер"
            case .viewer: return "Наблюдатель"
            }
        }
    }
    enum CompanyVerification: String, Codable, CaseIterable {
        case unverified, underReview = "under_review", verified, rejected
        var title: String {
            switch self {
            case .unverified: return "Компания не верифицирована"
            case .underReview: return "Компания на проверке"
            case .verified: return "iumrah Verified"
            case .rejected: return "Проверка не пройдена"
            }
        }
    }
    enum DomainRoot: String, Codable, CaseIterable, Identifiable {
        case uz = "iumrah.uz", app = "iumrah.app"
        var id: String { rawValue }
        func address(label: String) -> String { label + "." + rawValue }
    }
    struct Organization: Decodable, Identifiable, Equatable {
        let id, name, slug, legal: String
        let role: Role
        let version: Int
        let domainRoot: DomainRoot?
        let workspaceReady: Int?
        var ownerPending: Int? = nil
        var isPendingOwner: Bool { ownerPending == 1 && role == .admin }
        var managesTeam: Bool { role == .owner || isPendingOwner }
        var roleTitle: String { isPendingOwner ? "Менеджер настройки" : role.title }
        var domainAddresses: [String] { DomainRoot.allCases.map { $0.address(label: slug) } }
        var domainAddress: String? { workspaceReady == 1 ? domainAddresses.first : domainRoot?.address(label: slug) }
        var verification: CompanyVerification? { CompanyVerification(rawValue: legal) }
    }
    struct Member: Decodable, Identifiable, Equatable {
        let id, recipient: String
        let member: String?
        let role: Role
        let expiry, version: Int
    }
    struct Draft: Decodable, Equatable {
        struct Contents: Decodable, Equatable {
            let name, country: String
            let legalName, email, phone, slug, origins, currency, capacity: String?
            let family, separate, shared, telegram, whatsapp: Bool?
            let versionID: UUID?
            func profile() -> OperatorSetup {
                var value = OperatorSetup()
                value.name = name; value.country = country
                value.legalName = legalName ?? ""; value.email = email ?? ""; value.phone = phone ?? ""
                value.slug = slug ?? ""; value.origins = origins ?? ""; value.currency = currency ?? ""
                value.capacity = capacity ?? ""; value.family = family ?? false
                value.separate = separate ?? false; value.shared = shared ?? false
                value.telegram = telegram ?? false; value.whatsapp = whatsapp ?? false
                value.versionID = versionID
                return value
            }
        }
        let version: Int
        let payload: Contents
    }
    struct Workspace: Codable, Equatable {
        var country = ""
        var city = ""
        var currency = "UZS"
        var email = ""
        var phone = ""
        var accent = "#101010"
        var logo = ""
        var locationValid: Bool {
            !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            country.count <= 80 && city.count <= 80 &&
            currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        }
        var contactValid: Bool { AgencyIdentityPolicy.validEmail(email) && (5...40).contains(phone.trimmingCharacters(in: .whitespacesAndNewlines).count) }
        var valid: Bool {
            locationValid && (email.isEmpty || AgencyIdentityPolicy.validEmail(email)) && (phone.isEmpty || (5...40).contains(phone.trimmingCharacters(in: .whitespacesAndNewlines).count)) && logo.utf8.count <= 44000 &&
            accent.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
        }
    }
    struct WorkspaceRecord: Decodable, Equatable {
        let version: Int
        let payload: Workspace?
    }
    private struct BrandSave: Encodable { let version: Int; let workspace: Workspace }
    enum CreatorRole: String, Codable, CaseIterable { case owner, manager }
    struct Creation: Codable, Equatable {
        let name, slug: String
        let requestID: UUID
        let domainRoot: DomainRoot?
        let workspace: Workspace?
        let creatorRole: CreatorRole?
        init(name: String, slug: String, requestID: UUID, domainRoot: DomainRoot? = nil, workspace: Workspace? = nil, creatorRole: CreatorRole? = nil) {
            self.name = name; self.slug = slug; self.requestID = requestID; self.domainRoot = domainRoot; self.workspace = workspace; self.creatorRole = creatorRole
        }
    }
    private struct DomainAvailability: Decodable { let ok, available: Bool }
    private struct DomainAssignment: Decodable { let org: String; let root: DomainRoot }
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
    private struct OpsFailure: Decodable { let ok: Bool; let error: String }
    private struct Receipt: Decodable { let version: Int; let id, org: String?; let role: Role?; let domainRoot: DomainRoot? }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private final class LeaseTransport: @unchecked Sendable {
        let session: URLSession
        let reads = AgencyReadRepository()

        init() {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.timeoutIntervalForResource = 30
            config.httpMaximumConnectionsPerHost = 4
            session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        }
        deinit { session.invalidateAndCancel() }
    }

    private func send<T: Decodable>(_ method: String, _ path: [String], _ body: Data? = nil,
                                    operations: Bool = false, policy: AgencyReadPolicy = .cached,
                                    validate: (@Sendable (T) throws -> Void)? = nil) async throws -> T {
        guard AgencyIdentityPolicy.isEnabled, origin == KeplerEndpointPolicy.productionOrigin, origin.scheme == "https", origin.host != nil, origin.user == nil, origin.password == nil,
              origin.query == nil, origin.fragment == nil, ["", "/"].contains(origin.path),
              path.allSatisfy({ $0.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil }) else { throw Fault.invalid }
        let account = try await identity()
        guard !uid.isEmpty, account.uid == uid,
              [account.bearer, account.deviceID, account.deviceSecret].allSatisfy({
                  !$0.isEmpty && $0.unicodeScalars.allSatisfy { (33...126).contains($0.value) }
              }) else { throw Fault.login }

        func decode(_ data: Data) throws -> T {
            do {
                let value = try JSONDecoder().decode(T.self, from: data)
                try validate?(value)
                return value
            } catch let fault as Fault { throw fault }
            catch { throw Fault.unavailable }
        }

        if method == "GET", !operations, body == nil, AgencyReadRepository.lifetime(path) != nil {
            let data = try await transport.reads.read(path, policy: policy) {
                let bytes = try await self.requestData(method, path, body, operations: operations, account: account)
                // Cache only a schema- and endpoint-validated response.
                let decoded: T
                do { decoded = try JSONDecoder().decode(T.self, from: bytes) } catch { throw Fault.unavailable }
                try validate?(decoded)
                return bytes
            }
            // A cache hit is not permission to read after logout or lease rotation.
            try Task.checkCancellation()
            let refreshed = try await identity()
            guard refreshed == account else { throw Fault.login }
            try Task.checkCancellation()
            return try decode(data)
        }

        let affected = method == "GET" ? Set<AgencyReadRepository.Path>() : AgencyReadRepository.affected(by: path)
        if !affected.isEmpty { await transport.reads.beginMutation(affected) }
        do {
            let data = try await requestData(method, path, body, operations: operations, account: account)
            let value = try decode(data)
            if !affected.isEmpty { await transport.reads.endMutation(affected) }
            return value
        } catch {
            if !affected.isEmpty { await transport.reads.endMutation(affected) }
            throw error
        }
    }

    private func requestData(_ method: String, _ path: [String], _ body: Data?,
                             operations: Bool, account: Identity) async throws -> Data {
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
        let session = transport.session
        guard try await identity() == account else { throw Fault.login }
        try Task.checkCancellation()
        let received: (Data, HTTPURLResponse)
        do {
            received = try await BusinessBoundedResponse.read(session: session, request: request, maximumBytes: 2 * 1024 * 1024)
        } catch is BusinessBoundedResponse.Rejected {
            throw Fault.unavailable
        }
        let (data, response) = received
        try Task.checkCancellation()
        let refreshed = try await identity()
        try Task.checkCancellation()
        guard refreshed == account, response.url == request.url else { throw Fault.login }
        guard data.count <= 2 * 1024 * 1024 else { throw Fault.unavailable }
        let status = response.statusCode
        if operations, [400, 403, 404, 409, 413, 422, 429].contains(status) {
            if let failure = try? JSONDecoder().decode(OpsFailure.self, from: data), !failure.ok,
               failure.error.utf8.count <= 80,
               failure.error.range(of: "^[A-Z0-9_]+$", options: .regularExpression) != nil {
                if status == 403 && ["ACCESS_DENIED", "DEVICE_REQUIRED", "PERSONAL_ACCOUNT_REQUIRED",
                                     "PRIMARY_REQUIRED", "STEP_UP_REQUIRED", "VERIFIED_ACCOUNT_REQUIRED"].contains(failure.error) {
                    throw Fault.denied
                }
                throw AgencySalesContract.Rejected(status: status, code: failure.error)
            }
            // A malformed error is not evidence that the mutation was rejected.
            throw Fault.unavailable
        }
        switch status {
        case 200: return data
        case 401: throw Fault.login
        case 403: throw Fault.denied
        case 400, 413, 422: throw Fault.invalid
        case 409: throw Fault.conflict
        case 429: throw Fault.limited
        default: throw Fault.unavailable
        }
    }
    private func list<T: Decodable>(_ path: [String], policy: AgencyReadPolicy = .cached,
                                    validate: @escaping @Sendable ([T]) throws -> Void = { _ in }) async throws -> [T] {
        let reply: ListReply<T> = try await send("GET", path, policy: policy, validate: { (reply: ListReply<T>) in
            guard reply.ok else { throw Fault.unavailable }
            try validate(reply.items)
        })
        return reply.items
    }
    private func write<T: Encodable>(_ method: String, _ path: [String], _ body: T,
                                      id: String? = nil, after: Int = 0, role: Role? = nil) async throws -> String? {
        let reply: ListReply<Receipt> = try await send(method, path, JSONEncoder().encode(body))
        guard reply.ok, reply.items.count == 1, let item = reply.items.first,
              item.version > after, id == nil || item.id == id, role == nil || item.role == role,
              ["draft", "branding"].contains(path.last ?? "") || item.id?.isEmpty == false else { throw Fault.unavailable }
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
    private func planningAllowed(_ organization: Organization) -> Bool {
        AgencyPlanningContract.canEdit(role: organization.role.rawValue, legal: organization.legal)
    }
    func remotePlans(in organization: Organization, policy: AgencyReadPolicy = .cached) async throws -> RemotePlans {
        guard planningAllowed(organization) else { throw Fault.denied }
        return try await send("GET", ["organizations", organization.id, "planning"], policy: policy, validate: { (reply: RemotePlans) in
            guard reply.ok, AgencyPlanningContract.validSnapshot(products: reply.products, departures: reply.departures)
            else { throw Fault.unavailable }
        })
    }
    func saveProductPlan(_ plan: BusinessTourPlan, in organization: Organization) async throws -> BusinessTourPlan {
        guard planningAllowed(organization) else { throw Fault.denied }
        let body: Data
        do { body = try AgencyPlanningContract.encodeProduct(plan) } catch { throw Fault.invalid }
        let result: RemotePlanReceipt<BusinessTourPlan> = try await send("PUT",
            ["organizations", organization.id, "planning", "product", plan.id.uuidString], body)
        guard result.ok, result.validation == nil, AgencyPlanningContract.validProduct(result.plan),
              AgencyPlanningContract.matchesReceipt(submitted: .product(plan), saved: .product(result.plan))
        else { throw Fault.unavailable }
        return result.plan
    }
    func saveDeparturePlan(_ plan: BusinessDeparturePlan, in organization: Organization) async throws -> RemotePlanReceipt<BusinessDeparturePlan> {
        guard planningAllowed(organization) else { throw Fault.denied }
        let body: Data
        do { body = try AgencyPlanningContract.encodeDeparture(plan) } catch { throw Fault.invalid }
        let result: RemotePlanReceipt<BusinessDeparturePlan> = try await send("PUT",
            ["organizations", organization.id, "planning", "departure", plan.id.uuidString], body)
        guard result.ok, AgencyPlanningContract.validDeparture(result.plan),
              AgencyPlanningContract.matchesReceipt(submitted: .departure(plan), saved: .departure(result.plan)),
              AgencyPlanningContract.validationIsSafe(result.validation, for: result.plan)
        else { throw Fault.unavailable }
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
    func organizations(policy: AgencyReadPolicy = .cached) async throws -> [Organization] {
        try await list(["organizations"], policy: policy, validate: { (values: [Organization]) in
            guard Set(values.map(\.id)).count == values.count, values.allSatisfy({
                AgencyIdentityPolicy.validIdentityID($0.id) && $0.version > 0 && $0.verification != nil
            }) else { throw Fault.unavailable }
        })
    }
    func domainAvailable(label: String) async throws -> Bool {
        guard AgencyIdentityPolicy.validDomainLabel(label) else { throw Fault.invalid }
        let reply: DomainAvailability = try await send("GET", ["organizations", "domain-availability", label])
        guard reply.ok else { throw Fault.unavailable }
        return reply.available
    }
    func create(_ value: Creation) async throws -> String {
        guard AgencyIdentityPolicy.validCompany(name: value.name, slug: value.slug) else { throw Fault.invalid }
        if let workspace = value.workspace, !workspace.valid || !AgencyIdentityPolicy.validDomainLabel(value.slug) { throw Fault.invalid }
        let reply: ListReply<Receipt> = try await send("POST", ["organizations"], JSONEncoder().encode(value))
        guard reply.ok, reply.items.count == 1, let item = reply.items.first,
              item.version > 0, let id = item.id, AgencyIdentityPolicy.validIdentityID(id),
              value.workspace == nil || AgencyIdentityPolicy.validDomainLabel(value.slug) else { throw Fault.unavailable }
        return id
    }
    func workspace(_ org: Organization, policy: AgencyReadPolicy = .cached) async throws -> WorkspaceRecord {
        let records: [WorkspaceRecord] = try await list(["organizations", org.id, "branding"], policy: policy, validate: { (records: [WorkspaceRecord]) in
            guard records.count == 1, let record = records.first, record.version >= 0 else { throw Fault.unavailable }
        })
        return records[0]
    }
    func saveWorkspace(_ workspace: Workspace, to org: Organization, version: Int) async throws {
        guard workspace.valid, org.managesTeam, version >= 0, AgencyIdentityPolicy.validDomainLabel(org.slug) else { throw Fault.invalid }
        _ = try await write("PUT", ["organizations", org.id, "branding"], BrandSave(version: version, workspace: workspace), after: version)
    }
    func edit(_ org: Organization, name: String, slug: String) async throws {
        guard org.role == .owner || org.role == .admin else { throw Fault.denied }
        guard AgencyIdentityPolicy.validCompany(name: name, slug: slug) else { throw Fault.invalid }
        _ = try await write("PATCH", ["organizations", org.id], Edit(version: org.version, name: name, slug: slug), id: org.id, after: org.version)
    }
    private func owned(_ org: Organization, _ action: String) throws -> [String] {
        guard org.role == .owner else { throw Fault.denied }
        return ["organizations", org.id, action]
    }
    func team(_ org: Organization, policy: AgencyReadPolicy = .cached) async throws -> [Member] {
        guard org.managesTeam else { throw Fault.denied }
        return try await list(["organizations", org.id, "team"], policy: policy, validate: { (values: [Member]) in
            guard Set(values.map(\.id)).count == values.count, values.allSatisfy({
                AgencyIdentityPolicy.validIdentityID($0.id) && $0.version > 0
            }) else { throw Fault.unavailable }
        })
    }
    func draft(_ org: Organization, policy: AgencyReadPolicy = .cached) async throws -> Draft? {
        let values: [Draft] = try await list(owned(org, "draft"), policy: policy, validate: { (values: [Draft]) in
            guard values.count <= 1, values.allSatisfy({ $0.version > 0 }) else { throw Fault.unavailable }
        })
        return values.first
    }
    func transfer(_ profile: OperatorSetup, to org: Organization, version: Int) async throws {
        guard profile.issues.isEmpty, version >= 0 else { throw Fault.invalid }
        _ = try await write("PUT", owned(org, "draft"), Save(version: version, draft: Transfer(profile)), after: version)
    }
    func invite(_ org: Organization, role: Role) async throws -> String {
        guard (org.isPendingOwner && role == .owner) || (org.role == .owner && role != .owner) else { throw Fault.denied }
        guard let token = try await write("POST", ["organizations", org.id, "invites"],
              ["role": role.rawValue], role: role), AgencyIdentityPolicy.validSecret(token) else { throw Fault.unavailable }
        return token
    }
    struct InvitationPreview: Decodable {
        let org, name: String
        let role: Role
        let expiry: Int
    }
    func previewInvitation(_ token: String) async throws -> InvitationPreview {
        guard AgencyIdentityPolicy.validSecret(token) else { throw Fault.invalid }
        let reply: ListReply<InvitationPreview> = try await send("POST", ["invitation", "preview"], JSONEncoder().encode(["token": token]))
        guard reply.ok, reply.items.count == 1, let item = reply.items.first,
              AgencyIdentityPolicy.validIdentityID(item.org), item.expiry > Int(Date().timeIntervalSince1970) else { throw Fault.unavailable }
        return item
    }
    func accept(_ token: String) async throws -> String {
        guard AgencyIdentityPolicy.validSecret(token) else { throw Fault.invalid }
        let reply: ListReply<Receipt> = try await send("POST", ["accept"], JSONEncoder().encode(["token": token]))
        guard reply.ok, reply.items.count == 1, let item = reply.items.first,
              item.version > 0, let org = item.org, AgencyIdentityPolicy.validIdentityID(org),
              item.role != nil else { throw Fault.unavailable }
        return org
    }
    func update(_ member: Member, in org: Organization, role: Role?) async throws {
        guard (org.isPendingOwner && member.role == .owner && role == nil) || (org.role == .owner && member.role != .owner && role != .owner) else { throw Fault.denied }
        let path = ["organizations", org.id, "team", member.id] + (role == nil ? ["revoke"] : [])
        _ = try await write(role == nil ? "POST" : "PATCH", path, Update(version: member.version, role: role),
                            id: member.id, after: member.version, role: role)
    }
}

// Business03/04 Rust workspace. The separate release bit remains false in
// distributed configuration. No clients, prices or bookings cross into Root.
extension KeplerOrganizations {
    typealias Sales = AgencySalesContract
    static var agencySalesEnabled: Bool {
        let config = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return Sales.enabled(config: config, identityEnabled: AgencyIdentityPolicy.isEnabled)
    }

    private enum SalesRead: String { case overview, groups, clients, offers, bookings }
    private func salesRead<T: Decodable>(_ kind: SalesRead, in org: Organization) async throws -> Sales.Envelope<T> {
        guard Self.agencySalesEnabled, Sales.canRead(role: org.role.rawValue, legal: org.legal),
              org.role != .viewer || kind == .overview else { throw Fault.denied }
        do { return try await send("GET", ["organizations", org.id, "ops", kind.rawValue], operations: true) }
        catch let error as Sales.Rejected where error.status == 403 { throw Fault.denied }
    }

    func salesSnapshot(in org: Organization) async throws -> Sales.Snapshot {
        guard Self.agencySalesEnabled else { throw Fault.denied }
        if org.role == .viewer {
            let summary: Sales.Envelope<Sales.Overview> = try await salesRead(.overview, in: org)
            guard let value = Sales.Snapshot.viewerSnapshot(summary) else { throw Fault.unavailable }
            return value
        }
        // Rust revisions are organization-wide; concurrent reads are accepted
        // only if their revision, clock and inventory projection agree.
        async let summary: Sales.Envelope<Sales.Overview> = salesRead(.overview, in: org)
        async let groups: Sales.Envelope<[Sales.Group]> = salesRead(.groups, in: org)
        async let people: Sales.Envelope<[Sales.Person]> = salesRead(.clients, in: org)
        async let offers: Sales.Envelope<[Sales.Offer]> = salesRead(.offers, in: org)
        async let bookings: Sales.Envelope<[Sales.Booking]> = salesRead(.bookings, in: org)
        let values = try await (summary, groups, people, offers, bookings)
        try Task.checkCancellation()
        guard let result = Sales.Snapshot.assemble(values.0, values.1, values.2, values.3, values.4) else {
            throw Fault.conflict
        }
        return result
    }

    /// Body is generated once before the initial request. Retrying an uncertain
    /// result must use the same command, revision, requestID and exact bytes.
    func submitSales(_ command: Sales.Command, revision: Int, requestID: String, body: Data,
                     in org: Organization) async throws -> Sales.Receipt {
        guard Self.agencySalesEnabled, Sales.canWrite(role: org.role.rawValue, legal: org.legal),
              (command.action != .groups || Sales.manager(org.role.rawValue)),
              (command.action != .transition || command.targetID != nil),
              (try command.encode(revision: revision, requestID: requestID)) == body else { throw Fault.denied }
        if case .confirm = command {
            guard Sales.manager(org.role.rawValue), org.legal == "verified" else { throw Fault.denied }
        }
        let result: Sales.Receipt = try await send("POST", ["organizations", org.id, "ops", command.action.rawValue],
                                                   body, operations: true)
        guard result.matches(revision: revision, command: command) else { throw Fault.unavailable }
        return result
    }
}

// Group operations are independently gated. All data and file reads use the
// same ephemeral, redirect-free, actor-bound transport as sales.
extension KeplerOrganizations {
    typealias GroupOps = AgencyGroupContract
    static var agencyGroupEnabled: Bool {
        let config = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return GroupOps.enabled(config: config, salesEnabled: agencySalesEnabled)
    }
    private func groupRead<T: Decodable>(_ path: [String], in org: Organization) async throws -> T {
        guard Self.agencyGroupEnabled, Sales.canWrite(role: org.role.rawValue, legal: org.legal),
              Sales.id(org.id), path.allSatisfy(Sales.id) else { throw Fault.denied }
        do { return try await send("GET", ["organizations", org.id, "ops"] + path, operations: true) }
        catch let error as Sales.Rejected where error.status == 403 { throw Fault.denied }
    }
    private func groupActivity(in org: Organization, enabled: Bool) async throws -> Sales.Envelope<[AgencyConnectContract.Activity]>? {
        guard enabled else { return nil }
        return try await groupRead(["notifications"], in: org)
    }
    func groupSnapshot(id: String, person: String?, in org: Organization) async throws -> GroupOps.Snapshot {
        guard Self.agencyGroupEnabled, Sales.canWrite(role: org.role.rawValue, legal: org.legal),
              Sales.id(id) else { throw Fault.denied }
        let sales = try await salesSnapshot(in: org)
        guard sales.group(id) != nil else { throw Fault.conflict }
        if let person {
            guard Sales.id(person), sales.bookings.contains(where: { $0.group == id && $0.people.contains(person) }) else { throw Fault.denied }
        }
        async let roster: Sales.Envelope<[GroupOps.Member]> = groupRead(["roster", id], in: org)
        async let tasks: Sales.Envelope<[GroupOps.GroupTask]> = groupRead(["tasks"], in: org)
        let includeActivity = Self.agencyConnectEnabled
        async let activity = groupActivity(in: org, enabled: includeActivity)
        let documents: Sales.Envelope<[GroupOps.Document]>?
        if let person { documents = try await groupRead(["documents", person], in: org) }
        else { documents = nil }
        let values = try await (roster, tasks, activity)
        try Task.checkCancellation()
        guard let result = GroupOps.Snapshot.assemble(organizationID: org.id, sales: sales, groupID: id, roster: values.0,
            tasks: values.1, selectedClient: person, documents: documents, activity: values.2) else { throw Fault.conflict }
        return result
    }
    func groupFile(_ document: GroupOps.Document, in state: GroupOps.Snapshot, organization org: Organization) async throws -> Data {
        guard state.organizationID == org.id, state.document(document.id) == document, document.file != nil else { throw Fault.denied }
        let result: GroupOps.File = try await groupRead(["files", document.id], in: org)
        guard let bytes = result.verified(for: document, revision: state.revision) else { throw Fault.conflict }
        return bytes
    }
    func submitGroup(_ command: GroupOps.Command, revision: Int, requestID: String, body: Data,
                     in org: Organization) async throws -> GroupOps.WriteReply {
        guard Self.agencyGroupEnabled, !command.isConnect || Self.agencyConnectEnabled, !command.isCompletion || Self.agencyManagementEnabled, Sales.canWrite(role: org.role.rawValue, legal: org.legal),
              (try command.encode(revision: revision, requestID: requestID)) == body else { throw Fault.denied }
        if command.action == "review" || command.action == "transition" {
            guard Sales.manager(org.role.rawValue) else { throw Fault.denied }
        }
        let receipt: GroupOps.WriteReply = try await send("POST", ["organizations", org.id, "ops", command.action], body, operations: true)
        guard receipt.valid(for: command, revision: revision) else { throw Fault.unavailable }
        return receipt
    }
}

// Existing Business05 read-only sandbox gateway projection. The provider API
// has no group revision, so it is never used to derive service readiness.
extension KeplerOrganizations {
    static var agencyLogisticsEnabled: Bool {
        let config = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return AgencyLogisticsContract.enabled(config: config, groupEnabled: agencyGroupEnabled)
    }
    func logisticsProviders(bookingID: String, in snapshot: GroupOps.Snapshot,
                            organization org: Organization) async throws -> AgencyLogisticsContract.ProviderRead {
        guard Self.agencyLogisticsEnabled, snapshot.organizationID == org.id,
              snapshot.booking(bookingID)?.status.occupies == true else { throw Fault.denied }
        let reply: AgencyLogisticsContract.Reply = try await groupRead(["providers", bookingID], in: org)
        guard reply.valid else { throw Fault.unavailable }
        return .init(organizationID: org.id, groupID: snapshot.group.id, bookingID: bookingID,
                     groupRevision: snapshot.revision, jobs: reply.data, receivedAt: Date())
    }
}

// Group Connect release is independent of logistics and off by default.
extension KeplerOrganizations {
    static var agencyConnectEnabled: Bool {
        let config = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return AgencyConnectContract.enabled(config: config, groupEnabled: agencyGroupEnabled)
    }
}

// Management reads are isolated from the sales mutation lane and require
// a current matching workspace snapshot. Unknown responses are never empty.
extension KeplerOrganizations {
    static var agencyManagementEnabled: Bool {
        let config = Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return AgencyManagementContract.enabled(config: config, groupEnabled: agencyGroupEnabled)
    }

    func managementSchedule(in org: Organization, sales: Sales.Snapshot) async throws -> AgencyManagementContract.Schedule {
        guard Self.agencyManagementEnabled, Sales.canWrite(role: org.role.rawValue, legal: org.legal),
              !sales.overviewOnly else { throw Fault.denied }
        async let calendar: Sales.Envelope<[AgencyManagementContract.Event]> = groupRead(["calendar"], in: org)
        async let tasks: Sales.Envelope<[GroupOps.GroupTask]> = groupRead(["tasks"], in: org)
        let values = try await (calendar, tasks)
        try Task.checkCancellation()
        guard let schedule = AgencyManagementContract.Schedule.assemble(organizationID: org.id, sales: sales,
              calendar: values.0, tasks: values.1) else { throw Fault.conflict }
        return schedule
    }

    func managementMargin(offer: Sales.Offer, in org: Organization, sales: Sales.Snapshot) async throws -> AgencyManagementContract.MarginReply {
        guard Self.agencyManagementEnabled, Sales.manager(org.role.rawValue),
              Sales.canWrite(role: org.role.rawValue, legal: org.legal),
              !sales.overviewOnly, sales.offer(offer.id) == offer else { throw Fault.denied }
        let reply: AgencyManagementContract.MarginReply = try await groupRead(["margin", offer.id], in: org)
        try Task.checkCancellation()
        guard reply.verified(offer: offer, sales: sales, role: org.role.rawValue) else { throw Fault.conflict }
        return reply
    }
}

extension KeplerOrganizations {
    private struct SaleList: Decodable { let ok: Bool; let items: [ActiveSale]; let more: Bool }
    private struct SaleStatus: Decodable { let ok: Bool; let sale: ActiveSale }
    private struct SaleDocument: Decodable { let ok: Bool; let jpeg: String }
    private struct SalePDF: Decodable { let ok: Bool; let pdf: String; let version, pages: Int }
    private struct SalePDFVersions: Decodable { let ok: Bool; let items: [ActiveSalePDFVersion] }
    private struct ConnectWrite: Encodable { let inviteID: String }
    private struct SaleCreate: Encodable { let id, groupID: String; let groupRevision, party: Int }
    private struct ContactWrite: Encodable { let expectedRevision: Int; let contact: ActiveSaleContact }
    private struct TravelerWrite: Encodable { let expectedRevision: Int; let fields: ActiveSalePassport; let jpeg: String?; let pages: [String]?; let consent: Bool }
    private struct RevisionWrite: Encodable { let expectedRevision: Int }
    private struct PayPrepare: Encodable { let depositMinor: Int }
    private struct PayCheckout: Encodable { let installmentID: String }
    private func salePath(_ org: Organization, _ tail: [String] = []) throws -> [String] {
        guard planningAllowed(org) else { throw Fault.denied }
        return ["organizations", org.id, "active-sales"] + tail
    }
    func activeSales(_ org: Organization) async throws -> ([ActiveSale], Bool) {
        let r: SaleList = try await send("GET", salePath(org), operations: true)
        guard r.ok else { throw Fault.unavailable }; return (r.items, r.more)
    }
    func createSale(_ org: Organization, id: UUID, group: BusinessDeparturePlan, party: Int) async throws -> ActiveSaleDetail {
        let body = SaleCreate(id: id.uuidString, groupID: group.id.uuidString, groupRevision: group.revision, party: party)
        return try await send("POST", salePath(org), JSONEncoder().encode(body), operations: true)
    }
    func activeSale(_ org: Organization, id: String) async throws -> ActiveSaleDetail {
        try await send("GET", salePath(org, [id]), operations: true)
    }
    func activeSaleStatus(_ org: Organization, id: String) async throws -> ActiveSale {
        let r: SaleStatus = try await send("GET", salePath(org, [id, "status"]), operations: true)
        guard r.ok else { throw Fault.unavailable }; return r.sale
    }
    func saveSaleContact(_ org: Organization, id: String, revision: Int, contact: ActiveSaleContact) async throws -> ActiveSaleDetail {
        try await send("PUT", salePath(org, [id, "contact"]), JSONEncoder().encode(ContactWrite(expectedRevision: revision, contact: contact)), operations: true)
    }
    func saveSaleTraveler(_ org: Organization, id: String, revision: Int, slot: Int, fields: ActiveSalePassport, pages: [String]?) async throws -> ActiveSaleDetail {
        try await send("PUT", salePath(org, [id, "travelers", String(slot)]), JSONEncoder().encode(TravelerWrite(expectedRevision: revision, fields: fields, jpeg: nil, pages: pages, consent: true)), operations: true)
    }
    func saleDocument(_ org: Organization, id: String, slot: Int) async throws -> Data {
        let r: SaleDocument = try await send("GET", salePath(org, [id, "travelers", String(slot), "document"]), operations: true)
        guard r.ok, let data = Data(base64Encoded: r.jpeg), data.count <= 255000 else { throw Fault.unavailable }; return data
    }
    func salePDFVersions(_ org: Organization, id: String, slot: Int) async throws -> [ActiveSalePDFVersion] {
        let r: SalePDFVersions = try await send("GET", salePath(org, [id, "travelers", String(slot), "pdf-versions"]), operations: true)
        guard r.ok, r.items.count <= 25 else { throw Fault.unavailable }; return r.items
    }
    func salePDF(_ org: Organization, id: String, slot: Int, version: Int? = nil) async throws -> Data {
        let tail = [id, "travelers", String(slot), "pdf"] + (version.map { [String($0)] } ?? [])
        let r: SalePDF = try await send("GET", salePath(org, tail), operations: true)
        guard r.ok, r.version > 0, version == nil || version == r.version, (1...4).contains(r.pages),
              let data = Data(base64Encoded: r.pdf), data.count <= 1_250_000,
              data.starts(with: Data("%PDF-".utf8)) else { throw Fault.unavailable }
        return data
    }
    func saleConnect(_ org: Organization, id: String) async throws -> ActiveSaleConnect {
        try await send("GET", salePath(org, [id, "connect"]), operations: true)
    }
    func finishSaleConnect(_ org: Organization, id: String) async throws -> ActiveSaleConnect {
        try await send("POST", salePath(org, [id, "connect", "finish"]), Data("{}".utf8), operations: true)
    }
    func changeSaleConnect(_ org: Organization, id: String, invite: String, action: String, channel: String? = nil) async throws -> ActiveSaleConnect {
        guard ["revoke","send","check"].contains(action),
              action == "revoke" ? channel == nil : ["sms","email","whatsapp"].contains(channel ?? "") else { throw Fault.invalid }
        let tail = [id,"connect",action] + (channel.map { [$0] } ?? [])
        return try await send("POST", salePath(org, tail), JSONEncoder().encode(ConnectWrite(inviteID: invite)), operations: true)
    }
    func changeSale(_ org: Organization, id: String, revision: Int, reserve: Bool) async throws -> ActiveSaleDetail {
        try await send("PUT", salePath(org, [id, reserve ? "reserve" : "cancel"]), JSONEncoder().encode(RevisionWrite(expectedRevision: revision)), operations: true)
    }
    func salePayment(_ org: Organization, id: String) async throws -> ActiveSalePayment {
        try await send("GET", salePath(org, [id, "payment"]), operations: true)
    }
    func prepareSalePayment(_ org: Organization, id: String, deposit: Int) async throws -> ActiveSalePayment {
        try await send("POST", salePath(org, [id, "payment", "prepare"]), JSONEncoder().encode(PayPrepare(depositMinor: deposit)), operations: true)
    }
    func recoverSalePayment(_ org: Organization, id: String) async throws -> ActiveSalePayment {
        try await send("POST", salePath(org, [id, "payment", "recover"]), Data("{}".utf8), operations: true)
    }
    func checkoutSalePayment(_ org: Organization, id: String, installment: String) async throws -> ActiveSalePayment {
        try await send("POST", salePath(org, [id, "payment", "checkout"]), JSONEncoder().encode(PayCheckout(installmentID: installment)), operations: true)
    }
}
