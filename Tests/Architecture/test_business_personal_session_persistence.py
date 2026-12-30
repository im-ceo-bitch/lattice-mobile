from pathlib import Path
import unittest

ROOT=Path(__file__).resolve().parents[2]
def read(path): return (ROOT/path).read_text()

class PersonalSessionPersistence(unittest.TestCase):
    def test_device_only_keychain_and_install_marker(self):
        vault=read("Sources/Core/AgencyPersonalSessionVault.swift")
        for term in ["com.iumrah.root.agency-personal-session", "kSecAttrAccessibleWhenUnlockedThisDeviceOnly",
                     "isExcludedFromBackup = true", "try deleteItem()", ".completeFileProtection",
                     "if !FileManager.default.fileExists(atPath: file.path)"]:
            self.assertIn(term,vault)
        self.assertNotIn("UserDefaults",vault)
        self.assertNotIn("password",vault.split("struct AgencyStoredSession")[1].split("}")[0])
        self.assertNotIn("deviceSecret",vault)

    def test_server_before_restore_and_no_staff_tokens(self):
        store=read("Sources/App/AgencyIdentityStore.swift")
        restore=store.split("func restore()")[1].split("func personalSessions()")[0]
        self.assertLess(restore.index("transport.send(.currentSession"),restore.index("activate(reply.account"))
        self.assertIn("min(stored.expiry, expiry)",restore)
        self.assertIn("catch AgencyIdentityTransport.Failure.login",restore)
        self.assertIn("restoreState = .retry",restore)
        self.assertNotIn("APIClient.shared",store)

    def test_persistent_root_and_reused_sessions_ui(self):
        entry=read("Sources/Views/AgencyEntryView.swift")
        self.assertIn("AgencyIdentityStore(persistSession: rootPresentation)",entry)
        self.assertIn("if !rootPresentation { identity.close() }",entry)
        self.assertIn("BusinessSessionsView(personal: identity)",entry)
        self.assertIn("identity.recheckPersonalSession()",entry)
        page=read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn('personalIdentity: identity',entry)
        self.assertIn('case .security where standalone:',page)
        self.assertIn('personalIdentity.session?.client.sessionID == client.sessionID',page)
        self.assertIn('BusinessSessionsView(personal: personalIdentity, accountHeader: accountLabel)',page)
        self.assertNotIn('workspaceLink("Устройства и сеансы"',page)
        self.assertNotIn("onOpenSessions",page)
        sessions=read("Sources/Views/BusinessSessionsView.swift")
        for term in ["personal.personalSessions()", "personal.revokePersonalSession", "personal.revokeOtherPersonalSessions",
                     "personal == nil && currentSession?.isPrimary", "if let personal { personal.close() }"]:
            self.assertIn(term,sessions)

if __name__ == "__main__": unittest.main()
