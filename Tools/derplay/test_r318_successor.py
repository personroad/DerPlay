"""Current bounded local delivery and renderer queue checks; R318 staging is retired."""
from current_source_integrity import ROOT
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


class LocalDeliveryBudgetTests(unittest.TestCase):
    def test_current_source_inventory(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_admission_and_simple_renderer_queue(self):
        receiver = (ROOT / 'App/NativeReceiver.swift').read_text()
        body = receiver.split('media.onVideo =', 1)[1].split('state.media = media', 1)[0]
        for output in ('self.videoOutput.append', 'self.zeeho62.append', 'self.zeeho.append', 'self.ninebot.append', 'output.append', 'self.tailing.append', 'self.carLife.append', 'self.carLink.append'):
            self.assertLess(body.index(output), body.index('guard self.localVideoEnabled else { return }'))
        ordered = [
            'guard self.localDeliveryBudget.canAdmit(deliveryBytes)',
            'self.localDeliveryBudget.canResume(deliveryBytes, keyframe: keyframe)',
            'self.localDeliveryBudget.reserve(deliveryBytes)',
            'DispatchQueue.main.async',
            'self.isCurrentGeneration(deliveryGeneration)',
            'self.onVideo?(localUnits, codec)',
            'self.localDeliveryBudget.complete(deliveryBytes)',
        ]
        self.assertEqual([body.index(value) for value in ordered], sorted(body.index(value) for value in ordered))
        for retired in ('PreparedVideoBlock', 'shouldPrepareAhead', 'preparedBlock', 'maximumEarlyInputBytes'):
            self.assertNotIn(retired, receiver)
        surface = (ROOT / 'App/H264Surface.swift').read_text()
        enqueue = surface.split('func enqueue(accessUnit:', 1)[1].split('func suspendForExternalOutput', 1)[0]
        for token in ('guard !suspended else', 'guard !picture.isEmpty else', 'guard let format else', 'guard keyframe else { return }'):
            self.assertLess(enqueue.index(token), enqueue.index('CMBlockBufferCreateWithMemoryBlock'))
        self.assertIn('CMBlockBufferReplaceDataBytes', enqueue)
        self.assertIn('pending.append((sample, byteCount)); pendingBytes += byteCount', enqueue)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_executed_budget(self):
        receiver = (ROOT / 'App/NativeReceiver.swift').read_text()
        policy = receiver.split('private struct LocalVideoDeliveryBudget {', 1)[1].split('/// All listener/session state', 1)[0]
        smoke = r'''
@main struct Smoke {
    static func main() {
        var budget = LocalVideoDeliveryBudget()
        let mib = 1024 * 1024
        precondition(budget.canAdmit(16 * mib))
        precondition(!budget.canAdmit(-1) && !budget.canAdmit(16 * mib + 1))
        for _ in 0..<12 { budget.reserve(1) }
        precondition(!budget.canAdmit(1) && !budget.canResume(1, keyframe: true))
        for _ in 0..<7 { budget.complete(1) }
        precondition(budget.canResume(1, keyframe: true))
        precondition(!budget.canResume(1, keyframe: false))
        for _ in 0..<5 { budget.complete(1) }
        budget.reserve(8 * mib); budget.reserve(8 * mib)
        precondition(!budget.canAdmit(1))
        budget.complete(8 * mib); budget.complete(8 * mib)
        var fifo: [Int] = []; var state: UInt64 = 1234567
        for _ in 0..<20000 {
            state = state &* 6364136223846793005 &+ 1
            let bytes = Int((state >> 32) % UInt64(8 * mib + 1))
            let allowed = fifo.count < 12 && bytes <= 16 * mib - fifo.reduce(0,+)
            precondition(budget.canAdmit(bytes) == allowed)
            precondition(budget.canResume(bytes, keyframe: true) == (allowed && fifo.count < 6))
            precondition(!budget.canResume(bytes, keyframe: false))
            if allowed && state & 3 != 0 { budget.reserve(bytes); fifo.append(bytes) }
            else if !fifo.isEmpty { budget.complete(fifo.removeFirst()) }
            precondition(budget.count == fifo.count && budget.inputBytes == fifo.reduce(0,+))
        }
        while !fifo.isEmpty { budget.complete(fifo.removeFirst()) }
        precondition(budget.count == 0 && budget.inputBytes == 0)
        print("R318 current delivery budget PASS: 20000 mixed operations")
    }
}
'''
        with tempfile.TemporaryDirectory() as tmp:
            temp = Path(tmp)
            source = temp / 'Smoke.swift'
            binary = temp / 'smoke'
            source.write_text('import Foundation\nprivate struct LocalVideoDeliveryBudget {' + policy + smoke)
            subprocess.run(['swiftc', '-parse-as-library', '-swift-version', '5', str(source), '-o', str(binary)], check=True, capture_output=True)
            result = subprocess.run([str(binary)], check=True, capture_output=True, text=True)
            self.assertIn('R318 current delivery budget PASS', result.stdout)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main(verbosity=2)
