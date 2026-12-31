#!/usr/bin/env python3
"""Execute the actual format transition and random-access gate with a recording renderer."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/H264Surface.swift').read_text()
transition=s[s.index('        if changed || format == nil, let sets = parameters, sets.isComplete {'):s.index('        guard !picture.isEmpty else')]
gate=s[s.index('        if awaitingKeyframe {\n            guard keyframe else'):s.index('        let sampleByteCount = try AnnexB.lengthPrefixedSize(of: picture, in: accessUnit)')]
fixture='''import Foundation
func CWL(_ s: String, _ args: [String] = []) -> String { s }
struct Codec { let displayName = "fixture"; func isRandomAccess(_ data: Data) -> Bool { data.first == 5 } }
struct Sets { let isComplete = true }
final class Renderer { var flushes = 0; func stopRequestingMediaData() {} ; func flush() { flushes += 1 } }
final class PictureStore { var resets=0; func reset() { resets += 1 } }
final class Host {
    var format: Int? = 1, parameters: Sets? = Sets(), requesting = true
    var pending = [1], pendingBytes = 1, hasEnqueuedFrame = true, checkingDisplaySince: Double? = 1
    var awaitingKeyframe = false, requests = 0
    let renderer = Renderer()
    let outputPictures = PictureStore()
    var onLog: ((String) -> Void)?
    var onKeyframeNeeded: ((String) -> Void)?
    init() { onKeyframeNeeded = { [weak self] _ in self?.requests += 1 } }
    func makeFormat(_ sets: Sets) throws -> Int { 2 }
    func ensureDisplayLayerInstalled() -> Renderer { renderer }
    func receive(changed: Bool, picture: [Data]) throws -> Bool {
        let codec = Codec()
        let keyframe = picture.contains { codec.isRandomAccess($0) }
'''+transition+'''        guard !picture.isEmpty else { return false }
'''+gate+'''        return true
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
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d); (p/'main.swift').write_text(fixture)
 subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
