"""Verify the real Build255 gate coverage in the Build256 single-Mac graph."""
import json
import re
import unittest
from pathlib import Path
from test_changed_regressions import select,groups,GROUPS
from verify_ci256_results import MANIFEST
R=Path(__file__).resolve().parents[1]
class Tests(unittest.TestCase):
    def test_selection(self):
        self.assertEqual(select(['README.md']),[])
        self.assertEqual(select(['App/DerPlay/Views/Example.swift']),['ui'])
        self.assertEqual(select(['Modules/Unknown.swift']),list(GROUPS))
        self.assertEqual(groups(''),list(GROUPS))
    def test_gates(self):
        s=(R/'.github/workflows/ios-build.yml').read_text()
        jobs=s.split('\njobs:\n',1)[1]
        self.assertEqual(re.findall(r'^  (\w+):$',jobs,re.M),['preflight','build','summary'])
        pre,mac,summary=re.split(r'^  (?:build|summary):\n',jobs,flags=re.M)
        self.assertIn('runs-on: ubuntu-latest',pre)
        self.assertIn('runs-on: ubuntu-latest',summary)
        self.assertEqual(jobs.count('runs-on:'),3)
        self.assertEqual(mac.count('runs-on:'),1)
        self.assertIn('needs: preflight',mac)
        self.assertNotIn('matrix:',jobs)
        self.assertEqual(mac.count('uses: actions/checkout@'),1)
        self.assertEqual(len(MANIFEST['independent']),22)
        self.assertEqual(len(MANIFEST['f04']),19)
        # Functional IDs are used consistently by the status writer, checkpoint and verifier.
        independent_checkpoint=mac.split('      - name: Checkpoint independent regression logs\n',1)[1].split('      - ',1)[0]
        media_checkpoint=mac.split('      - name: Checkpoint media regression logs\n',1)[1].split('      - ',1)[0]
        for group,checkpoint in [('independent',independent_checkpoint),('media',media_checkpoint)]:
            expected=list(MANIFEST[group])
            self.assertEqual(re.findall(r'^\s+build/ci/([\w-]+)\.log\*$',checkpoint,re.M),expected)
            for gate in expected:
                self.assertNotRegex(gate,r'^build[0-9]+')
                self.assertIn(f'--name {gate} ',mac)
                self.assertRegex(mac,rf'--name {gate} --timeout [0-9]+ --log build/ci/{gate}\.log ')
        self.assertIn('video-media-pipeline',MANIFEST['media'])
        self.assertEqual(len(set(MANIFEST['independent'].values())),22)
        actual=dict(re.findall(r'--name ([\w-]+) --timeout 600 --log build/ci/[^ ]+ -- python3 -u Tools/(test_[\w]+\.py)',mac))
        # Media gates use the same timeout but are independently accounted for.
        actual={k:v for k,v in actual.items() if k not in MANIFEST['media']}
        self.assertEqual(actual,MANIFEST['independent'])
        self.assertEqual(len(re.findall(r'^      - name: 独立协议门禁 · ',mac,re.M)),22)
        for gate,script in MANIFEST['independent'].items():
            self.assertTrue((R/'Tools'/script).is_file(),script)
            block=mac.split('      - name: 独立协议门禁 · '+gate+'\n')[1].split('      - ',1)[0]
            self.assertIn("!cancelled() && steps.ipa-upload.outcome == 'success'",block)
            self.assertNotIn('continue-on-error',block)
            self.assertIn('timeout-minutes: 12',block)
        f04=(R/'Tools/test_f04_regressions.sh').read_text()
        self.assertEqual(dict(re.findall(r'^\s*run_gate ([\w-]+) (.+)$',f04,re.M)),MANIFEST['f04'])
        self.assertEqual(re.findall(r'DERPLAY_F04_SHARD: ([1-4]/4)',mac),['1/4','2/4','3/4','4/4'])
        for i in range(1,5):
            block=mac.split(f'      - name: F04 完整回归分片 {i}/4\n')[1].split('      - ',1)[0]
            self.assertIn("inputs.profile == 'full'",block)
            self.assertIn(f'build/ci/f04/{i} --apple',block)
            self.assertNotIn('continue-on-error',block)
        for k in ('mac_preflight','build','media','rust','rust_full'):
            for gate in MANIFEST[k]:self.assertEqual(mac.count(f'--name {gate} '),1,gate)
        for gate in MANIFEST['portable']:self.assertEqual(pre.count(f'--name {gate} '),1,gate)
        self.assertLess(mac.index('Upload DerPlay-unsigned-ipa'),mac.index('独立协议门禁 · version'))
        self.assertIn('verify_ci256_results.py',mac)
        self.assertIn('verify_ci256_results.py',pre)
        self.assertIn('needs: [preflight, build]',summary)
        self.assertIn('cancel-in-progress: false',s)
        self.assertNotIn('DerPlay-carlink-static',s)
        self.assertIn('test "$PRIVATE_REPO" = true',pre)
if __name__=='__main__': unittest.main()
