"""R381: keep multi-pane HID mapping aligned with the actual aspect-fit picture."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class LiveTouchAspectFitTests(unittest.TestCase):
    def test_live_mapping_requires_presentation_geometry(self):
        session = (ROOT / 'App/CarPlayGeometrySession.swift').read_text()
        mapping = session.split('struct LiveTouchMapping: Equatable {', 1)[1].split(
            '\n    }\n    /// First live compositor', 1)[0]
        self.assertIn('videoSize: CGSize', mapping)
        self.assertIn('aspectFitRect(videoSize: videoSize, in: bounds)', mapping)
        self.assertIn('if !clamp && !bounds.contains(point) { return nil }', mapping)
        self.assertNotIn('let x = (point.x - bounds.minX) / bounds.width', mapping)

        surface = (ROOT / 'App/H264Surface.swift').read_text()
        self.assertEqual(surface.count('videoSize: presentationSize, bounds: bounds, clamp: false'), 1)
        self.assertEqual(surface.count('videoSize: presentationSize, bounds: bounds, clamp: true'), 2)

    def test_production_live_touch_smoke(self):
        with tempfile.TemporaryDirectory(prefix='r381-live-touch-') as tmp:
            exe = Path(tmp) / 'smoke'
            geometry = Path(tmp) / 'FullscreenSafeAreaGeometry.swift'
            geometry.write_text((ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text().replace(
                'import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            files = [
                'App/ModeRegionGeometry.swift',
                'App/CarPlayDisplayGeometry.swift',
                'App/CarPlayGeometrySession.swift',
                'Tools/derplay/CarPlayLiveTouchSmoke.swift',
            ]
            subprocess.run(['swiftc', '-swift-version', '5', *(str(ROOT / name) for name in files),
                            str(geometry), '-o', str(exe)], check=True, timeout=90)
            result = subprocess.run([str(exe)], check=True, capture_output=True, text=True, timeout=30)
            self.assertIn('PASS 4830 assertions', result.stdout)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main(verbosity=2)
