import Foundation
import XCTest
@testable import DerPlayCore

final class SoundSettingsTests: XCTestCase {
    func testGlobalSwitchIgnoresObsoleteOutputPreferences() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for old in [0, 1, 2, 999] {
            defaults.set(old, forKey: "soundOutput")
            defaults.set(false, forKey: "speakerAudio")
            defaults.set(false, forKey: "carPlayInstrumentAudioChannel.100")
            defaults.set(false, forKey: "carPlayAudioChannelEnabled")
            let settings = SoundSettingsStore(defaults: defaults)
            XCTAssertTrue(settings.carPlayAudioChannelEnabled(for: nil))
            for enabled in [false, true] {
                settings.setCarPlayAudioChannelEnabled(enabled, for: nil)
                XCTAssertEqual(SoundSettingsStore(defaults: defaults).carPlayAudioChannelEnabled(for: nil), enabled)
                XCTAssertEqual(defaults.object(forKey: "carPlayAudioChannelEnabled") as? Bool, false)
            }
        }
    }

    func testVehicleSwitchRestoresLegacyInstrumentAndKeepsPresetIDsSeparate() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "carPlayInstrumentAudioChannel.100")
        let settings = SoundSettingsStore(defaults: defaults)
        XCTAssertFalse(settings.carPlayAudioChannelEnabled(for: .instrument(100)))
        XCTAssertTrue(settings.carPlayAudioChannelEnabled(for: .instrument(101)))

        settings.setCarPlayAudioChannelEnabled(false, for: .preset("first"))
        let restored = SoundSettingsStore(defaults: defaults)
        XCTAssertFalse(restored.carPlayAudioChannelEnabled(for: .preset("first")))
        XCTAssertTrue(restored.carPlayAudioChannelEnabled(for: .preset("second")))
        XCTAssertTrue(restored.carPlayAudioChannelEnabled(for: nil))
    }
}
