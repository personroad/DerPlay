import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class LifecycleTests(unittest.TestCase):
    def test_lifecycle_wiring(self):
        s = (ROOT/'App/ReceiverViewController.swift').read_text()
        for token in ('private func restoreLivePanePlacement() {\n        stopLiveCards()', 'private func backgrounded() {\n        sameDevice.endMediaEvidence()\n        stopLiveCards()', 'private func willResignActive() {\n        finishHomeLayoutForSystemTransition()\n        stopLiveCards()', 'fullscreenExitRotationID = exitID\n        stopLiveCards()', 'if controller.geometryTransitioning { self.stopLiveCards() }', 'refreshLiveCards(in: container, plan: frames.touchPlan, projection: frames.projection)', 'liveCardCoordinator.stop()', 'liveCardMount.stop()', 'projection.frame(entry.region).map { safe.contains($0) } == true', 'guard liveCardControlReady, UIApplication.shared.applicationState == .active', 'self?.liveCardControlReady = false\n            self?.stopLiveCards()', 'localStartupID = nil\n        liveCardControlReady = false'):
            self.assertIn(token,s)
        active = s.split('private func becameActive() {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('updateFullscreenSurfaceGeometry()', active)
        self.assertIn('reloadVisibleSettings()', active)
        self.assertEqual(s.count('H264Surface()'),1)
        self.assertNotIn('liveCardCoordinator.replaceMusic',s)
        self.assertNotIn('liveCardCoordinator.replacePhone',s)
        self.assertNotIn('liveCardCoordinator.replaceNavigation',s)
