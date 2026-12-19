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
require('portType == .carAudio' in engine and engine.count('guard !suppressLocalCarAudioReplay()') == 2,
        "native replay is guarded before and after session preparation")
require(engine.index('if let onBrowserAudio') < engine.index('guard !suppressLocalCarAudioReplay()'),
        "browser forwarding is independent of local replay guard")
release = policy[policy.index("public static func deactivateSessionIfIdle"):]
require("setCategory(" not in release,
        "teardown does not overwrite the active category selected by another feature")
require("dispatchPrecondition(condition: .onQueue(renderQueue))" in policy,
        "shared session mutation asserts render-queue ownership")

require("let compatible = session.category == .playAndRecord" in policy and
        "(!needsMicrophone && session.category == .playback)" in policy and
        "if !compatible {" in policy,
        "compatible playback and duplex categories retain mode/options across stream gaps")
require("session.category == .playback && playingStreams == 0" in policy,
        "auxiliary mixing does not reconfigure active projection playback")
require('AVAudioSession.routeChangeNotification' in engine and 'removeObserver(routeObserver)' in engine,
        'native route observer is installed and retired with stream')
require('self.playbackGeneration == generation' in engine and engine.count('playbackGeneration &+= 1') == 2,
        'stale player completions cannot consume a replacement queue')
require('player = nil; engine = nil' in engine,
        'route recovery rebuilds the native playback graph')
