#!/usr/bin/env python3
"""Cross-check actual advertised audio profiles and portable routing policy.

--static-only checks declaration/decision wiring and does not claim runtime behavior.
The default builds the real SDK/Core Swift files (no copied production algorithm).
"""
from pathlib import Path
import argparse
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
args = argparse.ArgumentParser(description=__doc__)
args.add_argument("--static-only", action="store_true")
opts = args.parse_args()
info = (root / "App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift").read_text()
policy_path = root / "Modules/DerPlayCore/Sources/DerPlayCore/AudioPlaybackFlow.swift"
policy = policy_path.read_text()
contract = root / "Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift"
media = (root / "App/Protocols/CarPlay/Media/CarPlayMediaSession.swift").read_text()
audio = (root / "App/Protocols/CarPlay/Media/CarPlayAudio.swift").read_text()

# Review the actual advertised format table, not an assumed meaning of the
# compatibility category. Its primary profile is bidirectional while the
# alternate and media/alert profiles are output-only.
profiles = {
    (int(stream), category): (int(output, 0), int(input_, 0))
    for stream, category, output, input_ in re.findall(
        r'\((\d+),\s*"([^"]+)",\s*(0x[0-9a-fA-F]+|\d+),\s*(0x[0-9a-fA-F]+|\d+)\)', info)
}
# Inventory declared bits against the actual supported receiver format table.
# These are negotiated codec limits; do not infer iOS native output capabilities.
receiver_format = (root / "Sources/DerPlayProtocolCore/AudioStream.swift").read_text().split("public final class AudioStream")[0]
pcm = {int(bit): (int(rate), int(channels)) for bit, rate, channels in re.findall(r"(\d+):\((\d+),(\d+)\)", receiver_format)}
assert len(pcm) == 12 and set(pcm.values()) == {(rate, channels) for rate in (8000, 16000, 24000, 32000, 44100, 48000) for channels in (1, 2)}
codec_bits = {int(bit, 16) for bit in re.findall(r"0x[0-9a-fA-F]+", receiver_format)}
# No new high-bit-depth, multichannel or spatial audio capability is advertised.
assert codec_bits == {0x400000, 0x800000, 0x10000000, 0x20000000, 0x40000000}
supported_mask = sum(set(pcm) | codec_bits)
assert len(profiles) == 9
# Wireless buffered media stays AAC-LC only; PCM remains valid for other streams.
assert profiles[(102, "media")] == (0x400000 | 0x800000, 0)
assert {key for key in profiles if key[0] == 102} == {(102, "media")}
for profile, (out_mask, in_mask) in profiles.items():
    assert (out_mask | in_mask) & ~supported_mask == 0, profile
    assert in_mask & ~out_mask == 0, profile
print("PASS: 9 advertised profile masks use only 12 PCM16, 2 AAC-LC and 3 Opus negotiated format bits (static)")
assert profiles[(100, "compatibility")][1] != 0
for key in [(101, "compatibility"), (100, "media"), (100, "alert"), (102, "media")]:
    assert key in profiles and profiles[key][1] == 0, key
assert 'let ambiguousCompatibilityInput = streamType == 100 && type == "compatibility"' in policy
assert re.search(r'ambiguousCompatibilityInput = streamType == 100 && type == "compatibility"\s*&& \(dataPort \?\? 0\) > 0', policy)
assert 'let privatePlayback = inputRequested || privateType || ambiguousCompatibilityInput' in policy
# Admission to playback and capture are separate: no new mic permission.
assert 'let requested = streamType == 100 && (privateType || type == "default")' in policy
assert 'browserAvailable && !privatePlayback && !microphoneRequested ? .browser : .local' in policy
assert 'if let forward = onBrowserAudio ?? onVehicleVoice' in audio and 'prepareProjectionPlayback' in audio
assert 'setActive(' not in audio and 'setCategory(' not in audio
assert 'privatePlayback: microphone.privatePlayback' in media
assert 'microphoneRequested: microphone.requested' in media
print("PASS: actual advertised compatibility input capability and private playback wiring (static)")
# Each negotiated stream owns its decoder and playback flow; a targeted
# teardown must not clear the other stream types or end the media session.
assert 'private var audio: [Int: CarPlayAudio] = [:]' in media
assert 'playbackFlow: audioPolicy.makePlaybackFlow()' in media
assert 'self.audio.updateValue(output, forKey: streamType)?.stop()' in media
teardown = media.split('func teardown(_ body: Data)', 1)[1].split('private func stopVideoSource()', 1)[0]
assert 'audio.removeValue(forKey: type.intValue)?.stop()' in teardown
assert 'audio.removeAll()' not in teardown and 'endMediaSession' not in teardown
assert 'private var decoder: NativeAudioDecoder?' in audio
print("PASS: per-stream decoder/flow ownership and targeted teardown wiring (static)")


