"""R254 supersedes R145's saved-password autofill: suggest SSID only, never credentials."""
import unittest
from test_glass_ui import CONTROLLER, method


class DraftAutofillTests(unittest.TestCase):
    def test_current_network_permission_and_main_delivery(self):
        m = method(CONTROLLER, 'detectDraftWiFiName')
        for token in (
            'locationManager.requestWhenInUseAuthorization()',
            'NEHotspotNetwork.fetchCurrent',
            'DispatchQueue.main.async',
            'completion(nil)',
        ):
            self.assertIn(token, m)
        self.assertIn('wifiDraftPermissionCompletion = nil', method(CONTROLLER, 'locationManagerDidChangeAuthorization'))

    def test_add_page_suggests_only_ssid_and_existing_channel(self):
        m = method(CONTROLLER, 'addWiFiPage')
        for token in (
            'self.detectDraftWiFiName',
            'draftActive, !draftTouched',
            'self.settingsNavigation?.topViewController === controller',
            'name.text = ssid',
            'WiFiPresetStore.presets().first(where: { $0.ssid == ssid })',
            'channel.text = String(preset.channel)',
        ):
            self.assertIn(token, m)
        for forbidden in (
            'readDraftWiFiPassword',
            'WiFiCredentials.password',
            'password.text =',
            'open.isOn =',
            'autoFilledCredentialSSID',
        ):
            self.assertNotIn(forbidden, m)
        self.assertNotIn('readDraftWiFiPassword', CONTROLLER)

    def test_password_and_open_network_are_user_controlled(self):
        m = method(CONTROLLER, 'addWiFiPage')
        self.assertIn('.field(CWL("密码"), password', m)
        self.assertIn('.control(CWL("开放网络（无密码）"), open)', m)
        self.assertIn('for field in [name, password, channel]', m)
        self.assertIn('open.addAction(UIAction', m)
        # The suggestion path never writes either field or switch; user edits remain explicit.
        suggestion = m.split('self.detectDraftWiFiName', 1)[1].split('controller.onLeave', 1)[0]
        self.assertNotIn('password.', suggestion)
        self.assertNotIn('open.', suggestion)

    def test_untouched_name_suggestion_does_not_save_or_alert(self):
        m = method(CONTROLLER, 'addWiFiPage')
        self.assertIn('guard draftEdited else { return }', m)
        self.assertNotIn('autoFilledCredentialSSID', m)
        self.assertNotIn('guard draftEdited ||', m)

    def test_credentials_read_on_existing_wifi_form_is_unchanged(self):
        m = method(CONTROLLER, 'loadWiFiPassword')
        self.assertIn('WiFiCredentials.password(for: ssid)', m)
        self.assertIn('self.passwordField.text = saved', m)
        self.assertIn('private func saveCurrentWiFiPreset', CONTROLLER)


if __name__ == '__main__':
    unittest.main(verbosity=2)
