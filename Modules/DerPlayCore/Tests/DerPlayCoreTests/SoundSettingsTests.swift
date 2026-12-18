import Foundation
import XCTest
@testable import DerPlayCore

final class SoundSettingsTests: XCTestCase {
    func testLegacyPreferenceAndPhoneMigration() {
        let name = "DerPlay.SoundTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let original = SoundSettingsStore(defaults: defaults, receivesOnPad: true)
        XCTAssertEqual(original.selectedOutput, .carWithin)
        XCTAssertNil(defaults.object(forKey: "soundOutput"))
        original.persistSelection()
        XCTAssertEqual(defaults.integer(forKey: "soundOutput"), 0)
        defaults.removeObject(forKey: "soundOutput")
        defaults.set(false, forKey: "speakerAudio")
        XCTAssertEqual(SoundSettingsStore(defaults: defaults, receivesOnPad: true).selectedOutput, .phone)
        defaults.set(0, forKey: "soundOutput")
        XCTAssertEqual(SoundSettingsStore(defaults: defaults, receivesOnPad: false).selectedOutput, .phone)
        XCTAssertEqual(defaults.integer(forKey: "soundOutput"), 1)
        defaults.set(999, forKey: "soundOutput")
        XCTAssertEqual(SoundSettingsStore(defaults: defaults, receivesOnPad: true).selectedOutput, .phone)
        XCTAssertEqual(defaults.integer(forKey: "soundOutput"), 999)
    }
    func testEffectiveOutputAndMenuDoNotOverwritePreference() {
        let name = "DerPlay.SoundTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SoundSettingsStore(defaults: defaults, receivesOnPad: true)
        for output in ProjectionSoundOutput.allCases {
            settings.select(output)
            for force in [false,true] { for remote in [false,true] { for browser in [false,true] {
                let expected: ProjectionSoundOutput = force || (output == .carWithin && !remote) || (output == .browser && !browser) ? .phone : output
                XCTAssertEqual(settings.effectiveOutput(requiresPhone: force, receivesRemoteAudio: remote, videoOutputEnabled: browser), expected)
                XCTAssertEqual(settings.availableOutputs(receivesRemoteAudio: remote, videoOutputEnabled: browser),
                    (remote ? [.carWithin] : []) + [.phone] + (browser ? [.browser] : []))
                XCTAssertEqual(settings.selectedOutput, output)
                XCTAssertEqual(defaults.integer(forKey: "soundOutput"), output.rawValue)
            } } }
        }
        XCTAssertEqual(SoundSettingsStore(defaults: defaults, receivesOnPad: true).selectedOutput, .browser)
    }
    func testAudioChannelPreferenceAndRequiredInstrumentOverride() {
        let name = "DerPlay.SoundTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SoundSettingsStore(defaults: defaults, receivesOnPad: false)
        XCTAssertTrue(settings.carPlayAudioChannelEnabled)
        settings.carPlayAudioChannelEnabled = false
        XCTAssertFalse(SoundSettingsStore(defaults: defaults, receivesOnPad: false).carPlayAudioChannelEnabled)
        XCTAssertTrue(DerPlayAudioCapability.enabled(userEnabled: false, originalSupported: false, upstreamSupported: false, required: true))
        XCTAssertFalse(DerPlayAudioCapability.enabled(userEnabled: false, originalSupported: true, upstreamSupported: true, required: false))
        defaults.set(true, forKey: "carPlayAudioChannelEnabled")
        XCTAssertTrue(settings.carPlayAudioChannelEnabled)
    }
    func testAudioCapabilityTruthTable() {
        for user in [false, true] { for original in [false, true] {
            for upstream in [false, true] { for required in [false, true] {
                let expected = required ? true : (user ? (original || upstream) : false)
                XCTAssertEqual(DerPlayAudioCapability.enabled(userEnabled: user,
                    originalSupported: original, upstreamSupported: upstream, required: required), expected)
            } }
        } }
    }

}
