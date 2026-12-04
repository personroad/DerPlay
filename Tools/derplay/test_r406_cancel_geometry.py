"""Source-order regression, not UIKit execution."""
import unittest
from pathlib import Path
S=(Path(__file__).resolve().parents[2]/'App/ReceiverViewController.swift').read_text()
B=S.split('private func cancelNativeFullscreenDismissal(',1)[1].split('private func scheduleInlinePortraitRecoveryFallback',1)[0]
class CancelGeometryTests(unittest.TestCase):
    def test_recompute_after_exit_generation_clears(self):
        before,after=B.split('fullscreenExitRotationID = nil',1)
        self.assertIn('installFullscreenSurface(in: controller.view)',before)
        self.assertIn('updateFullscreenSurfaceGeometry(force: true)',before)
        self.assertLess(after.index('updateFullscreenSurfaceGeometry(force: true)'),after.index('controller.view.layoutIfNeeded()'))
        self.assertLess(after.index('controller.view.layoutIfNeeded()'),after.index('refreshFullscreenInteraction()'))
    def test_still_rotating_uses_existing_geometry_gate(self):
        insets=S.split('private func fullscreenVideoInsets(',1)[1].split('private func livePaneFrames(',1)[0]
        self.assertIn('fullscreenController?.geometryTransitioning != true',insets)
        gate=S.split('private func refreshFullscreenInteraction()',1)[1].split('private var localFullCanvasRasterMatches',1)[0]
        self.assertIn('!controller.geometryTransitioning',gate)
        self.assertIn('controller.geometryTransitionChanged = geometryTransitionChanged',B)
        self.assertIn('if !controller.geometryTransitioning {\n                self.updateFullscreenSurfaceGeometry()',S)
