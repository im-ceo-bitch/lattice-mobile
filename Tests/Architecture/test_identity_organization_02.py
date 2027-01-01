"""Offline source/wire regressions. No production requests or Apple builds."""
from pathlib import Path
import json
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path):
    return (ROOT / path).read_text()

class AgencyIdentityOrganization(unittest.TestCase):
    def test_company_candidate_enabled_but_personal_auth_is_independent(self):
        self.assertIs(json.loads(read("Resources/EndpointConfig.json"))["agency_access_enabled"], True)
        policy = read("Sources/Core/AgencyIdentityPolicy.swift")
        self.assertIn("JSONDecoder().decode(Release.self", policy)
        self.assertIn("trustedEndpoint", policy)
        entry = read("Sources/Views/AgencyEntryView.swift")
        self.assertIn("if AgencyIdentityPolicy.isPersonalIdentityEnabled", entry)
        self.assertIn("guard canSubmit, AgencyIdentityPolicy.isPersonalIdentityEnabled", entry)
        identity = read("Sources/Networking/AgencyIdentityTransport.swift")
        self.assertIn("guard enabled, policy.isConfigured", identity)
        self.assertIn("personal: AgencyIdentityPolicy.isPersonalIdentityEnabled", identity)
        self.assertIn("company: AgencyIdentityPolicy.isEnabled", identity)
        self.assertIn("personal && (route != .access || company)", identity)
        self.assertIn("guard AgencyIdentityPolicy.isEnabled", read("Sources/Networking/KeplerOrganizations.swift"))

    def test_exact_identity_routes(self):
        evidence = json.loads(read("Docs/IdentityOrganization/backend-contract.json"))
        transport = read("Sources/Networking/AgencyIdentityTransport.swift")
        for route in evidence["identity_routes"]:
            self.assertIn('"' + route + '"', transport)
        self.assertIn("let identifier, password: String; let device: Device", transport)
        self.assertIn("let challengeID, code, firstName, lastName, password: String", transport)
        self.assertIn("let installationID, secret, name, model, platform, osVersion, appVersion, locale: String", transport)
        self.assertIn("let iumrahID, displayName, email: String", transport)
        self.assertIn("let uid: String; let until_s: Int", transport)
        self.assertFalse(evidence["production_accepted"])
        self.assertEqual(evidence["required_local_flags"]["KEPLER_BUSINESS_FIXTURE_MODE"], "local-fixtures-v1")

    def test_transport_credentials_boundary(self):
        transport = read("Sources/Networking/AgencyIdentityTransport.swift")
        for term in ['[.access, .logout, .currentSession, .sessions, .revokeSession, .revokeOthers].contains(route)', 'needsCredentials == (credentials != nil)',
                     'policy.isTrustedOrigin(url)', 'request.httpShouldHandleCookies = false',
                     'config.httpCookieStorage = nil', 'config.httpShouldSetCookies = false',
                     'config.urlCredentialStorage = nil', 'completionHandler(nil)', 'http.url == request.url']:
            self.assertIn(term, transport)
        for term in ['BusinessSessionVault.', 'APIClient.shared', 'UserDefaults.', 'print(', 'URLSession.shared']:
            self.assertNotIn(term, transport)
        self.assertIn('"PRIMARY_REQUIRED"', transport)
        self.assertIn('case 429: throw Failure.limited', transport)
        self.assertEqual(transport.count('session.bytes(for:'), 1)
        self.assertEqual(transport.count('BusinessBoundedResponse.read(session:'), 1)
        self.assertNotIn('session.data(for:', transport)

    def test_established_uid_is_server_minted(self):
        store = read("Sources/App/AgencyIdentityStore.swift")
        self.assertIn('payload: [String: String](), credentials: credentials', store)
        self.assertIn('uid: reply.account.uid', store)
        self.assertIn('workspaceLogin: account.iumrahID', store)
        self.assertIn('AgencyIdentityPolicy.companySessionExpiry', store)
        self.assertNotIn('uid: result.account.iumrahID', store)
        for term in ['AuthStore()', 'SessionUser(', 'APIClient.shared', 'BusinessSessionVault.', 'UserDefaults.']:
            self.assertNotIn(term, store)

    def test_lease_closes_and_stale_responses_rejected(self):
        store = read("Sources/App/AgencyIdentityStore.swift")
        for term in ['expiry > Date()', 'defer { credential = nil }', 'previous?.lease.close()',
                     'job?.cancel()', 'generation == key', 'Task.checkCancellation()', 'Task.detached',
                     'await transport.logout(credentials)']:
            self.assertIn(term, store)
        org = read("Sources/Networking/KeplerOrganizations.swift")
        self.assertIn('let refreshed = try await identity()', org)
        self.assertIn('refreshed == account', org)
        self.assertIn('origin == KeplerEndpointPolicy.productionOrigin', org)
        self.assertIn("Task.checkCancellation()", org.split("let refreshed = try await identity()")[1])

    def test_keychain_only_installation_not_bearer(self):
        vault = read("Sources/Core/AgencyInstallationVault.swift")
        for term in ['com.iumrah.root.agency-installation', 'kSecAttrAccessibleWhenUnlockedThisDeviceOnly',
                     'SecRandomCopyBytes', 'status == errSecItemNotFound', 'SecItemAdd']:
            self.assertIn(term, vault)
        for term in ['session.token', 'bearer', 'BusinessSessionVault.', 'UserDefaults.']:
            self.assertNotIn(term, vault)

    def test_staff_root_and_personal_scope_are_separate(self):
        entry = read("Sources/Views/AgencyEntryView.swift")
        for term in ['.environment(\\.personalBusinessClient, session.client)', '.id(session.client.sessionID)',
                     'identity.close(', 'next == .background', 'next != .signedOut', 'onDisappear', 'initialExpiry: session.expiry']:
            self.assertIn(term, entry)
        for term in ['BusinessTabView(', 'OperatorSessionRoot(', 'auth.login(', 'APIClient.shared']:
            self.assertNotIn(term, entry)
        public_root = read("Sources/Views/RootView.swift").split("private struct LegacyStaffRootView")[0]
        self.assertIn("AgencyEntryView(rootPresentation: true, onLaunchResolved:", public_root)
        for term in ["OperatorSessionRoot(", "LoginView()", "auth.state", "APIClient.shared"]:
            self.assertNotIn(term, public_root)
        app = read("Sources/App/IumrahBusinessApp.swift")
        self.assertIn("AuthStore(staffEnabled: false)", app)
        self.assertNotIn("BusinessNotifications.prepare()", app)
        self.assertNotIn("BusinessAppDelegate.self", app)
        auth = read("Sources/App/AuthStore.swift")
        self.assertIn("guard staffEnabled, state != .signedIn", auth)
        self.assertIn('PersonalOrganizationsView(client: session.client', entry)
        root = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn('standalone || (!lock.isLocked', root)
        self.assertIn('.onChange(of: sessionValid)', root)
        self.assertIn('if !rootPresentation { identity.close(notice:', entry)
        self.assertIn('confirmed.first(where: { $0.id == createdID && (value.creatorRole == .manager ? $0.isPendingOwner : $0.role == .owner) })', root)
        self.assertIn('!standalone, auth.user?.role.lowercased() == "superadmin"', root)
        self.assertIn('current?.sessionID == client.sessionID', root)
        self.assertIn('initialBootstrapped = true', root)

    def test_creation_retries_only_with_same_id(self):
        root = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn('requestID: UUID()', root)
        self.assertIn('pending = value', root)
        self.assertIn('create(pending)', root)
        self.assertIn('pending = nil', root)
        self.assertIn('Идентификатор компании', root)
        self.assertIn('публичный сайт подключается отдельным релизом', root)

    def test_owner_versioned_draft_and_no_silent_replay(self):
        editor = read("Sources/Views/AgencyCompanyDraftEditor.swift")
        for term in ['org.role == .owner', 'let expected = version', 'client.transfer(candidate, to: org, version: expected)',
                     'client.draft(org, policy: .reload)', 'conflict = true', '!conflict', 'server == ours', 'onSaved()', 'ticket == key']:
            self.assertIn(term, editor)
        for term in ['UserDefaults', 'OperatorSetupStore(', 'APIClient.shared', 'logo =']:
            self.assertNotIn(term, editor)
        api = read("Sources/Networking/KeplerOrganizations.swift")
        self.assertIn('owned(org, "draft")', api)
        self.assertIn('Save(version: version, draft: Transfer(profile))', api)
        self.assertIn('item.version > after', api)

    def test_invitation_and_legal_state(self):
        view = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn('Код действует 24 часа', view)
        self.assertIn('StaffInvitationSheet(invitation: issued)', view)
        self.assertIn('StaffInvitationActions(invitation: issued)', view)
        sheet = read("Sources/Views/StaffInvitationSheet.swift")
        self.assertIn('UIActivityViewController(activityItems: items', sheet)
        self.assertIn('.expirationDate:', sheet)
        self.assertIn('org.mayEdit(member, as: client.uid)', view)
        self.assertIn('guard member.role != .owner', read("Sources/Networking/KeplerOrganizations.swift"))
        self.assertIn('member.member != nil', view)
        self.assertIn('case .conflict:', view)
        self.assertIn('org.verification == .verified', view)
        self.assertNotIn('Link(destination:', view)

    def test_system_design_and_native_checks(self):
        for path in ["AgencyEntryView", "AgencyCompanyDraftEditor", "PersonalOrganizationsView"]:
            source = read("Sources/Views/" + path + ".swift")
            self.assertIn("BusinessDesign", source)
            self.assertIn("BusinessActionStyle", source)
            self.assertIn("businessInputSurface()", source)
            self.assertIn("businessCard()", source)
            self.assertNotIn("Color(hex:", source)
        project = read("project.yml")
        self.assertIn("- path: Sources/Core/AgencyIdentityPolicy.swift", project)
        self.assertIn("- path: Sources/Networking/AgencyIdentityTransport.swift", project)
        self.assertIn("AgencyIdentityChecks.swift", read("scripts/verify_business_foundation.sh"))
        delta = json.loads(read("Docs/IdentityOrganization/design-delta-02.json"))
        self.assertEqual(set(delta["allowed_changes"]), {"Sources/Views/LoginView.swift"})

if __name__ == "__main__":
    unittest.main()
