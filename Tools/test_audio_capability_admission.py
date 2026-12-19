#!/usr/bin/env python3
"""F04 host capability wiring and actual admission-predicate regression.

The Swift test extracts only the platform-independent computed property from
the real Darwin-dependent ReceiverConfiguration, and compiles it with the
production sound settings policy. It does not exercise device negotiation.
"""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--static-only", action="store_true",
                    help="Check wiring only; do not claim Swift execution.")
args = parser.parse_args()

configuration = (ROOT / "App/ReceiverConfiguration.swift").read_text()
receiver = (ROOT / "App/NativeReceiver.swift").read_text()
controller = (ROOT / "App/ReceiverViewController.swift").read_text()
factory = (ROOT / "Engines/CarWithin/Adapter/CarWithinHostFactory.swift").read_text()
provider = (ROOT / "Engines/CarWithin/Adapter/CarWithinProviderEntry.swift").read_text()
info = (ROOT / "Engines/CarWithin/Adapter/CarPlayInfoHostAdapter.swift").read_text()
engine = (ROOT / "Engines/CarWithin/Source/CarWithinEngine.swift").read_text()
media = (ROOT / "Engines/CarWithin/Source/CarPlayMediaSession.swift").read_text()

predicate, = re.findall(r"^    var effectiveBrowserAudio: Bool \{.*?^    \}", configuration, re.M | re.S)
# Declaration uses the persisted switch, with original instrument defaults.
assert "browserAudio: configuration.effectiveBrowserAudio" in receiver
assert "if configuration.effectiveBrowserAudio || sendsCarLifeAudio || pxcAudio != nil {" in receiver
assert controller.count("audioEnabled: carPlayAudioChannelEnabled") == 3
assert "self.soundSettings.carPlayAudioChannelEnabled = toggle.isOn" in controller
assert "toggle.isOn = carPlayAudioChannelEnabled" in controller
assert "ProjectionAudioAdmission" not in controller
assert "mode == self.instrumentAudioPreferenceMode" in controller
assert "outputMode.usesInstrumentWiFi && outputMode != .automotiveEasyConn" in controller
assert "InstrumentAudioPreference.save(toggle.isOn, mode: mode, defaults: .standard)" in controller
assert "InstrumentAudioPreference.enabled(mode: instrumentAudioPreferenceMode, original: originalInstrumentAudioEnabled," in controller
assert "audioRequiredForInstrument" not in controller
assert "launch(configuration)" in receiver
assert "admitted.audioEnabled" not in receiver
assert "audioEnabled: configuration.audioEnabled" in factory
assert "features: CarWithinInfoEntry.features(audio: audioEnabled), audioEnabled: audioEnabled" in provider
assert "audioEnabled: config.audioEnabled" in info
assert "audioEnabled: configuration.audioEnabled" in engine
assert "if [100, 101, 102].contains(type.intValue), audioEnabled {" in media
print("PASS: user switch declaration wiring, original instrument defaults and disabled media admission")

if args.static_only:
    print("NOT RUN: Swift predicate regression (--static-only)")
else:
    source = """import Foundation
// INSTRUMENT_POLICY
struct Configuration {
    var audioEnabled: Bool
    var browserAudio: Bool
    var videoOutputPort: UInt16?
    var carLifeEnabled = false
    struct Profile { var isExperimentalEasyConn: Bool }
    var motorcycleProfile: Profile? = nil
    var usesCarLinkAAC = false
    // ACTUAL_PREDICATE
}
var count = 0
let suite = "derplay.audio.test." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let settings = SoundSettingsStore(defaults: defaults, receivesOnPad: false)
precondition(settings.carPlayAudioChannelEnabled)
for global in [false, true] {
    for original in [false, true] {
        precondition(InstrumentAudioPreference.enabled(mode: nil, original: original, global: global, defaults: defaults) == global)
        precondition(InstrumentAudioPreference.enabled(mode: 100, original: original, global: global, defaults: defaults) == original)
    }
}
InstrumentAudioPreference.save(false, mode: 100, defaults: defaults)
InstrumentAudioPreference.save(true, mode: 101, defaults: defaults)
let reopened = UserDefaults(suiteName: suite)!
precondition(!InstrumentAudioPreference.enabled(mode: 100, original: true, global: true, defaults: reopened))
precondition(InstrumentAudioPreference.enabled(mode: 101, original: false, global: false, defaults: reopened))
precondition(!InstrumentAudioPreference.enabled(mode: 102, original: false, global: true, defaults: reopened))
print("PASS: original instrument defaults, independent persisted overrides and ordinary switch isolation")
for requested in [false, true] {
    settings.carPlayAudioChannelEnabled = requested
    for pad in [false, true] {
        let restored = SoundSettingsStore(defaults: defaults, receivesOnPad: pad)
        precondition(restored.carPlayAudioChannelEnabled == requested)
        for output in ProjectionSoundOutput.allCases {
            restored.select(output)
            for browser in [false, true] {
                for port in [nil, 1234] as [UInt16?] {
                    let config = Configuration(audioEnabled: restored.carPlayAudioChannelEnabled, browserAudio: browser, videoOutputPort: port)
                    precondition(config.audioEnabled == requested)
                    precondition(config.effectiveBrowserAudio == (requested && browser && port != nil))
                    count += 1
                }
            }
        }
    }
}
// Explicitly toggle the configuration after its browser preference was stored.
// No stale browser advertisement or callback should survive capability/port loss.
var config = Configuration(audioEnabled: true, browserAudio: true, videoOutputPort: 1234)
precondition(config.effectiveBrowserAudio)
config.audioEnabled = false
precondition(!config.effectiveBrowserAudio)
config.audioEnabled = true
config.videoOutputPort = nil
precondition(!config.effectiveBrowserAudio)
precondition(config.browserAudio)
config.videoOutputPort = 1234
config.carLifeEnabled = true
precondition(!config.effectiveBrowserAudio)
config.carLifeEnabled = false
config.motorcycleProfile = .init(isExperimentalEasyConn: true)
precondition(!config.effectiveBrowserAudio)
config.motorcycleProfile = nil
config.usesCarLinkAAC = true
precondition(!config.effectiveBrowserAudio)
config.usesCarLinkAAC = false
precondition(config.effectiveBrowserAudio)
print("PASS: \\(count) integrated capability/admission combinations and contradictory configuration transitions")
""".replace("    // ACTUAL_PREDICATE", predicate).replace("// INSTRUMENT_POLICY", configuration[configuration.index("enum InstrumentAudioPreference"):configuration.index("struct ReceiverConfiguration")])
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory)
        main = path / "main.swift"
        main.write_text(source)
        subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", str(ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/SoundSettingsStore.swift"), str(main), "-o", str(path / "test")], check=True)
        subprocess.run([str(path / "test")], check=True)
