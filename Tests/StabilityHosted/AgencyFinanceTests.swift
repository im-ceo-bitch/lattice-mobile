import XCTest
@testable import iumrahBusiness

final class AgencyFinanceTests: XCTestCase {
    func testCentsNeverRoundOrParseExponent() {
        XCTAssertEqual(FinanceAmount.cents(" 12,5 "), 1250)
        XCTAssertEqual(FinanceAmount.cents("0.01"), 1)
        XCTAssertEqual(FinanceAmount.cents("5000000.00"), 500_000_000)
        for input in ["", ".5", "3,", "0.199", "-1", "2e3", "1 000", "5000000.01", "123456789123456789"] {
            XCTAssertNil(FinanceAmount.cents(input), input)
        }
        XCTAssertEqual(FinanceAmount.cents("5000010.00", counting: true), 500_001_000)
        for n in [0, 1, 10, 32, 1_100_017, 500_000_000] {
            XCTAssertEqual(FinanceAmount.cents(FinanceAmount.text(n)), n)
        }
    }

    func testRetryKeepsIDAndDoesNotSubmitPrivileges() throws {
        let value = FinanceCommand(revision: 17, kind: "collect", amountMinor: 1200,
                                   saleID: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")
        let retry = value
        XCTAssertEqual(retry.id, value.id)
        XCTAssertNotEqual(FinanceCommand(revision: 17, kind: "collect").id, value.id)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(retry)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), Set(["id", "revision", "kind", "amountMinor", "note", "saleID"]))
        XCTAssertNotNil(UUID(uuidString: value.id))
        XCTAssertNil(AgencyReadRepository.lifetime(["organizations", "agency", "finance"]))
        XCTAssertNil(AgencyReadRepository.lifetime(["organizations", "agency", "finance", "revision"]))
    }

    func testSnapshotChecksTenantActorAndCustody() throws {
        let fixture = """
        {"ok":true,"org":"company","uid":"staff","mode":"cashier","revision":10,"now":100,
         "owner":false,"cashier":true,"canCollect":true,"canRequest":false,
         "accounts":[{"id":"staff","canOpen":false,"canRecover":false,"balanceMinor":9500,"pendingMinor":500}],
         "members":[{"id":"staff","label":"Staff","role":"viewer","cashier":true}],
         "groups":[],"sales":[],"pending":[],"entries":[],"moreEntries":false,"moreSales":false,"morePending":false,
         "shift":{"since":70,"openingMinor":500,"incomingMinor":10000,"outgoingMinor":1000,"expectedMinor":9500}}
        """
        func read(_ raw: String) throws -> AgencyFinance {
            try JSONDecoder().decode(AgencyFinance.self, from: Data(raw.utf8))
        }
        let snapshot = try read(fixture)
        XCTAssertTrue(snapshot.valid(for: "company", actor: "staff", sale: nil, group: nil))
        XCTAssertEqual(snapshot.personalCash?.available, 9000)
        XCTAssertFalse(snapshot.valid(for: "other", actor: "staff", sale: nil, group: nil))
        XCTAssertFalse(snapshot.valid(for: "company", actor: "other", sale: nil, group: nil))
        for changed in [
            fixture.replacingOccurrences(of: #""canRequest":false"#, with: #""canRequest":true"#),
            fixture.replacingOccurrences(of: #""mode":"cashier""#, with: #""mode":"managers""#),
            fixture.replacingOccurrences(of: #""role":"viewer""#, with: #""role":"owner""#),
            fixture.replacingOccurrences(of: #""cashier":true"#, with: #""cashier":false"#)
        ] {
            XCTAssertFalse(try read(changed).valid(for: "company", actor: "staff", sale: nil, group: nil))
        }
        let manager = fixture.replacingOccurrences(of: #""role":"viewer""#, with: #""role":"operator""#)
            .replacingOccurrences(of: #""canRequest":false"#, with: #""canRequest":true"#)
        XCTAssertTrue(try read(manager).valid(for: "company", actor: "staff", sale: nil, group: nil))
        let bad = try read(fixture.replacingOccurrences(of: "10000", with: "10001"))
        XCTAssertFalse(bad.valid(for: "company", actor: "staff", sale: nil, group: nil))
    }

    func testAssignedCashierDoesNotBecomeManager() throws {
        let fixture = """
        {"id":"agency","name":"Travel","slug":"travel","legal":"unverified","role":"viewer","version":1,"cashierAssigned":1}
        """
        let org = try JSONDecoder().decode(KeplerOrganizations.Organization.self, from: Data(fixture.utf8))
        XCTAssertTrue(org.showsFinance)
        XCTAssertFalse(org.managesTeam)
        var revoked = org
        revoked.cashierAssigned = 0
        XCTAssertFalse(revoked.showsFinance)
        XCTAssertEqual(revoked.role.rawValue, "viewer")
    }
}
