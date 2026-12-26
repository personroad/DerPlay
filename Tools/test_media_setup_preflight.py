#!/usr/bin/env python3
"""Static guardrails only; run test_kove450rr_source.sh on macOS for media behavior.

B05/D01: validate mixed streams before allocation, then stage resources and
serialize the reply before installing them. Actual Swift/socket behavior is
covered separately by the macOS smoke.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "App/Protocols/CarPlay/Media/CarPlayMediaSession.swift").read_text()
preflight = source[source.index("    private func preflightStreams("):source.index("    func setup(")]
setup = source[source.index("    func setup("):source.index("    private func setupStreams(")]
stage = source[source.index("    private func setupStreams("):source.index("    private func makeMediaListener(")]
history = source[source.index("    final class VerifiedMediaStreams"):source.index("    private let queue:")]
stop = source[source.index("    func stop()"):source.index("    func feedback()")]

# The shape and full-batch validation gates precede any listener/sink creation.
assert "if let rawStreams = values[\"streams\"]" in setup
assert "guard let streams = rawStreams as? [[String: Any]]" in setup
assert "return try setupStreams(preflightStreams(streams))" in setup
commit = stage.index("for activate in install { activate() }")
assert stage.index("let reply = try PropertyListSerialization.data") < commit
for operation in ("audio.updateValue(", "output.start(", "setupMap(id, listener:", "setupScreen(id, listener:"):
    assert stage.rfind("install.append {", 0, stage.index(operation)) >= 0, operation
assert stage.index("try CarPlayAudio(") < commit
assert stage.index("try makeMediaListener()") < commit
assert setup.index("let reply = try PropertyListSerialization.data") < setup.index("self.timing = timing")
for mutation in ("rememberScreenID(", "makeMediaListener(", "CarPlayAudio(",
                 "audio.removeValue(", "setupScreen(", "setupMap(", "stopMap(",
                 "stopVideoSource(", "audioPolicy.makePlaybackFlow("):
    assert mutation not in preflight, mutation

# Keep audio-disabled rejection identical, including supported audio formats.
assert "if [100, 101, 102].contains(type.intValue), audioEnabled {" in preflight
assert 'ProtocolError.malformed(CWL("不支持的媒体流类型 {1}"' in preflight
for field in ('type', 'streamConnectionID', 'audioFormat'):
    assert f'integer(stream["{field}"])' in preflight, field
assert "CFGetTypeID(number) == CFNumberGetTypeID()" in source
assert 'case "c", "C", "s", "S", "i", "I", "l", "L", "q", "Q": return number' in source
assert 'guard let port = integer(rawTimingPort), (0...65535).contains(port.intValue)' in setup

# The history bound/reuse rule includes pending IDs without claiming them.
assert "!screenIDs.contains(id), !pending.contains(id)" in history
assert "screenIDs.count + pending.count < 4096" in history
assert "try verifiedStreams.checkScreenID(id, reserving: pendingIDs)" in preflight
assert "let currentID = type.intValue == 111 ? secondaryID : mainID" in preflight
assert preflight.index("if currentID != id") < preflight.index("pendingIDs.insert(id)")

# Legacy video-only stop cannot release a shared system audio owner; sessions
# that ever negotiated audio still clean up after stopping actual streams.
assert "hadAudio = true" in stage
assert "if hadAudio { hadAudio = false; ProjectionAudioSession.endMediaSession(" in stop
assert stop.index("audio.values.forEach") < stop.index("ProjectionAudioSession.endMediaSession(")
assert "verifiedStreams == nil || hadAudio" not in stop
print("PASS: SETUP validation and staged socket/codec installation ordering, numeric checks, screen reservations and video-only teardown (static only)")
