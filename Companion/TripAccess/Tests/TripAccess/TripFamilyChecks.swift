// Standalone Swift 6 tests for the real observable state. No network or persistent storage.
import Foundation

private let base = Int(Date().timeIntervalSince1970)
private let token = String(repeating: "k", count: 43)
private let bot = "https://t.me/TravelBot?start=" + token

/// Each successful verification allocates its own capability, including when
/// the same invitation is reopened on another device.
private actor Service: TripServing {
    private var guests: [TripAccess: String] = [:]
    private var challenges: [TripChallenge: String] = [:]
    private var revoked: Set<TripAccess> = []
    private var allowsDocuments = true
    private var revokeAccess = false
    private var pausePDF = false
    private var pending: CheckedContinuation<Data, Never>?
    private var reads = 0
    private var paired = false
    private var payment = 300000
    private var configured = true

    func preview(_ invite: TripInvite) async throws -> TripPreview {
        TripPreview(title: "Umrah", category: "comfort", state: "reserved",
                    startDay: 22000, party: 2, expires: base + 7200)
    }
    func challenge(_ invite: TripInvite, firstName: String, lastName: String,
                   passport: String, channel: String) async throws -> TripChallenge {
        guard ["Test", "Second"].contains(firstName), lastName == "Guest",
              passport == firstName + "001" else { throw TripError.mismatch }
        let key = try decode(TripChallenge.self, ["challenge": UUID().uuidString, "expires": base + 300])
        challenges[key] = firstName
        return key
    }
    private func decode<T: Decodable>(_ type: T.Type, _ value: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
    func verify(_ invite: TripInvite, challenge: TripChallenge, code: String) async throws -> TripAccess {
        guard code == "012345", let guest = challenges.removeValue(forKey: challenge) else {
            throw TripError.wrongCode
        }
        let key = try decode(TripAccess.self, ["access": UUID().uuidString, "expires": base + 1200])
        guests[key] = guest
        return key
    }
    private func guest(_ access: TripAccess) throws -> String {
        guard !revokeAccess, let guest = guests[access], !revoked.contains(access)
        else { throw TripError.locked }
        return guest
    }
    func status(_ access: TripAccess) async throws -> TripStatus {
        reads += 1
        let first = try guest(access) == "Test"
        let doc = TripDocument(kind: "ticket", version: 1, pages: 1, issuedAt: base)
        let trip = TripJourney(group: "A", bus: "17", meeting: "Terminal 2", program: "Visit",
                               guideName: "", guidePhone: "", meetingAt: nil,
                               makkahHotel: "Hotel", makkahRoom: first ? "101" : "102",
                               madinahHotel: "", madinahRoom: "",
                               documents: first && allowsDocuments ? [doc] : [])
        return TripStatus(totalMinor: 450000, paidMinor: payment, dueMinor: 450000-payment,
                          expires: base + 900, currency: "USD", journey: trip)
    }
    func document(_ access: TripAccess, item: TripDocument) async throws -> Data {
        guard try guest(access) == "Test", allowsDocuments else { throw TripError.document }
        if pausePDF { return await withCheckedContinuation { pending = $0 } }
        return Data("%PDF-1.4".utf8)
    }
    func notifications(_ access: TripAccess, action: TripNotificationAction) async throws -> TripNotifications {
        _ = try guest(access)
        if action == .disconnect { paired = false }
        return TripNotifications(telegramReady: configured, telegramPaired: paired,
                                 telegramURL: action == .telegram ? bot : nil)
    }
    func logout(_ access: TripAccess) async { revoked.insert(access) }
    func readCount() -> Int { reads }
    func revokeCount() -> Int { revoked.count }
    func withdraw() { allowsDocuments = false }
    func disable() { revokeAccess = true }
    func held() -> Bool { pending != nil }
    func pause() { pausePDF = true }
    func resume() { pending?.resume(returning: Data("%PDF-1.4".utf8)); pending = nil }
    func receiveStart() { paired = true; configured = false }
    func settle() { payment = 450000 }
}

@main
@MainActor
private struct TripFamilyChecks {
    static func identity(_ state: TripAccessState, first: String = "Test") async {
        state.first = first
        state.last = "Guest"
        state.passport = first + "001"
        await state.requestCode()
        precondition(state.step == .code && state.passport.isEmpty && state.first.isEmpty)
    }
    static func verify(_ state: TripAccessState) async {
        state.code = TripAccessState.digits("٠۱٢٣۴۵")
        precondition(state.code == "012345" && state.validCode)
        await state.verifyCode()
        precondition(state.step == .confirmed && state.code.isEmpty && state.status?.valid == true)
    }
    static func main() async throws {
        let link = URL(string: "https://iumrah.app/connect#invite=" + token)!
        let invite = TripInvite(url: link)!
        for language in TripLanguage.allCases {
            precondition(TripLanguage.Key.allCases.allSatisfy { !language($0).isEmpty })
        }
        precondition(TripLanguage.preferred(["uz-Latn"]) == .uz)
        precondition(TripLanguage.preferred(["fr-FR","ar-SA"]) == .ar)
        for bad in [bot + "#x", bot + "&id=2", bot + "%26", bot + "z",
                    bot.replacingOccurrences(of: "t.me", with: "t.me.evil.invalid"),
                    bot.replacingOccurrences(of: "t.me", with: "test@t.me"),
                    bot.replacingOccurrences(of: "https:", with: "http:")] {
            precondition(!TripNotifications(telegramReady: true, telegramPaired: false,
                                             telegramURL: bad).valid(for: .telegram))
        }
        let service = Service()
        let first = TripAccessState(invite: invite, api: service)
        let phone = TripAccessState(invite: TripInvite(url: link)!, api: service)
        await first.open()
        await phone.open()
        await identity(first)
        first.enteredBackground()
        await first.activate()
        precondition(first.step == .code)
        first.code = "012344"
        await first.verifyCode()
        precondition(first.message == .wrongCode && first.code.isEmpty)
        await verify(first)
        precondition(phone.step == .identity && phone.status == nil)
        await identity(phone, first: "Second")
        await verify(phone)
        precondition(phone.status?.journey?.documents.isEmpty == true)
        precondition(phone.status?.journey?.makkahRoom == "102")
        let document = first.status!.journey!.documents[0]
        await phone.openDocument(document)
        precondition(phone.pdf == nil)
        await first.refresh(automatic: true)
        let count = await service.readCount()
        precondition(count == 2)
        await service.settle()
        await first.refresh(automatic: true, now: Date().addingTimeInterval(61))
        precondition(first.status?.dueMinor == 0)
        await first.notifications(.status)
        var destination: URL?
        await first.notifications(.telegram) { destination = $0 }
        precondition(destination?.absoluteString == bot && first.telegramPending && !first.telegramPaired)
        first.enteredBackground()
        precondition(first.status == nil && !first.telegramReady && first.deadline == base + 900)
        await service.receiveStart()
        await first.activate()
        await first.notifications(.status)
        precondition(first.telegramPaired && !first.telegramPending && !first.telegramReady)
        await first.notifications(.disconnect)
        precondition(!first.telegramPaired)
        await first.openDocument(document)
        precondition(first.pdf != nil)
        await service.withdraw()
        await first.refresh(automatic: true, now: Date().addingTimeInterval(21))
        precondition(first.showing == nil && first.pdf == nil && first.message == .withdrawn)
        first.enteredBackground()
        precondition(first.expireIfNeeded(now: base + 901))
        await first.activate()
        precondition(first.step == .identity && first.status == nil && !first.telegramPaired)
        await service.disable()
        await phone.refresh()
        precondition(phone.step == .identity && phone.status == nil && phone.message == .locked)
        phone.close()
        precondition(phone.inactive && phone.preview == nil)

        // A second iPhone verifies independently with the same document.
        // Ending the old session must not revoke or transfer the new one.
        let common = Service()
        let oldPhone = TripAccessState(invite: invite, api: common)
        let newPhone = TripAccessState(invite: invite, api: common)
        await oldPhone.open()
        await identity(oldPhone)
        await verify(oldPhone)
        await newPhone.open()
        precondition(newPhone.status == nil)
        await identity(newPhone)
        await verify(newPhone)
        precondition(oldPhone.status == newPhone.status)
        oldPhone.close()
        await newPhone.refresh()
        precondition(newPhone.step == .confirmed && newPhone.status != nil)
        await newPhone.notifications(.status)
        await newPhone.notifications(.telegram) { _ in }
        precondition(newPhone.telegramPending)
        newPhone.expirePairing(now: Date().addingTimeInterval(301))
        precondition(!newPhone.telegramPending)
        await common.disable()
        await newPhone.notifications(.status)
        precondition(newPhone.step == .identity && newPhone.notificationSession == nil)
        await identity(newPhone)
        precondition(newPhone.expireIfNeeded(now: base + 301) && newPhone.message == .codeExpired)
        precondition(newPhone.step == .identity && newPhone.challenge == nil)
        newPhone.close()

        let slow = Service()
        let family = TripAccessState(invite: invite, api: slow)
        await family.activate()
        await identity(family)
        await verify(family)
        await slow.pause()
        let task = Task { await family.openDocument(document) }
        for _ in 0..<1000 {
            if await slow.held() { break }
            await Task.yield()
        }
        let held = await slow.held()
        precondition(held)
        await family.switchTraveler()
        precondition(family.step == .identity && family.status == nil && family.notificationSession == nil)
        await identity(family, first: "Second")
        await verify(family)
        await slow.resume()
        await task.value
        precondition(family.pdf == nil && family.status?.journey?.makkahRoom == "102")
        let revocations = await slow.revokeCount()
        precondition(revocations == 1)
        family.close()
        print("PASS family isolation, second device, OTP, Telegram, balance, revocation, late PDF, session expiry and four languages")
    }
}
