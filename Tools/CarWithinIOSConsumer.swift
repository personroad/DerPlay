// SPDX-License-Identifier: GPL-3.0-or-later
// Separate iPhoneOS dynamic library consumer. It compiles and links the actual
// public provider entry without copying any provider implementation or platform
// state into the consumer. Execution is not asserted by the link-only gate.
import Foundation
import CarWithinNativeUnit
import DerPlayNativeBoundary

public enum CarWithinIOSLinkProbe {
    public static func make(queue: DispatchQueue, audioEnabled: Bool,
                            externalMapEnabled: Bool = false, useUptimeClock: Bool = false) -> ReceiverProjectionSource {
        let view: [String: Any] = ["widthPixels": 800, "heightPixels": 480,
                                  "originXPixels": 0, "originYPixels": 0]
        return CarWithinProviderEntry.make(queue: queue, name: "DerPlay iOS acceptance",
            deviceID: "00:11:22:33:44:55", port: 0, discoveryType: "_derplay._tcp.",
            audioEnabled: audioEnabled, width: 800, height: 480, maxFPS: 30,
            hevc: false, codecName: "H.264", tracksOpeningPicture: useUptimeClock,
            useUptimeClock: useUptimeClock, makeInfo: {
                let fields = CarWithinInfoEntry.build(width: 800, height: 480,
                    widthPhysicalMM: 200, maxFPS: 30, audioEnabled: audioEnabled,
                    deviceID: "00:11:22:33:44:55", name: "DerPlay iOS acceptance",
                    rightHandDrive: false, hevc: false, oemIconPNG: nil,
                    oemIconLabel: "DerPlay", view: view, externalMapEnabled: externalMapEnabled)
                let body = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
                return (body, CarWithinInfoEntry.declarationEvidence(body))
            })
    }
}
