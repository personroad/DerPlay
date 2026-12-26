#!/usr/bin/env python3
"""Compile and exercise the production touch queue diagnostics with deterministic timestamps."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift').read_text()
start=source.index('struct ProjectionTouchCapture {')
end=source.index('\n}', source.index('struct ProjectionTouchDiagnostics {'))
# Find the matching final brace for ProjectionTouchDiagnostics.
level=0; in_struct=False; final=None
for i in range(source.index('struct ProjectionTouchDiagnostics {'), len(source)):
    if source[i]=='{': level+=1; in_struct=True
    elif source[i]=='}':
        level-=1
        if in_struct and level==0:
            final=i+1; break
assert final
production=source[start:final]
harness=r'''
import Foundation
@main struct Main {
 static func main() {
   var diagnostics = ProjectionTouchDiagnostics()
   let capture = ProjectionTouchCapture(receivedAt: 1_000_000_000)
   let queueWaits: [UInt64] = [1, 2, 3, 4, 5, 6, 7, 8, 20].map { $0 * 1_000_000 }
   for (index, wait) in queueWaits.enumerated() {
     let enqueued = UInt64(2_000_000_000 + index * 100_000_000)
     let dequeued = enqueued + wait
     let work: UInt64 = UInt64((index + 1) * 100_000)
     diagnostics.record(.init(source: .carlife, capture: capture, callbackAt: enqueued - 500_000, enqueuedAt: enqueued),
                        dequeuedAt: dequeued, completedAt: dequeued + work,
                        hidCalls: 1, hasEventChannel: true)
   }
   let line = diagnostics.drain().first(where: { $0.contains("carlife") })!
   precondition(line.contains("receiverQueueAvgMs=6.2"), line)
   precondition(line.contains("callbackToEnqueueP50Ms=0.50"), line)
   precondition(line.contains("callbackToEnqueueP95Ms=0.50"), line)
   precondition(line.contains("receiverQueueMaxMs=20.0"), line)
   precondition(line.contains("receiverQueueP50Ms=8.00"), line)
   precondition(line.contains("receiverQueueP95Ms=>16.00"), line)
   precondition(line.contains("receiverWorkP50Ms=0.50"), line)
   precondition(line.contains("receiverWorkP95Ms=1.00"), line)
   precondition(line.contains("receiveToHIDCallP95Ms=>16.00"), line)
   precondition(line.contains("receiveToHIDCallMaxMs="), line)
   print("PASS: production touch diagnostics report deterministic percentiles, sample counts and >16ms tails")
 }
}
'''

with tempfile.TemporaryDirectory() as tmp:
    swift=Path(tmp)/'TouchDiagnostics.swift'
    swift.write_text('import Foundation\n'+production+'\n'+harness)
    binary=Path(tmp)/'touch-diagnostics-test'
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(swift),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
