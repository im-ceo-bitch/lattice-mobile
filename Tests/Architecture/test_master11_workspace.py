"""Verify root, UIKit and lease wiring around the runtime Master11WorkspaceTests."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / "Sources"
STORE = (ROOT / "App/AgencyIdentityStore.swift").read_text()
SHIELD = (ROOT / "App/BusinessScenePrivacyShield.swift").read_text()
PAGE = (ROOT / "Views/PersonalOrganizationsView.swift").read_text()


class CompanyMembershipTests(unittest.TestCase):
    def test_lease_not_a_tab_owns_the_timer(self):
        checks = STORE.split("private func scheduleWorkspaceCheck()", 1)[1].split("func handleAccessRejection(", 1)[0]
        self.assertIn("guard key != proofJobID", checks)
        self.assertIn("client.organizations(policy: .accessProof)", checks)
        self.assertIn("self?.closeCompany(notice: reason)", checks)
        self.assertNotIn("self?.close(", checks)
        self.assertIn("onMembershipSelection?(org)", PAGE)
        self.assertIn("onMembershipSelection?(nil)", PAGE)
        end = STORE.split("func closeCompany(", 1)[1].split("error = notice", 1)[0]
        self.assertIn("proofJob?.cancel()", end)
        self.assertLess(end.index("previous?.client.closeTransport()"), end.index("accessProof.clear()"))

    def test_denied_operations_are_signals_not_personal_logout(self):
        api = (ROOT / "Networking/KeplerOrganizations.swift").read_text()
        self.assertIn("AgencyMembershipAlert.post(sessionID: sessionID, organizationID: path[1])", api)
        self.assertIn("identity?.challengeWorkspace(signal)", SHIELD)
        self.assertIn("accessProof.challenge(signal)", STORE)

    def test_background_proof_covers_the_window_including_sheets(self):
        root = (ROOT / "Views/AgencyEntryView.swift").read_text()
        self.assertIn("BusinessScenePrivacyShield(identity: identity)", root)
        self.assertIn("identity?.suspendWorkspaceChecks()", SHIELD)
        self.assertIn("identity?.resumeWorkspaceChecks()", SHIELD)
        self.assertIn("proof === current", SHIELD)
        self.assertIn("shield.accessibilityViewIsModal = true", SHIELD)
        self.assertIn("guard identity?.session != nil", SHIELD)