# Explicitly negotiated private voice may use a dedicated host sink. Browser
# subscribers cannot acquire it through the ordinary media callback.
host = (root / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
server = (root / "App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift").read_text()
assert 'if configuration.effectiveBrowserAudio, isCall || isSiri {' in host
assert 'let recipient = server.callAudioRecipient() else { return nil }' in host
assert 'stamp: stamp, recipient: recipient, isCurrent: isCurrent' in host
assert 'let isCall = streamType == 100 && voiceType == "telephony"' in media
assert 'let isSiri = streamType == 100 && voiceType == "speechrecognition"' in media
assert 'let privateVehicleVoice = isCall || isSiri' in media
assert 'guard primaryAudioSubscriber == recipient, let epoch = audioSubscribers[recipient]' in server
assert 'recipient == nil || recipient == self.primaryBrowser' in server
assert 'ticket[client.id] == current[client.id]' in server
assert 'return [recipient: epoch]' in server
assert 'server.supportsCallMicrophone(recipient: recipient) else { return nil }' in host
assert 'server.startCallMicrophone(recipient: recipient, rate: rate' in host
assert 'if client.secure, let host = headers["host"], let origin = headers["origin"]' in server
assert 'client.microphoneCapable = client.microphoneOriginAllowed && object["callMicrophone"] as? Bool == true' in server
assert 'client.id == mic.clientID, client.id == primaryBrowser' in server
assert 'payload.prefix(mic.token.count) == mic.token' in server
print("PASS: browser call/Siri downlink and HTTPS call microphone are scoped to the selected receiver (static)")

if opts.static_only:
    print("NOT RUN: production Swift routing policy runtime regression")
else:
    fixture = r"""
import Foundation
let policy = DerPlayAudioPolicy()
let ports: [Int?] = [nil, -1, 0, 1, 65535, 65536]
var count = 0
for name in ["media", "alert", "compatibility", " COMPATIBILITY ", "telephony", "speechRecognition", "default", "unknown"] {
    for stream in [100, 101, 102] {
        for port in ports {
            for input in [false, true] {
                for aac in [false, true] {
                    for channel in [1, 2] {
                        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        let knownConversation = ["telephony", "speechrecognition"].contains(n)
                        let existingCaptureRequest = stream == 100 && (knownConversation || n == "default")
                            && (input || (port ?? 0) > 0)
                        let expectedPort = existingCaptureRequest && !aac && channel == 1
                            ? port.flatMap { UInt16(exactly: $0) }.flatMap { $0 > 0 ? $0 : nil } : nil
                        let primaryCompatibility = stream == 100 && n == "compatibility" && (port ?? 0) > 0
                        let expectedPrivate = input || knownConversation || primaryCompatibility
                        let result = policy.microphone(streamType: stream, audioType: name,
                            inputRequested: input, dataPort: port, isAAC: aac, channels: channel)
                        precondition(result.requested == existingCaptureRequest)
                        precondition(result.capturePort == expectedPort)
                        precondition(result.privatePlayback == expectedPrivate)
                        for browser in [false, true] {
                            let expected: ProjectionAudioRoute = browser && !expectedPrivate && !existingCaptureRequest ? .browser : .local
                            precondition(policy.route(browserAvailable: browser, privatePlayback: result.privatePlayback,
                                microphoneRequested: result.requested) == expected)
                            count += 1
                        }
                    }
                }
            }
        }
    }
}
print("PASS: \(count) actual Swift audio privacy/route decisions; capture policy unchanged")
// Media backlog and retry state must not affect independent prompt/voice flows.
var mediaFlow = policy.makePlaybackFlow()
var promptFlow = policy.makePlaybackFlow()
var voiceFlow = policy.makePlaybackFlow()
mediaFlow.scheduled(frames: 96000)
precondition(!mediaFlow.canEnqueue(frames: 1, sampleRate: 48000))
precondition(promptFlow.canEnqueue(frames: 960, sampleRate: 48000))
precondition(voiceFlow.canEnqueue(frames: 320, sampleRate: 16000))
precondition(mediaFlow.beginPlaybackAttempt(now: 1))
precondition(!mediaFlow.beginPlaybackAttempt(now: 1))
precondition(voiceFlow.beginPlaybackAttempt(now: 1))
promptFlow.scheduled(frames: 1920)
voiceFlow.scheduled(frames: 640)
precondition(promptFlow.readyToResume(sampleRate: 48000, isAAC: false))
precondition(voiceFlow.readyToResume(sampleRate: 16000, isAAC: false))
mediaFlow.clearQueue()
precondition(promptFlow.queuedFrames == 1920 && voiceFlow.queuedFrames == 640)
precondition(!promptFlow.readyToResume(sampleRate: 48000, isAAC: false))
precondition(!voiceFlow.readyToResume(sampleRate: 16000, isAAC: false))
print("PASS: actual independent playback flows isolate queue saturation, retry and reset")
"""
    with tempfile.TemporaryDirectory() as tmp:
        main = Path(tmp) / "main.swift"
        main.write_text(fixture)
        binary = Path(tmp) / "privacy"
        subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors",
                        str(contract), str(policy_path), str(main), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)
