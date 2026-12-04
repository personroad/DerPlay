"""R452 source integration guards. UIKit interpolation needs iPhone validation."""
import unittest
from test_glass_ui import CONTROLLER as C, method

class HomeAnimatorR452(unittest.TestCase):
    def test_active_updates_join_animator_not_completion_queue(self):
        body=method(C,'performHomeLayoutMutation')
        branch=body.split('if let animator = homeLayoutAnimator, animated,',1)[1].split('finishHomeLayoutForSystemTransition()',1)[0]
        self.assertIn('animator.state == .active, animator.isRunning',branch)
        self.assertIn('animator.addAnimations(applyLayout)',branch)
        self.assertIn('return',branch)
        self.assertNotIn('stopAnimation',branch)
        for token in ('homeDashboardRefreshAfterAnimation','homePreviewRefreshAfterAnimation'):
            self.assertNotIn(token,C)
    def test_first_frame_uses_same_transaction_even_when_active(self):
        body=C.split('if !self.displayedVideo {',1)[1].split('self.clearStartupHint()',1)[0]
        commit=body.split('self.performHomeLayoutMutation(animated:',1)[1].split('self.refreshInlineInteraction()',1)[0]
        for token in ('self.refreshDerPlayPanel()', 'self.refreshDashboardStatus()', 'self.updateVideoAspect()'):
            self.assertIn(token,commit)
        self.assertEqual(body.count('self.view.layoutIfNeeded()'),1)
        self.assertIn('if self.homeLayoutAnimator == nil { self.view.layoutIfNeeded() }',body)
    def test_handoff_invalidates_old_completion_before_stop(self):
        body=method(C,'finishHomeLayoutForSystemTransition')
        self.assertLess(body.index('homeLayoutAnimator = nil'),body.index('animator.stopAnimation(true)'))
        self.assertLess(body.index('homePreviewAnimationID = nil'),body.index('animator.stopAnimation(true)'))
        self.assertIn('self.homePreviewAnimationID == animationID',method(C,'performHomeLayoutMutation'))
        for name in ('startPictureInPicture','willResignActive','installFullscreenSurface'):
            self.assertIn('finishHomeLayoutForSystemTransition()',method(C,name))
        rotation=C.split('override func viewWillTransition(to size:',1)[1].split('private func applyRootFullscreenRotationDestination',1)[0]
        self.assertLess(rotation.index('inlineGeometryTransitionID = id'),rotation.index('finishHomeLayoutForSystemTransition()'))
        self.assertLess(rotation.index('finishHomeLayoutForSystemTransition()'),rotation.index('coordinator.animate(alongsideTransition:'))
    def test_touch_gate_and_native_size_preserved(self):
        self.assertIn('homePreviewAnimationID == nil',method(C,'refreshInlineInteraction'))
        self.assertIn('stack.spacing = stackSpacing',C)
        self.assertIn('private var stackSpacing: CGFloat { 24 }',C)
        self.assertIn('host.sizingOptions = [.intrinsicContentSize]',method(C,'makeDerPlayConnectionPanel'))
        self.assertIn('self.homeDashboardHost?.view.layoutIfNeeded()',method(C,'performHomeLayoutMutation'))

if __name__=='__main__': unittest.main()
