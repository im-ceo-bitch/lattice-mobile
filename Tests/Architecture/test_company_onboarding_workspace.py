"""Static integration invariants; UI execution still requires Apple simulator."""
from pathlib import Path
import json
import unittest

ROOT=Path(__file__).resolve().parents[2]
def read(p):return (ROOT/p).read_text()
class CompanyOnboardingWorkspace(unittest.TestCase):
    def setUp(self):
        self.page=read('Sources/Views/PersonalOrganizationsView.swift')
        self.api=read('Sources/Networking/KeplerOrganizations.swift')
    def test_explicit_four_step_creation_and_success(self):
        for value in ['creationStep = 1','creationStep = 2','action("Проверить и продолжить")','workspace: onboarding','case 2:','AgencyLogoPicker(logo: $onboarding.logo)','creatorRole: creatorRole','AgencyAccentFields(accent: $onboarding.accent)','Пропустить оформление',
                      'createdOrg = org','action("Открыть рабочее пространство")','org.workspaceReady == 1']:
            self.assertIn(value,self.page)
        create=self.page.split('private func create(',1)[1].split('private func discard(',1)[0]
        self.assertLess(create.index('AgencyCreationJournal.save'),create.index('client.create'))
        self.assertLess(create.index('confirmed.first'),create.index('AgencyCreationJournal.resolve'))
        self.assertLess(create.index('AgencyCreationJournal.resolve'),create.index('await open(org)'))
        for root in ['iumrah.uz','iumrah.app']:self.assertIn(root,self.api)
    def test_server_reservation_and_legacy_compatibility(self):
        for value in ['let domainRoot: DomainRoot?', 'let workspace: Workspace?',
                      '["organizations", "domain-availability", label]', '["organizations", org.id, "branding"]']:
            self.assertIn(value,self.api)
        self.assertIn('domainRoot: DomainRoot? = nil',self.api)
        self.assertIn('org.domainAddress ?? "Адрес не выбран"',read('Sources/Views/AgencyCompanyDraftEditor.swift'))
    def test_brand_scope_and_code_only(self):
        self.assertIn('.agencyBrand(activeBrand)',self.page)
        self.assertIn('branding?.payload?.accent',self.page)
        self.assertIn('try await client.saveWorkspace',self.page)
        self.assertIn('InvitationRequest(role: role, email: email, duties: duties.map(StaffDuty.ordered))',self.api)
        self.assertNotIn('email: recipient',self.page)
        self.assertIn('values.count == 1 && pending == nil',self.page)
        self.assertIn('TabView(selection: $workspaceSection)',self.page)
        self.assertIn('completeFileProtection',read('Sources/Core/AgencyCreationJournal.swift'))
        self.assertIn('isExcludedFromBackup',read('Sources/Core/AgencyCreationJournal.swift'))
    def test_native_refresh_waits_and_does_not_clear_workspace(self):
        refresh=self.page.split('.refreshable {',1)[1].split('\n    }',1)[0]
        self.assertIn('reload()',refresh)
        self.assertIn('await job?.value',refresh)
        self.assertNotIn('clearSelection()',refresh)
        self.assertIn('if status != .ready { status = .loading }',read('Sources/App/AgencyPlanningStore.swift'))
        self.assertIn('await store.loadManagementSchedule()',read('Sources/Views/AgencySalesView.swift'))
    def test_loading_capsule_and_real_progress_kept(self):
        design=read('Sources/Core/Design.swift')
        style=design.split('struct BusinessActionStyle:',1)[1].split('struct BusinessStageRail:',1)[0]
        self.assertIn('var isLoading = false',style)
        self.assertIn('isLoading ? Color.clear',style)
        self.assertIn('ProgressView()',style)
        self.assertIn('in: Capsule()',style)
        for name in ['AgencyEntryView','PersonalOrganizationsView','AgencyCompanyDraftEditor','AgencyPlanEditor',
                     'AgencyPlanningView','AgencySalesView','AgencyManagementView','AgencyGroupWorkspaceView']:
            source=read('Sources/Views/'+name+'.swift')
            self.assertNotIn('ProgressView("',source,name)
            self.assertIn('isLoading:',source,name)
        self.assertIn('ProgressView(value:',read('Sources/Views/AgencySalesPresentation.swift'))
    def test_role_scoped_workspace_and_release_flags(self):
        for value in ['["Главная","Пакеты","Брони","Клиенты","Управление"]','if org.role == .owner && ownerDataReady',
                      'client.remotePlans(in: org, policy: policy)','allProducts.filter { !$0.archived }',
                      'API.agencySalesEnabled','Доступ к продажам ограничен']:
            self.assertIn(value,self.page)
        config=json.loads(read('Resources/EndpointConfig.json'))
        for k,v in config.items():
            if k.startswith('agency_') and k.endswith('_enabled') and k!='agency_access_enabled': self.assertFalse(v)
if __name__=='__main__':unittest.main()
