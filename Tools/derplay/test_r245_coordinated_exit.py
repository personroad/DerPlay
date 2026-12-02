"""Static UIKit integration checks; not device animation tests."""
import json, unittest
import candidate_lock
guard = candidate_lock.for_revision('R253')
from test_glass_ui import CONTROLLER, method

class CoordinatedExitTests(unittest.TestCase):
    def test_exit_geometry_in_native_animation_not_completion(self):
        # The actual renderer must return inside UIKit's alongside callback,
        # not only at dismissal completion. Visual playback still needs a device.
        from r299_method_migration import check_return
        check_return(self, CONTROLLER, method)
    def test_target_layout_and_live_renderer(self):
        from r299_method_migration import check_return
        check_return(self, CONTROLLER, method)
        body=method(CONTROLLER,'prepareNativeZoomReturn')
        for x in ('snapshotView','removeFromSuperview','UIView.animate','restartCarPlay','hideFullscreen()'):
            self.assertNotIn(x,body)
    def test_cancel_restores_fullscreen_and_invalidates_id(self):
        from r299_method_migration import check_cancel
        check_cancel(self, CONTROLLER, method)
    def test_lineage_protects_passed_paths(self):
        p=guard.ROOT/'DerPlay/R244-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R245-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]},{'App/ReceiverViewController.swift'})
        self.assertEqual({n for n in old['methods'] if old['methods'][n]!=new['methods'][n]},{'viewWillTransition'})
        for n in guard.METHODS: guard.check_method(self,n,CONTROLLER,method)
