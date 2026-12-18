#!/usr/bin/env python3
"""Static guardrails only; run test_kove450rr_source.sh on macOS for media behavior.

B05/D01: malformed mixed stream requests must not allocate/retire a listener or
claim a verified screen ID during validation. This deliberately does not claim
Swift execution, socket failures to be atomic, or actual CarPlay peer behavior.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "Engines/CarWithin/Source/CarPlayMediaSession.swift").read_text()
preflight = source[source.index("    private func preflightStreams("):source.index("    func setup(")]
setup = source[source.index("    func setup("):source.index("    private func makeMediaListener(")]
history = source[source.index("    final class VerifiedMediaStreams"):source.index("    private let queue:")]
stop = source[source.index("    func stop()"):source.index("    func feedback()")]

# The shape and full-batch validation gates precede any listener/sink creation.
assert "if let rawStreams = values[\"streams\"]" in setup
assert "guard let streams = rawStreams as? [[String: Any]]" in setup
boundary = setup.index("let requests = try preflightStreams(streams)")
for operation in ("audio.removeValue(", "CarPlayAudio(", "setupMap(id)", "setupScreen(id)"):
    assert setup.index(operation) > boundary, operation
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
assert "!CFNumberIsFloatType(number)" in source
assert 'guard let port = integer(rawTimingPort), (0...65535).contains(port.intValue)' in setup

# The history bound/reuse rule includes pending IDs without claiming them.
assert "!screenIDs.contains(id), !pending.contains(id)" in history
assert "screenIDs.count + pending.count < 4096" in history
assert "try verifiedStreams.checkScreenID(id, reserving: pendingIDs)" in preflight
assert "let currentID = type.intValue == 111 ? secondaryID : mainID" in preflight
assert preflight.index("if currentID != id") < preflight.index("pendingIDs.insert(id)")

# Legacy video-only stop cannot release a shared system audio owner; sessions
# that ever negotiated audio still clean up after stopping actual streams.
assert "hadAudio = true" in setup
assert "if hadAudio { hadAudio = false; ProjectionAudioSession.endMediaSession(" in stop
assert stop.index("audio.values.forEach") < stop.index("ProjectionAudioSession.endMediaSession(")
assert "verifiedStreams == nil || hadAudio" not in stop
print("PASS: SETUP batch preflight ordering, numeric/disabled-audio gates, screen reservations and video-only teardown (static only)")
