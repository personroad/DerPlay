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

predicate, = re.findall(r"^    var effectiveBrowserAudio: Bool \{[^\n]+\}$", configuration, re.M)
# The same effective flag must configure browser advertisement and packet routing.
assert "browserAudio: configuration.effectiveBrowserAudio" in receiver
assert "if configuration.effectiveBrowserAudio {" in receiver
assert receiver.count("configuration.browserAudio") == 2
assert "requiresAudioCapability: configuration.browserAudio" in receiver
assert "setInitialAudioAdmission(enabled && configuration.browserAudio)" in receiver
# The product switch and forced instrument exceptions continue to supply the
# shared declaration/session gate; preserve both local and regular receiver starts.
assert controller.count("audioEnabled: supportsCarPlayAudio(outputPort: outputPort)") == 2
required, = re.findall(r"^    private var audioRequiredForInstrument: Bool \{[^\n]+\}$", controller, re.M)
for required_model in (".sundiroNS125LA", ".zongshenRT150E", ".ufr150vvl", ".easyConnLegacy"):
    assert required_model in required, required_model
assert "required: audioRequiredForInstrument" in controller
local = controller[controller.index("private func supportsCarPlayAudio"):controller.index("private let videoOutputSwitch")]
assert "ProjectionAudioAdmission.enabled" in local and "F04 audio admission:" in local
assert "ProjectionAudioAdmission.externalRequested" in local
assert "ProjectionAudioAdmission.hasAudioSink" in local
assert "output: soundOutput" in local
assert "audioEnabled: false, videoOutputPort: nil, deviceID: target.deviceID" in controller
assert "audioEnabled: configuration.audioEnabled" in factory
assert "features: CarWithinInfoEntry.features(audio: audioEnabled), audioEnabled: audioEnabled" in provider
assert "audioEnabled: config.audioEnabled" in info
assert "audioEnabled: configuration.audioEnabled" in engine
assert "if [100, 101, 102].contains(type.intValue), audioEnabled {" in media
print("PASS: F04 host/browser capability wiring, forced exceptions and disabled media admission (static)")

if args.static_only:
    print("NOT RUN: Swift predicate regression (--static-only)")
