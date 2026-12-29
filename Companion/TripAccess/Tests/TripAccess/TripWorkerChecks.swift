// Standalone integration test. Compiled only by master11_swift_smoke.py.
// The local worker uses synthetic documents and captures the OTP once in memory.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct TripWorkerChecks {
    struct Code: Decodable { let code: String }

    static func main() async throws {
        guard let base = ProcessInfo.processInfo.environment["TRIP_TEST_ORIGIN"],
              let origin = URL(string: base), origin.host == "127.0.0.1", origin.scheme == "http",
              origin.port != nil, let raw = readLine(), let url = URL(string: raw),
              let invite = TripInvite(url: url) else { throw TripError.invalid }
        let api = TripAPI()
        let preview = try await api.preview(invite)
        guard preview.party == 3 else { throw TripError.invalid }
        let challenge = try await api.challenge(invite, firstName: "Aziz", lastName: "Tester",
                                                passport: "TEST0001", channel: "email")
        let (data, _) = try await URLSession.shared.data(from: origin.appendingPathComponent("__test/code"))
        let code = try JSONDecoder().decode(Code.self, from: data)
        let proof = try await api.verify(invite, challenge: challenge, code: code.code)
        let view = try await api.status(proof)
        guard view.paidMinor == 300000, view.dueMinor == 150000,
              let doc = view.journey?.documents.first else { throw TripError.invalid }
        let pdf = try await api.document(proof, item: doc)
        let prefs = try await api.notifications(proof, action: .status)
        guard !pdf.isEmpty, prefs.telegramReady, !prefs.telegramPaired else { throw TripError.invalid }
        await api.logout(proof)
        do { _ = try await api.status(proof); throw TripError.invalid }
        catch TripError.locked {}
        print("PASS Swift to compiled Worker, OTP, partial payment, PDF, channel availability, logout")
    }
}
