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
        } else if ensureMixing && session.category == .playback && playingStreams == 0 && !session.categoryOptions.contains(.mixWithOthers) {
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
        // Keep an existing duplex session when it is already serving a negotiated input
        // stream. A playAndRecord session must explicitly admit A2DP output; otherwise
        // paired stereo Bluetooth devices can disappear from the route picker or reject
        // a user route selection. HFP is admitted only while this activation needs input.
        let compatible = session.category == .playAndRecord ||
            (!needsMicrophone && session.category == .playback)
        let category: AVAudioSession.Category = needsMicrophone ? .playAndRecord :
            (session.category == .playAndRecord ? .playAndRecord : .playback)
        var options: AVAudioSession.CategoryOptions = compatible ? session.categoryOptions : []
        if holdsBackgroundAudioSession || session.categoryOptions.contains(.mixWithOthers) {
            options.insert(.mixWithOthers)
        }
        if category == .playAndRecord {
            options.insert(.allowBluetoothA2DP)
            if needsMicrophone {
                #if compiler(>=6.2)
                options.insert(.allowBluetoothHFP)
                #else
                options.insert(.allowBluetooth)
                #endif
            }
        }
        let mode = compatible ? session.mode : .default
        if session.category != category || session.mode != mode || session.categoryOptions != options {
            try session.setCategory(category, mode: mode, options: options)
        }
        try session.setActive(true)

        // CarAudio alone cannot distinguish a physical receiver from our virtual receiver.
        // Never change the user's route to break a loop. The native renderer must instead
        // suppress local replay while CarAudio is selected.
        return .systemSelected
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
