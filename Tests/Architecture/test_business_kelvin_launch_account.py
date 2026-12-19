"""Source and asset contracts, not a replacement for Xcode UI acceptance."""
from pathlib import Path
import json, struct, unittest
ROOT=Path(__file__).resolve().parents[2]
def read(name): return (ROOT/'Sources/Views'/name).read_text()
class LaunchAccountContracts(unittest.TestCase):
    def test_original_launch_layers_present(self):
        assets=ROOT/'Resources/Assets.xcassets'
        original=(assets/'Logo.imageset/logo.png').read_bytes()
        size=struct.unpack('>II',original[16:24])
        for i in range(6):
            layer=assets/f'BusinessLaunchLayer{i}.imageset'
            name=json.loads((layer/'Contents.json').read_text())['images'][0]['filename']
            self.assertEqual(struct.unpack('>II',(layer/name).read_bytes()[16:24]),size)
        self.assertIn('BusinessLaunchMark()',read('RootView.swift'))
        self.assertIn('accessibilityReduceMotion',read('BusinessLaunchMark.swift'))
    def test_overview_and_configurator_not_removed(self):
        tab=read('BusinessTabView.swift'); overview=read('OverviewView.swift')
        self.assertIn('selection: BusinessWorkspaceSection = .overview',tab)
        self.assertIn('.overview, .bookings, .clients, .operations, .account',tab)
        self.assertIn('NavigationStack { BusinessOverviewHome().businessQuickAccessRoot(.overview) }',tab)
        self.assertIn('case .overview: BusinessOverviewHome()',tab)
        self.assertIn('BusinessNativeConfiguratorView(owner:',tab)
        self.assertIn('UmrahBuilderView(owner:',read('BookingsView.swift'))
        self.assertIn('consumedConfiguratorRequest',tab)
        self.assertNotIn('.sheet(isPresented: $configuring)', overview)
    @unittest.skip("Kelvin briefing intentionally removed")
    def test_briefing_only_populates_draft(self):
        overview=read('OverviewView.swift'); view=read('KelvinView.swift')
        self.assertIn('store.hasLoadedBookings',overview)
        self.assertIn('store.hasLoadedChats',overview)
        self.assertIn('navigation.discussWithKelvin',overview)
        receive=view.split('private func receiveBusinessPrompt()')[1].split('private func submitDraft()')[0]
        self.assertIn('guard usable',receive); self.assertIn('draft =',receive)
        self.assertNotIn('kelvinSend',receive); self.assertNotIn('submitDraft()',receive)
        self.assertIn('navigation.kelvinPrompt = nil',receive)
    @unittest.skip("Kelvin transport intentionally removed")
    def test_scoped_link_and_preserved_transport(self):
        link=read('BusinessKelvinAccountView.swift'); view=read('KelvinView.swift')
        for expected in ('https://api.kelvin.ac/v1/business/', 'kSecAttrAccessibleWhenUnlockedThisDeviceOnly','kSecAttrAccount','completionHandler(nil)','superadmin','!appLock.isLocked','phase == .active','owner == login','generation == id'):
            self.assertIn(expected,link)
        self.assertIn('APIClient.shared.kelvinSend',view)
        self.assertIn('.toolbar(showVoice ? .hidden : .visible, for: .tabBar)',view)
        self.assertIn('.toolbar(.visible, for: .tabBar)',read('ChatsView.swift'))
if __name__=='__main__': unittest.main()
