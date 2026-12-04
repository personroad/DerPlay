"""Source integration checks; Apple visual acceptance is separate."""
import unittest
from test_glass_ui import CONTROLLER as C, method
class PreviewStartupContinuityTests(unittest.TestCase):
    def test_waiting_and_active_use_shared_geometry(self):
        self.assertIn('configureStartupGeometry(&config, plan: plan)',method(C,'configureDisplay'))
        planned=method(C,'plannedHomePreviewCrop')
        self.assertIn('configureStartupGeometry(&config, plan: plan)',planned)
        self.assertNotIn('if running',planned)
        self.assertNotIn('sessionPreviewOperation',planned)
        self.assertIn('CarPlayGeometryWire.previewOperation',planned)
        stable=method(C,'stableHomePreviewDimensions')
        self.assertIn('if let target = homePreviewTarget { return target }',stable)
        self.assertIn('plannedHomePreviewCrop(for: plan)',stable)
        for name in ('updateVideoAspect','scheduleHomePreviewSpaceRecheck'):
            self.assertIn('stableHomePreviewDimensions()',method(C,name))
        self.assertIn('stableHomePreviewDimensions()',C.split('private var displayAspectHeight:',1)[1].split('private func',1)[0])
    def test_crop_verification_is_not_relaxed(self):
        inline=method(C,'updateInlineSurfaceGeometry')
        self.assertIn('let crop = eligibleInlineCrop',inline)
        self.assertIn('let target = stableHomePreviewDimensions()',inline)
        self.assertIn('videoSurface.setPreviewClip(crop != nil)',inline)
        self.assertNotIn('fitHomePreviewContent',inline)
        self.assertIn('eligibleInlineCrop',method(C,'liveHomePreviewDimensions'))
        self.assertIn('if let crop {',inline)
        self.assertIn('matchesProtocolRaster',C.split('private var eligibleInlineCrop:',1)[1].split('private var displayAspectHeight:',1)[0])
    def test_geometry_change_can_animate_even_when_crop_changes(self):
        body=method(C,'updateVideoAspect')
        self.assertNotIn('crop == appliedInlineCrop',body)
        self.assertIn('performHomeLayoutMutation(animated: animate, commit)',body)
        self.assertIn('UIViewPropertyAnimator(duration: 0.38',method(C,'performHomeLayoutMutation'))
        self.assertIn('!UIAccessibility.isReduceMotionEnabled',C.split('private var homeDashboardCanAnimateContent:',1)[1].split('private func performHomeLayoutMutation',1)[0])
    def test_first_frame_preserves_layout_and_fades_renderer(self):
        first=C.split('if !self.displayedVideo {',1)[1].split('self.clearStartupHint()',1)[0]
        self.assertLess(first.index('self.view.layoutIfNeeded()'),first.index('self.displayedVideo = true'))
        self.assertLess(first.index('self.videoSurface.alpha = 0'),first.index('self.inlineVideoContainer.isHidden = false'))
        self.assertIn('self.videoSurface.alpha = 1',first)
        self.assertIn('videoSurface.alpha = 1',method(C,'stop'))
if __name__=='__main__': unittest.main()
