import Foundation
import XCTest
@testable import iumrahBusiness

final class Master02TeamTests: XCTestCase {
    private typealias API = KeplerOrganizations

    func testSpecialistsKeepViewerRestrictionsAndInvalidateOldAccess() throws {
        let data = Data(#"{"id":"company","name":"Agency","slug":"agency","role":"viewer","legal":"verified","version":1}"#.utf8)
        let legacy = try JSONDecoder().decode(API.Organization.self, from: data)
        XCTAssertEqual(legacy.assignedRole, .viewer)
        XCTAssertFalse(legacy.showsFinance)

        var cashier = legacy
        cashier.cashierAssigned = 1
        cashier.membershipWitness = "one:2"
        XCTAssertTrue(cashier.showsFinance)
        XCTAssertEqual(cashier.assignedRole, .cashier)
        XCTAssertFalse(AgencyPlanningContract.canEdit(role: cashier.role.rawValue, legal: cashier.legal))
        XCTAssertFalse(AgencySalesContract.canWrite(role: cashier.role.rawValue, legal: cashier.legal))
        XCTAssertFalse(cashier.managesTeam)
        var guide = cashier
        guide.cashierAssigned = 0
        guide.guideAssigned = 1
        XCTAssertEqual(guide.assignedRole, .guide)
        XCTAssertFalse(guide.showsFinance)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: cashier, incoming: guide), .changed)
        var reassigned = guide
        reassigned.membershipWitness = "two:2"
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: guide, incoming: reassigned), .changed)
        reassigned.membershipWitness = guide.membershipWitness
        reassigned.guideAssigned = 0
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: guide, incoming: reassigned), .changed)
        reassigned.cashierAssigned = 1
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: cashier, incoming: reassigned), .unchanged)
        reassigned.cashierAssigned = 0
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: cashier, incoming: reassigned), .changed)
    }

    func testInvitationPreviewAndAcceptedMemberUseHumanRoleAndLabel() throws {
        let preview = Data(#"{"org":"company","name":"Agency","role":"viewer","assignedRole":"guide","expiry":1200}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(API.InvitationPreview.self, from: preview).currentRole, .guide)
        let row = Data(#"{"id":"company","recipient":"code:company","role":"viewer","assignedRole":"cashier","member":"uid","memberEmail":"member@example.invalid","expiry":1200,"version":2,"cashierAssigned":1}"#.utf8)
        let member = try JSONDecoder().decode(API.Member.self, from: row)
        XCTAssertEqual(member.label, "member@example.invalid")
        XCTAssertEqual(member.roleTitle, "Кассир")
    }
}
