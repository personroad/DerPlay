#!/usr/bin/env python3
"""Source-level regression guard for projection audio routing ownership."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
policy = (root / "App/ProjectionAudioSession.swift").read_text()
engine = (root / "Engines/CarWithin/Source/CarPlayAudio.swift").read_text()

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
require('portType == .carAudio' in engine and engine.count('!suppressLocalCarAudioReplay()') == 2,
        "native replay is guarded before and after session preparation")
require(engine.index('if let onBrowserAudio') < engine.index('!suppressLocalCarAudioReplay()'),
        "browser forwarding is independent of local replay guard")
release = policy[policy.index("public static func deactivateSessionIfIdle"):]
require("setCategory(" not in release,
        "teardown does not overwrite the active category selected by another feature")
require("dispatchPrecondition(condition: .onQueue(renderQueue))" in policy,
        "shared session mutation asserts render-queue ownership")

require("let compatible = session.category == .playAndRecord" in policy and
        "(!needsMicrophone && session.category == .playback)" in policy and
        "let mode = compatible ? session.mode : .default" in policy,
        "compatible playback and duplex categories retain mode/options across stream gaps")
require("options.insert(.allowBluetoothA2DP)" in policy and
        "options.insert(.allowBluetoothHFP)" in policy and
        "#if compiler(>=6.2)" in policy and "options.insert(.allowBluetooth)" in policy,
        "duplex route admits A2DP output and conditionally admits HFP input using the active SDK spelling")
require("session.categoryOptions != options" in policy,
        "shared audio owner repairs missing route-admission options without resetting compatible session mode")
require("session.category == .playback && playingStreams == 0" in policy,
        "auxiliary mixing does not reconfigure active projection playback")
require('AVAudioSession.routeChangeNotification' in engine and 'removeObserver(routeObserver)' in engine,
        'native route observer is installed and retired with stream')
require('AVAudioSessionRouteChangeReasonKey' in engine and 'logAudioRouteSnapshot(event: "route-change/' in engine and
        'availableInputs' in engine and 'outputChannels=' in engine,
        'route changes log reason, category/options, current ports and available input port types')
require('self.playbackGeneration == generation' in engine and engine.count('playbackGeneration &+= 1') == 2,
        'stale player completions cannot consume a replacement queue')
require('player = nil; engine = nil' in engine,
        'route recovery rebuilds the native playback graph')

require(engine.index('if let microphone, !microphoneStartRequested') < engine.index('!suppressLocalCarAudioReplay()'),
        'private microphone request is independent of local replay suppression')
require('needsMicrophone: false' in engine and engine.index('guard granted else') < engine.index('self.prepareCaptureSession()'),
        'ordinary playback does not request duplex before microphone permission')
require('ticket.claim()' in engine and '!ticket.isCancelled' in engine and 'microphone.cancelPendingActivation()' in engine,
        'retired microphone activation is cancelled before queued teardown')
stop = engine[engine.index('private func stopOnQueue()'):engine.index('final class NativeAudioDecoder')]
require('if sessionLease' in stop and 'deactivateSessionIfIdle' not in stop,
        'RTP stream retirement releases lease without deactivating the full media session')

require('AVAudioSession.interruptionNotification' in engine and 'removeObserver(interruptionObserver)' in engine,
        'native playback interruption observer is scoped to stream lifetime')
require('guard interruptionGate.allowsActivation, !playbackInterrupted, !resumeDenied, !suppressLocalCarAudioReplay()' in engine and
        'self.resumeDenied = !options.contains(.shouldResume)' in engine and
        'self.retirePlaybackGraph()' in engine,
        'native playback retires queued audio and respects interruption resume denial')
require('private let interruptionGate = MediaAudioInterruptionGate()' in (root / 'Engines/CarWithin/Source/CarPlayMediaSession.swift').read_text(), 'interruption gate survives RTP replacement')

# Compile the actual platform-independent gate and exercise replacement/denial transitions.
import subprocess, tempfile
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / 'main.swift'
    gate = engine[engine.index('final class MediaAudioInterruptionGate'):engine.index('final class CarPlayAudio')]
    source.write_text('import Foundation\n' + gate + '\nlet gate = MediaAudioInterruptionGate()\nprecondition(gate.allowsActivation)\ngate.update(began: true, mayResume: false)\nprecondition(!gate.allowsActivation)\nlet replacement = gate\ngate.update(began: false, mayResume: false)\nprecondition(!replacement.allowsActivation)\ngate.update(began: false, mayResume: true)\nprecondition(!replacement.allowsActivation)\ngate.update(began: true, mayResume: false)\ngate.update(began: false, mayResume: true)\nprecondition(replacement.allowsActivation)\n')
    subprocess.run(['swift', str(source)], check=True)
print('PASS: actual Swift interruption gate transitions')
