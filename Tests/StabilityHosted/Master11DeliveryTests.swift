import Foundation
import XCTest
@testable import iumrahBusiness

final class Master11DeliveryTests: XCTestCase {
    private let invite = UUID().uuidString
    private let attempt = UUID().uuidString

    private func read(_ state: String, channel: String = "whatsapp", topic: String = "invite",
                      enabled: Bool = true, retries: Int = 0, expired: Bool = false,
                      token: String? = nil, duplicate: Bool = false) throws -> ActiveSaleConnect {
        let row: [String: Any] = ["channel": channel, "state": state, "changed": 1,
                                  "attempt": token ?? attempt, "retries": retries, "retryable": enabled]
        let rows = duplicate ? [row, row] : [row]
        let data: [String: Any] = ["ok": true, "ready": true, "state": "issued", "inviteID": invite,
            "url": "https://iumrah.app/connect#invite=" + String(repeating: "a", count: 43),
            "expires": Int(Date().timeIntervalSince1970) + (expired ? -60 : 3600),
            "channels": topic == "invite" ? rows : [], "documentChannels": topic == "document" ? rows : []]
        return try JSONDecoder().decode(ActiveSaleConnect.self, from: JSONSerialization.data(withJSONObject: data))
    }

    func testNeverRetryAnAmbiguousOrAcceptedSend() throws {
        for state in ["sending", "pending", "blocked", "withdrawn", "unknown", "accepted", "delivered"] {
            let normal = try read(state, enabled: false)
            XCTAssertTrue(normal.validChannels)
            XCTAssertNil(normal.retry(topic: .invite, channel: normal.channels[0]))
            XCTAssertFalse(try read(state).validChannels)
        }
    }

    func testOnlyExactGenerationMayBeResubmitted() throws {
        let original = try read("failed")
        let first = original.channels[0]
        let op = try XCTUnwrap(original.retry(topic: .invite, channel: first))
        let body = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(op))
        XCTAssertEqual(body, ["attempt": attempt, "topic": "invite", "inviteID": invite])
        XCTAssertNil(original.retry(topic: .document, channel: first))
        let updated = try read("failed", retries: 1, token: UUID().uuidString)
        XCTAssertNil(updated.retry(topic: .invite, channel: first))
        XCTAssertNil(try read("failed", expired: true).retry(topic: .invite, channel: first))
    }

    func testVerificationCannotBeInferredFromMessengerReadiness() throws {
        var value = try read("accepted", enabled: false)
        XCTAssertTrue(value.ready)
        XCTAssertNil(value.verificationHint)
        for methods in [[], ["telegram"], ["whatsapp"], ["email", "other"]] {
            value.otpChannels = methods
            XCTAssertNil(value.verificationHint)
        }
        for methods in [["sms"], ["email"], ["email", "sms"]] {
            value.otpChannels = methods
            XCTAssertNotNil(value.verificationHint)
        }
    }

    func testDocumentDeliveryIsIndependentOfInvitation() throws {
        for channel in ["email", "sms", "telegram", "whatsapp"] {
            let value = try read("failed", channel: channel, topic: "document")
            let row = try XCTUnwrap(value.documentChannels?.first)
            XCTAssertTrue(value.validChannels)
            XCTAssertNil(value.retry(topic: .invite, channel: row))
            XCTAssertNotNil(value.retry(topic: .document, channel: row))
        }
    }

    func testMalformedResponsesStayClosed() throws {
        XCTAssertFalse(try read("failed", duplicate: true).validChannels)
        XCTAssertFalse(try read("failed", channel: "other").validChannels)
        XCTAssertFalse(try read("failed", retries: 3).validChannels)
        XCTAssertFalse(try read("failed", token: "../").validChannels)
        XCTAssertTrue(try read("failed", enabled: false, retries: 3).validChannels)
    }

    func testLocalWorkerConnectSnapshots() throws {
        guard let path = ProcessInfo.processInfo.environment["MASTER11_WIRE_DIR"] else {
            throw XCTSkip("Run the local Worker exercise to supply synthetic receipts.")
        }
        struct Envelope: Decodable { let data: ActiveSaleConnect }
        var observed = Set<String>()
        var states = Set<String>()
        for url in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path),
                                                              includingPropertiesForKeys: nil) {
            guard let entry = try? JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url)) else { continue }
            XCTAssertTrue(entry.data.validChannels)
            for item in entry.data.channels + (entry.data.documentChannels ?? []) {
                observed.insert(item.channel)
                states.insert(item.state)
            }
        }
        XCTAssertEqual(observed, ["sms", "email", "whatsapp", "telegram"])
        XCTAssertTrue(states.isSuperset(of: ["failed", "accepted", "delivered"]))
    }
}
