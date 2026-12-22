import Foundation

actor APIClient {
    static let shared = APIClient()

    private let session: URLSession
    let decoder: JSONDecoder
    let encoder: JSONEncoder
    private var chatHistoryCache = BusinessSessionMemoryCache<BusinessChatHistorySnapshot>(maxEntries: 12, maxCost: 8 * 1024 * 1024, ttl: 300)
    private var chatImageCache = BusinessSessionMemoryCache<Data>(maxEntries: 40, maxCost: 24 * 1024 * 1024, ttl: 120)
    private var catalogCache = BusinessSessionMemoryCache<[HotelListItem]>(maxEntries: 1, maxCost: 4 * 1024 * 1024, ttl: 60)
    private var requestEpoch = UUID()
    private var closingSession = false
    private var cacheGeneration = UUID()
    private var catalogGeneration = UUID()

    func discardPerformanceCaches() {
        cacheGeneration = UUID()
        catalogGeneration = UUID()
        chatHistoryCache.clear()
        chatImageCache.clear()
        catalogCache.clear()
    }

    func cachedHotelCatalog() -> [HotelListItem]? {
        catalogCache.value(for: "hotels", token: BusinessSessionVault.sessionToken)
    }

    func cachedChatHistory(conversationID: String) -> BusinessChatHistorySnapshot? {
        chatHistoryCache.value(for: conversationID, token: BusinessSessionVault.sessionToken)
    }

    func saveChatHistory(_ snapshot: BusinessChatHistorySnapshot, conversationID: String, sessionToken: String) {
        guard !closingSession, BusinessSessionVault.sessionToken == sessionToken,
              snapshot.messages.count <= 2_000,
              let data = try? encoder.encode(snapshot) else { return }
        chatHistoryCache.insert(snapshot, for: conversationID, token: sessionToken, cost: data.count)
    }

    // Only immutable chat attachments use this short-lived memory cache. Never cache
    // passports, payment receipts, session endpoints, or arbitrary remote URLs here.
    func privateChatImage(path: String) async throws -> Data {
        guard !closingSession, let url = AppConfig.absoluteURL(path), let routed = AppConfig.routedAPIURL(url),
              routed.host == AppConfig.apiBaseURL.host, routed.query == nil,
              routed.path.split(separator: "/").count == 7,
              routed.path.hasPrefix("/api/admin/hotels/chats/"),
              routed.path.split(separator: "/")[5] == "media",
              let token = BusinessSessionVault.sessionToken else { throw APIError.unauthorized }
        let key = routed.absoluteString
        if let cached = chatImageCache.value(for: key, token: token) { return cached }
        let generation = cacheGeneration
        let (data, response) = try await perform(from: routed)
        try validate(response, data: data)
        guard BusinessSessionVault.sessionToken == token, cacheGeneration == generation else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse,
              http.mimeType?.hasPrefix("image/") == true else { throw APIError.invalidResponse }
        chatImageCache.insert(data, for: key, token: token, cost: data.count)
        return data
    }

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpShouldSetCookies = true
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: BusinessAPIOriginDelegate(), delegateQueue: nil)
        decoder = JSONDecoder()
        encoder = JSONEncoder()
    }

    func login(login: String, password: String) async throws -> SessionUser {
        guard !closingSession else { throw CancellationError() }
        requestEpoch = UUID()
        discardPerformanceCaches()
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/auth/staff/login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["login": login, "password": password])
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        BusinessSessionVault.clearSessionToken()
        do {
            let result = try decoder.decode(LoginResponse.self, from: data)
            guard result.ok == true, let resolvedLogin = result.login else { throw APIError.server(result.error ?? "LOGIN_FAILED") }
            let verified = try await verifiedStaffUser()
            guard verified.login == resolvedLogin,
                  result.role.map({ $0.lowercased() == verified.role.lowercased() }) ?? true
            else { throw APIError.unauthorized }
            _ = try await ensureBusinessSession(reauthenticated: true)
            return verified
        } catch {
            BusinessSessionVault.clearSessionToken()
            BusinessStaffAuthPersistence.clear()
            throw error
        }
    }

    private func verifiedStaffUser() async throws -> SessionUser {
        let (data, response) = try await perform(from: AppConfig.apiBaseURL.appending(path: "/api/auth/staff/session"))
        try validate(response, data: data)
        let value = try decoder.decode(SessionResponse.self, from: data)
        guard value.authenticated, let user = value.user,
              !user.login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              user.role.lowercased() == "superadmin" else { throw APIError.unauthorized }
        return user
    }

    func sessionUser() async throws -> SessionUser {
        guard !closingSession else { throw CancellationError() }
        let user = try await verifiedStaffUser()
        _ = try await ensureBusinessSession(reauthenticated: false)
        return user
    }

    func logout() async {
        guard !closingSession else { return }
        closingSession = true
        defer { closingSession = false }
        requestEpoch = UUID()
        discardPerformanceCaches()
        if BusinessSessionVault.sessionToken != nil {
            var sessionRequest = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/sessions/current"))
            sessionRequest.httpMethod = "DELETE"
            sessionRequest.timeoutInterval = 8
            _ = try? await perform(sessionRequest)
        }
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/auth/staff/logout"))
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        _ = try? await perform(request)
        BusinessSessionVault.clearSessionToken()
        BusinessStaffAuthPersistence.clearStaffCookies()
        requestEpoch = UUID()
        discardPerformanceCaches()
    }

    func clearLocalBusinessSession() {
        requestEpoch = UUID()
        discardPerformanceCaches()
        BusinessSessionVault.clearSessionToken()
    }

    func businessSessions() async throws -> BusinessSessionsResponse {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/sessions")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessSessionsResponse.self, from: data)
    }

    func businessSecurityEvents(limit: Int = 8) async throws -> BusinessSecurityEventsResponse {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/events"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "limit", value: String(max(1, min(limit, 20))))]
        guard let url = components.url else { throw APIError.invalidURL }
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessSecurityEventsResponse.self, from: data)
    }

    func approveBusinessSession(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/sessions/\(id)/approve"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        _ = try decoder.decode(BusinessSessionActionResponse.self, from: data)
    }

    func terminateBusinessSession(id: String) async throws -> Bool {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/sessions/\(id)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        let result = try decoder.decode(BusinessSessionActionResponse.self, from: data)
        if result.signedOut == true { clearLocalBusinessSession() }
        return result.signedOut == true
    }

    func terminateOtherBusinessSessions() async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/sessions/others"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        _ = try decoder.decode(BusinessSessionActionResponse.self, from: data)
    }

    private func ensureBusinessSession(reauthenticated: Bool) async throws -> BusinessAccountSession {
        let identity = try BusinessSessionVault.installationIdentity()
        let payload = BusinessDeviceDescriptor.registrationPayload(identity: identity)
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/security/sessions/register"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if reauthenticated {
            request.setValue("1", forHTTPHeaderField: "X-Iumrah-Business-Reauthenticated")
        }
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        let result = try decoder.decode(BusinessSessionRegistrationResponse.self, from: data)
        guard result.ok, result.currentSession.isCurrent, !result.currentSession.id.isEmpty else {
            throw APIError.unauthorized
        }
        if let token = result.sessionToken, !token.isEmpty {
            try BusinessSessionVault.setSessionToken(token)
        } else if BusinessSessionVault.sessionToken == nil {
            throw APIError.server("BUSINESS_SESSION_TOKEN_MISSING")
        }
        return result.currentSession
    }

    func bookings() async throws -> [BookingSummary] {
        let (data, response) = try await perform(from: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings"))
        try validate(response, data: data)
        return try decoder.decode(BookingsResponse.self, from: data).bookings
    }

    func businessProfile() async throws -> BusinessTeamMember {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/me")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamMemberResponse.self, from: data).member
    }

    func saveBusinessProfile(_ member: BusinessTeamMember) async throws -> BusinessTeamMember {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/me"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BusinessTeamMemberPayload(member))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamMemberResponse.self, from: data).member
    }

    func businessTeam() async throws -> [BusinessTeamMember] {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/team")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamResponse.self, from: data).members
    }

    func createBusinessTeamMember(_ member: BusinessTeamMember) async throws -> BusinessTeamMember {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/team"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BusinessTeamMemberPayload(member))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamMemberResponse.self, from: data).member
    }

    func updateBusinessTeamMember(_ member: BusinessTeamMember) async throws -> BusinessTeamMember {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/team/\(member.id)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BusinessTeamMemberPayload(member))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamMemberResponse.self, from: data).member
    }

    func uploadBusinessTeamPhoto(memberID: String, imageData: Data) async throws -> BusinessTeamMember {
        let optimized = try ImageOptimizer.jpegData(from: imageData, maxDimension: 1200, quality: 0.80, targetBytes: 500_000)
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/team/\(memberID)/photo"))
        request.httpMethod = "POST"
        request.timeoutInterval = 75
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = optimized
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamMemberResponse.self, from: data).member
    }

    func deleteBusinessTeamPhoto(memberID: String) async throws -> BusinessTeamMember {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/team/\(memberID)/photo"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessTeamMemberResponse.self, from: data).member
    }

    func deleteBusinessTeamMember(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/team/\(id)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func paymentTemplates() async throws -> [BusinessPaymentTemplate] {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/payment-templates")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessPaymentTemplatesResponse.self, from: data).templates
    }

    func createPaymentTemplate(_ template: BusinessPaymentTemplate) async throws -> BusinessPaymentTemplate {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/payment-templates"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BusinessPaymentTemplatePayload(template))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessPaymentTemplateResponse.self, from: data).template
    }

    func updatePaymentTemplate(_ template: BusinessPaymentTemplate) async throws -> BusinessPaymentTemplate {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/payment-templates/\(template.id)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BusinessPaymentTemplatePayload(template))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessPaymentTemplateResponse.self, from: data).template
    }

    func deletePaymentTemplate(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/payment-templates/\(id)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func uploadPaymentTemplateQR(templateID: String, data: Data, contentType: String = "image/jpeg") async throws -> BusinessPaymentTemplate {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/payment-templates/\(templateID)/qr"))
        request.httpMethod = "POST"
        request.timeoutInterval = 75
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (body, response) = try await perform(request)
        try validate(response, data: body)
        return try decoder.decode(BusinessPaymentTemplateResponse.self, from: body).template
    }

    func deletePaymentTemplateQR(templateID: String) async throws -> BusinessPaymentTemplate {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/payment-templates/\(templateID)/qr"))
        request.httpMethod = "DELETE"
        let (body, response) = try await perform(request)
        try validate(response, data: body)
        return try decoder.decode(BusinessPaymentTemplateResponse.self, from: body).template
    }

    func applyPaymentTemplate(templateID: String, bookingID: String) async throws -> BusinessCheckout {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/payment-template/\(templateID)"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        struct Envelope: Decodable { let ok: Bool; let checkout: BusinessCheckout }
        return try decoder.decode(Envelope.self, from: data).checkout
    }

    func bookingDetail(id: String) async throws -> BookingDetailResponse {
        try await withThrowingTaskGroup(of: BookingDetailResponse.self) { group in
            group.addTask { try await self.fetchBookingDetail(id: id) }
            group.addTask {
                try await Task.sleep(for: .seconds(30))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    private func fetchBookingDetail(id: String) async throws -> BookingDetailResponse {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(id)")
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingDetailResponse.self, from: data)
    }

    func bookingItinerary(bookingID: String) async throws -> [BookingItineraryItem] {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/itinerary")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try validatedItinerary(decoder.decode(BookingItineraryResponse.self, from: data).items, bookingID: bookingID)
    }

    func saveBookingPricing(bookingID: String, components: [BookingPricingComponent], markupRate: Double, paymentFeeRate: Double) async throws -> BookingPricingOverride {
        guard !components.isEmpty, BusinessStabilityValidation.uniqueNonEmptyIDs(components.map(\.code)),
              components.allSatisfy({ $0.supplierCostUsd.isFinite && (0...1_000_000).contains($0.supplierCostUsd) }),
              BusinessStabilityValidation.percentageInteger(markupRate) != nil,
              (0...0.49).contains(paymentFeeRate) else {
            throw APIError.server("Некорректные или повторяющиеся компоненты цены. Обновите бронирование.")
        }
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/pricing"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BookingPricingOverrideUpdatePayload(components: components, markupRate: markupRate, paymentFeeRate: paymentFeeRate))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingPricingOverrideResponse.self, from: data).pricing
    }

    private func validatedItinerary(_ items: [BookingItineraryItem], bookingID: String) throws -> [BookingItineraryItem] {
        guard BusinessStabilityValidation.uniqueNonEmptyIDs(items.map(\.id)),
              items.allSatisfy({ $0.bookingID == bookingID }) else {
            throw APIError.server("Противоречивые данные маршрута. Обновите бронирование перед изменениями.")
        }
        return items
    }

    func saveBookingItinerary(bookingID: String, items: [BookingItineraryItem]) async throws -> [BookingItineraryItem] {
        _ = try validatedItinerary(items, bookingID: bookingID)
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/itinerary"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BookingItineraryUpdatePayload(items: items))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try validatedItinerary(decoder.decode(BookingItineraryResponse.self, from: data).items, bookingID: bookingID)
    }

    func bookingESIMs(bookingID: String) async throws -> [BookingESIMProfile] {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/esims")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BookingESIMListResponse.self, from: data).esims
    }

    func saveBookingESIM(bookingID: String, esimID: String?, payload: BookingESIMUpsertPayload) async throws -> BookingESIMProfile {
        let path = esimID.map { "/api/admin/hotels/operations/bookings/\(bookingID)/esims/\($0)" }
            ?? "/api/admin/hotels/operations/bookings/\(bookingID)/esims"
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: path))
        request.httpMethod = esimID == nil ? "POST" : "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingESIMResponse.self, from: data).esim
    }

    func syncBookingESIM(bookingID: String, esimID: String) async throws -> BookingESIMProfile {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/esims/\(esimID)/sync"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingESIMResponse.self, from: data).esim
    }

    func deleteBookingESIM(bookingID: String, esimID: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/esims/\(esimID)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        _ = try? decoder.decode(BookingESIMDeleteResponse.self, from: data)
    }

    func updateBookingOperation(id: String, status: TripStatus, paymentStatus: String, confirmationNumber: String, internalNotes: String, cancellationReason: String? = nil) async throws -> BookingDetailResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BookingOperationUpdatePayload(status: status.rawValue, paymentStatus: paymentStatus, confirmationNumber: confirmationNumber, internalNotes: internalNotes, cancellationReason: cancellationReason))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingDetailResponse.self, from: data)
    }

    private func operationsMutation<T: Encodable>(bookingID: String, path: String, method: String, payload: T) async throws -> BookingOperationsCenter {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/\(path)"))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingOperationsEnvelope.self, from: data).operationsCenter
    }

    func saveServiceOperation(bookingID: String, key: String, availability: String, execution: String, reference: String, note: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "service-operation", method: "PUT", payload: ["key":key,"availability":availability,"execution":execution,"reference":reference,"note":note])
    }
    func assignBookingManager(bookingID: String, memberID: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "manager", method: "PUT", payload: ["memberID":memberID])
    }
    func dismissCancellationRequest(bookingID: String, reason: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "dismiss-cancellation", method: "POST", payload: ["reason":reason])
    }
    func issueTravelCertificate(bookingID: String, position: Int) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "umrah-certificate", method: "POST", payload: TravelCertificatePayload(position: position, ritualConfirmed: true))
    }
    func reconcileHistoricalPayment(bookingID: String, addedUsd: Double, reference: String, reason: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "historical-payment", method: "POST", payload: HistoricalPaymentPayload(addedUsd: addedUsd, reference: reference, reason: reason, confirmed: true))
    }
    func correctTravelCertificate(bookingID: String, certificateID: String, action: String, correctedName: String, reason: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "certificate-correction", method: "POST", payload: CertificateCorrectionPayload(certificateID: certificateID, action: action, correctedName: correctedName, reason: reason, confirmed: true))
    }
    func closeTravelFinance(bookingID: String, expenseUsd: Double, retainedUsd: Double, reason: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "financial-close", method: "POST", payload: TravelFinancialClosePayload(expenseUsd: expenseUsd, retainedUsd: retainedUsd, reason: reason, confirmed: true))
    }
    func recordBookingRefund(bookingID: String, amountUsd: Double, reference: String) async throws -> BookingOperationsCenter {
        try await operationsMutation(bookingID: bookingID, path: "refund", method: "POST", payload: BookingRefundPayload(amountUsd: amountUsd, reference: reference))
    }
    func setItineraryExecution(bookingID: String, itemID: String, state: String) async throws -> [BookingItineraryItem] {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/itinerary-execution/\(itemID)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(["state": state])
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try validatedItinerary(decoder.decode(BookingItineraryResponse.self, from: data).items, bookingID: bookingID)
    }

    func savePaymentInstructions(bookingID: String, payload: BusinessPaymentInstructionsPayload) async throws -> BusinessCheckout {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/payment"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        struct Envelope: Decodable { let ok: Bool; let checkout: BusinessCheckout }
        return try decoder.decode(Envelope.self, from: data).checkout
    }

    func uploadPaymeQR(bookingID: String, data: Data, contentType: String = "image/jpeg") async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/payment-qr"))
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (body, response) = try await perform(request)
        try validate(response, data: body)
    }

    func notifyAvailabilityDelay(bookingID: String) async throws -> Int {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/availability-delay"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        struct Envelope: Decodable { let sent: Int }
        return try decoder.decode(Envelope.self, from: data).sent
    }

    func reviewBookingReceipt(bookingID: String, receiptID: String, decision: String, amountUsd: Double?, reason: String) async throws {
        struct Review: Encodable { let decision: String; let amountUsd: Double?; let reason: String }
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/receipt/\(receiptID)/review"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(Review(decision: decision, amountUsd: amountUsd, reason: reason))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func updateDocumentRequirement(bookingID: String, key: String, state: String) async throws {
        struct Progress: Encodable { let key: String; let state: String }
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/document-requirements"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(Progress(key: key, state: state))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func updateDocumentPublication(bookingID: String, documentID: String, publicationStatus: String, slots: [String]) async throws {
        struct Publication: Encodable { let publicationStatus: String; let slots: [String] }
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/documents/\(documentID)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(Publication(publicationStatus: publicationStatus, slots: slots))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func uploadTravelDocument(bookingID: String, kind: String, title: String, bookingReference: String, data: Data, contentType: String, slots: [String] = [], replacing documentID: String? = nil) async throws {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/documents"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "kind", value: kind),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "reference", value: bookingReference)
        ] + slots.map { URLQueryItem(name: "slot", value: $0) }
        if let documentID { components.queryItems?.append(URLQueryItem(name: "replace", value: documentID)) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (body, response) = try await perform(request)
        try validate(response, data: body)
    }

    func privateMedia(path: String) async throws -> Data {
        guard AppConfig.isAPIConfigured else { throw APIError.server("API_CONFIGURATION_INVALID") }
        guard !closingSession, let token = BusinessSessionVault.sessionToken else { throw APIError.unauthorized }
        guard let url = AppConfig.absoluteURL(path) else { throw APIError.invalidURL }
        let epoch = requestEpoch
        // Some media responses contain public/signed CDN links. Never attach
        // staff cookies or the Business session header to those links.
        let result: (Data, URLResponse)
        if let trusted = AppConfig.routedAPIURL(url) {
            result = try await perform(from: trusted)
        } else {
            // resourceURL already rejects malformed first-party API routes and
            // retired Worker aliases. Public website/CDN media, including
            // signed HTTPS links, is still usable without staff credentials.
            guard url.fragment == nil else { throw APIError.invalidURL }
            result = try await BusinessPublicTransport.shared.data(for: URLRequest(url: url))
        }
        try Task.checkCancellation()
        guard epoch == requestEpoch, token == BusinessSessionVault.sessionToken else { throw CancellationError() }
        try validate(result.1, data: result.0)
        return result.0
    }

    func deleteBooking(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(id)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        _ = try? decoder.decode(BookingDeleteResponse.self, from: data)
    }

    func verifyFlight(number: String, dateLocal: String, force: Bool = false) async throws -> FlightVerificationResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/flight-verify"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(FlightVerificationPayload(flightNumber: number, dateLocal: dateLocal, force: force))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(FlightVerificationResponse.self, from: data)
    }

    func saveVerifiedFlight(bookingID: String, direction: BookingFlightDirection, verificationKey: String, candidateID: String) async throws -> BookingFlight {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/flights/\(direction.rawValue)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(SaveVerifiedFlightPayload(verificationKey: verificationKey, candidateID: candidateID))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingFlightResponse.self, from: data).flight
    }

    func updateBookingAssignment(bookingID: String, makkahHotelID: String?, madinahHotelID: String?, guideID: String?) async throws -> BookingAssignment {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/bookings/\(bookingID)/assignments"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(BookingAssignmentPayload(makkahHotelID: makkahHotelID, madinahHotelID: madinahHotelID, guideID: guideID))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BookingAssignmentResponse.self, from: data).assignment
    }

    func pilgrims(archiveOnly: Bool = false, query: String? = nil) async throws -> [PilgrimSummary] {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/pilgrims"), resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = []
        if archiveOnly { items.append(URLQueryItem(name: "archive", value: "1")) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        components.queryItems = items.isEmpty ? nil : items
        let (data, response) = try await perform(from: components.url!)
        try validate(response, data: data)
        let value = try decoder.decode(PilgrimsResponse.self, from: data)
        guard value.ok else { throw APIError.invalidResponse }
        var seen = Set<String>()
        return value.pilgrims.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }

    func pilgrimDetail(id: String) async throws -> PilgrimDetailResponse {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/pilgrims/\(id)")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(PilgrimDetailResponse.self, from: data)
    }

    func primaryHotels(city: String? = nil) async throws -> [PrimaryHotelAssignment] {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/primary-hotels"), resolvingAgainstBaseURL: false)!
        if let city { components.queryItems = [URLQueryItem(name: "city", value: city)] }
        let (data, response) = try await perform(from: components.url!)
        try validate(response, data: data)
        return try decoder.decode(PrimaryHotelsResponse.self, from: data).assignments
    }

    func savePrimaryHotels(city: String, stars: Int, hotelIDs: [String]) async throws -> [PrimaryHotelAssignment] {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/primary-hotels"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(PrimaryHotelsUpdatePayload(city: city, stars: stars, hotelIDs: hotelIDs))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(PrimaryHotelsResponse.self, from: data).assignments
    }

    func businessChatThreads() async throws -> [BusinessChatThreadSummary] {
        let (data, response) = try await perform(from: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/chats"))
        try validate(response, data: data)
        return try decoder.decode(BusinessChatThreadsResponse.self, from: data).threads
    }

    func businessChatMessages(bookingID: String, after: String, scope: String?) async throws -> BusinessChatMessagesResponse {
        let endpoint = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/chats/\(bookingID)/messages")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "after", value: after)] + (scope.map { [URLQueryItem(name: "scope", value: $0)] } ?? [])
        let (data, response) = try await perform(from: components?.url ?? endpoint)
        try validate(response, data: data)
        return try decoder.decode(BusinessChatMessagesResponse.self, from: data)
    }

    func sendBusinessChatMessage(bookingID: String, body: String, clientMessageID: String) async throws -> BusinessChatMessage {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/chats/\(bookingID)/messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(SendBusinessChatMessagePayload(body: body, clientMessageID: clientMessageID))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessChatMessageResponse.self, from: data).message
    }

    func sendBusinessChatImage(bookingID: String, data: Data) async throws -> BusinessChatMessage {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/chats/\(bookingID)/attachments"))
        request.httpMethod = "POST"
        request.timeoutInterval = 75
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (responseData, response) = try await perform(request)
        try validate(response, data: responseData)
        return try decoder.decode(BusinessChatMessageResponse.self, from: responseData).message
    }

    func markBusinessChatRead(bookingID: String, through: String, scope: String) async throws {
        let endpoint = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/chats/\(bookingID)/read")
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { throw APIError.server("INVALID_CHAT_CURSOR") }
        components.queryItems = [URLQueryItem(name: "through", value: through), URLQueryItem(name: "scope", value: scope)]
        guard let url = components.url else { throw APIError.server("INVALID_CHAT_CURSOR") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func registerPushDevice(token: String, environment: String = "production", soundMode: String? = nil,
                            expectedSessionToken: String? = nil) async throws -> PushDeviceRegistrationResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/push/devices"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let session = BusinessSessionVault.sessionToken else { throw APIError.unauthorized }
        if let expectedSessionToken, expectedSessionToken != session { throw CancellationError() }
        request.httpBody = try encoder.encode(PushDeviceRegistrationPayload(deviceToken: token, environment: environment, soundMode: soundMode ?? IumrahNotificationSound.mode))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(PushDeviceRegistrationResponse.self, from: data)
    }

    func testBusinessPush() async throws -> BusinessPushTestResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/push/test"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessPushTestResponse.self, from: data)
    }

    func pushStatus() async throws -> PushStatusResponse {
        let (data, response) = try await perform(from: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/push/status"))
        try validate(response, data: data)
        return try decoder.decode(PushStatusResponse.self, from: data)
    }

    func nuiteeCatalogCoverage(refresh: Bool = false) async throws -> NuiteeCatalogCoverageEnvelope {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/package/nuitee/catalog-coverage"))
        request.httpMethod = refresh ? "POST" : "GET"
        request.timeoutInterval = 120
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(NuiteeCatalogCoverageEnvelope.self, from: data)
    }

    func hotels() async throws -> [HotelListItem] {
        let token = BusinessSessionVault.sessionToken
        let generation = catalogGeneration
        let (data, response) = try await perform(from: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels"))
        try validate(response, data: data)
        let hotels = try decoder.decode(HotelsResponse.self, from: data).hotels
        if token != nil, BusinessSessionVault.sessionToken == token, generation == catalogGeneration {
            catalogCache.insert(hotels, for: "hotels", token: token, cost: data.count)
        }
        return hotels
    }

    func hotelDetail(id: String) async throws -> HotelAdminDetail {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(id)")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(HotelAdminDetailResponse.self, from: data).hotel
    }

    func updateHotelStars(id: String, stars: Int) async throws -> HotelAdminDetail {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(HotelStarsUpdatePayload(stars: stars))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelAdminDetailResponse.self, from: data).hotel
    }

    func updateHotelCity(id: String, city: String) async throws -> HotelAdminDetail {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(id)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(HotelCityUpdatePayload(city: city))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelAdminDetailResponse.self, from: data).hotel
    }

    func setManualHotelPrice(id: String, nightlyUSD: Double) async throws -> HotelPriceResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(id)/price"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(HotelManualPriceUpdatePayload(nightlyUSD: nightlyUSD))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelPriceResponse.self, from: data)
    }

    func clearManualHotelPrice(id: String) async throws -> HotelPriceResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(id)/price"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelPriceResponse.self, from: data)
    }

    // Hotel ChatGPT Sync v5 lives in APIClient+HotelSync.swift.
    // Legacy v2 JSON price-exchange code was removed to avoid compiling
    // obsolete write paths alongside the current server-validated sync flow.

    func hotelCloudHealth() async throws -> HotelCloudHealthResponse {
        let (data, response) = try await perform(from: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/health"))
        try validate(response, data: data)
        return try decoder.decode(HotelCloudHealthResponse.self, from: data)
    }

    func checkHotelSourceDuplicate(_ sourceURL: String) async throws -> HotelDuplicate? {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/dedupe"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(HotelSourceDuplicatePayload(sourceURL: sourceURL))
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelDuplicateResponse.self, from: data).duplicate
    }

    func checkHotelDuplicate(_ hotel: HotelDraft) async throws -> HotelDuplicate? {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/dedupe"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(hotel)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelDuplicateResponse.self, from: data).duplicate
    }

    func startHotelImport(
        _ hotel: HotelDraft,
        publishWhenComplete: Bool,
        idempotencyKey: String,
        allowPossibleDuplicate: Bool = false
    ) async throws -> HotelImportJob {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/import-jobs"))
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        request.httpBody = try encoder.encode(
            HotelImportStartPayload(
                hotel: hotel,
                images: hotel.selectedImages,
                publishWhenComplete: publishWhenComplete,
                idempotencyKey: idempotencyKey,
                allowPossibleDuplicate: allowPossibleDuplicate
            )
        )
        let (data, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 409,
           let conflict = try? decoder.decode(HotelImportConflictResponse.self, from: data),
           let duplicate = conflict.duplicate {
            if conflict.error == "POSSIBLE_DUPLICATE" { throw APIError.possibleDuplicate(duplicate) }
            throw APIError.hotelAlreadyExists(duplicate)
        }
        try validate(response, data: data)
        return try decoder.decode(HotelImportJobResponse.self, from: data).job
    }

    func hotelImportJob(id: String) async throws -> HotelImportJob {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/import-jobs/\(id)")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(HotelImportJobResponse.self, from: data).job
    }

    func hotelImportJobs(activeOnly: Bool = false) async throws -> [HotelImportJob] {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/import-jobs"), resolvingAgainstBaseURL: false)!
        if activeOnly { components.queryItems = [URLQueryItem(name: "active", value: "1")] }
        let (data, response) = try await perform(from: components.url!)
        try validate(response, data: data)
        return try decoder.decode(HotelImportJobsResponse.self, from: data).jobs
    }

    func activeHotelImportJobs() async throws -> [HotelImportJob] {
        try await hotelImportJobs(activeOnly: true)
    }

    func retryHotelImportJob(id: String) async throws -> HotelImportJob {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/import-jobs/\(id)/retry"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelImportJobResponse.self, from: data).job
    }

    func cancelHotelImportJob(id: String) async throws -> HotelImportJob {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/import-jobs/\(id)/cancel"))
        request.httpMethod = "POST"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(HotelImportJobResponse.self, from: data).job
    }

    func deleteHotelImportJob(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/import-jobs/\(id)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func deleteHotel(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(id)"))
        request.httpMethod = "DELETE"
        request.timeoutInterval = 45
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func saveHotel(_ hotel: HotelDraft, allowPossibleDuplicate: Bool = false) async throws -> HotelListItem? {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if allowPossibleDuplicate { request.setValue("1", forHTTPHeaderField: "X-Iumrah-Allow-Possible-Duplicate") }
        request.httpBody = try encoder.encode(hotel)
        let (data, response) = try await perform(request)
        if let http = response as? HTTPURLResponse, http.statusCode == 409,
           let conflict = try? decoder.decode(HotelImportConflictResponse.self, from: data),
           let duplicate = conflict.duplicate {
            if conflict.error == "POSSIBLE_DUPLICATE" { throw APIError.possibleDuplicate(duplicate) }
            throw APIError.hotelAlreadyExists(duplicate)
        }
        try validate(response, data: data)
        return try decoder.decode(HotelSaveResponse.self, from: data).hotel
    }

    func clearHotelImages(hotelID: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(hotelID)/images"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func uploadHotelImage(hotelID: String, candidate: HotelImageCandidate, position: Int) async throws {
        guard !closingSession, let token = BusinessSessionVault.sessionToken else { throw APIError.unauthorized }
        let epoch = requestEpoch
        guard let sourceURL = URL(string: candidate.url) else { throw APIError.invalidURL }
        var sourceRequest = URLRequest(url: sourceURL)
        sourceRequest.timeoutInterval = 45
        sourceRequest.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        sourceRequest.setValue("image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        sourceRequest.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        sourceRequest.setValue(candidate.sourcePageURL, forHTTPHeaderField: "Referer")

        let (imageData, sourceResponse) = try await BusinessPublicTransport.shared.data(for: sourceRequest)
        guard let http = sourceResponse as? HTTPURLResponse, (200..<300).contains(http.statusCode), !imageData.isEmpty else {
            throw APIError.server("IMAGE_DOWNLOAD_FAILED")
        }
        // Downloading public media suspends the actor. Never upload the
        // result into a replacement login after that suspension.
        guard epoch == requestEpoch, token == BusinessSessionVault.sessionToken else { throw CancellationError() }
        try Task.checkCancellation()
        let optimized = try ImageOptimizer.jpegData(from: imageData)

        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/\(hotelID)/images"))
        request.httpMethod = "POST"
        request.timeoutInterval = 75
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(candidate.provider, forHTTPHeaderField: "X-Iumrah-Source")
        request.setValue(candidate.kind.rawValue, forHTTPHeaderField: "X-Iumrah-Category")
        request.setValue(candidate.sourcePageURL, forHTTPHeaderField: "X-Iumrah-Source-URL")
        if let label = candidate.label { request.setValue(String(label.prefix(480)), forHTTPHeaderField: "X-Iumrah-Label") }
        if let room = candidate.roomName { request.setValue(String(room.prefix(220)), forHTTPHeaderField: "X-Iumrah-Room") }
        request.setValue(String(position), forHTTPHeaderField: "X-Iumrah-Position")
        request.setValue(candidate.isCover ? "1" : "0", forHTTPHeaderField: "X-Iumrah-Cover")
        request.httpBody = optimized
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }


    func clientNotificationAudience() async throws -> BusinessNotificationAudienceCounts {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/notifications/audience")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessNotificationAudienceResponse.self, from: data).audience
    }

    func clientNotifications() async throws -> [BusinessClientNotification] {
        let url = AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/notifications")
        let (data, response) = try await perform(from: url)
        try validate(response, data: data)
        return try decoder.decode(BusinessClientNotificationsResponse.self, from: data).notifications
    }

    func sendClientNotification(_ payload: BusinessClientNotificationPayload) async throws -> BusinessClientNotificationSendResponse {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/hotels/operations/notifications"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessClientNotificationSendResponse.self, from: data)
    }

    func ziyarats(city: String? = nil) async throws -> [BusinessZiyaratRoute] {
        var components = URLComponents(url: AppConfig.apiBaseURL.appending(path: "/api/admin/ziyarats"), resolvingAgainstBaseURL: false)!
        if let city, !city.isEmpty {
            components.queryItems = [URLQueryItem(name: "city", value: city)]
        }
        let (data, response) = try await perform(from: components.url!)
        try validate(response, data: data)
        return try decoder.decode(BusinessZiyaratCatalogResponse.self, from: data).routes
    }

    func createZiyarat(_ payload: BusinessZiyaratPlacePayload) async throws -> BusinessZiyaratPlace {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/ziyarats"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessZiyaratPlaceResponse.self, from: data).place
    }

    func updateZiyarat(id: String, payload: BusinessZiyaratPlacePayload) async throws -> BusinessZiyaratPlace {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/ziyarats/places/\(id)"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        return try decoder.decode(BusinessZiyaratPlaceResponse.self, from: data).place
    }

    func deleteZiyarat(id: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/ziyarats/places/\(id)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        _ = try? decoder.decode(BusinessZiyaratDeleteResponse.self, from: data)
    }

    func uploadZiyaratImage(placeID: String, imageData: Data, position: Int) async throws {
        let optimized = try ImageOptimizer.ziyaratJPEGData(from: imageData)
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/ziyarats/places/\(placeID)/images"))
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(String(position), forHTTPHeaderField: "X-Iumrah-Position")
        request.httpBody = optimized
        let (data, response) = try await perform(request)
        try validate(response, data: data)
        _ = try decoder.decode(BusinessZiyaratImageUploadResponse.self, from: data)
    }

    func deleteZiyaratImage(placeID: String, imageID: String) async throws {
        var request = URLRequest(url: AppConfig.apiBaseURL.appending(path: "/api/admin/ziyarats/places/\(placeID)/images/\(imageID)"))
        request.httpMethod = "DELETE"
        let (data, response) = try await perform(request)
        try validate(response, data: data)
    }

    func perform(_ original: URLRequest) async throws -> (Data, URLResponse) {
        // This method is the authenticated transport. Unknown/invalid origins
        // never fall through to the URLSession with staff cookies.
        guard AppConfig.isAPIConfigured else { throw APIError.server("API_CONFIGURATION_INVALID") }
        guard let originalURL = original.url, let url = AppConfig.routedAPIURL(originalURL) else {
            throw APIError.invalidURL
        }
        // Only the two existing revocation calls may run during logout.
        // UI tasks arriving after logout starts cannot make another mutation.
        let revoking = (url.path == "/api/admin/hotels/security/sessions/current" && original.httpMethod == "DELETE") ||
            (url.path == "/api/auth/staff/logout" && original.httpMethod == "POST")
        guard !closingSession || revoking else { throw CancellationError() }
        try Task.checkCancellation()
        var request = original
        request.url = url
        let epoch = requestEpoch
        if url.path.hasPrefix("/api/admin/") {
            let host = AppConfig.apiBaseURL.host?.lowercased()
            let cookies = (HTTPCookieStorage.shared.cookies(for: url) ?? []).filter {
                $0.name == "iumrah_staff_session" && $0.isSecure &&
                $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == host
            }
            request.setValue(HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], forHTTPHeaderField: "Cookie")
            request.setValue(BusinessSessionVault.sessionToken, forHTTPHeaderField: "X-Iumrah-Business-Session")
        }
        let sentToken = request.value(forHTTPHeaderField: "X-Iumrah-Business-Session")
        // A write may change prices, media, or catalogue membership. Invalidate
        // catalogue snapshots before AND after it, including ambiguous failures.
        let method = request.httpMethod ?? "GET"
        let changesCatalog = method != "GET" && method != "HEAD" &&
            request.url?.host == AppConfig.apiBaseURL.host &&
            request.url?.path.hasPrefix("/api/admin/hotels") == true &&
            request.url?.path.hasPrefix("/api/admin/hotels/chats") != true &&
            request.url?.path.hasPrefix("/api/admin/hotels/telegram-care") != true &&
            request.url?.path.hasPrefix("/api/admin/hotels/push") != true &&
            request.url?.path.hasPrefix("/api/admin/hotels/security") != true
        if changesCatalog { catalogCache.clear(); catalogGeneration = UUID() }
        defer { if changesCatalog { catalogCache.clear(); catalogGeneration = UUID() } }
        let deletesBooking = method == "DELETE" && request.url?.host == AppConfig.apiBaseURL.host &&
            request.url?.path.hasPrefix("/api/admin/hotels/operations/bookings/") == true
        if deletesBooking { discardPerformanceCaches() }
        defer { if deletesBooking { discardPerformanceCaches() } }
        let (data, response) = try await session.data(for: request)
        // Even a response without a session header must not cross login/logout.
        try Task.checkCancellation()
        guard epoch == requestEpoch else { throw CancellationError() }
        if let sentToken, sentToken != BusinessSessionVault.sessionToken { throw CancellationError() }
        if !closingSession, let http = response as? HTTPURLResponse, http.statusCode == 401,
           let url = request.url, url.host == AppConfig.apiBaseURL.host,
           url.path.hasPrefix("/api/admin/"), url.path != "/api/admin/hotels/security/sessions/register",
           let sentToken,
           let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String,
           ["BUSINESS_SESSION_REQUIRED", "SESSION_REAUTH_REQUIRED", "UNAUTHORIZED"].contains(code) {
            if BusinessSessionVault.sessionToken == sentToken {
                requestEpoch = UUID()
                discardPerformanceCaches()
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .iumrahBusinessSessionInvalidated, object: sentToken)
            }
        }
        return (data, response)
    }

    func perform(from url: URL) async throws -> (Data, URLResponse) {
        try await perform(URLRequest(url: url))
    }

    func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        let serverError = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
        if http.statusCode == 401 {
            if serverError == "INVALID_CREDENTIALS" { throw APIError.server("INVALID_CREDENTIALS") }
            if let serverError, ["SESSION_REAUTH_REQUIRED", "BUSINESS_SESSION_REQUIRED"].contains(serverError) {
                throw APIError.server(serverError)
            }
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(serverError ?? "HTTP_\(http.statusCode)")
        }
    }
}

