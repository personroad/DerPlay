"""R244 source integration checks; not a Network.framework runtime test."""
import json, unittest
import candidate_lock as guard

class LocalStartupTests(unittest.TestCase):
    def setUp(self):
        self.body=(guard.ROOT/'App/NativeReceiver.swift').read_text().split('private func listen(',1)[1].split('private func fail(',1)[0]
    def test_local_bounded_wait(self):
        self.assertIn('let registrationWait: TimeInterval = 1.5', self.body)
        self.assertIn('if waitsForRegistration && !delivered', self.body)
        self.assertIn('.now() + registrationWait',self.body)
        self.assertNotIn('.now() + 3)',self.body)
    def test_registration_and_tcp_gate(self):
        for token in ('!delivered, let actualPort = readyPort','!waitsForRegistration || registered || timedOut','if case .add = change { registered = true; deliverReady(false) }','self.generation == generation, self.listener === candidate'):
            self.assertIn(token,self.body)
    def test_duplicate_ready_and_monotonic_measurement(self):
        self.assertLess(self.body.index('guard readyPort == nil'),self.body.index('readyPort = actualPort'))
        self.assertIn('readyUptime = ProcessInfo.processInfo.systemUptime',self.body)
        self.assertIn('local registration gate elapsed_ms=',self.body)
        self.assertEqual(self.body.count('onReady?(actualPort)'),1)
    def test_lock_lineage(self):
        p=guard.ROOT/'DerPlay/R243-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R244-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]},{'App/NativeReceiver.swift'})
        guard.check_file(self,'App/NativeReceiver.swift')
