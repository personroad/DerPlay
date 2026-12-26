// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if os(iOS)
import AVFoundation
#endif

/// Tracks only the Bluetooth HFP option introduced by projection. Kept platform-neutral
/// so its ownership transitions can be exercised without an Apple SDK or audio hardware.
struct ProjectionHFPAdmissionOwnership {
    enum Change: Equatable { case none, add, remove }
    private(set) var ownsAdmission = false
    private var ownsDuplexCategory = false
    private var retired = false

    func proposedChange(needsMicrophone: Bool, optionAlreadyPresent: Bool) -> Change {
        if needsMicrophone { return optionAlreadyPresent ? .none : .add }
        return retired && ownsAdmission ? .remove : .none
    }

    mutating func commit(_ change: Change) {
        switch change {
        case .add: ownsAdmission = true
        case .remove: ownsAdmission = false
        case .none: break
        }
    }

    // Only a category actually installed by this owner may be retired.
    mutating func recordDuplexCategoryChange() { ownsDuplexCategory = true }
    var mayRetireDuplexCategory: Bool { retired && ownsDuplexCategory }
    mutating func markRetired() { retired = true }
    mutating func markActive() { retired = false }
    mutating func reset() { ownsAdmission = false; ownsDuplexCategory = false; retired = false }
}

/// Shared Apple audio-session owner for projection and background playback.
/// The existing render queue and counters are retained, not duplicated.
public enum ProjectionAudioSession {
    public static let renderQueue = DispatchQueue(label: "TDSCarKit.audio", qos: .userInteractive)
    #if os(iOS)
    // Compatible sessions may carry HFP options owned by another host feature; the
    // state machine removes only the bit this projection owner itself introduced.
    private static var bluetoothHFPAdmission = ProjectionHFPAdmissionOwnership()
    // A negotiated or forwarded RTP stream is not ownership of AVAudioSession.
    private static var projectionSessionActivated = false
    // A live system capture is an owner even when voice downlink is forwarded.
    // All mutations use the same existing render queue as playback.
    private static var captureOwners = Set<UUID>()
    private static var deferredMediaRetirement: (() -> Bool)?

    public static func beginSystemCapture(owner: UUID) {
        dispatchPrecondition(condition: .onQueue(renderQueue))
        captureOwners.insert(owner)
        deferredMediaRetirement = nil
    }

    public static func endSystemCapture(owner: UUID) {
        dispatchPrecondition(condition: .onQueue(renderQueue))
        guard captureOwners.remove(owner) != nil, captureOwners.isEmpty,
              let retirement = deferredMediaRetirement else { return }
        deferredMediaRetirement = nil
        deactivateSessionIfIdle(releaseSpeakerOverride: true, holdsBackgroundAudioSession: retirement)
    }
    #endif
    // Audio decoding never blocks the video/RTSP queue. All streams share this queue.
    // Access only on renderQueue, including stream start and queued teardown.
    private static var playingStreams = 0
    // The same render queue owns these mutations in both source and native builds.
    public static func streamDidStart() {
        playingStreams += 1
        #if os(iOS)
        deferredMediaRetirement = nil
        #endif
    }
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
        renderQueue.async {
            if !captureOwners.isEmpty {
                deferredMediaRetirement = holdsBackgroundAudioSession
                return
            }
            deactivateSessionIfIdle(releaseSpeakerOverride: true, holdsBackgroundAudioSession: holdsBackgroundAudioSession)
        }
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
        let needsMicrophone = needsMicrophone || !captureOwners.isEmpty
        // Keep an existing duplex session when it is already serving a negotiated input
        // stream. A playAndRecord session must explicitly admit A2DP output; otherwise
        // paired stereo Bluetooth devices can disappear from the route picker or reject
        // a user route selection. HFP admission is retained across playback activations: a separate capture
        // may still be active. Release only at full media-session retirement.
        let retireOwnedDuplex = !needsMicrophone && session.category == .playAndRecord && bluetoothHFPAdmission.mayRetireDuplexCategory
        let compatible = (session.category == .playAndRecord && !retireOwnedDuplex) ||
            (!needsMicrophone && session.category == .playback)
        let category: AVAudioSession.Category = needsMicrophone ? .playAndRecord :
            (session.category == .playAndRecord && !retireOwnedDuplex ? .playAndRecord : .playback)
        var options: AVAudioSession.CategoryOptions = compatible ? session.categoryOptions : []
        if holdsBackgroundAudioSession || session.categoryOptions.contains(.mixWithOthers) {
            options.insert(.mixWithOthers)
        }
        var hfpChange: ProjectionHFPAdmissionOwnership.Change = .none
        if category == .playAndRecord {
            options.insert(.allowBluetoothA2DP)
            #if compiler(>=6.2)
            let hfpOption: AVAudioSession.CategoryOptions = .allowBluetoothHFP
            #else
            let hfpOption: AVAudioSession.CategoryOptions = .allowBluetooth
            #endif
            hfpChange = bluetoothHFPAdmission.proposedChange(
                needsMicrophone: needsMicrophone,
                optionAlreadyPresent: options.contains(hfpOption))
            switch hfpChange {
            case .add: options.insert(hfpOption)
            case .remove: options.remove(hfpOption)
            case .none: break
            }
        }
        let mode = compatible ? session.mode : .default
        let introducesDuplex = session.category != .playAndRecord && category == .playAndRecord
        if session.category != category || session.mode != mode || session.categoryOptions != options {
            try session.setCategory(category, mode: mode, options: options)
        }
        if introducesDuplex { bluetoothHFPAdmission.recordDuplexCategoryChange() }
        if category == .playAndRecord { bluetoothHFPAdmission.commit(hfpChange) }
        else { bluetoothHFPAdmission.reset() }
        try session.setActive(true)
        projectionSessionActivated = true
        bluetoothHFPAdmission.markActive()

        // The selected port type is not receiver identity. SETUP isolates browser
        // and native sinks; local-only projection does not declare audio. Never
        // force a route here. Device-level loopback still requires physical acceptance.
        return .systemSelected
    }

    /// Releases the shared session after the last stream, unless the background keep-alive still
    /// plays in it: deactivating would stop that player too and iOS would suspend the app.
    public static func deactivateSessionIfIdle(releaseSpeakerOverride: Bool = false, holdsBackgroundAudioSession: () -> Bool) {
        guard playingStreams == 0, captureOwners.isEmpty else { return }
        // Browser-only, idle and failed-activation streams must not
        // deactivate a system session that projection never activated.
        if releaseSpeakerOverride && !projectionSessionActivated && !hasSpeakerOverride {
            // setCategory may have succeeded before a failed setActive. Retire
            // our HFP option for the next activation without touching the route now.
            bluetoothHFPAdmission.markRetired()
            return
        }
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
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            if projectionSessionActivated || releaseSpeakerOverride { bluetoothHFPAdmission.markRetired() }
            projectionSessionActivated = false
        } catch { /* Preserve ownership for a later retirement attempt. */ }
    }
    #endif
}