private final class BusinessAPIOriginDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let source = response.url, let target = request.url,
              source.scheme == "https", target.scheme == "https", source.host == target.host,
              source.port == target.port, target.user == nil, target.password == nil,
              AppConfig.routedAPIURL(target) == target else { completionHandler(nil); return }
        completionHandler(request)
    }
}

enum APIError: LocalizedError {
    case unauthorized
    case invalidURL
    case invalidResponse
    case possibleDuplicate(HotelDuplicate)
    case hotelAlreadyExists(HotelDuplicate)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Сессия администратора истекла. Войдите снова."
        case .invalidURL: return "Некорректная ссылка."
        case .invalidResponse: return "Сервер вернул некорректный ответ."
        case .possibleDuplicate(let hotel): return "Возможно, этот отель уже есть в базе: \(hotel.name)."
        case .hotelAlreadyExists(let hotel): return "Этот отель уже есть в базе: \(hotel.name)."
        case .server(let value):
            switch value {
            case "API_CONFIGURATION_INVALID": return "Конфигурация сервера недоступна. Обновите приложение."
            case "INVALID_CREDENTIALS": return "Неверный логин или пароль."
            case "AUTH_NOT_CONFIGURED": return "Авторизация администратора не настроена на сервере."
            case "AUTH_SERVICE_UNAVAILABLE", "CORE_CUTOVER_PENDING": return "Сервис авторизации временно недоступен. Повторите попытку."
            case "STAFF_COOKIE_MISSING": return "Сервер не выдал cookie авторизации. Повторите вход."
            case "STAFF_SESSION_STORAGE_FAILED": return "Не удалось сохранить сеанс в защищённом хранилище."
            case "DEVICE_PROOF_INVALID": return "Не удалось подтвердить это устройство. Обратитесь к администратору."
            case "BUSINESS_SESSION_REQUIRED": return "Не удалось подтвердить сеанс устройства. Войдите снова."
            case "SESSION_REAUTH_REQUIRED": return "Этот сеанс был завершён. Войдите снова с паролем."
            case "PAYMENT_INSTRUCTIONS_REQUIRED": return "Сначала сохраните хотя бы один способ оплаты: Visa, PayMe или Humo."
            case "PAYMENT_TEMPLATE_NOT_FOUND": return "Шаблон реквизитов больше не существует. Обновите список Payments."
            case "PAYMENT_TEMPLATE_QR_NOT_FOUND": return "QR шаблона не найден в хранилище. Откройте Payments и загрузите QR заново."
            case "PAYMENT_TEMPLATE_NAME_REQUIRED": return "Введите название шаблона реквизитов."
            case "PAYMENT_INSTRUCTIONS_LOCKED": return "Реквизиты этой поездки уже нельзя изменять на текущем этапе."
            case "IUMRAH_ACCOUNT_REQUIRED": return "Паломник ещё не активировал свой iumrah ID и пароль."
            case "TRAVELER_DATA_INCOMPLETE": return "Не все анкеты паломников заполнены полностью и с паспортом."
            case "PAYMENT_RECEIPT_REQUIRED": return "Паломник ещё не прикрепил чек оплаты."
            case "PAYMENT_CONFIRMATION_REQUIRED": return "Проверьте чеки и подтвердите поступление полной суммы."
            case "PAYMENT_ALREADY_REVIEWED": return "Этот чек уже проверен. Обновите бронирование."
            case "PAYMENT_REVIEW_CLOSED": return "Проверка оплаты недоступна на текущем этапе."
            case "INVALID_PAYMENT_REVIEW": return "Укажите точную сумму в USD или причину отклонения."
            case "SERVICE_AVAILABILITY_REQUIRED": return "Подтвердите наличие всех услуг, включая изменённые компоненты."
            case "EXPLICIT_GUIDE_REQUIRED": return "Назначьте конкретного активного гида в разделе поездки."
            case "SERVICE_EXECUTION_REQUIRED": return "Подтвердите фактическое исполнение всех услуг."
            case "SERVICE_EXECUTION_NOT_STARTED": return "Исполнение доступно только во время поездки."
            case "CANCELLATION_REASON_REQUIRED": return "Укажите причину отмены."
            case "REFUND_LIMIT_OR_DUPLICATE": return "Сумма превышает подтверждённый остаток или этот возврат уже зарегистрирован."
            case "PENDING_RECEIPTS_REQUIRE_REVIEW": return "Сначала проверьте все отправленные чеки, затем отмените поездку."
            case "PAYMENT_RECONCILIATION_REQUIRED": return "Необходимо сверить финансовые данные бронирования."
            case "OPERATION_NOTE_REQUIRED": return "Укажите причину изменения или задержки."
            case "OPERATIONS_CLOSED": return "Поездка уже завершена или отменена."
            case "INVALID_MANAGER": return "Выберите активного менеджера."
            case "USE_CANCELLATION": return "Используйте отмену бронирования с сохранением истории."
            case "TRAVEL_DOCUMENT_REQUIRED": return "Подготовьте и привяжите все обязательные документы из чек-листа."
            case "INVALID_DOCUMENT_SCOPE": return "Выбранная позиция не соответствует этому документу."
            case "DOCUMENT_EDITING_CLOSED": return "Документы недоступны для изменения на текущем этапе."
            case "INVALID_STATUS_TRANSITION": return "Этот переход статуса недоступен из текущего состояния поездки."
            case "PRIMARY_SESSION_REQUIRED": return "Только основное устройство может завершать другие сеансы."
            case "PRIMARY_SESSION_PROTECTED": return "Основной сеанс защищён и не может быть завершён с другого устройства."
            case "DEVICE_BLOCKED": return "Это устройство было отключено с основного устройства."
            case "BUSINESS_SESSION_TOKEN_MISSING": return "Сервер не выдал защищённый ключ сеанса. Попробуйте войти снова."
            case "ESIM_ACCESS_NOT_CONFIGURED": return "API eSIM Access ещё не подключён к Cloudflare Worker."
            case "ESIM_ACCESS_AUTH_FAILED": return "eSIM Access отклонил API-аутентификацию. Проверьте ESIM_ACCESS_CODE и при необходимости ESIM_ACCESS_SECRET в Cloudflare."
            case "ESIM_ACCESS_BALANCE_INSUFFICIENT": return "Недостаточно средств на балансе eSIM Access. Сначала пополните баланс."
            case "ESIM_ACCESS_PACKAGE_NOT_FOUND": return "Этот тариф больше недоступен. Обновите список тарифов."
            case "ESIM_ACCESS_PRICE_CHANGED": return "Цена тарифа изменилась в eSIM Access. Обновите тарифы и подтвердите покупку заново."
            case "ESIM_ACCESS_PURCHASE_PRIMARY_ONLY": return "Покупать eSIM можно только с основного устройства iumrah Business."
            case "ESIM_ACCESS_PURCHASE_SUPERADMIN_ONLY": return "Покупка eSIM доступна только владельцу / superadmin."
            case "ESIM_ACCESS_PROFILE_NOT_READY": return "eSIM ещё выпускается. Подождите несколько секунд и обновите профиль."
            case "ESIM_ACCESS_PROFILE_ALREADY_ASSIGNED": return "Эта eSIM уже назначена другой поездке."
            case "ESIM_ACCESS_PURCHASE_REQUIRES_REVIEW": return "Предыдущая попытка покупки не получила подтверждение. Проверьте заказ в eSIM Access перед повторной покупкой, чтобы исключить двойное списание."
            case "INVALID_HOTEL_PRICE": return "Введите корректную цену за одну ночь в долларах."
            case "PRIMARY_HOTEL_MANUAL_PRICE_ONLY": return "Primary Hotel использует только ручную цену. Измените её во вкладке Primary Hotels."
            case "HOTEL_PRICE_REFRESH_IN_PROGRESS": return "Цена уже обновляется из источника. Дождитесь завершения и откройте отель повторно."
            case "HOTEL_PRICE_BROWSER_UNAVAILABLE": return "Облачный браузер цен недоступен. Проверьте развёртывание Hotels Cloud."
            case "HOTEL_PRICE_SOURCE_MISSING": return "Для этого отеля не закреплён источник Booking или Expedia."
            case "HOTEL_PRICE_SOURCE_CHALLENGE": return "Источник запросил проверку браузера. Ручная цена сохранится; попробуйте обновить из источника позже."
            case "HOTEL_PRICE_NOT_FOUND_ON_SOURCE": return "Источник открылся, но актуальную цену на странице определить не удалось."
            case "HOTEL_PRICE_SOURCE_FETCH_FAILED": return "Не удалось открыть источник цены. Попробуйте ещё раз позже."
            case "HOTEL_PRICE_SOURCE_HTTP_429": return "Источник временно ограничил запросы. Последняя сохранённая цена остаётся активной; автоматическое обновление повторится позже."
            default: return value
            }
        }
    }
}

private struct BookingOperationsEnvelope: Decodable { let operationsCenter: BookingOperationsCenter }
private struct TravelCertificatePayload: Encodable { let position: Int; let ritualConfirmed: Bool }
private struct TravelFinancialClosePayload: Encodable { let expenseUsd: Double; let retainedUsd: Double; let reason: String; let confirmed: Bool }
private struct BookingRefundPayload: Encodable { let amountUsd: Double; let reference: String }

private struct HistoricalPaymentPayload: Encodable { let addedUsd: Double; let reference: String; let reason: String; let confirmed: Bool }
private struct CertificateCorrectionPayload: Encodable { let certificateID: String; let action: String; let correctedName: String; let reason: String; let confirmed: Bool }
