import json
import unittest
import candidate_lock as guard

class LocalAudioCapabilityTests(unittest.TestCase):
    def test_local_capability_only(self):
        s=(guard.ROOT/'App/ReceiverViewController.swift').read_text()
        body=s.split('private func supportsCarPlayAudio(',1)[1].split('private let videoOutputSwitch',1)[0]
        self.assertIn('guard carPlayAudioChannelEnabled, outputMode == .browser else { return false }',body)
        self.assertIn('if outputPort != nil { return true }',body)
        self.assertIn('if modeControl.selectedSegmentIndex == 1 && !videoOutputSwitch.isOn { return true }',body)
        self.assertIn('return modeControl.selectedSegmentIndex == 0 && UIDevice.current.userInterfaceIdiom == .pad',body)
        self.assertNotIn('overrideOutputAudioPort',body)
    def test_lock_scope(self):
        p=guard.ROOT/'DerPlay/R235-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R236-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/ReceiverViewController.swift'})
