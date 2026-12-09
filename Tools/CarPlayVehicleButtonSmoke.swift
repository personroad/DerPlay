import Foundation

@main struct CarPlayVehicleButtonSmoke {
    static func main() {
        func expect(_ value: Bool, _ message: String) {
            precondition(value, message)
        }

        expect(CarPlayVehicleButtonPolicy.classify(commandType: "requestUI", url: nil) == .vehicleButton,
               "requestUI without URL is the OEM vehicle-button event")
        expect(CarPlayVehicleButtonPolicy.classify(commandType: "requestUI", url: "carplay://dashboard") == .vehicleButton,
               "non-video requestUI remains a vehicle-button event")
        expect(CarPlayVehicleButtonPolicy.classify(commandType: "requestUI", url: "videoplayback:") == .parkedVideoPlayback,
               "parked-video requestUI must not toggle fullscreen")
        expect(CarPlayVehicleButtonPolicy.classify(commandType: "requestUI", url: "videoplayback:resume") == .parkedVideoPlayback,
               "parked-video URL prefix is excluded")
        expect(CarPlayVehicleButtonPolicy.classify(commandType: "modesChanged", url: nil) == .unrelated,
               "other protocol commands are unrelated")

        expect(CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(
            lastTouchUptime: 10.0, now: 10.5), "completed local preview tap may be paired")
        expect(!CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(
            lastTouchUptime: nil, now: 10.5), "physical head-unit click has no local touch")
        expect(!CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(
            lastTouchUptime: 8.0, now: 10.5), "stale local touch cannot authorize a later remote click")
        expect(!CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(
            lastTouchUptime: 11.0, now: 10.5), "future timestamp cannot authorize requestUI")

        let ready = (true, true, true, true)
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: ready.0, displayedVideo: ready.1,
              vehicleButtonEnabled: ready.2, appActive: ready.3, isFullscreen: false,
              transitionInProgress: false) == .enter, "ready preview enters fullscreen")
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: true, displayedVideo: true,
              vehicleButtonEnabled: true, appActive: true, isFullscreen: true,
              transitionInProgress: false) == .exit, "fullscreen exits through the existing transition")
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: false, displayedVideo: true,
              vehicleButtonEnabled: true, appActive: true, isFullscreen: false,
              transitionInProgress: false) == .ignore, "stopped receiver is ignored")
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: true, displayedVideo: false,
              vehicleButtonEnabled: true, appActive: true, isFullscreen: false,
              transitionInProgress: false) == .ignore, "video not ready is ignored")
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: true, displayedVideo: true,
              vehicleButtonEnabled: false, appActive: true, isFullscreen: false,
              transitionInProgress: false) == .ignore, "disabled OEM button is ignored")
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: true, displayedVideo: true,
              vehicleButtonEnabled: true, appActive: false, isFullscreen: false,
              transitionInProgress: false) == .ignore, "background app is ignored")
        expect(CarPlayVehicleButtonPolicy.fullscreenAction(running: true, displayedVideo: true,
              vehicleButtonEnabled: true, appActive: true, isFullscreen: false,
              transitionInProgress: true) == .ignore, "in-flight transition is not toggled twice")
        print("CarPlayVehicleButtonSmoke PASS: requestUI classification, local-touch correlation, parked-video exclusion, guarded enter/exit")
    }
}
