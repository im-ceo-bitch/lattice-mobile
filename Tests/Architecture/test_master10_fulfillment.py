from pathlib import Path
import unittest

S = Path(__file__).resolve().parents[2] / 'Sources'


class GroupFulfillmentArchitecture(unittest.TestCase):
    def test_owner_only_and_no_credential_export(self):
        api = (S/'Networking/KeplerOrganizations.swift').read_text()
        method = api.split('func fulfillment(', 1)[1].split('\n    }', 1)[0]
        self.assertIn('org.role == .owner', method)
        self.assertIn('org.managesDepartureWork', method)
        self.assertIn('operations: true', method)
        self.assertIn('"departures", id.uuidString, "fulfillment"', method)
        page = (S/'Views/AgencyDepartureCalendar.swift').read_text()
        self.assertIn('org.role == .owner, data.departure.mode == .iumrah', page)
        self.assertIn('info.mode == .iumrah && org.role == .owner', page)
        model = (S/'Models/GroupFulfillment.swift').read_text()
        fields = model.split('struct Command:', 1)[1].split('init?(', 1)[0]
        for forbidden in ['ticket','amountMinor','supplierName','status','totalMinor','actor','clientID','uid','org','bankMinor']:
            self.assertNotIn(forbidden, fields)

    def test_scoped_decisions_and_existing_workflows(self):
        desk = (S/'Views/GroupFulfillmentView.swift').read_text()
        session = (S/'Views/GroupFulfillmentSession.swift').read_text()
        review = (S/'Views/FulfillmentReview.swift').read_text()
        for path in ['SupplyBuyerWorkspace(', 'PayablesView(', 'JourneyWorkView(', 'DepartureCloseView(', 'AgencyWorkPlanEditor(']:
            self.assertIn(path, desk)
        self.assertIn('session.submit(command)',review)
        self.assertIn('change.valid(for: snapshot', session)
        self.assertIn('response.valid(org: org, uid: uid, departure: departure)',session)
        self.assertIn('return await request(pending.bytes)',session)
        self.assertIn('guard key == epoch',session)
        self.assertIn('guard current else { clear();',session)
        for forbidden in ['Timer.', 'Task.sleep', 'UserDefaults', 'URLSession', 'print(', 'UIPasteboard']:
            self.assertNotIn(forbidden, desk + session + review)

    def test_submit_and_document_guards(self):
        detail = (S/'Views/SupplyVendorOrder.swift').read_text()
        self.assertIn('!protected || $0 != .submit', detail)
        self.assertIn('managed || mode == .iumrah || needsMode', detail)
        self.assertIn('p.allowsIssue(kind)', (S/'Models/JourneyWork.swift').read_text())
        self.assertIn('!source.allowsIssue(kind)', (S/'Views/JourneyPeople.swift').read_text())
        self.assertIn('person.allowsIssue(kind)', (S/'Views/JourneyDocumentView.swift').read_text())
        self.assertIn('if data.allows(.regroup)', (S/'Views/DepartureCloseView.swift').read_text())
