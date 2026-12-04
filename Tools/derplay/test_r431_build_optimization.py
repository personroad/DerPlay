"""Guard build fixes, gate coverage and real Bash join behavior using fake tasks."""
import os, re, subprocess, tempfile, textwrap, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
W=(ROOT/'.github/workflows/build-ipa.yml').read_text()
C=(ROOT/'App/ReceiverViewController.swift').read_text()

class BuildOptimizationTests(unittest.TestCase):
    def test_reported_compile_errors(self):
        self.assertIn('private weak var homeDashboardHost: UIHostingController<DerPlayGlassDashboard>?', C)
        self.assertIn('private func makeDerPlayConnectionPanel() -> UIHostingController<DerPlayGlassDashboard>', C)
        self.assertIn('ReceiverConfiguration(address: "", ssid: "", password: "", deviceID: "")',C)
        self.assertIn('return CarPlayGeometryWire.previewOperation',C)
    def test_gates_and_timing(self):
        names=['      - name: Preflight\n','      - name: Generate project\n','      - name: Build\n',
               '      - name: Full regression and independent Swift gates\n','      - name: Package\n','      - name: Verify IPA identity and architecture\n']
        self.assertEqual([W.index(n) for n in names],sorted(W.index(n) for n in names))
        self.assertIn('COMPILER_INDEX_STORE_ENABLE=NO -showBuildTimingSummary',W)
        self.assertEqual(W.count('python3 -m unittest discover -s Tools/derplay -p "test_*.py"'),1)
        self.assertIn('swift test --filter PairSetupTests --parallel --num-workers 2 --jobs 2',W)
        self.assertIn('bash Tools/derplay/test_audio_candidates.sh',W)
        compile_paths=re.findall(r'^\s+swiftc -swift-version 5 .* -o (/tmp/derplay-[\w-]+)$',W,re.M)
        executed=re.findall(r'^\s+(/tmp/derplay-[\w-]+)$',W,re.M)
        self.assertEqual(len(compile_paths),24)
        self.assertEqual(compile_paths,executed)
    def run_lanes(self, fail):
        body=W.split('      - name: Full regression and independent Swift gates\n',1)[1].split('      - name: Package\n',1)[0].split('        run: |\n',1)[1]
        body=textwrap.dedent(body)
        # Keep actual lane structure and failure/join code; replace only expensive tasks.
        body=re.sub(r'(?m)^([ ]*)python3 -m unittest discover .+$',r'\1echo regression-ran; test "$FAIL_GATE" != regression',body)
        body=re.sub(r'(?m)^([ ]*)swiftc -swift-version 5 (.+) -o /tmp/derplay-[\w-]+$',r'\1echo compile-ran; test "$FAIL_GATE" != compile',body)
        body=re.sub(r'(?m)^([ ]*)/tmp/derplay-[\w-]+$',r'\1echo smoke-ran; test "$FAIL_GATE" != smoke',body)
        body=re.sub(r'(?m)^([ ]*)swift test .+$',r'\1echo pair-ran; test "$FAIL_GATE" != pair',body)
        body=body.replace('bash Tools/derplay/test_audio_candidates.sh > dist/audio-validation.log 2>&1','echo audio-ran > dist/audio-validation.log; test "$FAIL_GATE" != audio')
        with tempfile.TemporaryDirectory() as tmp:
            r=subprocess.run(['bash','-c',body],cwd=tmp,env=dict(os.environ,FAIL_GATE=fail),capture_output=True,text=True,timeout=15)
            self.assertIn('regression-ran',r.stdout)
            self.assertIn('compile-ran',r.stdout)
            self.assertEqual(r.returncode,0 if fail=='' else 1,r.stdout+r.stderr)
            if fail=='':
                self.assertEqual(r.stdout.count('compile-ran'),24)
                self.assertEqual(r.stdout.count('smoke-ran'),24)
                self.assertIn('pair-ran',r.stdout); self.assertIn('audio-ran',r.stdout)
            else:
                self.assertNotIn('Regression exit: 0; Swift validation exit: 0',r.stdout)
    def test_success_runs_every_lane(self):
        self.run_lanes('')
    def test_each_gate_failure_blocks_packaging(self):
        for gate in ('regression','compile','smoke','pair','audio'):
            with self.subTest(gate=gate): self.run_lanes(gate)
if __name__=='__main__': unittest.main()
