"""Wiring that must remain true alongside the hosted Swift lifecycle tests."""
from pathlib import Path
import unittest

SOURCES = Path(__file__).resolve().parents[2] / "Sources"


class MasterAccess(unittest.TestCase):
    def test_session_and_company_rejection_are_distinct(self):
        api = (SOURCES / "Networking/KeplerOrganizations.swift").read_text()
        self.assertIn("if status == 401 || status == 423", api)
        self.assertIn("await onAccessRejected(sessionID, status)", api)
        self.assertIn("else if status == 403", api)
        self.assertIn("await transport.reads.invalidateOrganization(path[1])", api)
        store = (SOURCES / "App/AgencyIdentityStore.swift").read_text()
        self.assertIn("guard session?.client.sessionID == sessionID else", store)
        self.assertIn("self?.handleAccessRejection(sessionID: id, status: status)", store)
        view = (SOURCES / "Views/BusinessSessionsView.swift").read_text()
        self.assertIn("loadedSessions.scope == scope", view)
        self.assertIn("guard !loading, workingSessionID == nil", view)

    def test_cached_reads_have_a_final_scope_check(self):
        api = (SOURCES / "Networking/KeplerOrganizations.swift").read_text()
        tokens = ["reads.checkpoint(for: path)", "reads.read(path, policy: policy)",
                  "let refreshed = try await identity()", "reads.validate(checkpoint, for: path)",
                  "return try decode(data)"]
        positions = [api.index(token) for token in tokens]
        self.assertEqual(sorted(positions), positions)

    def test_connect_foreground_is_read_only_after_delivery_started(self):
        connect = (SOURCES / "Views/ActiveSaleConnectView.swift").read_text()
        self.assertIn("automatic: !beganDelivery", connect)
        self.assertLess(connect.index("beganDelivery = true"), connect.index("client.finishSaleConnect"))
        self.assertIn("if automatic { try await sendPending(for: id) }", connect)
        self.assertIn("if !automatic && !force", connect)
        self.assertIn("latest.inviteID == invite", connect)
        self.assertIn("if payment != latest", connect)
        self.assertIn("if snapshot != value", connect)
        self.assertIn("cadence.fail(accessLost: false)", connect)

    def test_pdf_export_keeps_document_version_and_scope(self):
        view = (SOURCES / "Views/ActiveSalePDFViewer.swift").read_text()
        self.assertIn("if versions.isEmpty", view)
        self.assertIn("loadedVersion != version || data == nil", view)
        export = view.split('.confirmationDialog(', 1)[1].split('.fileExporter(', 1)[0]
        self.assertLess(export.index("let requested = version"), export.index("await client.activeSaleStatus"))
        self.assertLess(export.index("await client.activeSaleStatus"), export.index("token == epoch, requested == version"))
        self.assertLess(export.index("loadedVersion == requested, let data"), export.index("file = ActiveSalePDFFile"))
        self.assertIn(".onDisappear { clearDocument() }", view)
