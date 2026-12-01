import unittest,json,re
import candidate_lock as guard
class SDKNames(unittest.TestCase):
 def test_qualified_network_path(self):
  s=(guard.ROOT/'App/NetworkInspectionPage.swift').read_text()
  self.assertIn('import Network\nimport NetworkExtension',s)
  self.assertIn('route(for path: Network.NWPath)',s)
  self.assertNotRegex(s,r':\s*NWPath\b')
 def test_parent(self):
  historical=json.loads((guard.ROOT/'DerPlay/R248-candidate-lock.json').read_text())
  p=guard.ROOT/'DerPlay/R247-candidate-lock.json'; old=json.loads(p.read_text())
  self.assertEqual(historical['immediate_parent_lock_sha256'],guard.digest(p.read_bytes()))
  self.assertEqual(old['methods'],historical['methods'])
  self.assertEqual(old['files'],historical['files'])
  self.assertEqual({n for n,h in old['network_inspection_files'].items() if h!=historical['network_inspection_files'][n]},{'App/NetworkInspectionPage.swift'})
