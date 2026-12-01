import unittest, json, shutil, subprocess, tempfile
from pathlib import Path
from r319_successor import ROOT, SCOPE, digest, recover_current

class SimplifiedDeliveryTests(unittest.TestCase):
    def test_exact_replay(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_current_wiring(self):
        receiver=(ROOT/'App/NativeReceiver.swift').read_text()
        surface=(ROOT/'App/H264Surface.swift').read_text()
        controller=(ROOT/'App/ReceiverViewController.swift').read_text()
        for s in (receiver,surface,controller):
            for forbidden in ('PreparedVideoBlock','shouldPrepareAhead','preparedBlock','maximumEarlyInputBytes'):
                self.assertNotIn(forbidden,s)
        body=receiver.split('media.onVideo =',1)[1].split('state.media = media',1)[0]
        for output in ('videoOutput','zeeho62','zeeho','ninebot','tailing','carLife','carLink'):
            self.assertLess(body.index(f'self.{output}.append'),body.index('guard self.localVideoEnabled else { return }'))
        ordered=['guard self.localDeliveryBudget.canAdmit(deliveryBytes)','self.localDeliveryBudget.canResume(deliveryBytes, keyframe: keyframe)','let localUnits = prepared ?? Result','self.localDeliveryBudget.reserve(deliveryBytes)','DispatchQueue.main.async','self.isCurrentGeneration(deliveryGeneration)','self.onVideo?(localUnits, codec)','self.localDeliveryBudget.complete(deliveryBytes)']
        self.assertEqual(sorted(body.index(v) for v in ordered),[body.index(v) for v in ordered])
        enqueue=surface.split('func enqueue(accessUnit:',1)[1].split('func suspendForExternalOutput',1)[0]
        for guard in ('guard !suspended else','guard !picture.isEmpty else','guard let format else','guard keyframe else { return }'):
            self.assertLess(enqueue.index(guard),enqueue.index('CMBlockBufferCreateWithMemoryBlock'))
        self.assertIn('CMBlockBufferReplaceDataBytes',enqueue)
        self.assertIn('try self.videoSurface.enqueue(accessUnit: units, codec: codec)',controller)
    @unittest.skipUnless(shutil.which('swiftc'),'Swift compiler required')
    def test_live_budget(self):
        from test_r318_successor import LocalDeliveryBudgetTests
        LocalDeliveryBudgetTests().test_executed_budget()
