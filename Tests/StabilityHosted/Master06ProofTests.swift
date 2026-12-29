import Foundation
import XCTest
@testable import iumrahBusiness

final class Master06ProofTests: XCTestCase {
    private let challenge = #"""
    {"domain":"iumrah.business.supplier.v1","agreementID":"2d0555a1-cb03-4759-873d-21d27a60b518","version":3,"component":"hotel","title":"Мекка · Café","agency":{"id":"orgA","name":"Agency","slug":"agency","owner":"one","key":"key-a"},"supplier":{"id":"orgB","name":"Hotel","slug":"hotel","owner":"two","key":"key-b"},"proposer":"orgB","terms":{"number":"N-2","kind":"quota","unit":"room_night","currency":"SAR","startDay":21000,"endDay":21020,"paymentDays":10,"releaseDays":3,"tariffMinor":12345,"quota":22,"conditions":"Отмена: до 17:30. \"Refund\""},"importID":null,"importRevision":null,"pdfSHA256":null,"acceptID":"33b9a78f-f02c-4f5b-9ed3-43347bab20c4"}
    """#

    func testChallengeMatchesReviewAndBothOrganizations() throws {
        let accepted = try XCTUnwrap(SupplierProof.parse(challenge: challenge))
        XCTAssertEqual(accepted.signer(org: "orgB", actor: "two"), accepted.supplier)
        XCTAssertEqual(accepted.signer(org: "orgA", actor: "one"), accepted.agency)
        XCTAssertNil(accepted.signer(org: "orgB", actor: "one"))
        XCTAssertTrue(accepted.matches(challenge: challenge))
        for item in ["12345", "key-b", "N-2", "orgA", "orgB", "17:30", "SAR", "Мекка", "two",
                     "33b9a78f-f02c-4f5b-9ed3-43347bab20c4"] {
            XCTAssertFalse(accepted.matches(challenge: challenge.replacingOccurrences(of: item, with: item + "0")))
        }
        XCTAssertFalse(accepted.matches(challenge: challenge.replacingOccurrences(of: "Café", with: "Cafe\u{301}")))
    }

    func testUntrustedOrHiddenFieldsAreRejected() throws {
        for (before, after) in [
            (#""quota":22"#, #""quota":22,"quota":22"#),
            (#""quota":22"#, #""quota":22,"advance":250"#),
            (#""version":3"#, #""version":true"#),
            (#""domain":"iumrah.business.supplier.v1""#, #""domain":"another.service""#),
            (#""importID":null,"#, ""),
            (#""importRevision":null"#, #""importRevision":1"#),
            ("key-b", "key-a"),
            ("orgB", "orgA")
        ] {
            let altered = challenge.replacingOccurrences(of: before, with: after)
            XCTAssertNil(SupplierProof.parse(challenge: altered), before)
        }
        XCTAssertNil(SupplierProof.parse(challenge: String(repeating: " ", count: 32_768) + challenge))
    }

    func testUnimportedEditionPreservesNullMetadata() throws {
        let reviewed = try XCTUnwrap(SupplierProof.parse(challenge: challenge))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let text = String(decoding: try encoder.encode(reviewed), as: UTF8.self)
        XCTAssertTrue(reviewed.matches(challenge: text))
    }

    func testImportedRevisionIncludesDigest() throws {
        let sha = String(repeating: "a", count: 64)
        let signed = challenge
            .replacingOccurrences(of: #""importID":null"#, with: #""importID":"3f588051-c8e0-4e64-8504-fb7d2960c6a0""#)
            .replacingOccurrences(of: #""importRevision":null"#, with: #""importRevision":4"#)
            .replacingOccurrences(of: #""pdfSHA256":null"#, with: "\"pdfSHA256\":\"\(sha)\"")
        let accepted = try XCTUnwrap(SupplierProof.parse(challenge: signed))
        XCTAssertEqual(accepted.pdfSHA256, sha)
        XCTAssertEqual(accepted.importRevision, 4)
        XCTAssertFalse(accepted.matches(challenge: challenge))
        XCTAssertFalse(accepted.matches(challenge: signed.replacingOccurrences(of: sha, with: String(repeating: "f", count: 64))))
    }

    #if canImport(CryptoKit) && canImport(Security) && canImport(LocalAuthentication)
    func testWebCryptoEvidenceVerifiesWithoutEnclave() {
        // Public test vector from the isolated Node WebCrypto smoke fixture.
        let text = "Редакция №1 · مكة"
        let key = "BHJKdH3xT2uqHBaFirhjDjzxTNtVBZ5nC4SNJffR_5Us0kzNSk8OA1eQX8i4c9fNCp4LxXpR9yjRhUz7gBs7jiM"
        let signature = "0lFJFSpMoNjC1oREfwYoiSqashGEa8pCi2xcQb1sPCFmdH4__IzHrmdL2jm8wkvrB4MdOqglGV_h1IbhZR8vyA"
        XCTAssertTrue(SupplierSigningKey.verify(challenge: text, key: key, signature: signature))
        XCTAssertFalse(SupplierSigningKey.verify(challenge: text + " ", key: key, signature: signature))
        XCTAssertFalse(SupplierSigningKey.verify(challenge: text, key: key + "=", signature: signature))
        XCTAssertFalse(SupplierSigningKey.verify(challenge: text, key: key, signature: signature + "=="))
    }

    func testWrongOwnerNeverPromptsForDeviceKey() async throws {
        do {
            _ = try await SupplierSigningKey.sign(challenge: challenge, pinnedKey: "key-a", org: "orgA", actor: "two")
            XCTFail("A different owner was allowed to request a signature")
        } catch SupplierSigningKey.Failure.invalidReview {
            // The mismatch is rejected before any LocalAuthentication request.
        }
    }
    #endif
}
