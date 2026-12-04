import pathlib, plistlib, unittest
from current_ui_method import method
ROOT=pathlib.Path(__file__).resolve().parents[2]
class WiFiJoinTests(unittest.TestCase):
    def test_explicit_join_only(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        # One declaration, two active explicitly tapped routes, one retained
        # historical form route. No automatic join from selecting or adding.
        self.assertEqual(s.count('joinConfiguredWiFi()'),4)
        listing=method(s,'wifiListPage')
        self.assertIn('CWL("连接所选 Wi-Fi")',listing)
        self.assertIn('self?.joinConfiguredWiFi()',listing)
        selection=listing.split('var row = SettingsRow.action',1)[1].split('row.checked',1)[0]
        self.assertNotIn('joinConfiguredWiFi()',selection)
        editor=method(s,'wifiEditorPage')
        self.assertIn('CWL("连接此 Wi-Fi")',editor)
        self.assertIn('commit(connect: true)',editor)
        self.assertIn('commit(connect: false)',editor)
        self.assertIn('if connect, UIApplication.shared.applicationState == .active',editor)
        success=editor.split('case .success(let temporary):',1)[1].split('case .failure',1)[0]
        self.assertLess(success.index('WiFiPresetStore.upsert'),success.index('self.joinConfiguredWiFi()'))
        self.assertIn('func wifiPage() -> SettingsPageController { wifiListPage() }',s)
        self.assertIn('fileprivate func presetsPage() -> SettingsPageController {\n        wifiListPage()',s)
        self.assertIn('CWL("连接此 Wi-Fi")',method(s,'wifiForm'))
        self.assertEqual(s.count('wifiForm()'),1)
        self.assertIn('configuration.joinOnce = true',s)
        self.assertIn('guard !wifiJoinPending else',s)
        self.assertIn('self.activeWiFiForm == form',s)
        self.assertIn('NEHotspotConfigurationManager.shared.apply(configuration)',s)
    def test_opt_in_entitlement(self):
        key='com.apple.developer.networking.HotspotConfiguration'
        self.assertNotIn(key,plistlib.loads((ROOT/'App/TDSCarKit.entitlements').read_bytes()))
        self.assertTrue(plistlib.loads((ROOT/'App/TDSCarKit-Hotspot.entitlements').read_bytes())[key])
