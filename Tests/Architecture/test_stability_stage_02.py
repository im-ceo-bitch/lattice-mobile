"""Source-level regressions for the separate native QA and auth boundaries."""
from pathlib import Path
import json
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class StabilityStageTwo(unittest.TestCase):
    def test_verified_identity_and_monotonic_lease(self):
        store = read("Sources/App/AgencyIdentityStore.swift")
        for item in ("AgencyIdentityPolicy.matchesEmail", "AgencyIdentityPolicy.validIdentityID(reply.account.uid)",
                     "ContinuousClock.now < monotonicDeadline", "session.lease.isCurrent(now: now)",
                     "expectedEmail: email", "try self.deviceProvider()"):
            self.assertIn(item, store)
        self.assertIn("defer { credential = nil }", store)
        self.assertIn("Task.detached", store)

    def test_test_injection_is_debug_only(self):
        store = read("Sources/App/AgencyIdentityStore.swift")
        injection = store.split("#if DEBUG", 1)[1].split("#endif", 1)[0]
        self.assertIn("init(testTransport:", injection)
        self.assertNotIn("enabled = true", store.replace(injection, ""))
        self.assertNotIn("ProcessInfo.processInfo.environment", store)
        self.assertIn("enabled = AgencyIdentityPolicy.isPersonalIdentityEnabled", store)
        self.assertIn("companyAccessAvailable = AgencyIdentityPolicy.isEnabled", store)

    def test_durable_idempotency_is_account_scoped(self):
        journal = read("Sources/Core/AgencyCreationJournal.swift")
        for item in ("SHA256.hash", "kSecAttrAccessibleWhenUnlockedThisDeviceOnly", "kSecAttrSynchronizable",
                     "guard existing == value", "SecItemAdd", "SecItemDelete"):
            self.assertIn(item, journal)
        self.assertNotIn("UserDefaults", journal)
        self.assertNotIn("credentials:", journal)
        view = read("Sources/Views/PersonalOrganizationsView.swift")
        create = view.split("private func create(",1)[1].split("private func discard(",1)[0]
        self.assertLess(create.index("AgencyCreationJournal.save"), create.index("client.create(value)"))
        self.assertLess(create.index("confirmed.first"), create.index("AgencyCreationJournal.resolve"))
        self.assertLess(create.index("AgencyCreationJournal.resolve"), create.index("createdOrg = org"))
        self.assertLess(create.index("AgencyCreationJournal.resolve"), create.index("try await open(org)"))
        success = view.split("private func creationSuccess(",1)[1].split("private var joinCompany",1)[0]
        self.assertIn('action("Открыть рабочее пространство")', success)
        self.assertIn("try await open(org)", success)
        self.assertIn("pending = try AgencyCreationJournal.load(uid: client.uid)", view)
        self.assertNotIn("case .conflict: pending = nil", view)

    def test_native_qa_is_separate_from_release_scheme(self):
        spec = read("project.yml")
        self.assertIn("BusinessStabilityQA:", spec)
        self.assertIn("BusinessStabilityLaunchQA:", spec)
        self.assertIn("type: bundle.ui-testing", spec)
        script = read("scripts/verify_business_stability_apple.sh")
        self.assertIn("-scheme BusinessStabilityLaunchQA -configuration Release", script)
        self.assertIn("-resultBundlePath", script)
        self.assertIn("CODE_SIGNING_ALLOWED=NO", script)
        self.assertNotIn("archive ", script)
        smoke = read("Tests/StabilityUI/BusinessLaunchUITests.swift")
        self.assertIn("0..<20", smoke)
        self.assertIn("app.terminate()", smoke)
        self.assertIn("XCUIDevice.shared.press(.home)", smoke)
        self.assertIn("app.activate()", smoke)

    def test_production_not_bypassed(self):
        config = json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(config["agency_access_enabled"])
        self.assertFalse(any(v for k, v in config.items() if k.startswith("agency_") and k.endswith("_enabled") and k != "agency_access_enabled"))
        self.assertFalse(json.loads(read("Docs/IdentityOrganization/backend-contract.json"))["production_accepted"])
        self.assertNotIn("AuthStore(staffEnabled: true)", read("Sources/App/IumrahBusinessApp.swift"))

if __name__ == "__main__": unittest.main()
