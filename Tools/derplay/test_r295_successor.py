"""R295 source guards only; UIKit live-frame and rotation acceptance remain open."""
import unittest
from r295_successor import ROOT, SCOPE, recover_current
from test_glass_ui import CONTROLLER, method

class R295Tests(unittest.TestCase):
    def test_reversible_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_native_zoom_and_single_renderer_handoff(self):
        show=method(CONTROLLER,'showFullscreen')
        entry=method(CONTROLLER,'coordinateNativeZoomEntry')
        self.assertIn('modalPresentationStyle = .fullScreen',CONTROLLER)
        self.assertNotIn('NativeLiveEntryAnimator',CONTROLLER)
        self.assertNotIn('transitioningDelegate = self',CONTROLLER.split('private final class NativeVideoFullscreenController:',1)[1])
        self.assertIn('options.interactiveDismissShouldBegin = { _ in false }', show)
        for token in ('return self.inlineVideoContainer','controller.preferredTransition = .zoom(options: options)'):
            self.assertIn(token,show)
        self.assertLess(show.index('videoSurface.isUserInteractionEnabled = false'),show.index('controller.entryWillAppear ='))
        self.assertNotIn('container.addSubview(videoSurface)',show)
        self.assertIn('coordinator.animate(alongsideTransition:',entry)
        self.assertIn('self.installFullscreenSurface(in: controller.view)',entry)
        self.assertIn('self.fullscreenEntryID == id',entry)
        self.assertIn('self.fullscreenController === controller',entry)
        self.assertIn('context.isCancelled',entry)
        self.assertIn('self.abortNativeFullscreenEntry(id, controller: controller)',entry)
        for token in ('snapshotView(', 'displayedPixelBuffer(', 'H264Surface(', 'UIView.animate('):
            self.assertNotIn(token,show+entry)
        self.assertIn('dismissNativeFullscreen(animated: true)',method(CONTROLLER,'exitFullscreenAnimated'))
        self.assertLess(show.index('self.installFullscreenSurface(in: container)'),show.index('self.fullscreenEntryID = nil'))

    def test_cancel_restores_layout_before_touch(self):
        abort=method(CONTROLLER,'abortNativeFullscreenEntry')
        sequence=['fullscreenContainer = nil','restoreInlineVideoSurface()','updateVideoAspect()','view.layoutIfNeeded()','fullscreenEntryID = nil','refreshInlineInteraction()']
        self.assertEqual([abort.index(x) for x in sequence],sorted(abort.index(x) for x in sequence))
        self.assertIn('fullscreenEntryID == id, fullscreenController === controller',abort)
        self.assertIn('fullscreenEntryID == nil',method(CONTROLLER,'refreshInlineInteraction'))
