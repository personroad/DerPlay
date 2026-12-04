"""Static integration tests; do not substitute for iOS permissions or runtime testing."""
import hashlib,json,re,unittest
from pathlib import Path
import candidate_lock
guard = candidate_lock.for_revision('R253')
from test_glass_ui import CONTROLLER,method
ROOT=guard.ROOT
PAGE=(ROOT/'App/NetworkInspectionPage.swift').read_text()
STATE=(ROOT/'App/NetworkInspectionState.swift').read_text()
class NetworkInspectionTests(unittest.TestCase):
    def test_current_network_entry_removed_keep_wifi_settings(self):
        body=method(CONTROLLER,'connectionSettingsPage')
        self.assertNotIn('DerPlayNetworkInspectionPage.make()',body)
        self.assertNotIn('CWL("当前网络")',body)
        self.assertIn('if needsNetworkDetails',body)
        self.assertIn('CWL("Wi-Fi 网络")',body)
        self.assertIn('self.wifiPage()',body)
        self.assertNotIn('canDetectWiFiName',PAGE)
        self.assertNotIn('runtimeEditingLocked =',PAGE)
    def test_no_network_mutation_or_persistence(self):
        for token in ('NEHotspotConfigurationManager','UserDefaults','WiFiCredentials','toggleReceiver','restartCarPlay','startUpdatingLocation','requestLocation()','requestAlwaysAuthorization','print(','log('): self.assertNotIn(token,PAGE)
        self.assertEqual(PAGE.count('requestWhenInUseAuthorization()'),1)
        self.assertIn('location.authorizationStatus == .notDetermined',PAGE)
    def test_path_and_identity_are_separate(self):
        for token in ('NWPathMonitor()','NWPathMonitor(requiredInterfaceType: .wifi)','path.usesInterfaceType(.cellular)','network?.ssid','network?.bssid','ReceiverConfiguration.wifiIPv4Address()'): self.assertIn(token,PAGE)
        self.assertIn('private(set) var wifiPathAvailable: Bool?',STATE)
        self.assertIn('guard pending == ticket',STATE)
    def test_foreground_cancellation(self):
        for token in ('UIApplication.didBecomeActiveNotification','UIApplication.willResignActiveNotification','page.onLeave','defaultMonitor?.cancel()','wifiMonitor?.cancel()','state = DerPlayNetworkInspectionState()','self.isCurrent(token)','self.state.isPending(ticket)','.now() + 5'): self.assertIn(token,PAGE)
        self.assertNotIn('Timer.scheduledTimer',PAGE)
    def test_project_wiring_and_old_switch(self):
        project=(ROOT/'TDSCarKit.xcodeproj/project.pbxproj').read_text()
        for file in ['App/NetworkInspectionPage.swift','App/NetworkInspectionState.swift']:
            ref=hashlib.sha1(('ref:'+file).encode()).hexdigest()[:24].upper(); build=hashlib.sha1(('build:'+file).encode()).hexdigest()[:24].upper()
            self.assertIn('path = "'+file+'"',project)
            self.assertIn(ref,re.search(r'isa = PBXGroup; children = \(([^)]*)',project)[1])
            self.assertIn(build,re.search(r'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = \(([^)]*)',project)[1])
        self.assertEqual(project.count('TDS_WIFI_NAME_DETECTION = "NO"'),2)
        self.assertIn('canDetectWiFiName',method(CONTROLLER,'prepareStartupWiFi'))
    def test_bilingual_keys_and_historical_protection(self):
        for filename in ['App/Localization/Localizable.xcstrings','docs/localization/en/Localizable.xcstrings']:
            cat=json.loads((ROOT/filename).read_text())['strings']
            for key in re.findall(r'CWL\("([^"\n]+)"\)',PAGE): self.assertIn('en',cat[key]['localizations'],key)
        parent=ROOT/'DerPlay/R245-candidate-lock.json'; old=json.loads(parent.read_text()); new=json.loads((ROOT/'DerPlay/R246-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(parent.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]},{'App/ReceiverViewController.swift','App/Localization/Localizable.xcstrings'})
        self.assertEqual(old['methods'],new['methods'])
        for n,h in guard.LOCK['network_inspection_files'].items():
            actual=guard.digest((ROOT/n).read_bytes())
            expected=guard.CURRENT_SOURCE_MANIFEST[n] if n in ('TDSCarKit.xcodeproj/project.pbxproj', 'docs/localization/en/Localizable.xcstrings', 'App/SettingsUI.swift', 'App/WiFiPresetStore.swift') else h
            self.assertEqual(actual,expected)
        self.assertEqual(PAGE.count('WiFiPresetStore.inspectionNames()'),1)
