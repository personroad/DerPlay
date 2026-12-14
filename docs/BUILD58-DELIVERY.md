# DerPlay 0.0.1 Build58 — independent AirPlay video output + system mirroring

## User goal

Keep DerPlay behaving as a normal iPhone app under Control Center → Screen Mirroring → UxPlay/TV, while restoring DerPlay's separate in-app AirPlay video-output mode. The user does not need TV touch-back.

## Preserved system Screen Mirroring fix

- `AppDelegate.application(_:configurationForConnecting:options:)` assigns `SceneDelegate` only to `.windowApplication`.
- Non-interactive external-display scene roles receive a configuration with `delegateClass = nil`.
- `SceneDelegate.scene(_:willConnectTo:options:)` checks the role again before creating a `UIWindow`.
- The iOS system owns Control Center Screen Mirroring. DerPlay does not create a custom external-display window.

This preserves the Build57 change based on Apple's TN3187 guidance: https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle

## Restored app-level AirPlay media output

- `.airPlay` is selectable again in `HeadUnitOutput.menuOrder` and the Interconnection Mode list.
- The `.airPlay` output path uses the existing `CarPlayHLS` / `VideoOutputServer` pipeline. `ReceiverConfiguration.airPlayStreamID` is assigned a fresh UUID only for the explicit AirPlay output mode; Browser and instrument outputs do not create an HLS stream.
- When the user selects AirPlay mode, a video-prioritized `AVRoutePickerView` is installed in the AirPlay output settings row. It is enabled only after the HLS stream has enough segments and the AVPlayer is ready.
- AVPlayer remains eligible for explicit external playback (`allowsExternalPlayback = true`) but `usesExternalPlaybackWhileExternalScreenIsActive = false`, so an external screen becoming active does not automatically redirect the player's media and silently take over Control Center mirroring. The user explicitly selects the app's AVPlayer stream from the in-app route picker.
- No macOS-only `AVRoutePickerView.player` property is used on iOS.
- Stopping CarPlay pauses and clears AVPlayer, resets HLS session state, and disables the route picker. Switching away from AirPlay while stopped removes the route picker view.

Apple API references:
- AVRoutePickerView: https://developer.apple.com/documentation/avkit/avroutepickerview
- AVPlayer `allowsExternalPlayback`: https://developer.apple.com/documentation/avfoundation/avplayer/allowsexternalplayback
- AVPlayer `usesExternalPlaybackWhileExternalScreenIsActive`: https://developer.apple.com/documentation/avfoundation/avplayer/usesexternalplaybackwhileexternalscreenisactive

## Important service distinction

`NativeReceiver` still publishes a runtime `_airplay._tcp` service for the incoming CarPlay receiver endpoint. This is part of the iPhone → DerPlay CarPlay input/discovery path and is not DerPlay's outgoing HLS video-output route. Do not remove it as part of app-level AirPlay sender changes. The outgoing HLS media stream is an HTTP resource consumed by AVPlayer and routed through the system media route picker.

## Preserved functionality

- CarPlay iAP2/MFi/RTSP/H.264 input and local preview.
- Generic EasyConn/PXC/OpenCfMoto and named vehicle profiles.
- Browser output, CarLife, CarLink, HID/touch and BMS.
- Build57 external-display scene guard and Build56 lazy `AVSampleBufferDisplayLayer` behavior.

## Validation completed in this environment

- `Tools/test_screen_mirroring_compatibility.py`
- `Tools/test_airplay_route_binding.py`
- `swiftc -parse` for `ReceiverViewController.swift`, `AppDelegate.swift`, and `NativeReceiver.swift`
- HLS/fMP4 smoke (`AirPlayHLSSmoke.swift`)
- Build metadata and project identity checks (to be run after version bump)

## Not yet verified

No Apple Xcode/iOS SDK build, IPA packaging, installation on an iPhone, AirPlay route selection, UxPlay test, or smart-TV interoperability test has been performed in this environment. Build58 is a source candidate. Do not claim real-device compatibility until the exact Build58 candidate is built and tested.

## Device acceptance

1. Install Build58 and choose Browser or local-only output. Start Control Center Screen Mirroring → UxPlay before opening DerPlay. Confirm UxPlay continues to mirror DerPlay UI while opening the app, navigating settings, and starting/stopping CarPlay.
2. Select DerPlay's AirPlay output mode, start CarPlay, wait for the AirPlay output settings to show the stream is ready, and tap the route-picker icon to select UxPlay or a TV. Confirm the receiver requests HLS playlist/init/media segments and that AVPlayer reports `isExternalPlaybackActive == true`.
3. Stop the app-level AirPlay stream and confirm system Control Center mirroring remains usable after the route is released.
4. Test the two modes separately; one external display route cannot simultaneously show both full-screen system mirroring and a separate app-level AVPlayer stream.
