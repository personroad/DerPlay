import unittest, json
import candidate_lock as guard
from test_glass_ui import CONTROLLER, method

class FullscreenExitTests(unittest.TestCase):
    def test_live_rotation_before_inline_restore(self):
        # UIKit owns the rotation and Zoom. Check the actual exit lifecycle,
        # coordinated live handoff and geometry/touch gates, not the removed animator.
        from r299_method_migration import check_return, check_rotation
        check_return(self, CONTROLLER, method)
        check_rotation(self, CONTROLLER, method)
    def test_fallback_and_immediate_cleanup(self):
        from r299_method_migration import check_cleanup
        check_cleanup(self, CONTROLLER, method)
    def test_lock_scope(self):
        p=guard.ROOT/'DerPlay/R237-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R238-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/ReceiverViewController.swift'})
        self.assertEqual({n:new['methods'][n] for n in old['methods']},old['methods'])
        self.assertEqual(set(new['methods'])-set(old['methods']),{'hideFullscreen'})
