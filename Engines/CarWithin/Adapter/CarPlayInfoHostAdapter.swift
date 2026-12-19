// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if DERPLAY_LINKED_DECLARATIONS
import CarWithinNativeUnit
#endif

/// Product geometry is resolved at /info request time, as before. The engine
/// receives only declaration values and no ReceiverConfiguration dependency.
enum CarPlayInfoHostAdapter {
    static func build(_ config: ReceiverConfiguration) -> [String: Any] {
        let drawn = config.viewArea.rect(width: config.width, height: config.height)
        let area: [String: Any] = ["widthPixels": drawn.width, "heightPixels": drawn.height,
                                   "originXPixels": drawn.x, "originYPixels": drawn.y]
        var view = area; var safe = area; safe["drawUIOutsideSafeArea"] = true
        if config.viewArea.isFull, let local = config.localProtocolSafeArea,
           local.isValid(canvasWidth: config.width, canvasHeight: config.height),
           local.width >= 320, local.height >= 320 { safe = local.fields }
        // Explicit valid parameters take priority over automatic measurement. Keep the
        // original display, viewAreas array, HID raster and session builder unchanged.
        if let override = config.protocolAreaOverride,
           override.isApplicable(to: config.viewArea, width: config.width, height: config.height) {
            if let rect = override.safeArea {
                safe = ["originXPixels": rect.x, "originYPixels": rect.y,
                        "widthPixels": rect.width, "heightPixels": rect.height,
                        "drawUIOutsideSafeArea": true]
            }
            if let draw = override.drawOutside { safe["drawUIOutsideSafeArea"] = draw }
        }
        view["safeArea"] = safe
        if let edge = config.dockPosition.edge { view["viewAreaStatusBarEdge"] = edge }
        var info = CarWithinInfoEntry.build(width: config.width, height: config.height,
            widthPhysicalMM: config.widthPhysicalMM, maxFPS: config.maxFPS,
            audioEnabled: config.audioEnabled, deviceID: config.deviceID, name: config.name,
            rightHandDrive: config.dockPosition.driverSide(legacy: config.rightHandDrive),
            hevc: config.videoCodec == .h265, oemIconPNG: config.oemIconPNG,
            oemIconLabel: config.oemIconLabel, view: view, externalMapEnabled: config.externalMapEnabled)
        // The pinned CarLink muxer accepts only 48 kHz stereo AAC-LC for media.
        if config.usesCarLinkAAC, var profiles = info["audioFormats"] as? [[String: Any]],
           let music = profiles.firstIndex(where: { $0["type"] as? Int == 102 }) {
            profiles[music]["audioOutputFormats"] = 0x800000
            info["audioFormats"] = profiles
        }
        return info
    }
}
