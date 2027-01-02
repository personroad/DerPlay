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

configuration = (ROOT / "App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift").read_text()
receiver = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
controller = (ROOT / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
factory = (ROOT / "App/DerPlay/Adapters/ReceiverAppHost.swift").read_text()
info = (ROOT / "App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift").read_text()
engine = (ROOT / "App/Protocols/CarPlay/Session/CarPlayReceiverEngine.swift").read_text()
media = (ROOT / "App/Protocols/CarPlay/Media/CarPlayMediaSession.swift").read_text()

predicate, = re.findall(r"^    var effectiveBrowserAudio: Bool \{.*?^    \}", configuration, re.M | re.S)
# Declaration uses the persisted switch, with unified global switch.
assert "browserAudio: configuration.effectiveBrowserAudio" in receiver
assert "if configuration.effectiveBrowserAudio || sendsCarLifeAudio || pxcAudio != nil {" in receiver
assert controller.count("audioEnabled: carPlayAudioChannelEnabled") == 3
assert "self.soundSettings.setCarPlayAudioChannelEnabled(toggle.isOn, for: vehicle)" in controller
switch = controller.split("private func carPlayAudioChannelSwitch() -> UISwitch {", 1)[1].split("    private let videoOutputSwitch", 1)[0]
assert 'let mode = settingsOutputMode' in switch and 'let scope = settingsOutputChoice' in switch
assert 'soundSettings.carPlayAudioChannelEnabled(for: vehicle, fallbackToGlobal: mode == .automotiveEasyConn)' in switch
assert 'scope == self.settingsOutputChoice' in switch
assert all(key in switch for key in ('nativeAudio.instrument.', 'nativeAudio.preset.', 'nativeAudio.global'))
assert 'toggle.isOn = usesPendingConnectionSettings ? pendingConnectionSettings.value(key, fallback: fallback) : current' in switch
assert 'self.stageConnectionSetting(key, current: fallback, value: toggle.isOn)' in switch
assert 'self.soundSettings.setCarPlayAudioChannelEnabled(value, for: vehicle)' in switch
assert 'toggle.isOn = self.carPlayAudioChannelEnabled' in switch
assert 'let apply = pendingConnectionSettings.take()' in controller
assert 'self.pendingConnectionSettings.clear(); self.pendingSettingsChanged()' in controller
pending_source = (ROOT / 'App/DerPlay/ViewModels/DerPlayHomeViewModel.swift').read_text().split('struct DerPlayPendingConnectionSettings {', 1)[1]
pending_source = 'struct DerPlayPendingConnectionSettings {' + pending_source

assert "ProjectionAudioAdmission" not in controller
assert "InstrumentAudioPreference" not in controller + configuration
assert "importedVehicle?.id { return .preset(id) }" in controller
assert "vehicle == self.audioPreferenceVehicle" in controller
assert "return .instrument(outputMode.rawValue)" in controller
assert "config.browserAudio = outputMode == .browser" in controller
assert "soundOutput" not in controller
assert "audioRequiredForInstrument" not in controller
assert "launch(configuration)" in receiver
assert "admitted.audioEnabled" not in receiver
assert "audioEnabled: configuration.audioEnabled" in factory
assert "features: CarPlayInfo.features(audio: configuration.audioEnabled), audioEnabled: configuration.audioEnabled" in factory
assert "audioEnabled: config.audioEnabled" in info
assert "audioEnabled: configuration.audioEnabled" in engine
assert "if [100, 101, 102].contains(type.intValue), audioEnabled {" in media
print("PASS: user switch declaration wiring, unified global switch and disabled media admission")

if args.static_only:
    print("NOT RUN: Swift predicate regression (--static-only)")
else:
    source = """import Foundation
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
defaults.set(false, forKey: "carPlayAudioChannelEnabled")
let settings = SoundSettingsStore(defaults: defaults)
precondition(settings.carPlayAudioChannelEnabled(for: nil))
for old in [0, 1, 2, 999] {
    defaults.set(old, forKey: "soundOutput")
    defaults.set(false, forKey: "speakerAudio")
    defaults.set(false, forKey: "carPlayInstrumentAudioChannel.100")
    for requested in [false, true] {
        settings.setCarPlayAudioChannelEnabled(requested, for: nil)
        let restored = SoundSettingsStore(defaults: defaults)
        precondition(restored.carPlayAudioChannelEnabled(for: nil) == requested)
        precondition(defaults.object(forKey: "carPlayAudioChannelEnabled") as? Bool == false)
        for browser in [false, true] {
            for port in [nil, 1234] as [UInt16?] {
                let config = Configuration(audioEnabled: restored.carPlayAudioChannelEnabled(for: nil), browserAudio: browser, videoOutputPort: port)
                precondition(config.audioEnabled == requested)
                precondition(config.effectiveBrowserAudio == (requested && browser && port != nil))
                count += 1
            }
        }
    }
}
// Historical instrument choices and two presets sharing one engine are independent.
let instrument = SoundSettingsStore.Vehicle.instrument(100)
precondition(!settings.carPlayAudioChannelEnabled(for: instrument))
precondition(settings.carPlayAudioChannelEnabled(for: .instrument(101)))
settings.setCarPlayAudioChannelEnabled(false, for: .preset("A"))
let restored = SoundSettingsStore(defaults: defaults)
precondition(!restored.carPlayAudioChannelEnabled(for: .preset("A")))
precondition(restored.carPlayAudioChannelEnabled(for: .preset("B")))
precondition(restored.carPlayAudioChannelEnabled(for: nil))
let automotive = SoundSettingsStore.Vehicle.instrument(206)
settings.setCarPlayAudioChannelEnabled(false, for: nil)
precondition(!settings.carPlayAudioChannelEnabled(for: automotive, fallbackToGlobal: true))
settings.setCarPlayAudioChannelEnabled(true, for: automotive)
precondition(settings.carPlayAudioChannelEnabled(for: automotive, fallbackToGlobal: true))
settings.setCarPlayAudioChannelEnabled(true, for: nil)
settings.setCarPlayAudioChannelEnabled(false, for: automotive)
precondition(!settings.carPlayAudioChannelEnabled(for: automotive, fallbackToGlobal: true))
precondition(settings.carPlayAudioChannelEnabled(for: nil))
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
// Real next-connection transaction, including cancel and return to current value.
var pending = DerPlayPendingConnectionSettings()
let key = "nativeAudio.1.false"
settings.setCarPlayAudioChannelEnabled(true, for: instrument)
func stage(_ desired: Bool) {
    let current = settings.carPlayAudioChannelEnabled(for: instrument)
    pending.stage(key, current: current, value: desired) {
        settings.setCarPlayAudioChannelEnabled($0, for: instrument)
    }
}
stage(false)
precondition(!pending.value(key, fallback: true) && settings.carPlayAudioChannelEnabled(for: instrument))
pending.clear()
precondition(pending.isEmpty && pending.value(key, fallback: true))
stage(false); stage(true)
precondition(pending.isEmpty && settings.carPlayAudioChannelEnabled(for: instrument))
stage(false)
let apply = pending.take()
precondition(pending.isEmpty && settings.carPlayAudioChannelEnabled(for: instrument))
apply()
precondition(!settings.carPlayAudioChannelEnabled(for: instrument))
precondition(!SoundSettingsStore(defaults: defaults).carPlayAudioChannelEnabled(for: instrument))
print("PASS: pending audio selection, cancellation, reversal and batch commit preserve live admission until apply")
// Independent instrument and imported-preset drafts, plus shared generic preference.
let other = SoundSettingsStore.Vehicle.instrument(206)
defaults.removeObject(forKey: "carPlayInstrumentAudioChannel.206")
let imported = SoundSettingsStore.Vehicle.preset("scope-fixture")
precondition(settings.storedCarPlayAudioChannelEnabled(for: other) == nil)
precondition(settings.storedCarPlayAudioChannelEnabled(for: imported) == nil)
settings.setCarPlayAudioChannelEnabled(true, for: nil)
var scoped = DerPlayPendingConnectionSettings()
scoped.stage("nativeAudio.global", current: true, value: false) { settings.setCarPlayAudioChannelEnabled($0, for: nil) }
let inherited = scoped.value("nativeAudio.global", fallback: settings.carPlayAudioChannelEnabled(for: nil))
precondition(!inherited && settings.carPlayAudioChannelEnabled(for: other, fallbackToGlobal: true))
scoped.stage("nativeAudio.instrument.206", current: inherited, value: true) { settings.setCarPlayAudioChannelEnabled($0, for: other) }
scoped.stage("nativeAudio.preset.scope-fixture", current: true, value: false) { settings.setCarPlayAudioChannelEnabled($0, for: imported) }
precondition(settings.storedCarPlayAudioChannelEnabled(for: other) == nil && settings.storedCarPlayAudioChannelEnabled(for: imported) == nil)
scoped.take()()
precondition(!settings.carPlayAudioChannelEnabled(for: nil))
precondition(settings.storedCarPlayAudioChannelEnabled(for: other) == true)
precondition(settings.storedCarPlayAudioChannelEnabled(for: imported) == false)
print("PASS: shared generic audio draft, inherited automotive audio, independent preset and instrument storage")

""".replace("    // ACTUAL_PREDICATE", predicate)
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory)
        main = path / "main.swift"
        main.write_text(source + "\n" + pending_source)
        subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", str(ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/SoundSettingsStore.swift"), str(main), "-o", str(path / "test")], check=True)
        subprocess.run([str(path / "test")], check=True)
