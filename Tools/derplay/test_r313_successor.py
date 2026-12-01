"""R313 FIFO order, reference lifetime and exact source lineage."""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
from r313_successor import ROOT, SCOPE, digest, recover_current
from r315_successor import SCOPE as R315_SCOPE, recover_current as recover_r315
from r316_successor import recover_current as recover_r316

class PendingFIFOTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_fifo_queue_storage_and_release_contract(self):
        source=(ROOT/'App/H264Surface.swift').read_text()
        self.assertIn('private struct H264PendingFIFO<Element>',source)
        self.assertIn('private var pending = H264PendingFIFO<(CMSampleBuffer, Int)>()',source)
        enqueue=source.split('func enqueue(accessUnit:',1)[1].split('func suspendForExternalOutput',1)[0]
        self.assertIn('pending.append((sample, byteCount)); pendingBytes += byteCount',enqueue)
        drain=source.split('private func drain()',1)[1].split('private func recover(',1)[0]
        self.assertIn('pending.removeFirst()',drain)
        class_start=source.index('final class H264Surface: UIView {')
        for reset in ('reset','suspendForExternalOutput'):
            start=source.index('func '+reset+'(',class_start)
            body=source[start:source.index('\n    }',start)+6]
            self.assertIn('pending.removeAll()',body)

    @unittest.skipUnless(shutil.which('swiftc'),'Swift compiler required')
    def test_executed_fifo(self):
        src=(ROOT/'App/H264Surface.swift').read_text()
        helper=src.split('private struct H264PendingFIFO<Element>',1)[1].split('// Submission telemetry',1)[0]
        smoke='''
final class Token {}
@main struct Smoke {
    static func main() {
        var q = H264PendingFIFO<Int>()
        var expected: [Int] = []
        var state: UInt64 = 17
        for i in 0..<20000 {
            state = state &* 6364136223846793005 &+ 1
            switch (state >> 32) % 13 {
            case 0: q.removeAll(); expected.removeAll()
            case 1...5:
                if !expected.isEmpty { precondition(q.removeFirst() == expected.removeFirst()) }
            default: q.append(i); expected.append(i)
            }
            precondition(q.count == expected.count && q.isEmpty == expected.isEmpty)
        }
        q.removeAll()
        for i in 0..<32 { q.append(i) }
        for i in 0..<17 { precondition(q.removeFirst() == i) }
        for i in 32..<130 { q.append(i) }
        for i in 17..<130 { precondition(q.removeFirst() == i) }
        precondition(q.isEmpty)
        var refs = H264PendingFIFO<Token>()
        weak var weakFirst: Token?
        do { let token = Token(); weakFirst = token; refs.append(token) }
        precondition(weakFirst != nil)
        _ = refs.removeFirst()
        precondition(weakFirst == nil)
        weak var weakSecond: Token?
        do { let token = Token(); weakSecond = token; refs.append(token) }
        refs.removeAll()
        precondition(weakSecond == nil && refs.isEmpty)
        print("R313 FIFO PASS: 20000 mixed operations, wrapped growth, reference release")
    }
}
'''
        with tempfile.TemporaryDirectory() as t:
            path=Path(t)/'Smoke.swift'; exe=Path(t)/'smoke'
            path.write_text('struct H264PendingFIFO<Element>'+helper+smoke)
            subprocess.run(['swiftc','-parse-as-library','-swift-version','5',str(path),'-o',str(exe)],check=True,capture_output=True)
            r=subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertIn('R313 FIFO PASS',r.stdout)
            print(r.stdout.strip())
