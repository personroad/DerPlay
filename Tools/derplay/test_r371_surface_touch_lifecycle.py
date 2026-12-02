"""R371: exercise production callback bodies with portable UIKit/CoreMedia doubles.

Not an Apple SDK type check, renderer presentation test or real-device HID test.
"""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class SurfaceTouchLifecycleTests(unittest.TestCase):
    def test_production_touch_callbacks(self):
        surface = (ROOT / 'App/H264Surface.swift').read_text()
        presentation = surface.split('    var reportedVideoPresentationSize: CGSize? {', 1)[1].split('\n    }', 1)[0]
        presentation = '    var reportedVideoPresentationSize: CGSize? {' + presentation + '\n    }'
        touch = surface.split('    // Each UITouch keeps a small id', 1)[1].rsplit('\n}', 1)[0]
        touch = touch.split('\n', 1)[1]
        controls = (ROOT / 'App/CarPlayControls.swift').read_text()
        slots = 'struct TouchPoint:' + controls.split('struct TouchPoint:', 1)[1]
        harness = (ROOT / 'Tools/derplay/SurfaceTouchLifecycleSmoke.swift').read_text()
        harness = harness.replace('    // INSERT_PRODUCTION_PRESENTATION_PROPERTY', presentation)
        harness = harness.replace('    // INSERT_PRODUCTION_TOUCH_METHODS', touch)
        harness = harness.replace('// INSERT_PRODUCTION_TOUCH_SLOTS', slots)
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            driver = base / 'Smoke.swift'
            driver.write_text(harness)
            geometry = base / 'FullscreenSafeAreaGeometry.swift'
            geometry.write_text((ROOT / 'App/FullscreenSafeAreaGeometry.swift').read_text().replace(
                'import CoreGraphics', '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif'))
            files = ['App/ModeRegionGeometry.swift', 'App/CarPlayDisplayGeometry.swift', 'App/CarPlayGeometrySession.swift']
            exe = base / 'smoke'
            subprocess.run(['swiftc', '-swift-version', '5', *(str(ROOT / f) for f in files),
                            str(geometry), str(driver), '-o', str(exe)], check=True, timeout=90)
            result = subprocess.run([str(exe)], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('R371 surface lifecycle PASS:', result.stdout)
            print(result.stdout.strip())

    def test_renderer_lifecycle_releases_before_invalidation(self):
        source = (ROOT / 'App/H264Surface.swift').read_text().split('final class H264Surface: UIView {', 1)[1]
        def body(name):
            return source.split('func ' + name + '(', 1)[1].split('\n    }', 1)[0]
        for name, boundary in (('reset', 'format = nil'), ('recover', 'display.flush()'),
                               ('suspendForExternalOutput', 'display.flush()')):
            section = body(name)
            self.assertLess(section.index('releaseAllTouches()'), section.index(boundary), name)
        enqueue = body('enqueue')
        self.assertIn('if parameters?.codec != codec { releaseAllTouches();', enqueue)
        self.assertLess(enqueue.index('releaseAllTouches()', enqueue.index('let newFormat')),
                        enqueue.index('display.flush(); format = newFormat; hasEnqueuedFrame = false'))
        self.assertIn('hasEnqueuedFrame = false', body('suspendForExternalOutput'))
        self.assertIn('hasEnqueuedFrame = true', body('drain'))
        self.assertIn('guard !suspended, !awaitingKeyframe, hasEnqueuedFrame,', body('normalized'))
        self.assertIn('let presentationSize = reportedVideoPresentationSize', body('normalized'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
