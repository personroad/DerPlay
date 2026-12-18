// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if os(iOS)
import AVFoundation
#endif

/// Shared Apple audio-session owner for projection and background playback.
/// The existing render queue and counters are retained, not duplicated.
public enum ProjectionAudioSession {
    public static let renderQueue = DispatchQueue(label: "TDSCarKit.audio", qos: .userInteractive)
    // Audio decoding never blocks the video/RTSP queue. All streams share this queue.
    // Access only on renderQueue, including stream start and queued teardown.
    private static var playingStreams = 0
    // The same render queue owns these mutations in both source and native builds.
    public static func streamDidStart() { playingStreams += 1 }
    public static func streamDidStop() {
        guard playingStreams > 0 else { return }
        playingStreams -= 1
    }
    #if os(iOS)
    public static func markSpeakerOverride() { hasSpeakerOverride = true }
    public private(set) static var hasSpeakerOverride = false
    #endif
    public static func endMediaSession(holdsBackgroundAudioSession: @escaping () -> Bool) {
        #if os(iOS)
        renderQueue.async { deactivateSessionIfIdle(releaseSpeakerOverride: true, holdsBackgroundAudioSession: holdsBackgroundAudioSession) }
        #endif
    }
    #if os(iOS)
    /// Host auxiliary playback shares the existing projection owner. Preserve duplex sessions
    /// and their route; only background silent playback requests mixing when necessary.
    public static func activateAuxiliaryPlayback(ensureMixing: Bool) throws {
        dispatchPrecondition(condition: .onQueue(renderQueue))
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback && session.category != .playAndRecord {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        } else if ensureMixing && session.category == .playback && !session.categoryOptions.contains(.mixWithOthers) {
            try session.setCategory(.playback, mode: session.mode,
                                    options: session.categoryOptions.union(.mixWithOthers))
        }
        try session.setActive(true)
    }

    /// Result of preparing the projection playback route. This result crosses the shared
    /// NativeBoundary into the independently built CarWithin provider.
    public enum ProjectionRoute: Equatable { case systemSelected, virtualCarPlayRedirectedToSpeaker }

    /// All projection playback category/activation changes are serialized on renderQueue.
    /// A normal system-selected route is never overridden or defaulted to the iPhone speaker.
    public static func prepareProjectionPlayback(needsMicrophone: Bool,
                                                 holdsBackgroundAudioSession: Bool) throws -> ProjectionRoute {
        dispatchPrecondition(condition: .onQueue(renderQueue))
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = []
        if holdsBackgroundAudioSession { options.insert(.mixWithOthers) }
        let category: AVAudioSession.Category = needsMicrophone ? .playAndRecord : .playback
        if session.category != category || session.mode != .default || session.categoryOptions != options {
            try session.setCategory(category, mode: .default, options: options)
        }
        try session.setActive(true)

        guard session.currentRoute.outputs.contains(where: { $0.portType == .carAudio }) else {
            return .systemSelected
        }
        // Retain the existing same-device loop protection. The port type by itself does not
        // establish whether this is a virtual or physical receiver; do not extend the
        // workaround to Bluetooth/AirPlay without a validated route-identity signal.
        if session.category != .playAndRecord {
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        }
        try session.overrideOutputAudioPort(.speaker)
        hasSpeakerOverride = true
        return .virtualCarPlayRedirectedToSpeaker
    }

    /// Releases the shared session after the last stream, unless the background keep-alive still
    /// plays in it: deactivating would stop that player too and iOS would suspend the app.
    public static func deactivateSessionIfIdle(releaseSpeakerOverride: Bool = false, holdsBackgroundAudioSession: () -> Bool) {
        guard playingStreams == 0 else { return }
        let session = AVAudioSession.sharedInstance()
        let keepAlive = holdsBackgroundAudioSession()
        if hasSpeakerOverride {
            // A CarPlay audio format change tears down the old RTP stream. Keep the
            // output route through that replacement so iOS does not renegotiate again.
            guard releaseSpeakerOverride else { return }
            // Remove only the temporary virtual-CarPlay override. Do not reset the category:
            // doing so can overwrite a category/mixing policy selected by another host feature.
            do {
                try session.overrideOutputAudioPort(.none)
                hasSpeakerOverride = false
            } catch {
                // Retain ownership so a later teardown can retry the failed release.
                return
            }
        }
        guard !keepAlive else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
    #endif
}
