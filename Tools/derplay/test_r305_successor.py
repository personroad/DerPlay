"""Exact R305 lineage and orientation fallback source checks; not UIKit runtime."""
import json
import unittest
from r305_successor import ROOT, SCOPE, digest, recover_current
from test_glass_ui import method

class R305Tests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_recovery_waits_for_native_rotation_and_is_one_shot(self):
        source=(ROOT/'App/ReceiverViewController.swift').read_text()
        for name, generation, owner in [('abortNativeFullscreenEntry','id',''),('dismissNativeFullscreen','exitID','self.')]:
            body=method(source,name)
            before=body[:body.index('scene.requestGeometryUpdate')]
            for token in ('scene.interfaceOrientation.isLandscape',owner+'inlineGeometryTransitionID == nil',owner+'inlinePortraitRecoveryID == '+generation,owner+'inlinePortraitRecoveryRequestedID != '+generation,owner+'inlinePortraitRecoveryRequestedID = '+generation):
                self.assertIn(token,before)
        finish=method(source,'finishInlineGeometryTransition')
        sequence=['guard inlineGeometryTransitionID == id','inlineGeometryTransitionID = nil','refreshInlineInteraction()','if fullscreenContainer == nil, inlinePortraitRecoveryPending','let recoveryID = inlinePortraitRecoveryID','inlinePortraitRecoveryRequestedID != recoveryID','scene.interfaceOrientation.isLandscape','inlinePortraitRecoveryRequestedID = recoveryID','scene.requestGeometryUpdate']
        self.assertEqual([finish.index(t) for t in sequence],sorted(finish.index(t) for t in sequence))
        self.assertNotIn('requestGeometryUpdate',method(source,'showFullscreen'))
