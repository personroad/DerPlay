"""Source integration checks; UIKit runtime and HID delivery require devices."""
import unittest
from pathlib import Path
C=(Path(__file__).resolve().parents[2]/'App/ReceiverViewController.swift').read_text()
def method(name):
    return C.split('private func '+name+'(',1)[1].split('\n    private func ',1)[0]
class UnifiedRootTests(unittest.TestCase):
    def test_local_route_precedes_modal_creation(self):
        body=method('showFullscreen')
        self.assertIn('(usesLocalPhoneGeometry && !canUseSettledLocalNativeZoom(mask: mask)) {\n            beginRootFullscreen(mask: mask)\n            return\n        }',body)
        self.assertNotIn('beginLocalZoomOrientation(entryID',body)
    def test_same_orientation_animates_existing_card_and_waits(self):
        body=method('animateRootCardWithoutRotation')
        for token in ('UIAccessibility.isReduceMotionEnabled','mountRootFullscreen()','unmountRootFullscreen()','inlineVideoContainer.convert','UIView.animate','self.rootCardAnimationID == id','self.rootCardAnimationID = nil'):
            self.assertIn(token,body)
        self.assertNotIn('H264Surface()',body)
        self.assertIn('rootCardAnimationID == nil',method('settleRootFullscreen'))
    def test_home_touch_only_after_root_state_clear(self):
        settle=method('settleRootFullscreen')
        self.assertLess(settle.index('rootFullscreenMask = nil'),settle.index('refreshInlineInteraction()'))
        self.assertIn('inlinePortraitRecoveryPending = false',settle)
        self.assertIn('rootFullscreenMask == nil && rootCardAnimationID == nil',method('refreshInlineInteraction'))
    def test_root_canvas_uses_real_destination(self):
        body=method('entryFullscreenDestinationReady')
        for token in ('rootFullscreenMounted','container === inlineVideoContainer','rootViewportMatches(mask)','matchesFullWindowDestination'):
            self.assertIn(token,body)
