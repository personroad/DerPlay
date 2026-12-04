"""Source checks only: UIKit/AVKit animation requires device validation."""
import unittest
from pathlib import Path
C=(Path(__file__).resolve().parents[2]/'App/ReceiverViewController.swift').read_text()
class PiPDestinationTests(unittest.TestCase):
    def test_prepare_before_success_even_inactive(self):
        body=C.split('private func restorePictureInPicturePresentation(',1)[1].split('private func reconcilePictureInPicturePresentation()',1)[0]
        self.assertLess(body.index('preparePictureInPictureReturnLayout()'),body.index('completion(true)'))
        self.assertIn('completion(false)',body)
        self.assertIn('DispatchQueue.main.asyncAfter',body)
    def test_layout_commit_and_actual_destination(self):
        body=C.split('private func preparePictureInPictureReturnLayout()',1)[1].split('private func restorePictureInPicturePresentation(',1)[0]
        tokens=['UIView.performWithoutAnimation','window.layoutIfNeeded()','homeVideoScroll?.layoutIfNeeded()','inlineVideoShadow.superview?.layoutIfNeeded()','layoutPersistentVideoCard()','videoSurface.superview?.layoutIfNeeded()','videoSurface.convert(videoSurface.bounds, to: window)','rect.intersects(window.bounds)']
        self.assertEqual([body.index(t) for t in tokens],sorted(body.index(t) for t in tokens))
        self.assertIn('persistentVideoHost.visibleRect(of: inlineVideoContainer) != nil',body)
        self.assertIn('fullscreenEntryID == nil, fullscreenExitRotationID == nil',body)
        self.assertNotIn('applicationState == .active',body)
        self.assertNotIn('hideFullscreen()',body)
        self.assertNotIn('requestGeometryUpdate',body)
        self.assertNotIn('asyncAfter',body)
    def test_disabled_policy_detaches_native_source(self):
        pip = (Path(__file__).resolve().parents[2]/'App/CarPlayPictureInPicture.swift').read_text()
        policy = pip.split('func setAutomatic(',1)[1].split('func awaitAutomaticStart()',1)[0]
        self.assertIn('controller?.contentSource = nil', policy)
        self.assertIn('if enabled, controller.contentSource == nil', policy)
        self.assertIn('sampleBufferDisplayLayer: surface.pictureInPictureLayer', policy)
    def test_return_reapplies_fullscreen_geometry(self):
        body = C.split('private func preparePictureInPictureReturnLayout()',1)[1].split('private func restorePictureInPicturePresentation(',1)[0]
        self.assertIn('rootOrientationMatches(mask, scene: scene)', body)
        self.assertIn('videoSurface.setPreviewInteractionViewport(nil)', body)
        self.assertIn('videoSurface.setPreviewClip(false)', body)
        self.assertIn('updateFullscreenSurfaceGeometry(force: true)', body)
        stop = C.split('pictureInPicture.onStopped =',1)[1].split('keepAlive.onLog',1)[0]
        self.assertIn('self.reconcilePictureInPicturePresentation()', stop)
    def test_early_foreground_preparation(self):
        body=C.split('@objc private func foregrounded()',1)[1].split('@objc private func backgrounded()',1)[0]
        self.assertIn('if (pictureInPicture.isActive || pipReturnCaptured), pictureInPictureTiming.isOn',body)
if __name__=='__main__': unittest.main()
