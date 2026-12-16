// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The same coarse factory is used by the product and by a separately linked
/// native consumer. No concrete engine or session class escapes this entry.
public enum CarWithinProviderEntry {
    public static func make(queue: DispatchQueue, name: String, deviceID: String,
                            port: UInt16, discoveryType: String, audioEnabled: Bool,
                            width: Int, height: Int, maxFPS: Int, hevc: Bool,
                            codecName: String, tracksOpeningPicture: Bool, useUptimeClock: Bool = false,
                            makeInfo: @escaping () throws -> (body: Data, geometryEvidence: String)) -> ReceiverProjectionSource {
        ReceiverProjectionSource(CarWithinEngine(queue: queue, configuration: .init(
            name: name, deviceID: deviceID, port: port, discoveryType: discoveryType,
            features: CarWithinInfoEntry.features(audio: audioEnabled), audioEnabled: audioEnabled,
            width: width, height: height, maxFPS: maxFPS, hevc: hevc, codecName: codecName,
            tracksOpeningPicture: tracksOpeningPicture, useUptimeClock: useUptimeClock, makeInfo: makeInfo)))
    }
}
