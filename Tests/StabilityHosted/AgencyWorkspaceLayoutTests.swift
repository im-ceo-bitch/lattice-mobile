import XCTest
@testable import iumrahBusiness

final class AgencyWorkspaceLayoutTests: XCTestCase {
    private typealias Company = KeplerOrganizations.Organization
    private func company(_ duties: [StaffDuty], legal: String = "verified") -> Company {
        Company(id: "org", name: "Safa", slug: "safa", legal: legal,
                role: StaffDuty.storageRole(Set(duties)), version: 1, domainRoot: .uz,
                workspaceReady: 1, duties: duties)
    }
    private func tabs(_ company: Company, registry: Bool = false) -> [Int] {
        AgencyWorkspaceLayout.tabs(for: company, standalone: true, registryEnabled: registry)
    }

    func testEveryCombinationGetsOneInterfaceAndNoExtraAccess() {
        let all = StaffDuty.allCases
        for mask in 1..<(1 << all.count) {
            let duties = all.enumerated().compactMap { index, duty in
                mask & (1 << index) == 0 ? nil : duty
            }
            let org = company(duties)
            let selected = tabs(org)
            XCTAssertEqual(selected.first, 0)
            XCTAssertEqual(selected.last, 4)
            XCTAssertEqual(selected.count, Set(selected).count)
            XCTAssertLessThanOrEqual(selected.count, 5)
            XCTAssertEqual(selected.contains(1), duties.contains(.booking))
            XCTAssertEqual(selected.contains(2), duties.contains(.sales))
            XCTAssertEqual(selected.contains(3), duties.contains(.sales))
            XCTAssertEqual(org.managesDepartureWork, duties.contains(.booking))
            XCTAssertEqual(org.managesTeam, duties.contains(.admin))
            XCTAssertEqual(org.canGuide, duties.contains(.guide))
            XCTAssertEqual(org.canCollect, duties.contains(.cashier))
            XCTAssertEqual(org.showsFinance, duties.contains(.sales) || duties.contains(.cashier))
            XCTAssertEqual(org.seesDepartureWork, duties != [.admin])
            XCTAssertNotEqual(org.role, .owner)
            XCTAssertEqual(tabs(org, registry: true), selected)
            XCTAssertEqual(tabs(company(duties, legal: "suspended")), [0, 4])
            XCTAssertEqual(AgencyWorkspaceLayout.tabs(for: org, standalone: false, registryEnabled: true), [0, 4])
        }
    }

    func testSpecialistsGetDirectWorkSurfaces() {
        let cash = AgencyWorkspaceLayout.cash
        let calendar = AgencyWorkspaceLayout.calendar
        XCTAssertEqual(tabs(company([.guide])), [0, calendar, 4])
        XCTAssertEqual(tabs(company([.booking])), [0, 1, calendar, 4])
        XCTAssertEqual(tabs(company([.sales])), [0, 2, 3, calendar, 4])
        XCTAssertEqual(tabs(company([.admin])), [0, 4])
        XCTAssertEqual(tabs(company([.cashier])), [0, cash, calendar, 4])
        XCTAssertEqual(tabs(company([.sales, .admin, .cashier])), [0, 2, 3, cash, 4])
        XCTAssertEqual(tabs(company([.sales, .guide, .booking, .cashier])), [0, 1, 2, 3, 4])
    }

    func testLegacyOperatorAndOwnerKeepTheirRights() {
        func legacy(_ role: KeplerOrganizations.Role) -> Company {
            Company(id: "org", name: "Safa", slug: "safa", legal: "verified",
                    role: role, version: 1, domainRoot: .uz, workspaceReady: 1)
        }
        XCTAssertEqual(tabs(legacy(.owner)), [0, 1, 2, 3, 4])
        XCTAssertTrue(legacy(.owner).managesDepartureWork)
        XCTAssertEqual(tabs(legacy(.operatorRole)), [0, 1, 2, 3, 4])
        XCTAssertFalse(legacy(.operatorRole).managesDepartureWork)
        XCTAssertEqual(tabs(legacy(.viewer)), [0, 4])
        XCTAssertEqual(tabs(legacy(.viewer), registry: true), [0, 2, 4])
        XCTAssertEqual(tabs(legacy(.guide), registry: true), [0, AgencyWorkspaceLayout.calendar, 4])
        var pending = legacy(.admin)
        pending.ownerPending = 1
        XCTAssertTrue(pending.managesTeam)
        XCTAssertFalse(pending.managesDepartureWork)
        XCTAssertFalse(pending.showsFinance)
    }

    func testDepartureAssignmentChecksTheActualDuties() throws {
        typealias Work = AgencyDepartureWork
        var booking = Work.Member(id: "actor", label: "Manager", role: "operator", token: "m1",
                                  version: 1, cashier: false, guide: false,
                                  manager: true, duties: [.booking])
        let departure = Work.Summary(id: UUID().uuidString, name: "Comfort", productName: "Comfort",
                                    startDay: 20800, endDay: 20814, capacity: 25, planRevision: 1, revision: 0,
                                    mode: .manual, archived: false, stale: false, totalTasks: 0, doneTasks: 0,
                                    makkahNights: 8, madinahNights: 6, hasMeals: true, hasZiyarat: false)
        let detail = Work.Detail(ok: true, canManage: true, actor: booking.id, departure: departure,
                                 budgetMinor: 0, currency: "USD", groups: [], members: [booking], contracts: [], tasks: [])
        XCTAssertTrue(detail.valid(id: departure.id, uid: booking.id))
        XCTAssertTrue(booking.canTake(.flight))
        XCTAssertFalse(booking.canTake(.cash))
        XCTAssertFalse(booking.canTake(.guide))
        let plan = try XCTUnwrap(Work.Plan(detail))
        let guide = try XCTUnwrap(plan.tasks.first(where: { $0.component == .guide }))
        XCTAssertFalse(guide.assignmentValid)
        XCTAssertNil(guide.memberToken)
        XCTAssertNotNil(plan.issue(for: detail))
        booking.duties = [.guide, .cashier]
        XCTAssertTrue(booking.canTake(.cash))
        XCTAssertTrue(booking.canTake(.guide))
        XCTAssertFalse(booking.canTake(.flight))
        XCTAssertFalse(booking.canManage)
        booking.duties = [.booking, .cashier]
        booking.manager = false
        XCTAssertFalse(booking.canManage)
    }

    func testDutiesChangeInvalidatesEvenWhenRoleAndWitnessDoNot() {
        let seller = company([.sales, .guide])
        let reordered = company([.guide, .sales])
        let changed = company([.booking, .guide])
        XCTAssertEqual(seller.role, changed.role)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: seller, incoming: reordered), .unchanged)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: seller, incoming: changed), .changed)
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: seller, incoming: company([.sales])), .changed)
        var legacy = seller
        legacy.duties = nil
        var guide = legacy
        guide.guideAssigned = 1
        XCTAssertEqual(AgencyWorkspaceMembership.decision(current: legacy, incoming: guide), .changed)
    }
}
