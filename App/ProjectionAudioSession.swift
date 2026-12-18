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
    public static func streamDidStop() { playingStreams -= 1 }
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
    /// Host-only activation policy. Preserve duplex sessions and never change their route.
    static func activateAuxiliaryPlayback(ensureMixing: Bool) throws {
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
            hasSpeakerOverride = false
            try? session.overrideOutputAudioPort(.none)
            try? session.setCategory(.playback, mode: .default, options: keepAlive ? [.mixWithOthers] : [])
        }
        guard !keepAlive else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
    #endif
}
