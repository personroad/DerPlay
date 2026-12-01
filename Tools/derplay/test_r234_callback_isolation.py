import unittest,json
import candidate_lock as guard
class CallbackIsolationTests(unittest.TestCase):
    def test_retired_callbacks(self):
        s=(guard.ROOT/'App/NativeReceiver.swift').read_text()
        self.assertIn('self.connections[id] === connection else { return }',s)
        self.assertEqual(s.count('self.isCurrentGeneration(generation) else { return }'),2)
        self.assertIn('generationLock.lock(); generation = UUID(); generationLock.unlock()',s)
        self.assertIn('generationLock.lock(); defer { generationLock.unlock() }',s)
    def test_lock_scope(self):
        p=guard.ROOT/'DerPlay/R233-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R234-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/NativeReceiver.swift'})
