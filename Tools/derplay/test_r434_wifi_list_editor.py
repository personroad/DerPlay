"""R434 active route guards. UIKit and credentials require real device acceptance."""
import unittest
from test_glass_ui import CONTROLLER as C, method
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
UI=(ROOT/'App/SettingsUI.swift').read_text()
STORE=(ROOT/'App/WiFiPresetStore.swift').read_text()
class WiFiListEditorTests(unittest.TestCase):
    def test_active_list_has_no_duplicate_fields(self):
        self.assertIn('func wifiPage() -> SettingsPageController { wifiListPage() }',C)
        body=method(C,'wifiListPage')
        for t in ['row.checked','row.onDetail','row.onDelete','self.applyWiFiPreset(preset)','self?.joinConfiguredWiFi()','self.wifiEditorPage(preset: nil)','self.wifiEditorPage(preset: preset)','本机 IP 地址']:
            self.assertIn(t,body)
        for t in ['.field(CWL("Wi-Fi 名称")','.field(CWL("密码")','.control(CWL("开放网络（无密码）")','.field(CWL("兼容信道")','saveCurrentWiFiPreset']:
            self.assertNotIn(t,body)
        self.assertIn('cell.accessoryType = .detailButton',UI)
        self.assertIn('accessoryButtonTappedForRowWith',UI)
    def test_editor_explicit_save_and_shared_fields(self):
        body=method(C,'wifiEditorPage')
        for t in ['if !open.isOn { fields.append','password.isSecureTextEntry = true','name.isEnabled = preset == nil','commit(connect: false)','commit(connect: true)','WiFiCredentials.save(secret, for: ssid)','selectAfterSave: select','!self.wifiPasswordReadPending','!self.wifiJoinPending']:
            self.assertIn(t,body)
        self.assertLess(body.index('self.wifiAddSavePending = true'),body.index('self.wifiAddSaveQueue.async'))
        leave=body.split('controller.onLeave =',1)[1]
        self.assertNotIn('WiFiCredentials.save',leave)
        self.assertIn('if selectAfterSave',STORE)
    def test_add_only_suggests_name_and_channel_existing_reads_secret(self):
        body=method(C,'wifiEditorPage')
        self.assertIn('WiFiCredentials.password(for: preset.ssid)',body)
        suggestion=body.split('self.detectDraftWiFiName',1)[1].split('controller.onLeave',1)[0]
        self.assertNotIn('password.text',suggestion)
        self.assertNotIn('open.isOn',suggestion)
        self.assertIn('draftActive, !draftTouched',suggestion)
if __name__=='__main__': unittest.main()
