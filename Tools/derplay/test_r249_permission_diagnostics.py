import unittest
from pathlib import Path
from unittest.mock import patch
import check_wifi_entitlement as check
import candidate_lock as guard
class PermissionTests(unittest.TestCase):
 def test_classification(self):
  for value,expected in [({},'absent'),({check.KEY:True},'present'),({check.KEY:False},'absent'),({check.KEY:'true'},'absent'),(None,'unknown')]:
   self.assertEqual(check.classify(value),expected)
 def test_non_mac_unknown(self):
  with patch.object(check.sys,'platform','linux'):
   self.assertEqual(check.inspect(Path('Missing.app')),'unknown')
 def test_permission_first_and_no_inference(self):
  s=(guard.ROOT/'App/NetworkInspectionPage.swift').read_text()
  self.assertLess(s.index('.info(CWL("定位授权")'),s.index('.info(CWL("系统默认网络路径")'))
  self.assertIn('UIApplication.openSettingsURLString',s)
  self.assertIn('系统未提供具体原因',s)
  self.assertIn('route(for path: Network.NWPath)',s)
