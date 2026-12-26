#!/usr/bin/env python3
"""Compile actual local allocator and UIKit callback bodies with mock touches."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
s = (root/'App/H264Surface.swift').read_text()
methods = s[s.index('    private func allocateFingerID()'):s.rindex('\n}')].replace('override func','func')
fixture = '''import Foundation
final class UITouch: Hashable {
 static func == (a: UITouch,b: UITouch) -> Bool { a === b }
 func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}
class UIEvent {}
final class Surface {
 private var fingers: [ObjectIdentifier: (id: Int, touch: UITouch)] = [:]
 private var nextFingerID = 0
 var reports: [[Int]] = []
 func acceptsNewTouch(_ t: UITouch) -> Bool { true }
 func publish() { reports.append(fingers.values.map(\\.id).sorted()) }
''' + methods + '''
}
let s = Surface(), held = UITouch()
s.touchesBegan([held], with:nil)
for _ in 0..<1024 {
 let t = UITouch()
 s.touchesBegan([t], with:nil)
 precondition(s.reports.last!.count == 2 && Set(s.reports.last!).count == 2 && s.reports.last!.contains(0))
 s.touchesEnded([t], with:nil)
 precondition(s.reports.last! == [0])
}
let count = s.reports.count
s.touchesBegan([held], with:nil)
precondition(s.reports.count == count)
let all = Set((0..<255).map { _ in UITouch() })
s.touchesBegan(all, with:nil)
precondition(s.reports.last!.count == 256 && Set(s.reports.last!).count == 256)
let extra = UITouch()
s.touchesBegan([extra], with:nil)
precondition(s.reports.last!.count == 256)
s.touchesCancelled(all, with:nil)
precondition(s.reports.last! == [0])
s.touchesCancelled([held], with:nil)
precondition(s.reports.last!.isEmpty)
print("PASS local touch wraparound, duplicate begin, exhaustion, cancellation")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift'; p.write_text(fixture)
 subprocess.run(['swift',str(p)],check=True)
