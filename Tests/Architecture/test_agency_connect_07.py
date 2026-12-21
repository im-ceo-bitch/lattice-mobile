"""Source-only contract and security fences; no native/server claims."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class Connect07(unittest.TestCase):
    def setUp(self):
        self.c = read("Sources/Models/AgencyConnectContract.swift")
        self.g = read("Sources/Models/AgencyGroupContract.swift")
        self.a = read("Sources/Networking/KeplerOrganizations.swift")
        self.s = read("Sources/App/AgencyGroupStore.swift")
        self.v = read("Sources/Views/AgencyConnectView.swift")

    def test_independent_closed_release(self):
        cfg = json.loads(read("Resources/EndpointConfig.json"))
        for flag in ("agency_access_enabled", "agency_sales_enabled", "agency_group_enabled", "agency_connect_enabled"):
            self.assertFalse(cfg[flag])
        self.assertIn("groupEnabled: agencyGroupEnabled", self.a)
        self.assertIn("!command.isConnect || Self.agencyConnectEnabled", self.a)
        self.assertIn("!command.isConnect || connectEnabled", self.s)

    def test_actual_server_routes_and_receipts(self):
        for token in ['case .invite: return "invite"', 'case .withdraw: return "withdraw"', 'case .readActivity: return "read"',
                      'body["booking"] = member.booking; body["client"] = member.client',
                      'replayed ? token == nil', 'receipt.revision == revision + 1']:
            self.assertIn(token, self.g)
        self.assertIn('groupRead(["notifications"], in: org)', self.a)
        self.assertIn('receipt.valid(for: command, revision: revision)', self.a)
        self.assertIn('attempt?.receipt = receipt', self.s)
        self.assertIn('let receipt = reply.receipt', self.s)
        self.assertNotIn('"participate"],', self.a)
        self.assertNotIn('"announce"],', self.a)
        self.assertNotIn('"publish"],', self.a)

    def test_exact_person_and_revision(self):
        for token in ['snapshot.members.contains(member)', '!member.accepted', 'booking.people.contains(member.client)',
                      'person.kind == .adult', 'booking.until > now', 'after.revision == receipt.revision',
                      'after.organizationID == beforeOrgID', '!receipt.replayed', 'token.utf8.count == 43',
                      'Group.base64(bytes) == token', 'let org, booking, client, token: String']:
            self.assertIn(token, self.c)
        self.assertIn('displayKey == invitationGeneration', self.s)
        self.assertIn('invitation.revision == state.revision', self.s)
        self.assertIn('invitation.shownAtUptime < 30', self.s)
        self.assertIn('announcement = nil; clearInvitation()', self.s)
        self.assertIn('CIFilter.qrCodeGenerator()', self.v)
        self.assertIn('UIScreen.capturedDidChangeNotification', self.v)
        self.assertIn('UIApplication.userDidTakeScreenshotNotification', self.v)
        for token in ['UIPasteboard', 'ShareLink', 'URLSession', 'UserDefaults', 'write(to:']:
            self.assertNotIn(token, self.c + self.v)

    def test_activity_and_read_scope(self):
        for token in ['activity.revision == sales.revision', 'activity.updatedAt == roster.updatedAt',
                      'activity.data.filter { $0.belongs(to: groupID', 's.activity?.contains(event) == true',
                      '$0.id == event.id && $0.read']:
            self.assertIn(token, self.g)
        for token in ['sales.booking(target)?.group == groupID', 'sales.offer(target)?.group == groupID',
                      '$0.id == target && $0.group == groupID', 'default: return false']:
            self.assertIn(token, self.c)
        self.assertIn('Личная отметка прочтения', self.s)

    def test_live_and_announcement_are_not_fake_delivery(self):
        for token in ['Фактические статусы Kepler', '$0.status == .traveling', 'Это состояния броней, не геолокация',
                      'Официальное объявление · черновик', 'не подключена', 'не отправлено',
                      'draft.matches(snapshot)', 'Принятие приглашения не означает оплату']:
            self.assertIn(token, self.v)
        self.assertIn('audience.isSubset(of: Set(roster.map', self.c)
        self.assertIn('acceptedAudienceCount', self.c)
        self.assertIn('draft.matches(state)', self.s)
        self.assertNotIn('TabView(', self.v)
        self.assertIn('BusinessHeaderPills', self.v)
        self.assertIn('BusinessActionStyle', self.v)
        self.assertIn('businessCard()', self.v)

    def test_native_suite_registered(self):
        self.assertIn('Tests/AgencyConnect/AgencyConnectChecks.swift', read('scripts/verify_business_foundation.sh'))
        native = read('Tests/AgencyConnect/AgencyConnectChecks.swift')
        for token in ['replayWithSecret', 'mixed == nil', 'child', 'unrelatedEvent', 'alreadyAccepted', 'advanced', 'other-org', 'draft.acceptedAudienceCount']:
            self.assertIn(token, native)

if __name__ == "__main__": unittest.main()
