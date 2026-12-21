"""Source contracts for the technical foundation. Native behavior is tested separately."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def read(path):
    return (ROOT / path).read_text()

class TechnicalFoundation01(unittest.TestCase):
    def test_single_production_policy_and_resource(self):
        shared = read("Shared/KeplerEndpointPolicy.swift")
        config = json.loads(read("Resources/EndpointConfig.json"))
        self.assertEqual(config["environment"], "production")
        self.assertEqual(config["platform_api_url"], config["backend_api_url"])
        self.assertIn('URL(string: "' + config["backend_api_url"] + '")', shared)
        self.assertIn('Bundle.main.url(forResource: "EndpointConfig", withExtension: "json")', shared)
        for part in ('Sources/Core/AppConfig.swift', 'ClientConfigurator/Sources/Core/AppConfig.swift'):
            text = read(part)
            self.assertIn('KeplerEndpointPolicy.bundled', text)
            self.assertNotIn('.workers.dev', text)
        project = read("project.yml")
        self.assertGreaterEqual(project.count("- path: Shared/KeplerEndpointPolicy.swift"), 2)
        self.assertIn("- path: Resources/EndpointConfig.json", project)

    def test_origin_fails_closed_before_network(self):
        source = read("Sources/Networking/APIClient.swift")
        method = source.split("func perform(_ original: URLRequest)")[1].split("func perform(from")[0]
        self.assertIn("guard AppConfig.isAPIConfigured", method)
        self.assertIn("guard let originalURL = original.url, let url = AppConfig.routedAPIURL(originalURL)", method)
        self.assertLess(method.index("AppConfig.routedAPIURL(originalURL)"), method.index("session.data(for: request)"))
        self.assertNotIn("if let originalURL", method)
        self.assertIn('AppConfig.routedAPIURL(target) == target', source)
        policy = read("Shared/KeplerEndpointPolicy.swift")
        for token in ('isConfigured', 'parts.user == nil, parts.password == nil', 'pathIsSafe', 'hasAPINamespace', 'isDeclaredProductionOrigin'):
            self.assertIn(token, policy)

    def test_public_transport_is_isolated_and_read_only(self):
        public = read("Sources/Networking/BusinessPublicTransport.swift")
        for token in ("URLSessionConfiguration.ephemeral", "configuration.httpCookieStorage = nil",
                      "configuration.httpShouldSetCookies = false", "configuration.urlCredentialStorage = nil",
                      '["GET", "HEAD"]', "request.httpShouldHandleCookies = false", "allowsRedirect"):
            self.assertIn(token, public)
        self.assertNotIn("BusinessSessionVault", public)
        self.assertNotIn("source.allHTTPHeaderFields", public)
        api = read("Sources/Networking/APIClient.swift")
        self.assertIn("BusinessPublicTransport.shared.data(for: sourceRequest)", api)
        for path in ("Views/FlightHubMonitorView.swift", "Views/FlightHubPriceHistoryView.swift",
                     "Views/OperatorDiagnostics.swift", "Hotels/HotelImportCoordinator.swift"):
            source = read("Sources/" + path)
            self.assertIn("BusinessPublicTransport.shared.data(for:", source, path)
            self.assertNotIn("URLSession.shared.data(for:", source, path)

    def test_session_epoch_and_logout_gate(self):
        source = read("Sources/Networking/APIClient.swift")
        function = source.split("func perform(_ original: URLRequest)")[1].split("func perform(from")[0]
        self.assertIn("guard !closingSession || revoking", function)
        self.assertIn('url.path == "/api/admin/hotels/security/sessions/current"', function)
        self.assertIn('url.path == "/api/auth/staff/logout"', function)
        self.assertIn("let epoch = requestEpoch", function)
        self.assertIn("guard epoch == requestEpoch", function.split("try await session.data(for: request)")[1])
        self.assertIn("sentToken != BusinessSessionVault.sessionToken", function)
        logout = source.split("func logout() async")[1].split("func clearLocalBusinessSession")[0]
        self.assertIn("closingSession = true", logout)
        self.assertIn("defer { closingSession = false }", logout)
        self.assertGreaterEqual(logout.count("requestEpoch = UUID()"), 2)
        media = source.split("func privateMedia(path:")[1].split("func deleteBooking")[0]
        upload = source.split("func uploadHotelImage(")[1].split("func clientNotificationAudience")[0]
        for part in (media, upload):
            self.assertIn("epoch == requestEpoch, token == BusinessSessionVault.sessionToken", part)

    def test_scene_privacy_only_in_own_window(self):
        source = read("Sources/App/BusinessScenePrivacyShield.swift")
        for token in ("UIScene.willDeactivateNotification", "UIScene.didActivateNotification",
                      "UIScene.didEnterBackgroundNotification", "owningWindow?.windowScene",
                      "window.addSubview(shield)", "shield.removeFromSuperview()", ".systemBackground"):
            self.assertIn(token, source)
        self.assertNotIn("UIApplication.shared.windows", source)
        self.assertIn("BusinessScenePrivacyShield()", read("Sources/App/IumrahBusinessApp.swift"))
        root = read("Sources/Views/RootView.swift")
        self.assertIn("APIClient.shared.discardPerformanceCaches()", root)
        self.assertIn("BusinessAppUnlockView()", root)

    def test_biometric_completion_checks_security_revision(self):
        lock = read("Sources/Core/BusinessAppLock.swift")
        unlock = lock.split("func unlockWithBiometrics()")[1].split("func automaticallyUnlockWithBiometrics()")[0]
        self.assertIn("revision == securityRevision", unlock)
        self.assertIn("cycle == lockCycle", unlock)
        self.assertIn("hasPIN, isLocked", unlock)
        for function in ("clearPIN", "didPasswordLogin", "didSignOut"):
            self.assertIn("securityRevision = UUID()", lock.split("func " + function)[1].split("\n    }")[0])

    def test_push_intent_cannot_apply_previous_session_result(self):
        notification = read("Sources/Core/BusinessNotifications.swift")
        self.assertIn("registration.intent == intent", notification)
        self.assertIn("await previous?.value", notification)
        self.assertGreaterEqual(notification.count("currentRegistrationIntent() == intent"), 3)
        self.assertIn("expectedSessionToken: intent.session", notification)
        api = read("Sources/Networking/APIClient.swift")
        self.assertIn("expectedSessionToken != session", api)

    def test_native_tests_and_ci_candidate_are_wired(self):
        project = read("project.yml")
        self.assertIn("- BusinessTechnicalFoundationTests", project)
        self.assertIn("BusinessTechnicalFoundationTests:\n    type: bundle.unit-test", project)
        self.assertIn("- path: Tests/TechnicalFoundationNative", project)
        suite = read("Tests/TechnicalFoundationNative/BusinessTechnicalFoundationTests.swift")
        self.assertIn("testPublicTransportStripsAllCredentials", suite)
        script = read("scripts/verify_business_foundation.sh")
        self.assertIn("--require-swift", script)
        self.assertIn("EndpointPolicyChecks.swift", script)
        proposal = read("Docs/TechnicalFoundation/ios-root-testflight.yml.proposed")
        self.assertIn("bash scripts/verify_business_foundation.sh --require-swift", proposal)
        self.assertIn("validate_catalyst:", proposal)
        self.assertIn("generic/platform=macOS,variant=Mac Catalyst", proposal)

    def test_no_deployable_server_sources_in_client(self):
        forbidden = {".rs", ".ts", ".js", ".sql", ".go", ".wasm"}
        bad = []
        for dirname in ("Sources", "ClientConfigurator/Sources", "Shared"):
            for path in (ROOT / dirname).rglob("*"):
                if path.is_file() and (path.suffix.lower() in forbidden or path.name in ("Cargo.toml", "wrangler.toml", "wrangler.jsonc")):
                    bad.append(path.relative_to(ROOT).as_posix())
        self.assertEqual(bad, [])
        for name in ("Backend", "INSTALL_UNIFIED_BACKEND"):
            self.assertFalse((ROOT / name).exists())

if __name__ == "__main__":
    unittest.main()
