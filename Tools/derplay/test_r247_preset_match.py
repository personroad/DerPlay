import unittest
import json
import candidate_lock
guard = candidate_lock.for_revision('R253')
ROOT = guard.ROOT

class PresetMatchTests(unittest.TestCase):
 def test_read_only(self):
  s=(ROOT/'App/WiFiPresetStore.swift').read_text().split('static func inspectionNames',1)[1].split('static func presets()',1)[0]
  for token in ['persist(', '.set(', 'removeObject', 'selected()', 'presets()', 'Keychain']: self.assertNotIn(token,s)
  self.assertIn('return nil',s)
 def test_matching_is_exact(self):
  s=(ROOT/'App/NetworkInspectionState.swift').read_text()
  self.assertIn('utf8.elementsEqual(ssid.utf8)',s)
  self.assertIn('guard let ssid = identity?.ssid',s)
 def test_page_only(self):
  p=(ROOT/'App/NetworkInspectionPage.swift').read_text()
  self.assertIn('state.presetMatch(names: WiFiPresetStore.inspectionNames())',p)
  self.assertNotIn('WiFiPresetStore.select(',p)
 def test_lineage(self):
  parent=ROOT/'DerPlay/R246-candidate-lock.json'; old=json.loads(parent.read_text())
  self.assertEqual(json.loads((ROOT/'DerPlay/R247-candidate-lock.json').read_text())['immediate_parent_lock_sha256'],guard.digest(parent.read_bytes()))
  self.assertEqual(old['methods'],json.loads((ROOT/'DerPlay/R247-candidate-lock.json').read_text())['methods'])
  for n,h in guard.LOCK['network_inspection_files'].items():
   actual=guard.digest((ROOT/n).read_bytes())
   expected=guard.CURRENT_SOURCE_MANIFEST[n] if n in ('TDSCarKit.xcodeproj/project.pbxproj', 'docs/localization/en/Localizable.xcstrings', 'App/WiFiPresetStore.swift') else h
   self.assertEqual(actual,expected)

if __name__ == '__main__': unittest.main(verbosity=2)
