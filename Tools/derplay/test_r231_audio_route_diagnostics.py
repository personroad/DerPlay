import json, unittest
import candidate_lock as guard
class AudioRouteDiagnosticsTests(unittest.TestCase):
    def test_observation_only(self):
        s=(guard.ROOT/'App/ReceiverViewController.swift').read_text()
        body=s.split('@objc private func airPlayAudioRouteChanged(',1)[1].split('private func resetAirPlayProgress',1)[0]
        for key in ('AVAudioSessionRouteChangeReasonKey','AVAudioSessionRouteChangePreviousRouteKey','observedCurrent=','session.category.rawValue','session.mode.rawValue'):
            self.assertIn(key,body)
        for key in ('setCategory(', 'setActive(', 'overrideOutputAudioPort(', '.uid'):
            self.assertNotIn(key,body)
        self.assertIn('#selector(airPlayAudioRouteChanged(_:))',s)
    def test_lock_scope(self):
        p=guard.ROOT/'DerPlay/R230-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R231-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual(old['additional_geometry_files'],new['additional_geometry_files'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/ReceiverViewController.swift'})
