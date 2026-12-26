#!/usr/bin/env python3
"""Portable execution of the actual PCM player-format mismatch guard.
Apple audio graph, hardware and actual node acceptance are deliberately mocked.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
s = (root/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
start = s.index('            if prefersNativePCM16, !format.isAAC, !format.isOpus {')
end = s.index('            playbackFlow.scheduled(frames: frames)', start)
guard = s[start:end]
assert guard.count('player.outputFormat(forBus: 0)') == 1
fixture = '''import Foundation
enum Common { case pcmFormatInt16, pcmFormatFloat32 }
struct AudioFormat: Equatable {
    let commonFormat: Common
    let rate: Int
    let channels: Int
    let interleaved: Bool
    func isEqual(_ other: AudioFormat) -> Bool { self == other }
}
final class Player {
    var reads = 0; var stopped = false
    let format: AudioFormat
    init(_ f: AudioFormat) { format = f }
    func outputFormat(forBus: Int) -> AudioFormat { precondition(forBus == 0); reads += 1; return format }
    func stop() { stopped = true }
}
final class Engine { var stopped = false; func stop() { stopped = true } }
struct Flow { var cleared = false; mutating func clearQueue() { cleared = true } }
final class Playback {
    var player: Player?; var engine: Engine? = Engine()
    var nativePCM16Rejected = false; var playbackGeneration = 42
    var playbackFlow = Flow(); var playing = true
    var firstTimestamp: Int? = 11; var renderedSampleTime: Int? = 12
    var feedbackLock = NSLock(); var scheduled = false
    init(_ player: Player) { self.player = player }
    func run(prefersNativePCM16: Bool, aac: Bool, opus: Bool, bufferFormat: AudioFormat) {
        guard let player else { return }
        let format = (isAAC:aac, isOpus:opus)
        let buffer = (format:bufferFormat, unused:0)
'''+guard+'''
        scheduled = true
    }
}
let layouts = [AudioFormat(commonFormat:.pcmFormatInt16,rate:44100,channels:2,interleaved:true),
               AudioFormat(commonFormat:.pcmFormatInt16,rate:48000,channels:2,interleaved:true),
               AudioFormat(commonFormat:.pcmFormatInt16,rate:48000,channels:1,interleaved:false),
               AudioFormat(commonFormat:.pcmFormatFloat32,rate:48000,channels:2,interleaved:false)]
var count=0
for pref in [false,true] { for codec in [(false,false),(true,false),(false,true)] {
 for p in layouts { for b in layouts {
    let player=Player(p); let playback=Playback(player); let engine=playback.engine!
    playback.run(prefersNativePCM16:pref,aac:codec.0,opus:codec.1,bufferFormat:b)
    let check=pref && !codec.0 && !codec.1
    let reject=check && (p.commonFormat == .pcmFormatInt16 || b.commonFormat == .pcmFormatInt16) && p != b
    precondition(player.reads == (check ? 1 : 0))
    precondition(playback.scheduled == !reject && playback.nativePCM16Rejected == reject)
    precondition(player.stopped == reject && engine.stopped == reject)
    precondition((playback.player == nil) == reject && (playback.engine == nil) == reject)
    precondition(playback.playbackGeneration == (reject ? 43 : 42))
    precondition(playback.playbackFlow.cleared == reject && playback.playing == !reject)
    precondition((playback.firstTimestamp == nil) == reject && (playback.renderedSampleTime == nil) == reject)
    count+=1
 } }
} }
print("PASS: \\(count) production PCM guard combinations; one format read per admitted PCM path, mismatch retires playback and resets feedback (mock nodes)")
'''
with tempfile.TemporaryDirectory() as d:
    p = Path(d)/'main.swift'; p.write_text(fixture)
    subprocess.run(['swift',str(p)],check=True)
