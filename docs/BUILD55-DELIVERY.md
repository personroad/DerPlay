# DerPlay 0.0.1 Build55 — AirPlay route-picker binding and diagnostics

## User's Build54 test evidence

The user reports that iPhone can discover UxPlay in DerPlay's AirPlay device picker, but the PC shows no picture. The same UxPlay installation successfully receives iPhone's built-in Screen Mirroring.

The supplied iPhone log shows:

- CarPlay accessory authentication and iAP2 identification complete.
- CarPlay RTSP SETUP/RECORD complete and the first H.264 frame is received.
- The AirPlay HLS HTTP service starts on port 9888.
- At 18:13:36.115 the audio route changes to `uxplay-windows (AirPlay)`.
- 68 ms later, the CarPlay video TCP channel closes and the phone sends a full-session RTSP TEARDOWN.

This establishes that selecting UxPlay coincides with an audio-route change and immediate termination of the incoming CarPlay media session. It does not prove that the external video player successfully entered AirPlay playback.

## Source audit and fix

Build54 created an `AVPlayer`, enabled `allowsExternalPlayback`, and displayed an `AVRoutePickerView`, but never assigned the player to `AVRoutePickerView.player`. Apple's API defines this property as the player object for which the picker performs routing operations. The missing association can allow the picker to change the app's general audio route rather than explicitly route DerPlay's HLS AVPlayer.

Build55:

- Assigns `airPlayRoutePicker.player = player` before replacing/playing the HLS item.
- Clears `airPlayRoutePicker.player` during session teardown.
- Keeps AVPlayer item status, time-control status, `isExternalPlaybackActive`, audio route, waiting reason and error diagnostics in Release logs.
- Keeps a bounded set of AirPlay HLS HTTP request logs in Release builds, so the next test can establish whether the receiver requests the playlist/init/media segments.
- Does not change CarPlay RTSP, iAP2, MFi authentication, H.264 reception, HLS packaging or other output modes.

## Important UxPlay compatibility caveat

The current UxPlay upstream documentation describes its normal role as an AirPlay mirroring/audio receiver. Its optional `-hls` mode is explicitly documented as supporting YouTube iOS app HLS video only. Therefore, even after the AVPlayer route binding is fixed, UxPlay may still not accept DerPlay's generic AVPlayer HLS stream. This is a receiver capability limitation to verify separately, not something this source change can guarantee to solve.

References:

- Apple `AVRoutePickerView.player`: https://developer.apple.com/documentation/avkit/avroutepickerview/player
- UxPlay README: https://github.com/FDH2/UxPlay
- UxPlay HLS option: https://github.com/FDH2/UxPlay/blob/master/uxplay.1

## Validation

- AirPlay route-binding static regression test: passed.
- AirPlay HLS packager smoke: passed on the available Swift 6.2 Linux toolchain.
- Swift frontend syntax parse of changed Swift files: passed.
- `git diff --check`: passed.

## Not verified

No Apple Xcode/iOS SDK build, IPA, iPhone installation, UxPlay interoperability test or smart-TV test has been performed in this environment. Build55 is a source candidate pending the user's iPhone and UxPlay test.
