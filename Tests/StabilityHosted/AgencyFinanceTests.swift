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
        let unexpected = String(fixture.dropLast()) + """
        ,"sandbox":{"revision":1,"bookings":1,"closed":0,"totalMinor":150000,"cashMinor":0,
         "onlineMinor":0,"dueMinor":150000,"directMinor":0,"platformMinor":0,"feeMinor":0}}
        """
        XCTAssertFalse(try read(unexpected).valid(for: "company", actor: "staff", sale: nil, group: nil))
        let manager = fixture.replacingOccurrences(of: #""role":"viewer""#, with: #""role":"operator""#)
            .replacingOccurrences(of: #""canRequest":false"#, with: #""canRequest":true"#)
        XCTAssertTrue(try read(manager).valid(for: "company", actor: "staff", sale: nil, group: nil))
        let bad = try read(fixture.replacingOccurrences(of: "10000", with: "10001"))
        XCTAssertFalse(bad.valid(for: "company", actor: "staff", sale: nil, group: nil))
    }

    func testSandboxSummaryIsActorScopedAndNeverChangesCash() throws {
        let summary = """
        {"revision":35,"bookings":2,"closed":1,"totalMinor":300000,"cashMinor":50000,
         "onlineMinor":100000,"dueMinor":150000,"directMinor":79000,"platformMinor":21000,"feeMinor":210}
        """
        func read(_ sandbox: String?) throws -> AgencyFinance {
            let fixture = """
            {"ok":true,"org":"company","uid":"staff","mode":"managers","revision":10,"now":100,
             "owner":false,"cashier":false,"canCollect":true,"canRequest":true,
             "accounts":[{"id":"staff","canOpen":false,"canRecover":false,"balanceMinor":9500,"pendingMinor":500}],
             "members":[{"id":"staff","label":"Staff","role":"operator","cashier":false}],
             "groups":[],"sales":[],"pending":[],"entries":[],"moreEntries":false,"moreSales":false,"morePending":false,
             "shift":{"since":70,"openingMinor":500,"incomingMinor":10000,"outgoingMinor":1000,"expectedMinor":9500}}
            """
            let raw = sandbox.map { String(fixture.dropLast()) + #","sandbox":"# + $0 + "}" } ?? fixture
            return try JSONDecoder().decode(AgencyFinance.self, from: Data(raw.utf8))
        }

        let baseline = try read(nil)
        let snapshot = try read(summary)
        XCTAssertNil(baseline.sandbox)
        XCTAssertTrue(snapshot.valid(for: "company", actor: "staff", sale: nil, group: nil))
        XCTAssertEqual(snapshot.sandbox?.revision, 35)
        XCTAssertEqual(snapshot.sandbox?.bookings, 2)
        XCTAssertEqual(snapshot.sandbox?.dueMinor, 150000)
        XCTAssertEqual(snapshot.accounts, baseline.accounts)
        XCTAssertEqual(snapshot.totals, baseline.totals)
        XCTAssertEqual(snapshot.shift, baseline.shift)
        XCTAssertEqual(snapshot.revision, baseline.revision)
        XCTAssertFalse(snapshot.valid(for: "company", actor: "other", sale: nil, group: nil))
        XCTAssertFalse(snapshot.valid(for: "company", actor: "staff", sale: "sale", group: nil))
        XCTAssertFalse(snapshot.valid(for: "company", actor: "staff", sale: nil, group: "group"))
        for (before, after) in [
            (#""closed":1"#, #""closed":3"#),
            (#""closed":1"#, #""closed":2"#),
            (#""bookings":2"#, #""bookings":-1"#),
            (#""feeMinor":210"#, #""feeMinor":-1"#),
            (#""cashMinor":50000"#, #""cashMinor":9223372036854775807"#),
            (#""dueMinor":150000"#, #""dueMinor":150001"#),
            (#""revision":35"#, #""revision":-1"#)
        ] {
            let changed = try read(summary.replacingOccurrences(of: before, with: after))
            XCTAssertFalse(changed.valid(for: "company", actor: "staff", sale: nil, group: nil), after)
        }
        let empty = try read("""
        {"revision":18,"bookings":0,"closed":0,"totalMinor":0,"cashMinor":0,
         "onlineMinor":0,"dueMinor":0,"directMinor":0,"platformMinor":0,"feeMinor":0}
        """)
        XCTAssertTrue(empty.valid(for: "company", actor: "staff", sale: nil, group: nil))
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
