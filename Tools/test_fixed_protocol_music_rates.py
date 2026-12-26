#!/usr/bin/env python3
"""Execute the actual fixed music-rate configuration property in a portable Swift fixture."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
config = (root / 'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
profile = (root / 'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
host = (root / 'App/DerPlay/UI/ReceiverViewController.swift').read_text()
receiver = (root / 'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
# Extract the actual property, not a reimplementation. The real enum case declarations
# are used to cover all protected profiles without importing Apple-only app dependencies.
prop = config[config.index('    var fixedProtocolMusicSampleRates:'):config.index('    var motorcycleAddress:')]
cases = profile[profile.index('enum MotorcycleProfile:'):profile.index('    private var derPlayDefinition:')]
fixture = cases + '}\n' + '''
struct ReceiverConfiguration {
    var carLifeEnabled = false
    var motorcycleProfile: MotorcycleProfile? = nil
    var usesCarLinkAAC = false
''' + prop + '''
}
let expected = [44100, 48000]
for profile in [nil] + MotorcycleProfile.allCases.map(Optional.some) {
    for carLife in [false, true] {
        for carLink in [false, true] {
            let config = ReceiverConfiguration(carLifeEnabled: carLife, motorcycleProfile: profile, usesCarLinkAAC: carLink)
            let wanted = !carLink && ((carLife && profile == nil) || (!carLife && (profile == .easyConnGeneric || profile == .automotiveEasyConn))) ? expected : nil
            precondition(config.fixedProtocolMusicSampleRates == wanted, "unexpected rates for \\(String(describing: profile)), \\(carLife), \\(carLink)")
        }
    }
}
var config = ReceiverConfiguration(carLifeEnabled: true)
precondition(config.fixedProtocolMusicSampleRates == expected)
config.carLifeEnabled = false
precondition(config.fixedProtocolMusicSampleRates == nil)
config.motorcycleProfile = .easyConnGeneric
precondition(config.fixedProtocolMusicSampleRates == expected)
config.motorcycleProfile = .automotiveEasyConn
precondition(config.fixedProtocolMusicSampleRates == expected)
config.motorcycleProfile = .easyConnGenericLegacy
precondition(config.fixedProtocolMusicSampleRates == nil)
print("PASS: \\((MotorcycleProfile.allCases.count + 1) * 4) mode combinations and 5 transitions")
'''
assert host.count('configureDisplay(&config)') == 2
assert host.count('receiver.start(configuration: config, identity: identity') == 2
assert 'config.carLifeEnabled = outputMode == .carLife' in host
assert 'config.motorcycleProfile = profile' in host
assert 'if let rates = configuration.fixedProtocolMusicSampleRates' in receiver
assert 'let engine = sourceFactory(self.queue, configuration)' in receiver
assert receiver.index('if let rates = configuration.fixedProtocolMusicSampleRates') < receiver.index('launch(configuration)')
with tempfile.TemporaryDirectory() as temp:
    path = Path(temp) / 'main.swift'
    path.write_text(fixture)
    subprocess.run(['swift', str(path)], check=True)
print('PASS: both existing startup paths deliver the same configuration; no additional callback or cache')
