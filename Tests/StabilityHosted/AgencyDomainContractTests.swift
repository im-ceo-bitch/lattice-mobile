import Foundation
import XCTest
@testable import iumrahBusiness

final class AgencyDomainContractTests: XCTestCase {
    private var workspace: KeplerOrganizations.Workspace {
        var value = KeplerOrganizations.Workspace()
        value.country = "UZ"; value.city = "Tashkent"; value.currency = "UZS"
        value.email = "agency@example.invalid"; value.phone = "+998901234567"
        value.accent = "#176B52"; value.logo = "fixture"
        return value
    }

    func testWorkspaceCommandRoundtripAndLegacyDecoding() throws {
        let id = UUID()
        let value = KeplerOrganizations.Creation(name: "Safari Travel", slug: "safaritravel", requestID: id, workspace: workspace)
        let data = try JSONEncoder().encode(value)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(json["workspace"])
        XCTAssertNil(json["domainRoot"])
        XCTAssertEqual(try JSONDecoder().decode(KeplerOrganizations.Creation.self, from: data), value)
        let legacy = KeplerOrganizations.Creation(name: value.name, slug: value.slug, requestID: id)
        XCTAssertNil(try JSONDecoder().decode(KeplerOrganizations.Creation.self, from: JSONEncoder().encode(legacy)).workspace)
    }
    func testBothAddressesWhenWorkspaceConfirmed() throws {
        let decoder = JSONDecoder()
        let legacy = Data(#"{"id":"org","name":"Safari Travel","slug":"safaritravel","legal":"unverified","role":"owner","version":1}"#.utf8)
        XCTAssertNil(try decoder.decode(KeplerOrganizations.Organization.self, from: legacy).domainAddress)
        let confirmed = Data(#"{"id":"org","name":"Safari Travel","slug":"safaritravel","legal":"unverified","role":"owner","version":1,"workspaceReady":1}"#.utf8)
        let org = try decoder.decode(KeplerOrganizations.Organization.self, from: confirmed)
        XCTAssertEqual(org.domainAddresses, ["safaritravel.iumrah.uz","safaritravel.iumrah.app"])
        XCTAssertEqual(org.domainAddress, "safaritravel.iumrah.uz")
    }
    @MainActor func testJournalRejectsBrandChangeUnderSameRequest() throws {
        let uid = "workspace-qa-" + UUID().uuidString
        let id = UUID()
        let first = KeplerOrganizations.Creation(name: "Safari", slug: "safari", requestID: id, workspace: workspace)
        var changed = workspace; changed.accent = "#FFFFFF"
        let second = KeplerOrganizations.Creation(name: "Safari", slug: "safari", requestID: id, workspace: changed)
        defer { try? AgencyCreationJournal.resolve(first, uid: uid) }
        try AgencyCreationJournal.save(first, uid: uid)
        XCTAssertEqual(try AgencyCreationJournal.load(uid: uid), first)
        XCTAssertThrowsError(try AgencyCreationJournal.save(second, uid: uid))
        XCTAssertThrowsError(try AgencyCreationJournal.resolve(second, uid: uid))
    }
}
