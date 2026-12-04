"""Static integration guards; not UIKit execution."""
import unittest
from pathlib import Path
S = (Path(__file__).resolve().parents[2] / 'App/ReceiverViewController.swift').read_text()
B = S.split('private func scheduleInlinePortraitRecoveryFallback', 1)[1].split('private func handleInlinePortraitRecoveryError', 1)[0]
class RecoveryTimerTests(unittest.TestCase):
    def test_each_schedule_replaces_timer_identity(self):
        self.assertLess(B.index('let fallbackID = UUID()'), B.index('inlinePortraitRecoveryFallbackID = fallbackID'))
        self.assertLess(B.index('inlinePortraitRecoveryFallbackID = fallbackID'), B.index('DispatchQueue.main.asyncAfter'))
    def test_superseded_timer_cannot_reconcile(self):
        self.assertLess(B.index('self.inlinePortraitRecoveryFallbackID == fallbackID'), B.index('self.handleInlinePortraitRecoveryError'))
    def test_current_timer_consumed_before_reconciliation(self):
        self.assertLess(B.index('self.inlinePortraitRecoveryFallbackID = nil'), B.index('self.handleInlinePortraitRecoveryError'))
