// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Engine declaration entry; product-specific geometry is resolved outside it.
public enum CarWithinInfoEntry {
    public static func features(audio: Bool) -> UInt64 { CarPlayInfo.features(audio: audio) }

    public static func build(width: Int, height: Int, widthPhysicalMM: Int, maxFPS: Int,
                             audioEnabled: Bool, deviceID: String, name: String,
                             rightHandDrive: Bool, hevc: Bool, oemIconPNG: Data?,
                             oemIconLabel: String, view: [String: Any], externalMapEnabled: Bool = false) -> [String: Any] {
        CarPlayInfo.build(.init(width: width, height: height, widthPhysicalMM: widthPhysicalMM,
            maxFPS: maxFPS, audioEnabled: audioEnabled, deviceID: deviceID, name: name,
            rightHandDrive: rightHandDrive, hevc: hevc, oemIconPNG: oemIconPNG,
            oemIconLabel: oemIconLabel, view: view, externalMapEnabled: externalMapEnabled))
    }

    public static func declarationEvidence(_ body: Data) -> String { CarPlayInfo.declarationEvidence(body) }
}
