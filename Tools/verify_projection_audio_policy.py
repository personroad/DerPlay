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
require('portType == .carAudio' in policy and 'overrideOutputAudioPort(.speaker)' in policy,
        "speaker override remains limited to the virtual CarAudio route")
release = policy[policy.index("public static func deactivateSessionIfIdle"):]
require("setCategory(" not in release,
        "teardown does not overwrite the active category selected by another feature")
require("dispatchPrecondition(condition: .onQueue(renderQueue))" in policy,
        "shared session mutation asserts render-queue ownership")
