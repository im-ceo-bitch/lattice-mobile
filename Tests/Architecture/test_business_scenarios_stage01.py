from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
def read(p): return (ROOT / p).read_text()
class BusinessScenariosStage01(unittest.TestCase):
    def test_role_onboarding_invitation_and_navigation(self):
        src = read("Sources/Views/PersonalOrganizationsView.swift")
        api = read("Sources/Networking/KeplerOrganizations.swift")
        for value in ["API.CreatorRole.allCases", "Пропустить оформление", "creatorRole: creatorRole", "issueInvitation(org, role: .owner)", "openMore(.team, org: org)", "StaffDutyPicker(selection: $invitationDuties", "StaffDuty.storageRole(invitationDuties)", "previewInvitation(value)", "preview.org", "try await open(joined)", "NavigationOverlay(isPresented: $sidebarOpen", ".navigationDestination(item:", ".navigationDestination(isPresented:", ".toolbar(.hidden, for: .tabBar)"]:
            self.assertIn(value, src)
        self.assertIn("value.creatorRole == .manager ? $0.isPendingOwner", src)
        self.assertIn("if isPendingOwner { return member.role == .owner && member.member == nil }", api)
        self.assertIn('["invitation", "preview"]', api)
        self.assertIn("ownerPending == 1 && role == .admin", api)
        self.assertNotIn(".navigationBarBackButtonHidden(true)", src)
        sheet = read("Sources/Views/StaffInvitationSheet.swift")
        self.assertIn("CIFilter.qrCodeGenerator()", sheet)
        self.assertIn("Staff invitation only", sheet)
    def test_supplier_selection_no_business_credentials(self):
        transport = read("Sources/Networking/AgencyPlanningCatalog.swift")
        for value in ["/api/catalog/hotels", "/api/package/flights/search", "httpShouldSetCookies = false", "urlCredentialStorage = nil", "BusinessBoundedResponse.read", "configuration.urlCache = nil", "completionHandler(nil)", 'reply.source == "ignav"', 'adults = 1', "first.departure_time_local.hasPrefix(day)", 'status == "published"']:
            self.assertIn(value, transport)
        self.assertNotIn("Authorization", transport)
        self.assertNotIn("Bearer", transport)
        form = read("Sources/Views/AgencyPlanningForms.swift")
        for value in ["plan.makkahHotel = hotel", "plan.madinahHotel = hotel", "plan.selectedFlight = flight", "flight.inboundDay != value", "Питание", "Дополнительные зияраты", "Групповой автобус"]:
            self.assertIn(value, form)
        model = read("Sources/Models/BusinessTourPlanning.swift")
        self.assertIn("selectedFlight = nil; flightResource = ", model)
        self.assertIn("var selectedFlight: BusinessFlightSelection?", model)
        self.assertIn("var makkahHotel: BusinessHotelSelection?", model)
        self.assertIn('["Economy", "Standard", "Comfort", "Luxury"]', model)
        self.assertIn('Сохранить и создать группу', read("Sources/Views/AgencyPlanEditor.swift"))
        self.assertIn('$0.summary == plan.flightResource', read("Sources/Models/AgencyPlanningContract.swift"))
if __name__ == "__main__": unittest.main()
