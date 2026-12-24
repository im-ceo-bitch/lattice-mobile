from pathlib import Path
import json
import unittest

ROOT=Path(__file__).resolve().parents[2]
def read(p): return (ROOT/p).read_text()

class CompanyOnboardingStageFour(unittest.TestCase):
    def test_only_company_entry_capability_opens(self):
        conf=json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(conf["agency_access_enabled"])
        self.assertFalse(any(v for k,v in conf.items() if k.startswith("agency_") and k!="agency_access_enabled"))
        self.assertIn("AuthStore(staffEnabled: false)",read("Sources/App/IumrahBusinessApp.swift"))

    def test_company_entry_never_asks_for_second_password(self):
        view=read("Sources/Views/AgencyEntryView.swift")
        entry=view.split("private func companyEntry(",1)[1].split("private var credentialsCard",1)[0]
        self.assertNotIn("SecureField",entry)
        self.assertIn("identity.authorizeCompany()",entry)
        store=read("Sources/App/AgencyIdentityStore.swift")
        scope=store.split("func authorizeCompany()",1)[1].split("func clearCompanyError()",1)[0]
        self.assertIn("payload: [String: String]()",scope)
        self.assertIn("uid: reply.account.uid",scope)
        self.assertNotIn("password:",scope)

    def test_roles_and_verification_independent(self):
        api=read("Sources/Networking/KeplerOrganizations.swift")
        view=read("Sources/Views/PersonalOrganizationsView.swift")
        for state in ("unverified","under_review","verified","rejected"):
            self.assertIn(state,api)
        self.assertIn("org.verification == .verified",view)
        self.assertIn("iumrah Verified",view)
        self.assertIn("confirmed.first(where: { $0.id == createdID && (value.creatorRole == .manager ? $0.isPendingOwner : $0.role == .owner) })",view)
        self.assertIn("try await client.accept(value)",view)
        self.assertIn("$0.id == joinedID && $0.id == preview.org",view)
        self.assertIn("try await open(joined)",view)
        self.assertNotIn("Закрыто до проверки Kepler",view)
