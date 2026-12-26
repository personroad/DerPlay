#!/usr/bin/env python3
"""Source-level regression guard for projection audio routing ownership."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
policy = (root / "App/ProjectionAudioSession.swift").read_text()
engine = (root / "App/Protocols/CarPlay/Media/CarPlayAudio.swift").read_text()

def require(condition, message):
    if not condition:
        raise SystemExit(f"FAIL: {message}")
    print(f"PASS: {message}")

require("prepareProjectionPlayback" in policy and "prepareProjectionPlayback" in engine,
        "projection activation is routed through the shared host owner")
require(".defaultToSpeaker" not in engine,
        "CarPlay stream does not request default-to-speaker for ordinary playback")
require("setCategory(" not in engine and "setActive(" not in engine,
        "CarPlay stream does not mutate AVAudioSession category or activation directly")
require('overrideOutputAudioPort(.speaker)' not in policy and '.defaultToSpeaker' not in policy,
        "shared owner never forces the speaker")
renderer = engine[:engine.index('private final class NativeMicrophone')]
require('portType == .carAudio' not in renderer and 'suppressLocalCarAudioReplay' not in engine,
        "native renderer does not reject a system-selected port type")
require('setPreferredInput(' not in renderer and 'overrideOutputAudioPort(' not in engine and
        'if self.preferBuiltInVoiceFallback, !ticket.isCancelled, self.interruptionGate.allowsActivation' in engine and
        'guard let lease = Self.inputPreference, lease.owner == owner' in engine and
        'guard session.preferredInput?.uid == lease.selectedUID' in engine,
        'explicit private microphone preference is scoped to capture, cancellation and ownership; no output override')
receive = engine[engine.index('private func receive(_ wire: Data)'):engine.index('private func logAudioRouteSnapshot')]
forward = receive[receive.index('if onBrowserAudio == nil { startSystemMicrophone() }'):receive.index('// SETUP admits exactly one sink')]
require('if onBrowserAudio == nil { startSystemMicrophone() }' in forward and
        'if let forward = onBrowserAudio ?? onVehicleVoice' in forward and
        'forward(buffer,' in forward and 'return' in forward and 'scheduleBuffer' not in forward and
        'prepareProjectionPlayback' not in forward and receive.index('if let forward = onBrowserAudio ?? onVehicleVoice') < receive.index('prepareProjectionPlayback'),
        "browser forwarding returns before native activation/scheduling and skips microphone")
require('AVAudioSession.mediaServicesWereResetNotification' in engine and 'removeObserver(mediaResetObserver)' in engine and
        'self.retirePlaybackGraph()' in engine[engine.index('AVAudioSession.mediaServicesWereResetNotification'):engine.index('if onBrowserAudio == nil, self.interruptionObserver')],
        "native graph and pending capture are retired on media service reset")
release = policy[policy.index("public static func deactivateSessionIfIdle"):]
require("setCategory(" not in release,
        "teardown does not overwrite the active category selected by another feature")
require("dispatchPrecondition(condition: .onQueue(renderQueue))" in policy,
        "shared session mutation asserts render-queue ownership")

require("let compatible = (session.category == .playAndRecord && !retireOwnedDuplex)" in policy and
        "(!needsMicrophone && session.category == .playback)" in policy and
        "let mode = compatible ? session.mode : .default" in policy,
        "compatible playback and duplex categories retain mode/options across stream gaps")
require("options.insert(.allowBluetoothA2DP)" in policy and
        "let hfpOption: AVAudioSession.CategoryOptions = .allowBluetoothHFP" in policy and
        "let hfpOption: AVAudioSession.CategoryOptions = .allowBluetooth" in policy and
        "#if compiler(>=6.2)" in policy,
        "duplex route admits A2DP output and conditionally admits HFP input using the active SDK spelling")
require("session.categoryOptions != options" in policy,
        "shared audio owner repairs missing route-admission options without resetting compatible session mode")
require("ProjectionHFPAdmissionOwnership" in policy and
        "bluetoothHFPAdmission.proposedChange(" in policy and
        "bluetoothHFPAdmission.commit(hfpChange)" in policy and
        "bluetoothHFPAdmission.reset()" in policy,
        "projection owner delegates HFP option lifetime to an explicit ownership state machine")
require("options.insert(.allowBluetoothA2DP)" in policy and
        "case .add: options.insert(hfpOption)" in policy and
        "case .remove: options.remove(hfpOption)" in policy,
        "playback retains HFP admission until full session retirement")
require("session.category == .playback && playingStreams == 0" in policy,
        "auxiliary mixing does not reconfigure active projection playback")
require('AVAudioSession.routeChangeNotification' in engine and 'removeObserver(routeObserver)' in engine,
        'native route observer is installed and retired with stream')
require('AVAudioSessionRouteChangeReasonKey' in engine and 'logAudioRouteSnapshot(event: "route-change/' in engine and
        'availableInputs' in engine and 'outputChannels=' in engine,
        'route changes log reason, category/options, current ports and available input port types')
require('port.portName' not in engine and 'port.uid' not in engine and 'type=\\(port.portType.rawValue)' in engine,
        'route telemetry omits endpoint names and persistent UIDs')
require('self.playbackGeneration == generation' in engine and engine.count('playbackGeneration &+= 1') == 4 and
        'playbackGeneration &+= 1; playbackFlow.clearQueue(); playing = false' in engine,
        'stale player completions cannot consume a replacement queue')
require('player = nil; engine = nil' in engine,
        'route recovery rebuilds the native playback graph')

require(receive.index('startSystemMicrophone()') < receive.index('guard interruptionGate.allowsActivation, !playbackInterrupted, !resumeDenied'),
        'private microphone request is independent of native playback admission')
require('needsMicrophone: false' in engine and engine.index('guard granted else') < engine.index('self.prepareCaptureSession()'),
        'ordinary playback does not request duplex before microphone permission')
require('ticket.claim()' in engine and '!ticket.isCancelled' in engine and 'microphone.cancelPendingActivation()' in engine,
        'retired microphone activation is cancelled before queued teardown')
stop = engine[engine.index('private func stopOnQueue()'):engine.index('final class NativeAudioDecoder')]
require('if sessionLease' in stop and 'deactivateSessionIfIdle' not in stop,
        'RTP stream retirement releases lease without deactivating the full media session')

require('AVAudioSession.interruptionNotification' in engine and 'removeObserver(interruptionObserver)' in engine,
        'native playback interruption observer is scoped to stream lifetime')
require('guard interruptionGate.allowsActivation, !playbackInterrupted, !resumeDenied' in engine and
        'self.resumeDenied = !options.contains(.shouldResume)' in engine and
        'self.retirePlaybackGraph()' in engine,
        'native playback retires queued audio and respects interruption resume denial')
require('private let interruptionGate = MediaAudioInterruptionGate()' in (root / 'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text(), 'interruption gate survives RTP replacement')

# Compile the actual platform-independent HFP ownership state machine and exercise
# owner-added versus pre-existing host options across duplex-to-playback transitions.
import subprocess, tempfile
hfp = policy[policy.index("struct ProjectionHFPAdmissionOwnership"):policy.index("/// Shared Apple audio-session owner")]
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / 'hfp.swift'
    test = [
        'import Foundation', hfp,
        'var owned = ProjectionHFPAdmissionOwnership()',
        'precondition(owned.proposedChange(needsMicrophone: true, optionAlreadyPresent: false) == .add)',
        'owned.commit(.add)',
        'precondition(owned.ownsAdmission)',
        'precondition(owned.proposedChange(needsMicrophone: true, optionAlreadyPresent: true) == .none)',
        'precondition(owned.proposedChange(needsMicrophone: false, optionAlreadyPresent: true) == .none)',
        'owned.recordDuplexCategoryChange()',
        'precondition(!owned.mayRetireDuplexCategory)',
        'owned.markRetired()',
        'precondition(owned.mayRetireDuplexCategory)',
        'precondition(owned.proposedChange(needsMicrophone: false, optionAlreadyPresent: true) == .remove)',
        'owned.markActive()',
        'precondition(owned.proposedChange(needsMicrophone: false, optionAlreadyPresent: true) == .none)',
        'owned.markRetired()',
        'owned.commit(.remove)',
        'precondition(!owned.ownsAdmission)',
        'precondition(owned.proposedChange(needsMicrophone: false, optionAlreadyPresent: false) == .none)',
        'var hostOwned = ProjectionHFPAdmissionOwnership()',
        'precondition(hostOwned.proposedChange(needsMicrophone: true, optionAlreadyPresent: true) == .none)',
        'precondition(!hostOwned.ownsAdmission)',
        'hostOwned.markRetired()',
        'precondition(!hostOwned.mayRetireDuplexCategory)',
        'precondition(hostOwned.proposedChange(needsMicrophone: false, optionAlreadyPresent: true) == .none)',
        'precondition(!hostOwned.ownsAdmission)',
        'var failedApply = ProjectionHFPAdmissionOwnership()',
        'precondition(failedApply.proposedChange(needsMicrophone: true, optionAlreadyPresent: false) == .add)',
        'precondition(failedApply.proposedChange(needsMicrophone: false, optionAlreadyPresent: true) == .none)',
        'var reset = ProjectionHFPAdmissionOwnership()',
        'precondition(reset.proposedChange(needsMicrophone: true, optionAlreadyPresent: false) == .add)',
        'reset.reset()',
        'precondition(reset.proposedChange(needsMicrophone: false, optionAlreadyPresent: true) == .none)',
        'print("PASS: actual Swift HFP ownership adds/releases only projection-owned option; preserves pre-existing host option")',
    ]
    source.write_text('\n'.join(test) + '\n')
    subprocess.run(['swift', str(source)], check=True)

# Compile the actual platform-independent gate and exercise replacement/denial transitions.
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / 'main.swift'
    gate = engine[engine.index('final class MediaAudioInterruptionGate'):engine.index('final class CarPlayAudio')]
    source.write_text('import Foundation\n' + gate + '\nlet gate = MediaAudioInterruptionGate()\nprecondition(gate.allowsActivation)\ngate.update(began: true, mayResume: false)\nprecondition(!gate.allowsActivation)\nlet replacement = gate\ngate.update(began: false, mayResume: false)\nprecondition(!replacement.allowsActivation)\ngate.update(began: false, mayResume: true)\nprecondition(!replacement.allowsActivation)\ngate.update(began: true, mayResume: false)\ngate.update(began: false, mayResume: true)\nprecondition(replacement.allowsActivation)\n')
    subprocess.run(['swift', str(source)], check=True)
print('PASS: actual Swift interruption gate transitions')

require(engine.index('recoverStoppedPlaybackGraph()\n            #endif') < engine.index('playbackFlow.canEnqueue'), 'stopped hardware graph is retired before queue admission')
require('guard playing, engine?.isRunning != true' in engine, 'healthy graph is not retired on ordinary route notifications')
require('renderedSampleTime = nil' in stop, 'retired stream does not report stale rendered feedback')
require('input.format.isEqual(converter.inputFormat)' in engine, 'capture format mismatch retires capture instead of converting invalid input')

require('completionCallbackType: .dataRendered' in receive, 'queue accounting follows rendering rather than device playback latency')
recovery = receive[receive.index('if playing, let player, renderBacklog.shouldRecover'):receive.index('guard playbackFlow.canEnqueue')]
require(recovery.index('playbackGeneration &+= 1') < recovery.index('player.stop()') < recovery.index('playbackFlow.clearQueue()'), 'backlog reset invalidates old callbacks before stopping and rebuffering')
require('renderedSampleTime = nil' in recovery and 'firstTimestamp = packet.timestamp' in recovery, 'backlog reset reanchors RTP feedback')
require('guard active, !isRetiring' in receive and 'retirementRequested = true' in engine, 'retiring stream rejects queued packets before teardown')
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / 'main.swift'
    helpers = engine[engine.index('struct NativeRenderBacklog'):engine.index('final class CarPlayAudio')]
    source.write_text('import Foundation\n' + helpers + r"""
