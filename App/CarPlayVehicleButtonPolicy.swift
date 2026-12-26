import Foundation

/// Separates the CarPlay OEM vehicle-button request from the parked-video requestUI route.
enum CarPlayVehicleButtonPolicy {
    enum Event: Equatable {
        case vehicleButton
        case parkedVideoPlayback
        case unrelated
    }

    enum FullscreenAction: Equatable {
        case enter
        case exit
        case ignore
    }

    static func classify(commandType: String, url: String?) -> Event {
        guard commandType == "requestUI" else { return .unrelated }
        if let url, url.hasPrefix("videoplayback") { return .parkedVideoPlayback }
        return .vehicleButton
    }

    /// A requestUI event may toggle the iPhone preview only when it follows a recent
    /// touch delivered by the local preview surface. A physical head-unit button press
    /// has no matching local touch and must remain remote/native.
    static func hasRecentLocalPreviewTap(lastTouchUptime: TimeInterval?, now: TimeInterval,
                                         maximumAge: TimeInterval = 1.5) -> Bool {
        guard let lastTouchUptime, maximumAge >= 0, now >= lastTouchUptime else { return false }
        return now - lastTouchUptime <= maximumAge
    }

    static func fullscreenAction(running: Bool, displayedVideo: Bool, vehicleButtonEnabled: Bool,
                                 appActive: Bool, isFullscreen: Bool, transitionInProgress: Bool) -> FullscreenAction {
        guard running, displayedVideo, vehicleButtonEnabled, appActive, !transitionInProgress else { return .ignore }
        return isFullscreen ? .exit : .enter
    }
}
