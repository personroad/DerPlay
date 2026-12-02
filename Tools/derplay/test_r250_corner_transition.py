"""Source integration checks, not UIKit visual tests."""
import json, unittest
import candidate_lock
guard = candidate_lock.for_revision('R253')
from test_glass_ui import CONTROLLER, method
class CornerTransitionTests(unittest.TestCase):
 def test_entry_clip_before_reparent(self):
  # R295: the native Zoom source is the actual rounded/clipped preview.
  # Visual corner interpolation still requires device acceptance.
  s=method(CONTROLLER,'showFullscreen')
  self.assertIn('controller.preferredTransition = .zoom(options: options)',s)
  self.assertIn('return self.inlineVideoContainer',s)
  self.assertIn('inlineVideoContainer.layer.cornerCurve = .continuous',CONTROLLER)
  self.assertIn('inlineVideoContainer.clipsToBounds = true',CONTROLLER)
  self.assertNotIn('UIView.animate',s)
  install=method(CONTROLLER,'installFullscreenSurface')
  self.assertIn('videoSurface.layer.cornerRadius = 0',install)
  self.assertIn('videoSurface.clipsToBounds = false',install)
 def test_both_exit_paths(self):
  # Native Zoom returns into the actual rounded clipped card. Verify both
  # coordinated and completion paths; UIKit's interpolation remains unverified.
  from r299_method_migration import check_return, check_corners
  check_return(self, CONTROLLER, method)
  check_corners(self, CONTROLLER, method)
 def test_cleanup_and_cancel(self):
  from r299_method_migration import check_cancel, check_corners
  check_cancel(self, CONTROLLER, method)
  check_corners(self, CONTROLLER, method)
 def test_scope_and_lineage(self):
  p=guard.ROOT/'DerPlay/R249-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R250-candidate-lock.json').read_text())
  self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
  self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]},{'App/ReceiverViewController.swift'})
  for n in guard.METHODS: guard.check_method(self,n,CONTROLLER,method)
