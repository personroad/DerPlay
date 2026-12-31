#!/usr/bin/env python3
"""Build268: actual existing RTP-to-browser clock arithmetic; source boundaries, not wire or iOS integration."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
read = lambda p: (root / p).read_text()
source = read('App/Protocols/CarPlay/Media/CarPlayAudio.swift')
method = source[source.index('    private func browserTimestamp('):source.index('    private func updateFeedback()')].replace('private func browserTimestamp','func browserTimestamp',1)
parser = read('Sources/DerPlayProtocolCore/AudioStream.swift')
assert 'authenticating: data.dropFirst(4).prefix(8)' in parser
assert 'Packet(timestamp: data.be32(4), samples: samples)' in parser
assert 'Int32(bitPattern: packet.timestamp &- lastTimestamp) <= 0' in source
assert 'timestamp &+= frames' in parser
assert 'presentationTimeNanoseconds: nil' in read('App/DerPlay/Adapters/ReceiverVideoSourceAdapter.swift')
assert 'default: break // Timing/extension records have no picture data.' in read('Sources/DerPlayProtocolCore/ScreenStream.swift')
assert 'presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid' in read('App/H264Surface.swift')
assert 'timestamp: 0, payloadBytes: payloadBytes' in read('App/Protocols/CarLife/CarLifeOutput.swift')
fixture = '''import Foundation
final class Clock {
    struct Format { let sampleRate: Int }
    let format: Format
    var browserClock: (rtp: UInt32, host: UInt64)?
    init(_ rate: Int) { format = Format(sampleRate: rate) }
''' + method + '''}
let host: UInt64 = 10_000_000
for rate in [8000,16000,24000,32000,44100,48000] {
    let clock = Clock(rate), base = UInt32.max - UInt32(rate/100)
    precondition(clock.browserTimestamp(base, arrival:host)==host)
    // 20 ms packet crosses UInt32 rollover; arrival jitter must not rewrite sample interval.
    let step = UInt32(rate/50)
    precondition(clock.browserTimestamp(base &+ step, arrival:host+90_000)==host+20_000)
    precondition(clock.browserTimestamp(base &+ step &+ step, arrival:host+91_000)==host+40_000)
    // Existing 500 ms divergence policy reanchors; this is local mapping, not native absolute PTS.
    precondition(clock.browserTimestamp(base &+ step &+ step &+ step, arrival:host+560_000)==host+560_000)
    precondition(clock.browserTimestamp(base &+ step &+ step &+ step &+ step, arrival:host+561_000)==host+580_000)
}
print("PASS existing RTP-to-local browser mapping: 6 rates, 32-bit wrap, burst jitter, existing divergence reanchor")
'''
with tempfile.TemporaryDirectory() as d:
    p = Path(d)/'main.swift'; p.write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(d)/'test')],check=True)
    subprocess.run([str(Path(d)/'test')],check=True)
