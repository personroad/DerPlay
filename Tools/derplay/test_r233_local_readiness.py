import unittest
import candidate_lock as guard
class LocalReadinessTests(unittest.TestCase):
    def test_local_only_readiness_gate(self):
        s=(guard.ROOT/'App/NativeReceiver.swift').read_text().split('private func listen(',1)[1].split('private func fail(',1)[0]
        for x in ('configuration.mayLoopBackLocally','configuration.videoOutputPort == nil','!configuration.carLifeEnabled','!delivered, let actualPort = readyPort','!waitsForRegistration || registered || timedOut','if case .add = change','if case .remove = change','readyPort = actualPort','deliverReady(false)','deliverReady(true)','self.generation == generation, self.listener === candidate'):
            self.assertIn(x,s)
        self.assertEqual(s.count('onReady?(actualPort)'),1)
        self.assertLess(s.index('delivered = true'),s.index('onReady?(actualPort)'))
    def test_lock_scope(self):
        import json
        p=guard.ROOT/'DerPlay/R232-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R233-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/NativeReceiver.swift'})
