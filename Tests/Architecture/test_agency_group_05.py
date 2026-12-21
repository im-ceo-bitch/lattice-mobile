"""Offline source checks for the fixture-only group UI. Not runtime QA."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class Group05(unittest.TestCase):
    def setUp(self):
        self.c = read("Sources/Models/AgencyGroupContract.swift")
        self.a = read("Sources/Networking/KeplerOrganizations.swift")
        self.s = read("Sources/App/AgencyGroupStore.swift")
        self.v = read("Sources/Views/AgencyGroupWorkspaceView.swift")
        self.i = read("Sources/Models/AgencyDocumentImport.swift")

    def test_release_closed(self):
        cfg = json.loads(read("Resources/EndpointConfig.json"))
        self.assertTrue(all(not cfg[k] for k in ["agency_access_enabled", "agency_sales_enabled", "agency_group_enabled"]))
        self.assertIn("salesEnabled: agencySalesEnabled", self.a)
        self.assertIn("guard salesEnabled, let config", self.c)

    def test_routes_and_scope(self):
        for text in ['["roster", id]', '["tasks"]', '["documents", person]', '["files", document.id]',
                     'state.organizationID == org.id', 'state.document(document.id) == document',
                     '$0.group == id && $0.people.contains(person)']:
            self.assertIn(text, self.a)
        for text in ['organizationID: organizationID', 'ids.contains($0.booking)', 'd.client == selectedClient',
                     'tasks.data.filter { $0.group == groupID }', 'expected == Set(roster.data.map',
                     'documents.revision == sales.revision', 'roster.revision == sales.revision']:
            self.assertIn(text, self.c)
        self.assertNotIn('"/publish"', self.a)

    def test_freshness_and_roles(self):
        self.assertIn("newest - oldest <= 10", self.c)
        self.assertIn("Sales.manager(role)", self.c)
        self.assertIn("Sales.canWrite(role: role, legal: legal)", self.c)
        self.assertIn("book.documentsReady", self.c)
        self.assertIn("now >= book.snapshot.start", self.c)
        self.assertIn("state.revision == revision", self.s)
        self.assertIn("highestRevision", self.s)
        self.assertIn("preview?.revision == revision", self.s)

    def test_exact_retry_and_readback(self):
        for text in ['body: original.body', 'revision: original.revision', 'requestID: original.requestID',
                     'attempt?.receipt = receipt', 'pending.command.observed', 'actual == original',
                     'guard mayReplay', 'IDEMPOTENCY_CONFLICT']:
            self.assertIn(text, self.s)
        self.assertIn("receipt.revision == revision + 1", self.c)
        self.assertIn("command.encode(revision: revision, requestID: requestID)) == body", self.a)

    def test_preflight_bounds_and_manual_assignment(self):
        for text in ['maxBatch = 50', 'maxFile = 192 * 1024', '270_000', 'mimeOf(bytes)', 'base64(bytes) == content']:
            self.assertIn(text, self.c)
        for text in ['startAccessingSecurityScopedResource()', 'stopAccessingSecurityScopedResource()',
                     'read(upToCount: Ops.maxFile + 1)', 'isSymbolicLink', 'SHA256.hash', 'seen.insert(hash)',
                     'pdf.isEncrypted', 'w * h <= 20_000_000']:
            self.assertIn(text, self.i)
        for text in ['Я сверил файл, участника и точную бронь', 'candidate: item.id',
                     'allLocalPages', 'allRemotePages', 'Я просмотрел весь файл']:
            self.assertIn(text, self.v)
        for text in ['item.bytes == bytes', 'uploadedHashes.contains', 'candidates.removeAll']:
            self.assertIn(text, self.s)

    def test_no_persistence_and_lifecycle(self):
        self.assertIn("expiresAt > Date()", self.s)
        self.assertIn("api.sessionID == sessionID", self.s)
        self.assertIn("key == generation", self.s)
        self.assertIn("preview = nil; attempt = nil; candidates = []; uploadedHashes = []", self.s)
        self.assertIn(".privacySensitive()", self.v)
        self.assertIn(".onDisappear { store.close() }", self.v)
        self.assertIn("phase == .active && store.current", self.v)
        for source in [self.c, self.s, self.v, self.i]:
            for token in ['UserDefaults', 'SwiftData', 'URLSession.shared', 'write(to:', 'UIActivityViewController', 'WKWebView']:
                self.assertNotIn(token, source)

    def test_brand_internal_navigation_and_honest_limits(self):
        for text in ['BusinessHeaderPills', 'BusinessDesign.TypeStyle.hero', 'BusinessActionStyle',
                     'BusinessOperatorRow', 'businessNavigationSurface()', 'businessCard()', 'businessInputSurface()']:
            self.assertIn(text, self.v)
        self.assertNotIn("TabView(", self.v)
        self.assertIn("Одобрение не означает доставку", self.v)
        self.assertIn("Рабочее пространство группы", read("Sources/Views/AgencySalesView.swift"))
        self.assertIn("Tests/AgencyGroup/AgencyGroupChecks.swift", read("scripts/verify_business_foundation.sh"))

if __name__ == "__main__": unittest.main()