for rate in [8000, 16000, 24000, 32000, 44100, 48000] {
    var backlog = NativeRenderBacklog()
    let limit = rate * 3 / 4
    let packet = rate / 50
    precondition(!backlog.shouldRecover(queuedFrames: limit - packet, incomingFrames: packet, sampleRate: rate, now: 1))
    precondition(backlog.shouldRecover(queuedFrames: limit - packet + 1, incomingFrames: packet, sampleRate: rate, now: 1))
    precondition(!backlog.shouldRecover(queuedFrames: limit, incomingFrames: packet, sampleRate: rate, now: 1.5))
    precondition(backlog.shouldRecover(queuedFrames: limit, incomingFrames: packet, sampleRate: rate, now: 2))
    precondition(!backlog.shouldRecover(queuedFrames: limit, incomingFrames: 0, sampleRate: rate, now: 3))
}
var signal = NativeSignalWindow()
for value: Float in [0, 0.00001, -0.5, 0.25, .nan, .infinity] { signal.observe(value) }
precondition(signal.samples == 6 && signal.nonSilent == 2 && signal.invalid == 2 && signal.peak == 0.5)
print("PASS: actual Swift backlog recovery at six sample rates and signal aggregation")
""")
    subprocess.run(['swift', str(source)], check=True)
