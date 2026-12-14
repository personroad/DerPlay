# DerPlay 0.0.1 Build60 — selective upstream stability port

## Baseline and source review

- Baseline: DerPlay Build59 candidate `a1b5cc621ef32de33c3a9be1346f08e6428bb9ea`.
- Reviewed CarWithin upstream snapshot `75d6b348406041adefd43aeea2d4b73543571dc9`.
- The supplied upstream analysis reports 82 upstream-only commits, 188 DerPlay-only changes, and 21 overlapping files requiring manual review. The supplied merge rehearsal exits with conflicts.
- No wholesale merge was accepted. DerPlay-specific UI, vehicle profiles, PXC bridge, local identity, system-mirroring scene guard, and AirPlay sender remain authoritative.

## Selected changes ported

1. `Sources/TDSCarKitCore/AnnexB.swift`: range-based NAL scanning, checked range slicing, and preallocated AVCC/Annex-B assembly.
2. `Sources/TDSCarKitCore/VideoCodec.swift`: first-byte NAL classification helpers.
3. `Sources/TDSCarKitCore/WebSocketFraming.swift`: reusable server WebSocket frame header encoder.
4. `App/VideoOutputServer.swift`: uses NAL ranges and combines WebSocket page header + media payload in one buffer. DerPlay's browser playback statistics (`playerStats`) were deliberately retained although upstream removes them.
5. `App/PxcConnection.swift`: serialize concurrent close operations and wait for prior socket descriptors to be released before the next close/start sequence. DerPlay's custom automotive/Ford/OpenCfMoto code paths were preserved.
6. `Tests/TDSCarKitCoreTests/ProtocolTests.swift`: upstream Annex-B range, slice-index, oversized-range, WebSocket boundary and codec-byte tests.

## Deliberately not ported in this pass

- `NativeReceiver.swift`, `Info.plist`, `ReceiverViewController.swift`, `SameDeviceProbe.swift`, `PxcConnection.swift` broad rewrites, `ReceiverConfiguration.swift`, `MotorcycleProfile.swift`, and Xcode project wholesale replacements: these overlap with DerPlay-specific behavior and require targeted three-way review.
- New experimental motorcycle profiles and discovery paths: require the corresponding vehicle hardware for acceptance.
- Ninebot decoder recovery and Zeeho memory/profile changes: useful but separate vehicle-specific scope; deferred to avoid mixing unrelated behavior into the shared startup repair.
- Android-only changes and docs/assets unrelated to the iOS receiver.

## Build59 startup failure status

The uploaded device log showing `NWError -65555 - NoAuth` predates the Build59 commit. Build59 adds `_airplay._tcp` to `NSBonjourServices` and retains `NSLocalNetworkUsageDescription`. If the error remains on Build59/60, the user must enable iPhone Settings → Privacy & Security → Local Network → DerPlay. iOS local-network permission cannot be bypassed by application code.

This port does not alter the shared `NativeReceiver` Bonjour advertisement or the iAP2/MFi/RTSP handshake.

## Local validation results

Passed:

- `Tools/test_upstream_port.py`
- `Tools/test_bonjour_privacy_configuration.py`
- `Tools/test_screen_mirroring_compatibility.py`
- `Tools/test_airplay_route_binding.py`
- `Tools/test_derplay_build_version.py`
- `Tools/verify_derplay_identity.py`
- Swift frontend syntax parse for changed media, PXC, receiver and UI sources
- Standalone Annex-B/WebSocket boundary smoke
- `Tools/test_derplay_automotive_media.py` (FFmpeg decoded pixel hashes identical)
- `Tools/test_generic_easyconn_h264_relay.py` (90 H.264 access units preserved; pixel hashes identical)
- PXC TCP fixture cases in `Test-Logs/build60/pxc-tcp-fixtures.log` (the completed run passed the listed cases)
- `git diff --check`

Environment limitations:

- Full SwiftPM test cannot compile the C crypto target on this Linux host because Apple's `CommonCrypto/CommonCryptor.h` is unavailable.
- The macOS-only Tailing smoke cannot compile here because `CoreGraphics` is unavailable.
- A separate PXC fixture rerun was intermittent; the `cancelProbe` case was not included in the completed passing run and timed out in this Linux environment.

Not performed: Apple Xcode/iOS SDK build, IPA, install, iOS Local Network permission prompt, or real CarPlay/CarLife/vehicle acceptance. Do not describe source checks as device acceptance.
