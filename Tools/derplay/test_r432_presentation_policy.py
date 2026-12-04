"""R432 source integration guards; real UIKit/AVKit behavior requires iPhone."""
import unittest
from test_glass_ui import CONTROLLER as C, GLASS as G, method
from pathlib import Path
P=(Path(__file__).resolve().parents[2]/'App/CarPlayPictureInPicture.swift').read_text()

class R432PresentationTests(unittest.TestCase):
    def test_disable_revokes_pending_and_active_pip(self):
        body=method(P,'setAutomatic')
        self.assertIn('acceptsStarts = enabled',body)
        self.assertIn('clearStartState()',body)
        self.assertIn('stopPictureInPicture()',body)
        self.assertLess(body.index('clearStartState()'), body.index('guard let controller'))
        self.assertIn('guard acceptsStarts else { return false }',method(P,'start'))
        self.assertIn('guard acceptsStarts, waitingForReadiness',method(P,'sourceMayBeReady'))
        self.assertIn('guard acceptsStarts, let controller',method(P,'awaitAutomaticStart'))
        self.assertIn('policyGeneration == generation',P)
        self.assertIn('updatePictureInPicturePolicy()\n        pictureInPicture.awaitAutomaticStart()',C)
    def test_restore_does_not_accept_wrong_destination(self):
        body=method(C,'restorePictureInPicturePresentation')
        self.assertIn('fullscreenContainer === expectedContainer',body)
        self.assertIn('rootFullscreenMask == expectedMask',body)
        self.assertIn('rootViewportMatches(mask)',body)
        self.assertIn('completion(false)',body)
        self.assertIn('completion(true)',body)
        self.assertNotIn('showFullscreen()',body)
        self.assertNotIn('hideFullscreen()',body)
    def test_audio_control_is_persisted_and_live_capability_gated(self):
        self.assertIn('carPlayAudioChannelEnabled, outputMode == .browser',method(C,'supportsCarPlayAudio'))
        self.assertIn('UserDefaults.standard.set(toggle.isOn, forKey: "carPlayAudioChannelEnabled")',method(C,'carPlayAudioChannelSwitch'))
        self.assertIn('as? Bool ?? true',C)
        self.assertIn('CWL("CarPlay音频通道")',method(C,'connectionSettingsPage'))
        self.assertNotIn('audioOutputPage()',method(C,'rootSettingsPage'))
        self.assertNotIn('makeAudioRoutePicker()',method(C,'rootSettingsPage'))
        self.assertEqual(C.count('audioEnabled: supportsCarPlayAudio(outputPort: outputPort)'),2)
    def test_frozen_viewport_and_atomic_status(self):
        self.assertIn('freezeHomeViewport()',method(C,'beginRootFullscreen'))
        self.assertIn('NSLayoutConstraint.deactivate(homeViewportConstraints)',method(C,'freezeHomeViewport'))
        self.assertIn('NSLayoutConstraint.activate(homeViewportConstraints)',method(C,'thawHomeViewport'))
        self.assertIn('thawHomeViewport()',method(C,'unmountRootFullscreen'))
        self.assertIn('frozenHomeViewportConstraints.isEmpty',method(C,'refreshDashboardStatus'))
        self.assertIn('@Published var content = Content()',G)
        status=method(C,'refreshDashboardStatus')
        self.assertIn('if glassDashboardState.content != content {',status)
        self.assertLess(status.index('performHomeLayoutMutation('),status.index('glassDashboardState.content = content'))
        self.assertLess(status.index('glassDashboardState.content = content'),status.index('invalidateIntrinsicContentSize()'))
        transaction=method(C,'performHomeLayoutMutation')
        self.assertLess(transaction.index('view.layoutIfNeeded()'),transaction.index('let applyLayout ='))
        commit=transaction.split('let applyLayout =',1)[1].split('if let animator =',1)[0]
        self.assertLess(commit.index('mutation()'),commit.index('self.view.layoutIfNeeded()'))
        self.assertIn('if homeLayoutAnimator == nil',transaction)
        self.assertIn('invalidateIntrinsicContentSize()',status)
        self.assertIn('guard !dashboardStatusRefreshPending else { return }',C)

if __name__=='__main__': unittest.main()
