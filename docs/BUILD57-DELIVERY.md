# DerPlay 0.0.1 Build57 — normal iPhone system Screen Mirroring

## Root cause

The app's `application(_:configurationForConnecting:options:)` previously assigned `SceneDelegate` to every scene role. On iOS 16–26, Control Center Screen Mirroring can cause UIKit to offer a second non-interactive external-display scene. DerPlay then created a `UIWindow` and a fresh `ReceiverViewController` on that external scene. Attaching that window disables ordinary screen mirroring; the receiver instead shows a separate, non-interactive DerPlay window, often appearing as a frozen copy of the home screen.

This matches Apple's UIScene external-display guidance and the documented SDL regression: an app that does not want custom external-display content must leave that scene without an app-owned window.

## Changes

- `AppDelegate.application(_:configurationForConnecting:options:)` configures `SceneDelegate` only for `.windowApplication`. All other scene roles receive a configuration with `delegateClass = nil`.
- `SceneDelegate.scene(_:willConnectTo:options:)` checks `session.role == .windowApplication` before constructing a `UIWindow`.
- Retired the app's experimental AirPlay HLS sender from the selectable output menu. Existing stored `.airPlay` selections migrate to `.browser`.
- Removed the app-level AirPlay HLS output mode from the selectable menu and migrated old saved output selections to Browser. Correction: `NativeReceiver` still publishes `_airplay._tcp` at runtime as the incoming CarPlay receiver service used by iPhone discovery; this is not the app-level HLS sender. Control Center system Screen Mirroring remains an iOS feature and is not implemented by DerPlay.
- Kept CarPlay, EasyConn/PXC, browser, CarLife, CarLink, local display, touch, and vehicle-specific paths unchanged.

## Static validation completed

- `Tools/test_screen_mirroring_compatibility.py`
- `Tools/test_airplay_route_binding.py` (now verifies that the app-level AirPlay sender is disabled)
- `Tools/test_derplay_build_version.py`
- `Tools/verify_derplay_identity.py`
- `plutil -lint App/Info.plist TDSCarKit.xcodeproj/project.pbxproj`
- `swiftc -frontend -parse` on modified Swift files
- `git diff --check`

## Not yet verified

No Apple Xcode/iOS SDK is available in this environment. A new GitHub Actions iOS build, installation on the user's iPhone, and a real UxPlay/TV Screen Mirroring test have not been performed. Build57 is a source candidate, not a claim of successful device-side repair.

## Device acceptance test

1. Start Control Center → Screen Mirroring → UxPlay before opening DerPlay.
2. Open DerPlay without starting CarPlay. UxPlay should continue mirroring the iPhone app UI, including taps and navigation.
3. Start local CarPlay. UxPlay should mirror the actual DerPlay screen, including the live CarPlay preview.
4. Stop CarPlay and navigate DerPlay settings; the mirror should continue following the iPhone's primary window.
5. Check logs for `[ScreenMirror] Declining non-application scene role` if iOS offers the external scene.
