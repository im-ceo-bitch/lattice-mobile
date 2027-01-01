from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[2] / "Sources"
def view(name):
    return (root / "Views" / (name + ".swift")).read_text()
api = (root / "Networking/KeplerOrganizations.swift").read_text()
personal = view("PersonalOrganizationsView")
finance = view("OperatorFinanceView")
class CompanyChecks(unittest.TestCase):
    def includes(self, src, *values):
        for value in values:
            self.assertIn(value, src)
    def test_no_staff_credentials(self):
        for value in ("APIClient", "UserDefaults", "AppConfig", "print(", "httpCookieStorage = .shared"):
            self.assertNotIn(value, api)
        self.includes(api, "X-Iumrah-Device-ID", "X-Iumrah-Device-Secret", "Bearer ", "account.uid == uid", "reply.account.uid == uid")
    def test_transport(self):
        self.includes(api, 'origin.scheme == "https"', "completionHandler(nil)", "httpShouldHandleCookies = false", "ephemeral", "urlCache = nil", "urlCredentialStorage = nil")
    def test_access_scope(self):
        self.includes(personal, "current?.sessionID == client.sessionID", "phase == .active", "generation == key", "job?.cancel()", "issued = nil", "password = \"\"")
        self.includes(view("BusinessAccountHome"), "personal.workspaceLogin == auth.user?.login")
    def test_transfer(self):
        transfer = api.split("struct Transfer:")[1].split("private struct Save")[0]
        self.assertNotIn("logo", transfer)
        self.includes(transfer, "versionID: UUID?", "family, separate, shared, telegram, whatsapp: Bool")
        self.includes(personal, "confirm = .transfer", "setup.saved == draft", "remote?.version ?? 0")
    def test_rights(self):
        self.includes(api, 'owned(org, "draft")', 'if org.isPendingOwner', 'guard role == .owner, email != nil, duties == nil', 'org.role == .owner || !duties.contains(.admin)', 'guard org.managesTeam else', '["organizations", org.id, "invites"]', '["organizations", org.id, "team"]', 'guard org.role == .owner', 'member.role != .owner', 'role != .owner')
    def test_no_automatic_replay(self):
        self.includes(api, "case 429", "case 409", "case 403", "case 401", "item.version > after")
        self.assertEqual(api.count("BusinessBoundedResponse.read(session:"), 1)
        self.assertNotIn("session.data(for:", api)
        transport = (root / "Networking/AgencyIdentityTransport.swift").read_text()
        self.assertEqual(transport.count("session.bytes(for:"), 1)
        self.includes(personal, "create(pending)", "pending = value", "requestID: UUID()")
    def test_sessions(self):
        sessions = view("BusinessSessionsView")
        self.includes(sessions, "absolute_7_days", "current.count == 1", "next.currentSessionID", "currentSession?.isPrimary == true", "otherSessions.contains(session)")
        self.assertNotIn("6 мес.", sessions)
        self.assertNotIn("?? 180", sessions)
    def test_employee_retry(self):
        employees = view("EmployeesView")
        self.includes(employees, "creating && createdID == nil", "unknownResult = inserting", "!member.isOwner", "account == auth.user?.login", "ticket == generation")
        self.assertNotIn("checkmark.seal", employees)
    def test_finance_currency(self):
        self.includes(finance, 'currencies != ["USD"]', "detail.pricingOverride?.currency", "detail.pricingOverride?.bookingID == id", "refunds.first", "refunded == nil", "Set(refunds)")
        self.assertNotIn("refundedCents ?? 0", finance)
    def test_training_boundary(self):
        demo = view("OperatorPresentation").split("struct OperatorWalkthroughState")[1]
        self.includes(demo, "manager = DemoInvitation()", "closing = DemoClosing()", "scenario.party = 7", "case .duplicate", "case .refund")
        for item in ("KeplerOrganizations", "PaymentService", "URLRequest", "APIClient", "UserDefaults"):
            self.assertNotIn(item, demo)