else:
    source = """import Foundation
struct Configuration {
    var audioEnabled: Bool
    var browserAudio: Bool
    var videoOutputPort: UInt16?
    // ACTUAL_PREDICATE
}
var count = 0
for requested in [false, true] {
    for original in [false, true] {
        for upstream in [false, true] {
            for required in [false, true] {
                let negotiated = DerPlayAudioCapability.enabled(userEnabled: requested,
                    originalSupported: original, upstreamSupported: upstream, required: required)
                let expected = required || (requested && (original || upstream))
                precondition(negotiated == expected)
                for browser in [false, true] {
                    for port in [nil, 1234] as [UInt16?] {
                        let config = Configuration(audioEnabled: negotiated, browserAudio: browser, videoOutputPort: port)
                        precondition(config.effectiveBrowserAudio == (expected && browser && port != nil))
                        count += 1
                    }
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
print("PASS: \\(count) integrated capability/admission combinations and contradictory configuration transitions")
""".replace("    // ACTUAL_PREDICATE", predicate)
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory)
        main = path / "main.swift"
        admission = configuration[configuration.index("struct ProjectionAudioAdmission"):configuration.index("struct ReceiverConfiguration")]
        main.write_text(source + "\n" + admission + """
for mode in [-1, 0, 1, 2, 3] {
 for browser in [false, true] {
  for port in [false, true] {
   let expected = mode == 0 || (mode == 1 && (!browser || port))
   precondition(ProjectionAudioAdmission.externalRequested(mode: mode, browserOutput: browser, hasOutputPort: port) == expected)
  }
 }
}
print("PASS: 20 actual Swift preflight mode/port combinations; listening is not readiness")
var sinkChecks = 0
for mode in [-1, 0, 1, 2, 3] {
 for browser in [false, true] {
  for port in [false, true] {
   for output in ProjectionSoundOutput.allCases {
    for required in [false, true] {
     let sink = ProjectionAudioAdmission.hasAudioSink(mode: mode, browserOutput: browser, hasOutputPort: port, output: output, required: required)
     let expected: Bool
     if mode == 0 { expected = true }
     else if mode != 1 { expected = false }
     else if required { expected = true }
     else {
      switch output {
      case .phone: expected = true
      case .browser: expected = browser && port
      case .carWithin: expected = false
      }
     }
     precondition(sink == expected)
     sinkChecks += 1
    }
   }
  }
 }
}
print("PASS: \\(sinkChecks) remote/local mode × browser transport × port × selected audio sink combinations")
var integratedChecks = 0
for mode in [-1, 0, 1, 2, 3] {
 for browser in [false, true] {
  for port in [false, true] {
   for output in ProjectionSoundOutput.allCases {
    for required in [false, true] {
     for global in [false, true] {
      for device in [nil, false, true] as [Bool?] {
       let external = ProjectionAudioAdmission.externalRequested(mode: mode, browserOutput: browser, hasOutputPort: port)
       let sink = ProjectionAudioAdmission.hasAudioSink(mode: mode, browserOutput: browser, hasOutputPort: port, output: output, required: required)
       let enabled = ProjectionAudioAdmission.enabled(global: global, device: device, externalRequested: external,
           required: required, supported: sink)
       precondition(enabled == (external && sink && (required || (global && (device ?? true)))))
       integratedChecks += 1
      }
     }
    }
   }
  }
 }
}
print("PASS: \\(integratedChecks) end-to-end admission combinations across modes, sinks and preferences")
var checks = 0
for global in [false, true] {
 for device in [nil, false, true] as [Bool?] {
  for external in [false, true] {
   for required in [false, true] {
    for supported in [false, true] {
     precondition(ProjectionAudioAdmission.enabled(global: global, device: device, externalRequested: external, required: required, supported: supported) == (external && supported && (required || (global && (device ?? true)))))
     checks += 1
    }
   }
  }
 }
}
var switchChecks = 0
for global in [false, true] {
 for device in [nil, false, true] as [Bool?] {
  for scoped in [false, true] {
   for hasDevice in [false, true] {
    for required in [false, true] {
     for editable in [false, true] {
      let state = ProjectionAudioAdmission.preferenceSwitch(global: global, device: device, deviceScoped: scoped,
          hasDevice: hasDevice, required: required, editable: editable)
      precondition(state.on == (scoped ? required || (device ?? true) : global))
      precondition(state.enabled == (editable && (!scoped || (hasDevice && !required))))
      switchChecks += 1
     }
    }
   }
  }
 }
}
print("PASS: \\(switchChecks) preference switch combinations")
let ble = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
precondition(ProjectionAudioAdmission.deviceID(presetID: nil, bluetoothID: ble) == "ble:aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
precondition(ProjectionAudioAdmission.deviceID(presetID: "a", bluetoothID: ble) == "preset:a")
precondition(ProjectionAudioAdmission.deviceID(presetID: nil, bluetoothID: nil) == nil)
let ninebotKey = ProjectionAudioAdmission.deviceID(presetID: nil, bluetoothID: nil, ninebotID: ble)!
precondition(ninebotKey == "ninebot:aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
precondition(ProjectionAudioAdmission.deviceID(presetID: "a", bluetoothID: nil, ninebotID: ble) == "preset:a")
let suite = "derplay.audio.test." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
precondition(ProjectionAudioAdmission.devicePreference("preset:a", defaults: defaults) == nil)
ProjectionAudioAdmission.saveDevicePreference(false, id: "preset:a", defaults: defaults)
ProjectionAudioAdmission.saveDevicePreference(true, id: "preset:b", defaults: defaults)
precondition(ProjectionAudioAdmission.devicePreference("preset:a", defaults: defaults) == false)
precondition(ProjectionAudioAdmission.devicePreference("preset:b", defaults: defaults) == true)
precondition(ProjectionAudioAdmission.devicePreference(nil, defaults: defaults) == nil)
let bleKey = ProjectionAudioAdmission.deviceID(presetID: nil, bluetoothID: ble)!
ProjectionAudioAdmission.saveDevicePreference(false, id: bleKey, defaults: defaults)
precondition(ProjectionAudioAdmission.devicePreference(bleKey, defaults: defaults) == false)
precondition(ProjectionAudioAdmission.devicePreference("preset:b", defaults: defaults) == true)
ProjectionAudioAdmission.saveDevicePreference(true, id: ninebotKey, defaults: defaults)
precondition(ProjectionAudioAdmission.devicePreference(ninebotKey, defaults: defaults) == true)
precondition(ProjectionAudioAdmission.devicePreference(bleKey, defaults: defaults) == false)
defaults.removePersistentDomain(forName: suite)
print("PASS: \\(checks) host admission combinations and isolated preset persistence")
""")
        policy = ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/SoundSettingsStore.swift"
        subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", str(policy),
                        str(main), "-o", str(path / "admission")], check=True)
        subprocess.run([str(path / "admission")], check=True)
