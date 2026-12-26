// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Product geometry is resolved at /info request time, as before. The engine
/// receives only declaration values and no ReceiverConfiguration dependency.
enum CarPlayInfoBuilder {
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
        var info = CarPlayInfo.build(.init(width: config.width, height: config.height,
            widthPhysicalMM: config.widthPhysicalMM, maxFPS: config.rawFPS ?? config.maxFPS,
            audioEnabled: config.audioEnabled, deviceID: config.deviceID, name: config.name,
            rightHandDrive: config.dockPosition.driverSide(legacy: config.rightHandDrive),
            hevc: config.videoCodec == .h265, oemIconPNG: config.oemIconPNG,
            oemIconLabel: config.oemIconLabel, view: view, externalMapEnabled: config.externalMapEnabled, usesRawFPS: config.rawFPS != nil))
        if var profiles = info["audioFormats"] as? [[String: Any]] {
            applyAudioDeclaration(config, profiles: &profiles)
            info["audioFormats"] = profiles
        }
        return info
    }

    static func audioDeclarationEvidence(_ body: Data) -> String {
        guard let info = (try? PropertyListSerialization.propertyList(from: body, options: [], format: nil)) as? [String: Any] else {
            return "audioFormats=unavailable"
        }
        guard let profiles = info["audioFormats"] as? [[String: Any]] else { return "audioFormats=absent" }
        let entries = profiles.compactMap { entry -> String? in
            guard let type = entry["type"] as? Int, let category = entry["audioType"] as? String,
                  let output = entry["audioOutputFormats"] as? Int else { return nil }
            let input = entry["audioInputFormats"] as? Int ?? 0
            return "\(type)/\(category):out=0x\(String(output, radix: 16))/in=0x\(String(input, radix: 16))"
        }
        return "audioFormats=\(entries.joined(separator: ","))"
    }

    private static func applyAudioDeclaration(_ config: ReceiverConfiguration, profiles: inout [[String: Any]]) {
        // The pinned CarLink muxer accepts only 48 kHz stereo AAC-LC for media.
        if config.usesCarLinkAAC,
           let music = profiles.firstIndex(where: { $0["type"] as? Int == 102 }) {
            profiles[music]["audioOutputFormats"] = 0x800000
            return
        }
        let rates = config.nativeMusicSampleRates
        let channels = config.nativeMusicChannels
        let nativeAACMask = config.nativeMusicAACMask(rates: rates, channels: channels)
        if rates != nil || channels != nil {
            // Native AAC is decoded before PCM forwarding when necessary. A
            // browser destination rate may narrow PCM, not the source decoder.
            mapMusicSampleRates(rates ?? [44100, 48000], channels: channels, mapAAC: nativeAACMask == nil, profiles: &profiles)
        }
        if channels == 1 {
            // The same browser output evidence applies to output-only PCM prompts.
            // Keep negotiated voice/input profiles and compressed codec bits intact.
            mapOutputOnlyPCMChannels(profiles: &profiles)
        }
        if let mask = nativeAACMask {
            // Only the buffered media AAC profile is affected. Keep the
            // native Type 100 PCM media fallback and every voice/input profile.
            profiles = profiles.compactMap { profile in
                guard profile["type"] as? Int == 102,
                      profile["audioType"] as? String == "media",
                      let original = profile["audioOutputFormats"] as? Int else { return profile }
                let selected = original & mask
                guard selected != 0 else { return nil }
                var result = profile
                result["audioOutputFormats"] = selected
                return result
            }
        }
    }

    /// Only existing 44.1/48kHz PCM16 stereo bits are replaced by their mono equivalents.
    /// The output-only category guard leaves microphone and private voice profiles untouched.
    static func mapOutputOnlyPCMChannels(profiles: inout [[String: Any]]) {
        for index in profiles.indices {
            let profile = profiles[index]
            guard profile["audioType"] as? String != "media", profile["audioInputFormats"] == nil,
                  [100, 101].contains(profile["type"] as? Int ?? -1),
                  let original = profile["audioOutputFormats"] as? Int else { continue }
            let mono = (original & 0x8800) >> 1
            profiles[index]["audioOutputFormats"] = (original & ~0x8800) | mono
        }
    }

    /// Existing PCM16 stereo and AAC-LC native format bits; only explicit media
    /// profiles are affected. Compatibility, alternate and input formats stay intact.
    static func mapMusicSampleRates(_ rates: [Int], channels: Int? = nil, mapAAC: Bool = true, profiles: inout [[String: Any]]) {
        var pcm = 0, aac = 0
        for rate in rates {
            switch rate {
            case 44100: pcm |= channels == 1 ? 0x400 : 0x800; aac |= 0x400000
            case 48000: pcm |= channels == 1 ? 0x4000 : 0x8000; aac |= 0x800000
            default: continue
            }
        }
        guard pcm != 0, aac != 0 else { return }
        for index in profiles.indices where profiles[index]["audioType"] as? String == "media" {
            let mask: Int
            switch profiles[index]["type"] as? Int {
            case 100: mask = pcm
            case 102 where mapAAC: mask = aac
            default: continue
            }
            // Mono PCM16 uses the existing ReceiverAudioFormat parser bits.
            // Only the browser's explicit channel evidence may select these.
            if channels == 1, profiles[index]["type"] as? Int == 100 {
                profiles[index]["audioOutputFormats"] = pcm
                continue
            }
            // Otherwise only narrow the original declared mask.
            guard let original = profiles[index]["audioOutputFormats"] as? Int,
                  original & mask != 0 else { continue }
            profiles[index]["audioOutputFormats"] = original & mask
        }
    }
}
