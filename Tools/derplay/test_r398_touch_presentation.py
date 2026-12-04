"""Source integration checks, never a substitute for UIKit or real HID tests."""
import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
C=(ROOT/'App/ReceiverViewController.swift').read_text()
N=(ROOT/'App/NativeReceiver.swift').read_text()
M=(ROOT/'App/CarPlayMediaSession.swift').read_text()
S=(ROOT/'App/H264Surface.swift').read_text()
def method(source,name):
    return source.split('func '+name+'(',1)[1].split('\n    }',1)[0]
class R398TouchPresentationTests(unittest.TestCase):
    def test_scroll_and_video_are_siblings_without_failure_dependency(self):
        self.assertEqual(C.count('persistentVideoHost.addSubview(inlineVideoContainer)'),1)
        self.assertIn('homeVisualContainer.addSubview(scroll); scroll.addSubview(stack)',C)
        self.assertIn('homeVisualContainer.addSubview(persistentVideoHost)',C)
        self.assertNotIn('touchOwnershipGestureRecognizer',C+S)
        self.assertNotIn('scroll.panGestureRecognizer.require(toFail:',C)
        self.assertNotIn('addSubview(inlineVideoContainer)',method(C,'mountRootFullscreen'))
        self.assertIn('hit === videoSurface || hit?.isDescendant(of: videoSurface) == true',C)
        self.assertIn('fullscreenContainer == nil',method(C,'refreshInlineInteraction'))
    def test_reset_same_surface_at_presentation_boundaries(self):
        for fn in ('installFullscreenSurface','unmountRootFullscreen','restoreInlineVideoSurface'):
            body=method(C,fn)
            self.assertIn('videoSurface.resetTouchPresentationEvidence()',body)
            self.assertIn('receiver.resetLocalTouchPresentationEvidence()',body)
        self.assertIn('func resetTouchPresentationEvidence() { lastTouchBeginReport = nil }',S)
        self.assertIn('lastInlineTouchGateReport = nil',method(C,'unmountRootFullscreen'))
    def test_reset_is_diagnostic_only_and_queue_bound(self):
        body=method(N,'resetLocalTouchPresentationEvidence')
        self.assertIn('queue.async',body)
        self.assertIn('localTouchRouteEvidence.removeAll()',body)
        for forbidden in ('touchSlots.reset','lastLocalPreviewTouchUptime','startupTouchBoundary','sendHID','requestKeyFrame'):
            self.assertNotIn(forbidden,body)
    def test_local_route_deduplicated_no_coordinates(self):
        body=method(N,'recordLocalTouchRoute')
        self.assertIn('source == "local"',body)
        self.assertIn('localTouchRouteEvidence.insert(outcome).inserted',body)
        self.assertIn('R398 local HID route:',body)
        self.assertNotIn('point.',body)
        self.assertNotIn('UUID',body)
        touch=method(N,'touches')
        for outcome in ('missing-display','startup-boundary-rejected','display-probe-blocked','no-slot-report','missing-active-media','event-send-rejected','nonempty-input-report-submitted','empty-input-report-submitted'):
            self.assertIn('"'+outcome+'"',touch)
    def test_hid_payload_and_media_selection_unchanged(self):
        touch=method(N,'touches')
        self.assertIn('self.touchSlots.update(source: source, points: points)',touch)
        self.assertIn('if let media = self.activeMedia',touch)
        self.assertIn('let sent = media.touch(contacts)',touch)
        self.assertIn('sendHID(CarPlayInfo.HID.touch, CarPlayInfo.touchReport(contacts), label: CWL("触控"))',method(M,'touch'))
        self.assertIn('blocksTouches',touch)
    def test_root_request_yields_to_active_system_rotation(self):
        body=method(C,'requestRootFullscreenGeometry')
        guard='guard inlineGeometryTransitionID == nil else { return }'
        self.assertLess(body.index(guard),body.index('scene.requestGeometryUpdate('))
        self.assertLess(body.index('self?.reconcileRootTransition(id, allowMismatch: true)'),body.index(guard))
        self.assertIn('viewIfLoaded?.window?.windowScene',method(C,'reconcileRootTransition'))
if __name__=='__main__': unittest.main()
