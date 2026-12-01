import unittest,json
from test_glass_ui import ROOT, CONTROLLER, GLASS, method
class R251SettingsTests(unittest.TestCase):
    def test_native_switch_and_legacy_storage(self):
        self.assertIn('private let pictureInPictureTiming = UISwitch()', CONTROLLER)
        self.assertNotIn('pictureInPictureTiming.selectedSegmentIndex', CONTROLLER)
        restore=method(CONTROLLER,'configureSettingsControls')
        self.assertIn('defaults.object(forKey: "pictureInPictureEnabled") as? Bool ?? true',restore)
        self.assertIn('pictureInPictureTiming.isOn = savedPiPTiming != 0',restore)
        change=method(CONTROLLER,'pictureInPictureTimingChanged')
        for token in ['pictureInPictureTiming.isOn ? 1 : 0', 'forKey: "pictureInPictureEnabled"', 'updatePictureInPicturePolicy()']:
            self.assertIn(token,change)
    def test_theme_and_haptics_default(self):
        self.assertIn('guard let raw = defaults.string(forKey: defaultsKey) else { return .system }', GLASS)
        self.assertIn('UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true', GLASS)
    def test_local_video_fallbacks_only_for_missing_values(self):
        store=(ROOT/'App/DerPlayProtocolPreferences.swift').read_text()
        self.assertIn('scope == "local" ? (2, 0, "auto") : (otherResolutionIndex, 60, "h264")',store)
        for name in ['configureSettingsControls','restoreProtocolPreferences']:
            body=method(CONTROLLER,name)
            for token in ['defaults.object(forKey: "displayResolutionIndex") as? Int ?? videoFallbacks.resolutionIndex','defaults.object(forKey: "displayMaxFPS") as? Int ?? videoFallbacks.fps','defaults.string(forKey: "videoCodec") ?? videoFallbacks.codec','defaults.object(forKey: "displaySizeMode") as? Int ?? 0']:
                self.assertIn(token,body)
            self.assertNotIn('defaults.object(forKey: "carButton")', body)
        self.assertIn('Resolution(label: "1080P", width: 1920, height: 1080)',(ROOT/'App/ReceiverConfiguration.swift').read_text())
    def test_names_and_localization(self):
        self.assertIn('page(CWL("互联模式"))',method(CONTROLLER,'interconnectPage'))
        self.assertIn('SettingsRow.page(CWL("互联模式")',method(CONTROLLER,'connectionSettingsPage'))
        for path in ['App/Localization/Localizable.xcstrings','docs/localization/en/Localizable.xcstrings']:
            data=json.loads((ROOT/path).read_text())['strings']
            for k in ['通用','连接设置','互联模式']:
                self.assertIn('en',data[k]['localizations'])
