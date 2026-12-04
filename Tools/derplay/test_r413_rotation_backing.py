import unittest
from pathlib import Path
R=Path(__file__).resolve().parents[2]
C=(R/'App/ReceiverViewController.swift').read_text()
A=(R/'App/AppDelegate.swift').read_text()
G=(R/'App/DerPlayGlassUI.swift').read_text()
class RotationBackingTests(unittest.TestCase):
    def test_window_gradient_backing_before_window_visible(self):
        for t in ('window.backgroundColor = DerPlayGlassPalette.canvas',
                  'let backdrop = DerPlayWindowBackdropView(frame: window.bounds)',
                  'window.insertSubview(backdrop, at: 0)',
                  'window.makeKeyAndVisible()'):
            self.assertIn(t, A)
        self.assertLess(A.index('window.insertSubview(backdrop, at: 0)'), A.index('window.makeKeyAndVisible()'))
        self.assertIn('navigation.view.backgroundColor = .clear', A)
        self.assertIn('navigation.view.isOpaque = false', A)
        self.assertIn('radialGlow.type = .radial', G)
    def test_appearance_and_oem_only(self):
        for t in ('viewIfLoaded?.window?.backgroundColor = backing',
                  'navigationController?.view.backgroundColor = .clear',
                  'backdrop.overrideUserInterfaceStyle = style',
                  'case .enter:', 'showFullscreen()', 'case .exit:', 'exitFullscreenAnimated()',
                  'self?.receiver.touches(source: "local", points)'):
            self.assertIn(t,C)
        for t in ('fullscreenButton','previewFullscreenTimer','refreshPreviewFullscreenButton','hidePreviewFullscreenButton','#selector(showFullscreen)'):
            self.assertNotIn(t,C)
if __name__ == '__main__': unittest.main(verbosity=2)
