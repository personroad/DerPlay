"""R310 exact successor and executed submission telemetry state smoke.
Submission is not display/compositor evidence; no device acceptance asserted.
"""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
from r310_successor import ROOT, SCOPE, digest, recover_r310
from r311_successor import recover_current as recover_r311
from test_glass_ui import method

class HandoffTelemetryTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_submission_observation_only(self):
        source = (ROOT/'App/H264Surface.swift').read_text()
        drain = method(source, 'drain')
        self.assertLess(drain.index('submissionRenderer.enqueue(sample)'), drain.index('handoffTelemetry.recordSubmission('))
        self.assertIn('not display evidence', drain)
        for name in ('enqueue', 'recover', 'makeFormat', 'resumeAfterBackground', 'normalized'):
            self.assertTrue(method(source, name).strip(), name)
        move = method(source, 'didMoveToSuperview')
        self.assertIn('superview != nil, !suspended', move)
        self.assertIn('handoffTelemetry.recordMove(', move)
        self.assertNotIn('flush', move)
        self.assertIn('handoffTelemetry.reset()', method(source, 'reset'))
        self.assertIn('handoffTelemetry.reset()', method(source, 'suspendForExternalOutput'))

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_executed_telemetry_state(self):
        source = (ROOT/'App/H264Surface.swift').read_text()
        helper = source.split('private struct H264HandoffTelemetry {', 1)[1].split('/// Receives complete Annex-B', 1)[0]
        smoke = '''
@main struct Smoke {
    static func main() {
        var t = H264HandoffTelemetry()
        precondition(t.recordMove(at: 1) == nil)
        precondition(t.recordSubmission(at: 2) == nil)
        precondition(t.recordMove(at: 2.125) == 1)
        let r = t.recordSubmission(at: 2.25)!
        precondition(r.id == 1 && r.gapMS == 250 && r.afterMoveMS == 125)
        precondition(t.recordSubmission(at: 3) == nil)
        precondition(t.recordMove(at: 3.125) == 2)
        precondition(t.recordMove(at: 3.25) == 3)
        let rapid = t.recordSubmission(at: 3.5)!
        precondition(rapid.id == 3 && rapid.gapMS == 500 && rapid.afterMoveMS == 250)
        precondition(t.recordMove(at: 4) == 4)
        t.reset()
        precondition(t.recordSubmission(at: 5) == nil)
        precondition(t.recordMove(at: 5.125) == 5)
        let afterReset = t.recordSubmission(at: 5.25)!
        precondition(afterReset.id == 5 && afterReset.gapMS == 250)
        t.reset()
        precondition(t.recordMove(at: 6) == nil)
        print("R310 handoff telemetry state PASS")
    }
}
'''
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp); path = tmp/'Smoke.swift'; binary = tmp/'smoke'
            path.write_text('import Foundation\nprivate struct H264HandoffTelemetry {' + helper + smoke)
            subprocess.run(['swiftc','-parse-as-library','-swift-version','5',str(path),'-o',str(binary)], check=True,capture_output=True)
            result = subprocess.run([str(binary)],check=True,capture_output=True,text=True)
            self.assertIn('R310 handoff telemetry state PASS',result.stdout)
            print(result.stdout.strip())
