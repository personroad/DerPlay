"""Source integration checks: system PiP restoration retains live presentation."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
C = (ROOT/'App/ReceiverViewController.swift').read_text()
P = (ROOT/'App/CarPlayPictureInPicture.swift').read_text()
class PiPRestoreTests(unittest.TestCase):
    def test_delegate_acknowledges_actual_restore(self):
        callback = P.split('restoreUserInterfaceForPictureInPictureStopWithCompletionHandler',1)[1].split('\n    }',1)[0]
        self.assertIn('guard acceptsStarts else { completionHandler(false); return }', callback)
        self.assertIn('completionHandler(restored && self?.acceptsStarts == true && self?.policyGeneration == generation)', callback)
        self.assertIn('var onRestore: ((@escaping (Bool) -> Void) -> Void)?', P)
    def test_return_preserves_current_presentation(self):
        binding = C.split('pictureInPicture.onRestore =',1)[1].split('\n        }',1)[0]
        self.assertIn('restorePictureInPicturePresentation(completion: completion)',binding)
        body = C.split('private func preparePictureInPictureReturnLayout()',1)[1].split('private func reconcilePictureInPicturePresentation()',1)[0]
        for token in ('guard running, displayedVideo','videoSurface.window === window','rootFullscreenMounted, rootFullscreenMask != nil','updateRootFullscreenChrome()', 'fullscreenContainer === expectedContainer','rootFullscreenMask == expectedMask','completion(true)'):
            self.assertIn(token,body)
        for token in ('hideFullscreen()', 'showFullscreen()', 'exitRootFullscreen()', 'dismissNativeFullscreen(', 'beginRootFullscreen(', 'requestGeometryUpdate(', 'rootFullscreenMask = nil', 'restoreLivePanePlacement()', 'restartCarPlay('):
            self.assertNotIn(token,body+binding)
    def test_active_layout_and_input_reconcile(self):
        body=C.split('private func reconcilePictureInPicturePresentation()',1)[1].split('@objc private func pictureInPictureTimingChanged()',1)[0]
        tokens=['guard running, displayedVideo','view.layoutIfNeeded()','layoutPersistentVideoCard()','updateFullscreenSurfaceGeometry()','refreshFullscreenInteraction()','refreshInlineInteraction()','scheduleSettledPreviewReconciliation()']
        self.assertEqual([body.index(t) for t in tokens],sorted(body.index(t) for t in tokens))
        self.assertNotIn('isUserInteractionEnabled = true',body)
        self.assertNotIn('hideFullscreen()',body)
        self.assertIn('pictureInPicture.returnedToForeground()\n        reconcilePictureInPicturePresentation()',C)
    def test_preserve_oem_and_automatic_switch(self):
        self.assertIn('pictureInPicture.setAutomatic(running && displayedVideo && pictureInPictureTiming.isOn)',C)
        self.assertIn('pictureInPicture.awaitAutomaticStart()',C)
        self.assertIn('pictureInPicture.stop(); keepAlive.stop()',C)
        self.assertIn('case .exit:\n            log("R252: OEM vehicle button requested fullscreen exit")\n            exitFullscreenAnimated()',C)
if __name__ == '__main__': unittest.main()
