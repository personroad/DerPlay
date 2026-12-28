#!/usr/bin/env python3
"""Run production scheduling and drain bodies with a recording renderer (not AVFoundation)."""
from pathlib import Path
import subprocess, tempfile
s=(Path(__file__).resolve().parents[1]/'App/H264Surface.swift').read_text()
schedule=s[s.index('        if !requesting && displayLayer.isReadyForMoreMediaData {'):s.index('        return isPicture')]
drain=s[s.index('    private func drain()'):s.index('    // Each UITouch')]
# Keep the actual scheduling/drain behavior; replace only CoreMedia observation with a counter.
a=drain.index('            if isPicture, display.status != .failed')
b=drain.index('            hasEnqueuedFrame = true',a)
drain=drain[:a]+'            if isPicture { observed += 1 }\n'+drain[b:]
fixture='''import Foundation
final class Renderer {
 var isReadyForMoreMediaData=true, received=[Int](), starts=0, stops=0, budget=Int.max
 var callback:(()->Void)?
 func enqueue(_ sample:Int) { received.append(sample); budget -= 1; if budget == 0 { isReadyForMoreMediaData=false } }
 func requestMediaDataWhenReady(on:DispatchQueue, using cb:@escaping ()->Void) { starts += 1; callback=cb }
 func stopRequestingMediaData(){ stops += 1; callback=nil }
}
final class Host {
 var observed=0
 var display:Renderer?=Renderer(), pending=[(Int,Int,Bool)](), pendingBytes=0, requesting=false, suspended=false, hasEnqueuedFrame=false
 func receive(_ sample:Int) { let displayLayer=display!; pending.append((sample,10,true)); pendingBytes += 10
'''+schedule+''' }
'''+drain+'''}
let h=Host(), r=h.display!
for i in 0..<60 { h.receive(i) }
precondition(r.received == Array(0..<60) && r.starts == 0 && r.stops == 0 && h.pendingBytes == 0)
r.isReadyForMoreMediaData=false; h.receive(60); h.receive(61)
precondition(r.starts == 1 && h.pendingBytes == 20 && h.requesting)
r.isReadyForMoreMediaData=true; r.budget=1; r.callback?()
precondition(r.received.last == 60 && h.pendingBytes == 10 && h.requesting)
r.isReadyForMoreMediaData=true; r.budget=100; r.callback?()
precondition(r.received == Array(0..<62) && h.pendingBytes == 0 && !h.requesting && r.stops == 1)
h.receive(62); precondition(r.received.last == 62 && r.starts == 1 && h.observed == 63)
print("PASS ready fast path, backpressure, FIFO, partial drain, callback retirement")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d); (p/'main.swift').write_text(fixture)
 subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
