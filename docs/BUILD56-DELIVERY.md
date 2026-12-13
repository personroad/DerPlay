# DerPlay 0.0.1 Build56 — defer idle video layer and diagnose screen mirroring

## User-reported behavior

The user confirms that iPhone Control Center Screen Mirroring to UxPlay works before DerPlay is opened. Opening DerPlay alone causes the UxPlay picture to freeze on the last captured DerPlay home screen. Exiting DerPlay restores live mirroring. The issue is independent of whether DerPlay's output mode is set to AirPlay or Browser. The user also confirms that local CarPlay and Browser CarPlay can each start and display normally.

This narrows the regression to something activated by DerPlay's app/controller startup, before CarPlay or the selected output mode is necessarily started. It does not establish the exact iOS subsystem responsible.

## Source finding

`ReceiverViewController` owns `private let videoSurface = H264Surface()`. In Build55, `H264Surface.init` immediately allocated an `AVSampleBufferDisplayLayer` and inserted it into the view's Core Animation layer tree. That happened as soon as the root receiver controller was created, even while the video preview was idle and before a CarPlay session existed.

This is a plausible interaction with iOS screen capture/compositing and is the first source-level hypothesis to test. It is not yet a confirmed root cause.

## Build56 changes

- Make the sample-buffer display layer optional. `H264Surface.init` and `layoutSubviews` no longer allocate or attach it.
- Create the layer only when complete incoming CarPlay video parameter sets are available and local rendering is about to begin, or when a real PiP content source explicitly needs it.
- On session reset, stop media-data requests, clear the image, remove the layer and its two notification observers, and return to the no-layer idle state.
- Add a non-creating lookup for PiP readiness notifications so a late AVKit notification cannot recreate the idle display layer after reset.
- Log screen-capture state changes (`UIScreen.isCaptured`), app/scene lifecycle, audio-session category/mode/options, output route, and whether the sample-buffer display layer currently exists.
- Leave CarPlay iAP2/MFi/RTSP/H.264 protocol, browser stream transport, AirPlay HLS packaging, touch mapping, and vehicle profiles unchanged.

## Validation completed in the available environment

- New `Tools/test_screen_mirroring_compatibility.py`: passed.
- `Tools/test_airplay_route_binding.py`: passed.
- `Tools/test_derplay_build_version.py`: passed for 0.0.1 Build56.
- AirPlay HLS/fMP4 smoke compiled and passed with the installed Swift 6.2 Linux toolchain.
- `swiftc -frontend -parse` for the changed Swift source files: passed.
- Existing DerPlay transplant, settings-fusion, upstream-audit, and Legacy 6.2 verification suites: passed.
- `git diff --check`: passed.

The full Swift package test command was attempted on Linux but cannot compile the C crypto target because Apple's `CommonCrypto/CommonCryptor.h` is unavailable in this environment. The project CI uses macOS/Xcode for the authoritative iOS build.

## Not verified

No Apple Xcode/iOS SDK build, IPA, signing, iPhone installation, UxPlay test, or smart-TV test has been performed here. Build56 is a source candidate, not a confirmed fix.

## Recommended device test

1. Start UxPlay and verify that iPhone Screen Mirroring is live.
2. Open DerPlay but do not start CarPlay. Verify whether UxPlay continues updating.
3. Confirm the DerPlay log says `H264Surface initialized; displayLayer=false`.
4. Start local CarPlay and Browser CarPlay separately. Observe whether mirroring freezes exactly when the log says `本机 H.264 显示层已按需创建`.
5. Stop CarPlay and verify the log says `本机 H.264 显示层已释放；等待下一次 CarPlay 视频`; check whether mirroring resumes while DerPlay remains open.
6. Export the DerPlay diagnostics containing `[MirrorDiag]` entries and the UxPlay `uxplay -d` output.

Interpret the results carefully: `UIScreen.isCaptured` reports whether iOS considers the screen captured; audio-route changes do not prove video mirroring or AirPlay video playback succeeded.
