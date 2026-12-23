from pathlib import Path
import unittest
import json

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class PersonalAuthStageThree(unittest.TestCase):
    def test_personal_auth_precedes_business(self):
        source = read("Sources/App/AgencyIdentityStore.swift")
        entry = source.split("private func establish(", 1)[1].split("func authorizeCompany(", 1)[0]
        self.assertIn("personalSession = account", entry)
        self.assertNotIn("transport.send(.access", entry)
        self.assertNotIn("KeplerOrganizations(", entry)
        stepup = source.split("func authorizeCompany(", 1)[1].split("func clearCompanyError", 1)[0]
        self.assertIn("guard companyAccessAvailable", stepup)
        self.assertIn("let account = personalSession", stepup)
        self.assertIn("uid: reply.account.uid", stepup)
        self.assertNotIn("transport.logout", stepup)
        self.assertNotIn("personalSession = nil", stepup)

    def test_role_selection_and_brand(self):
        view = read("Sources/Views/AgencyEntryView.swift")
        self.assertIn("else if let account = identity.personalSession", view)
        self.assertIn('openCompanyIfNeeded()', view)
        self.assertIn('selectCompany(.existing)', view)
        directory = read("Sources/Views/PersonalOrganizationsView.swift")
        self.assertIn('organizations.isEmpty && pending == nil', directory)
        self.assertIn('Button("Принять приглашение")', directory)
        self.assertIn("initialAction: companyChoice", view)
        self.assertNotIn("BusinessBrandLogo(", view)
        self.assertIn("BusinessOrbit(diameter: 184.8", view)
        self.assertNotIn("Подключение готовится", view)
        self.assertNotIn("helloiumrah@", view)
        self.assertNotIn("глобального администратора", view)

    def test_company_capabilities_still_fail_closed(self):
        config = json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(config["agency_access_enabled"])
        self.assertFalse(any(v for k, v in config.items() if k.startswith("agency_") and k.endswith("_enabled") and k != "agency_access_enabled"))
        view = read("Sources/Views/AgencyEntryView.swift")
        self.assertIn("identity.authorizeCompany()", view)
        self.assertIn("Ваш личный аккаунт остаётся активным", read("Sources/App/AgencyIdentityStore.swift"))
        self.assertIn("AuthStore(staffEnabled: false)", read("Sources/App/IumrahBusinessApp.swift"))
        self.assertIn("guard AgencyIdentityPolicy.isEnabled", read("Sources/Networking/KeplerOrganizations.swift"))

if __name__ == "__main__": unittest.main()
