"""R309 always-on OEM configuration, retired preference replay and exact inheritance.
Source checks cover UIKit configuration; the preference replay test runs real Swift.
"""
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from r309_successor import ROOT, SCOPE, digest, recover_current
from test_glass_ui import CONTROLLER, method


class OEMAlwaysOnTests(unittest.TestCase):
    def test_exact_successor_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_oem_advertised_unconditionally_and_settings_switch_absent(self):
        for obsolete in ('carButtonSwitch', 'carLifeProfileDefaultCarButton', 'showVehicleButton',
                         'savedLayout?.carButton', 'forKey: "carButton"', '.control(CWL("显示车辆按钮")'):
            self.assertNotIn(obsolete, CONTROLLER)
        display = method(CONTROLLER, 'configureDisplay')
        self.assertIn('\n        config.oemIconPNG = customVehicleIcon ?? defaultVehicleIcon()\n', display)
        self.assertIn('\n        config.oemIconLabel = ', display)
        branch = method(CONTROLLER, 'toggleReceiver').split('receiver.prepareCarLife(configuration:',1)[1].split('self.startPreparedCarLife',1)[0]
        self.assertIn('\n                    negotiated.oemIconPNG = self.customVehicleIcon ?? self.defaultVehicleIcon(appearanceIndex: savedLayout?.appearance)\n', branch)
        self.assertLess(branch.index('negotiated.oemIconPNG ='), branch.index('try negotiated.validate()'))
        self.assertNotIn('oemIconPNG = nil', CONTROLLER)
        self.assertEqual(CONTROLLER.count('oemIconPNG ='), 2)
        page = method(CONTROLLER, 'vehiclePage')
        self.assertIn('if let data = customVehicleIcon ?? defaultVehicleIcon()', page)
        self.assertIn('self.pickVehicleIcon()', page)
        self.assertIn('UserDefaults.standard.removeObject(forKey: Self.customVehicleIconKey)', page)
        self.assertIn('carButton: true)', method(CONTROLLER, 'saveMatchedCarLifeLayout'))
        # The remaining guard tests actual negotiated icon validity, not any setting.
        self.assertIn('sessionHasVehicleButton = CarPlayInfo.vehicleButtonSize(in: config) != nil', CONTROLLER)
        self.assertNotIn('fullscreenExitButton', CONTROLLER)
        self.assertIn('options.interactiveDismissShouldBegin = { _ in false }', method(CONTROLLER, 'showFullscreen'))

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_legacy_disabled_preference_is_no_longer_projected(self):
        with tempfile.TemporaryDirectory(prefix='derplay-r309-oem-') as tmp:
            tmp = Path(tmp)
            binary = tmp / 'smoke'
            source = tmp / 'OEMAlwaysOnPreferencesSmoke.swift'
            source.write_text('''import Foundation
@main struct OEMAlwaysOnPreferencesSmoke {
    static func main() {
        let suite = "derplay.oem-always-on.smoke.\\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DerPlayProtocolPreferences(defaults: defaults)
        precondition(!DerPlayProtocolPreferences.keys.contains("carButton"))
        defaults.set(true, forKey: "carButton")
        defaults.set(["carButton": false, "displayResolutionIndex": 2],
                     forKey: "derplay.protocolPreferences.v1.local")
        store.transition(from: "browser", to: "local")
        precondition(defaults.bool(forKey: "carButton"))
        precondition(defaults.integer(forKey: "displayResolutionIndex") == 2)
        let outgoing = defaults.dictionary(forKey: "derplay.protocolPreferences.v1.browser")!
        precondition(outgoing["carButton"] == nil)
        defaults.set(["old": "local", "new": "browser",
                      "outgoing": ["carButton": false],
                      "incoming": ["carButton": false, "displayResolutionIndex": 3],
                      "output": 0, "browser": true], forKey: DerPlayProtocolPreferences.pendingKey)
        store.recoverPendingTransition()
        precondition(defaults.bool(forKey: "carButton"))
        precondition(defaults.integer(forKey: "displayResolutionIndex") == 3)
        precondition(defaults.object(forKey: DerPlayProtocolPreferences.pendingKey) == nil)
        // A legacy global false value may remain on disk, but is not a projected setting.
        defaults.set(false, forKey: "carButton")
        store.transition(from: "browser", to: "local")
        precondition(!defaults.bool(forKey: "carButton"))
        precondition(defaults.dictionary(forKey: "derplay.protocolPreferences.v1.browser")?["carButton"] == nil)
        print("R309 retired OEM preference replay PASS")
    }
}
''')
            subprocess.run(['swiftc', '-swift-version', '5', str(ROOT/'App/DerPlayProtocolPreferences.swift'), str(source), '-o', str(binary)], check=True, capture_output=True)
            result = subprocess.run([str(binary)], check=True, capture_output=True, text=True)
            self.assertIn('R309 retired OEM preference replay PASS', result.stdout)
            print(result.stdout.strip())
