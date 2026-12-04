"""Source integration only: normal/deferred portrait recovery watchdog."""
import unittest
from pathlib import Path
S = (Path(__file__).resolve().parents[2] / 'App/ReceiverViewController.swift').read_text()

class PreviewRecoveryTests(unittest.TestCase):
    def test_normal_exit_arms_watchdog_after_exit_gate(self):
        body = S.split('let recoveryScene = self.view.window?.windowScene',1)[1].split('private func prepareNativeZoomReturn',1)[0]
        self.assertLess(body.index('self.fullscreenExitRotationID = nil'), body.index('self.scheduleInlinePortraitRecoveryFallback(recoveryID)'))
    def test_transition_completion_rearms(self):
        body = S.split('private func finishInlineGeometryTransition',1)[1].split('func gestureRecognizer',1)[0]
        self.assertLess(body.index('inlineGeometryTransitionID = nil'),body.index('scheduleInlinePortraitRecoveryFallback(recoveryID)'))
    def test_watchdog_respects_generation_and_active_transitions(self):
        body = S.split('private func scheduleInlinePortraitRecoveryFallback',1)[1].split('private func handleInlinePortraitRecoveryError',1)[0]
        for token in ('self.inlinePortraitRecoveryID == id','self.inlinePortraitRecoveryPending','self.fullscreenContainer == nil','self.fullscreenEntryID == nil','self.fullscreenExitRotationID == nil','self.inlineGeometryTransitionID == nil','self.handleInlinePortraitRecoveryError(id, error:'):
            self.assertIn(token,body)
    def test_existing_reconciliation_before_unlock(self):
        body = S.split('private func handleInlinePortraitRecoveryError',1)[1].split('private func finishInlineGeometryTransition',1)[0]
        self.assertLess(body.index('view.layoutIfNeeded()'),body.index('inlinePortraitRecoveryPending = false'))
        self.assertLess(body.index('inlinePortraitRecoveryPending = false'),body.index('refreshInlineInteraction()'))
