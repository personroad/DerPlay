#!/usr/bin/env python3
"""Execute the actual format transition and random-access gate with a recording renderer."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/H264Surface.swift').read_text()
transition=s[s.index('        if changed || format == nil, let sets = parameters, sets.isComplete {'):s.index('        guard !picture.isEmpty else')]
gate=s[s.index('        if awaitingKeyframe {\n            guard keyframe else'):s.index('        pending.append((sample, sampleByteCount, isPicture));')]
fixture='''import Foundation
func CWL(_ s: String, _ args: [String] = []) -> String { s }
struct Codec { let displayName = "fixture"; func isRandomAccess(_ data: Data) -> Bool { data.first == 5 } }
struct Sets { let isComplete = true }
typealias CMSampleBuffer = Int
enum SampleFailure: Error { case unallocated }
final class Renderer { var flushes = 0; func stopRequestingMediaData() {} ; func flush() { flushes += 1 } }
final class PictureStore { var resets=0; func reset() { resets += 1 } }
final class Host {
    var format: Int? = 1, parameters: Sets? = Sets(), requesting = true
    var pending = [1], pendingBytes = 1, hasEnqueuedFrame = true, checkingDisplaySince: Double? = 1
    var awaitingKeyframe = false, requests = 0
    var lastRecovery = -Double.infinity, testTime = 0.0, failSample = false, prepareCalls = 0
    let renderer = Renderer()
    let outputPictures = PictureStore()
    var onLog: ((String) -> Void)?
    var onKeyframeNeeded: ((String) -> Void)?
    init() { onKeyframeNeeded = { [weak self] _ in self?.requests += 1 } }
    func makeFormat(_ sets: Sets) throws -> Int { 2 }
    func ensureDisplayLayerInstalled() -> Renderer { renderer }
    func recover(reason: String) {
        pending.removeAll(); pendingBytes = 0
        awaitingKeyframe = true; lastRecovery = testTime; requests += 1
    }
    func prepareVideoSample(accessUnit: Data, picture: [Data], format: Int) throws -> (Int, Int)? {
        prepareCalls += 1
        if failSample { throw SampleFailure.unallocated }
        return (42, 1)
    }
    func receive(changed: Bool, picture: [Data]) throws -> Bool {
        let codec = Codec()
        let keyframe = picture.contains { codec.isRandomAccess($0) }
'''+transition+'''        guard !picture.isEmpty else { return false }
        guard let format else { return false }
        let accessUnit = Data()
        let now = testTime
'''+gate+'''        pending.append(sample); pendingBytes += sampleByteCount
        return true
    }
}
let h = Host()
let p = Data([1]), k = Data([5])
let first = try h.receive(changed: true, picture: [p])
precondition(h.outputPictures.resets == 1)
precondition(!first && h.awaitingKeyframe && h.requests == 1 && !h.hasEnqueuedFrame && h.checkingDisplaySince == nil)
let second = try h.receive(changed: false, picture: [p]); precondition(!second && h.requests == 1)
let third = try h.receive(changed: false, picture: [k]); precondition(third && !h.awaitingKeyframe)
let immediate = try h.receive(changed: true, picture: [k]); precondition(immediate && h.requests == 1)
let configOnly = try h.receive(changed: true, picture: []); precondition(!configOnly && h.awaitingKeyframe && h.requests == 2)
print("PASS format flush rejects dependent pictures; resumes at random access; no redundant request for in-band keyframe")
let failure = Host()
precondition(try! failure.receive(changed: false, picture: [k]))
failure.failSample = true
failure.testTime = 1
var errors = 0
do { _ = try failure.receive(changed: false, picture: [p]); fatalError("lost error") } catch { errors += 1 }
precondition(failure.awaitingKeyframe && failure.pending.isEmpty && failure.pendingBytes == 0 && failure.requests == 1)
let before = failure.prepareCalls
for _ in 0..<100 { precondition(try! !failure.receive(changed: false, picture: [p])) }
precondition(failure.prepareCalls == before)
for _ in 0..<20 { precondition(try! !failure.receive(changed: false, picture: [k])) }
precondition(failure.requests == 1 && failure.awaitingKeyframe)
failure.testTime = 1.6
do { _ = try failure.receive(changed: false, picture: [k]); fatalError("lost retry error") } catch { errors += 1 }
precondition(errors == 2 && failure.requests == 2)
failure.failSample = false
precondition(try! !failure.receive(changed: false, picture: [p]))
precondition(try! failure.receive(changed: false, picture: [k]))
precondition(!failure.awaitingKeyframe && failure.pending.count == 1)
print("PASS production sample error gate: 100 dependent frames rejected, 20 repeated failures throttled, retry and fresh IDR resume")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d); (p/'main.swift').write_text(fixture)
 subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
