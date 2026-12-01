"""R317 immutable compressed block handoff: source ordering and exact lineage."""
import json, unittest
from r317_successor import ROOT, SCOPE, digest, recover_current

from r318_successor import recover_current as recover_r318

class PreparedBlockTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_block_handoff_is_replaced_by_bounded_simple_delivery(self):
        receiver=(ROOT/'App/NativeReceiver.swift').read_text()
        surface=(ROOT/'App/H264Surface.swift').read_text()
        controller=(ROOT/'App/ReceiverViewController.swift').read_text()
        for source in (receiver,surface,controller):
            for retired in ('PreparedVideoBlock','preparedBlock','shouldPrepareAhead'):
                self.assertNotIn(retired,source)
        self.assertIn('private struct LocalVideoDeliveryBudget',receiver)
        self.assertIn('self.localDeliveryBudget.reserve(deliveryBytes)',receiver)
        self.assertIn('self.localDeliveryBudget.complete(deliveryBytes)',receiver)
        self.assertIn('try self.videoSurface.enqueue(accessUnit: units, codec: codec)',controller)
        self.assertIn('CMBlockBufferCreateWithMemoryBlock',surface)
