import pathlib, unittest
ROOT = pathlib.Path(__file__).resolve().parents[2]
class R48Tests(unittest.TestCase):
    def test_r252_vehicle_request_replaces_r48_noop_without_opening_settings(self):
        s = (ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('receiver.onCarUIRequested = { [weak self] in self?.handleCarPlayVehicleButtonRequest() }', s)
        handler = s.split('private func handleCarPlayVehicleButtonRequest()', 1)[1].split('@objc private func showFullscreen()', 1)[0]
        self.assertIn('showFullscreen()', handler)
        self.assertIn('exitFullscreenAnimated()', handler)
        self.assertNotIn('revealSettings(', handler)
        self.assertNotIn('receiver.onCarUIRequested = nil', s)
    def test_orange_tile_preserved(self):
        s = (ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('("iphone", UIColor(red: 1, green: 149.0 / 255.0, blue: 0, alpha: 1))', s)
        t = (ROOT/'App/SettingsUI.swift').read_text()
        self.assertNotIn('scale *= 0.95', t)
        self.assertIn('fill = resolved', t)
