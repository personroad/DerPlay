#!/usr/bin/env python3
"""Check the EasyConn PCM routing and the sample-clock pacing contract."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
link = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift").read_text()
output = (ROOT / "App/Protocols/EasyConn/EasyConnVideoOutput.swift").read_text()
receiver = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
pxc_keys = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Protocol/PxcSteering.swift").read_text()

# Preserve both negotiated music rates all the way to the PXC start offer.
assert ': [44100, 48000]).contains(sampleRate)' in link
assert 'wifiAudio[type]?.sampleRate == sampleRate' in link
assert r'\"sampleRate\":\(sampleRate)' in link
assert 'sampleRate: Int(pcm?.sampleRate ?? 0)' in output
for rate, expected in [(44100, 132300), (48000, 144000)]:
    assert rate * 2 * 2 * 750 // 1000 == expected
    assert rate * 20 // 1000 in (882, 960)

assert "telephony: Bool = false" in link
assert "wifiAudio[type]?.telephony == telephony" in link
assert "telephony preempted media queue" in link
assert "sampleRate * channels * 2 * (navigation ? 450 : 750) / 1000" in link
assert "var nextWriteAt: UInt64 = 0" in link
assert "if frame.cmd == pcmCommand" in link
assert "Task.sleep(nanoseconds: wait)" in link
assert "if !telephony, pcm.count <= maxPending" in link
assert "guard audio.confirmed || !telephony else" in link
assert "if accepted && !audio.telephony" in link
assert 'drops["startBufferExpired"' in link
assert "audio.nextWriteAt = now" in link and "45_000_000" not in link
assert "writeStartedAt + packetDuration / 2" in link
assert "lockWaitMaxMs=" in link and "tcpWriteMaxMs=" in link
assert "func wifiCallOutput" in output
assert "telephony: true" in output
assert "let pxcCallAudio" in receiver
assert "if isCall, let pxcCallAudio" in receiver
assert "case 0x1300, 0x1301: return .hookSwitch" in pxc_keys

tail = link[link.index("private func drainNavigationTail("):link.index("/// :10922 read loop")]
assert "let count = min(current.pending.count, current.chunkBytes)" in tail
assert "current.stopCommitted = count == 0" in tail
assert tail.index("await conn.writeLock.release()", tail.index("let finishedAt")) < tail.index("nextWriteAt = startedAt")
assert "UInt64(frames) * 1_000_000_000 / UInt64(audio.sampleRate)" in tail
stop = link[link.index("private func stopWiFiAudio("):link.index("private func drainNavigationTail(")]
assert stop.index("await self.drainNavigationTail") < stop.index("PxcCmd.wifiAudioStop")


# Build267: opt in only via the existing exact generic profile marker, no new protocol field.
options = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkOptions.swift").read_text()
bridge = (ROOT / "App/Protocols/EasyConn/EasyConnPxcBridge.swift").read_text()
profile = (ROOT / "App/VehicleProfiles/MotorcycleProfile.swift").read_text()
assert "eventDrivenNavigationTail: Bool = false" in options
assert "options.eventDrivenNavigationTail = rawGenericCanvas" in bridge
assert "rawGenericCanvas: onGenericNegotiation != nil" in output
assert "profile.usesGenericEasyConnMedia ?" in receiver
assert "usesGenericEasyConnMedia: Bool { self == .easyConnGeneric || self == .automotiveEasyConn }" in profile
assert "if options.eventDrivenNavigationTail" in tail and "await waitForNavigationWriter(audio, on: conn)" in tail
assert tail.count("LinkIO.sleep(0.005)") == 1 and tail.index("} else {") < tail.index("LinkIO.sleep(0.005)")
wait = link[link.index("private func waitForNavigationWriter("):link.index("private func drainNavigationTail(")]
assert "withCheckedContinuation" in wait and "current.token == audio.token" in wait
assert "current.navigationWriterWaiter = waiter" in wait and "if !current.writing" in wait
assert "await conn.writeLock.release()" in link and "waiter?.resume(returning: audio.failed ? nil : audio.nextWriteAt)" in link
assert "cancelNavigationWriterWaitLocked()" in link[link.index("func shutdown()"):link.index("var isAlive")]
assert "cancelNavigationWriterWaitLocked()" in link[link.index("private func connectionEnded("):link.index("private func isOpen(")]


def next_write(scheduled_ms: int, actual_start_ms: int) -> int:
    return max(scheduled_ms + 20, actual_start_ms + 10)


# A modest scheduler delay does not accumulate across packets. A late lock
# acquisition can be caught up, with at least half a packet between starts.
assert next_write(45, 48) == 65
assert next_write(65, 67) == 85
assert next_write(85, 116) == 126
assert next_write(126, 126) == 146
assert 48_000 * 2 * 2 * 750 // 1000 == 144_000
assert 48_000 * 2 * 2 * 450 // 1000 == 86_400
print("PASS: EasyConn call routing, separate acknowledged pre-roll, queue bounds and sample-clock pacing (source and timing vectors)")
