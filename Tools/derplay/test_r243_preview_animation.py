"""Source integration guards; no UIKit runtime available in Linux."""
import json, unittest
import candidate_lock
guard = candidate_lock.for_revision('R253')
from test_glass_ui import CONTROLLER, method

class PreviewAnimationTests(unittest.TestCase):
    def test_only_changed_ratio_replaces_constraints(self):
        body = method(CONTROLLER, 'updateVideoAspect')
        self.assertLess(body.index('guard changed else'), body.index('videoHeight.isActive = false'))
        self.assertEqual(body.count('multiplier: aspect'), 1)
        self.assertIn('multiplier: aspect', body)
        # The full-width row follows the chosen presentation aspect.
        self.assertIn('let aspect = presentation.rowAspect', body)
        inline = method(CONTROLLER, 'updateInlineSurfaceGeometry')
        self.assertIn('homePreviewPresentation(width: target.width, height: target.height)', inline)
        self.assertIn('homePreviewPresentation(width: target.width, height: target.height)', inline)
        layout = method(CONTROLLER, 'layoutPersistentVideoCard')
        self.assertIn('target = inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)', layout)
        self.assertNotIn('fitHomePreviewContent', layout)
        self.assertIn('inlineVideoContainer.bounds =', layout)
        self.assertIn('inlineVideoConstraints.allSatisfy({ $0.isActive })', inline)
    def test_automatic_visible_home_scope(self):
        body = method(CONTROLLER, 'updateVideoAspect')
        body += CONTROLLER.split('private var homeDashboardCanAnimateContent:',1)[1].split('private func performHomeLayoutMutation',1)[0]
        for token in ('!rootFullscreenMounted', 'presentedViewController == nil', 'fullscreenContainer == nil', 'fullscreenEntryID == nil', 'fullscreenExitRotationID == nil', 'viewIfLoaded?.window != nil', 'UIApplication.shared.applicationState == .active', '!UIAccessibility.isReduceMotionEnabled'):
            self.assertIn(token, body)
    def test_animate_common_ancestor_and_keep_immediate_path(self):
        body = method(CONTROLLER, 'updateVideoAspect')
        transaction = method(CONTROLLER, 'performHomeLayoutMutation')
        self.assertLess(transaction.index('view.layoutIfNeeded()'), transaction.index('let applyLayout'))
        self.assertLess(transaction.index('mutation()', transaction.index('let applyLayout')), transaction.index('self.view.layoutIfNeeded()'))
        self.assertIn('UIViewPropertyAnimator(duration: 0.38', transaction)
        self.assertIn('performHomeLayoutMutation(animated: animate, commit)', body)
        self.assertIn('self.videoHeight.isActive = false', body)
        self.assertIn('updateInlineSurfaceGeometry()', body)
        self.assertIn('applyLayout()', transaction)
        for forbidden in ('snapshotView', 'restartCarPlay(', 'videoSurface.reset(', 'addSubview('):
            self.assertNotIn(forbidden, body)
    def test_automatic_restart_reaches_layout_path(self):
        body = method(CONTROLLER, 'restartCarPlay')
        self.assertLess(body.index('self.restartingAutomatically = true'), body.index('self.toggleReceiver()'))
        self.assertIn('updateVideoAspect()', method(CONTROLLER, 'toggleReceiver'))
    def test_lock_lineage(self):
        path = guard.ROOT / 'DerPlay/R242-candidate-lock.json'
        old = json.loads(path.read_text()); new = json.loads((guard.ROOT / "DerPlay/R243-candidate-lock.json").read_text())
        self.assertEqual(guard.digest(path.read_bytes()), new['immediate_parent_lock_sha256'])
        self.assertEqual(old['historical_lock_sha256'], new['historical_lock_sha256'])
        self.assertEqual({n for n in old['files'] if old['files'][n] != new['files'][n]}, {'App/ReceiverViewController.swift'})
        self.assertEqual(old['methods'], {n:new['methods'][n] for n in old['methods']})
        guard.check_method(self, 'updateVideoAspect', CONTROLLER, method)
