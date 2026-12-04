import json
import unittest
import candidate_lock as guard

class ConnectionRetirementTests(unittest.TestCase):
    def test_all_terminal_paths_retire_media(self):
        s=(guard.ROOT/'App/NativeReceiver.swift').read_text()
        body=s.split('private func retireControlConnection(',1)[1].split('private func receive(',1)[0]
        self.assertIn('guard connections[id] === connection else { return }',body)
        self.assertLess(body.index('connections.removeValue'),body.index('connection.cancel()'))
        self.assertIn('sessions.removeValue(forKey: id)?.media',body)
        self.assertIn('media.stop()',body)
        self.assertLess(body.index('endBrowserAudioRouteSession(media.browserAudioRouteID)'), body.index('media.stop()'))
        self.assertEqual(s.count('self.retireControlConnection(connection, id: id)'),3)
        self.assertNotIn('connection.cancel(); self.connections.removeValue',s)
    def test_lock_lineage(self):
        p=guard.ROOT/'DerPlay/R234-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/"DerPlay/R235-candidate-lock.json").read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/NativeReceiver.swift'})
