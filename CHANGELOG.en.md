# 0.0.1 Build132 — internal development checkpoint (not released)

- Owner-authorized sequential Build number aligned across App, Widget and unsigned IPA naming; Build65 remains historical. No release or Apple/device acceptance claimed.
- Retains the integrated CarWithin Build28 source, independent engine entry and full source rollback mechanism. See the active task ledger.

# 0.0.1 Build65 — internal source checkpoint (not released)

- Integrated the four experimental named CFMOTO MotoPlay presets using the existing OpenCfMoto bridge, model/SSID-scoped negotiated-canvas and display-region settings, 22 px default top margin on the 800NK Advanced, and distinct control/queued/TCP-written status. Instrument touch and handlebar controls remain unverified.
- Retained the earlier pinned 75d6b348 NWF150, STORR500 and DS625X experimental presets, 800×368 correction for the 2025 552X, QJ 600RS/368G/500SR heartbeat and UFR150 VVL pull changes, Ninebot recovery, Zeeho Bonjour/cache handling, browser copy reduction and iOS 16 staged first-picture diagnostics. These are source dispositions, not new physical vehicle acceptance results.
- All 11 existing packages retained under coarse-grained convergence. Full Apple build, actual devices, no-engine host and complete engine upgrade/rollback remain unaccepted. Original upstream release documents remain in the immutable archives; do not adopt upstream product version or release status.
- [Actual source and validation evidence](docs/architecture/UPSTREAM-MOTOPLAY-COARSE-PORT.md).

# 0.0.1 Build64

- Extracted ordered receiver output composition to `DerPlayReceiverSupport`: 13 startup groups and 19 unconditional stop actions. The App still owns concrete outputs, queue, generation and listeners.
- Extracted native PXC close-state and explicit engine selection policies, retaining socket teardown waiting, first error, named protocol topology and authentication behavior. Full session-engine separation remains open.
- Wired browser frames, automotive/OpenCfMoto touch snapshots and configured HID pixel mapping through IntegrationContracts. Missing source PTS is represented as nil, not invented.
- Added a runtime import inventory and CI wiring checks; upstream review remains read-only against pinned evidence.
- Local checks: 27 package tests, 16 PXC TCP scenarios, 353 policy/parser checks, 64 vehicle routing identities, identical decoded pixel hashes for 90 H.264 frames, and project/source guards passed.
- No Apple Xcode/iOS SDK build, IPA, real-device or UxPlay acceptance. Development candidate only.

# 0.0.1 Build63

- **Actual module extraction A:** created `Modules/DerPlayVehicleProfiles` and moved the four DerPlay-owned EasyConn profile definitions (`easyConnGeneric`, `easyConnGenericLegacy`, `easyConnGenericAuto`, `automotiveEasyConn`) into a standalone catalog. `MotorcycleProfile` remains a compatibility facade; stable raw IDs, menu order, canvas dimensions, FPS and PXC policy values are preserved.
- Moved `EasyConnGenericCanvas` and its per-SSID learned-canvas preferences into the vehicle profile package without changing the legacy UserDefaults key prefix, seven raw values, dimensions or validation bounds.
- **Actual module extraction B:** created `Modules/DerPlayReceiverSupport` and moved `ReconnectingInstrument`, immutable reconnect probes and the pure stale-video decision policy out of `NativeReceiver`. The receiver still owns queue scheduling, network checks, keyframe requests and UI callbacks.
- **Actual module extraction C:** moved Ford plain-handshake service matching, CLIENT_INFO, ordinary capture validation, auxiliary business replies, button diagnostics and authentication-failure policy into `FordPlainProtocol`. `PxcConnection`, `EasyConnDiscovery` and `CfmotoOutput` now call that explicit protocol boundary. No automatic downgrade from secure/authenticated PXC to Ford plain mode was added.
- Linked the new local packages through the Xcode project generator and expanded architecture CI/ownership checks across all DerPlay packages.
- Preserved CarWithin named-vehicle behavior, PXC/iAP2/MFi/RTSP session flows, OpenCfMoto generic PXC, H.264, HID/touch, CarLife, CarLink, browser output and iPhone system Screen Mirroring.
- **These are three real, bounded source migrations, not a claim that the whole CarWithin core is now a standalone package.** NativeReceiver output startup, the full PXC state machine, named vehicle definitions and ReceiverViewController remain in the App target and are next-stage work.
- Local validation: 21 Swift package unit tests passed across four packages; 353 EasyConn/profile pure-logic and parser checks passed; all 16 CarPlay TCP fixture scenarios passed; 15 FFmpeg-decoded frames had identical pixel hashes; project wiring, screen mirroring, Bonjour/local-network, shared listener, upstream snapshot and source ownership checks passed.
- The Linux environment lacks Apple `Darwin`, `CoreGraphics` and Xcode/iOS SDK. No Xcode iOS target build, IPA, iPhone installation, physical dashboard or UxPlay acceptance was performed.

# 0.0.1 Build62

- **Actual module extraction:** moved the DerPlay-owned `AutomotiveEasyConnAdapter.swift` out of the App source tree into the standalone local Swift package `Modules/DerPlayAutomotiveEasyConn`. The old source file was removed; this is not a duplicate copy.
- Updated app consumers to import the standalone automotive integration module and updated the Xcode project generator to link its local package product.
- Preserved existing automotive adapter behavior, preference keys, service-name matching, touch parsing, canvas limits, network bindings and connection history. No OpenCfMoto PXC handshake, CarPlay receiver lifecycle, or HID session behavior was changed.
- Added six module tests and wired package tests, source ownership checks and project wiring checks into architecture CI.
- Updated legacy smoke harness paths; generic EasyConn routing, OpenCfMoto routing, FFmpeg H.264 decoded-pixel equivalence and project wiring checks passed.
- This is the first real Integration code extraction only. `NativeReceiver`, `PxcConnection`, `MotorcycleProfile` and `ReceiverViewController` remain shared boundaries for later migrations.
- Apple Xcode/iOS SDK build, IPA generation, iPhone installation and physical dashboard acceptance have not been performed here.

# 0.0.1 Build60

- Port selected low-risk fixes from CarWithin upstream 75d6b34 on top of Build59; do not merge the 82 commits wholesale.
- Add range-based Annex-B NAL parsing and preallocated output assembly to reduce per-frame Data copies.
- Add independently tested WebSocket frame-header encoding and send browser media headers/payloads in one output buffer while preserving DerPlay browser playback statistics.
- Port PXC teardown serialization so a new session waits until sockets from a concurrent close have actually been released.
- Retain Build59 `_airplay._tcp` Bonjour declaration and NoAuth diagnostics; the user must still grant DerPlay Local Network access in iOS Settings.
- Do not wholesale replace overlapping DerPlay files such as NativeReceiver, PxcConnection, ReceiverViewController, Info.plist, vehicle profiles, or the Xcode project; iAP2/MFi/RTSP handshake remains unchanged.
- Add regression checks and Annex-B/WebSocket boundary unit tests.
- Source-level checks only; GitHub Actions Xcode build and physical iPhone/head-unit acceptance remain required.

# 0.0.1 Build59

- Fix the shared Bonjour authorization failure that prevented every CarPlay mode from starting in Build58. `NativeReceiver` advertises `_airplay._tcp` through `NWListener.Service`, but the app's `NSBonjourServices` array omitted that service type; on-device Network.framework returned `NWError -65555 NoAuth`, after which the receiver stopped.
- Add `_airplay._tcp` to `NSBonjourServices` while retaining `_tds-carkit._tcp`, `_carplay-ctrl._tcp`, and `_EasyConn._tcp`; keep the existing `NSLocalNetworkUsageDescription`.
- Add a targeted `NoAuth` diagnostic that points users to the Bonjour declaration and iPhone Settings → Privacy & Security → Local Network permission for DerPlay.
- Add an automated regression test that checks all Bonjour service types used by app source are declared in `NSBonjourServices`, and make it a required GitHub Actions check.
- This change is limited to local-network privacy declarations and diagnostics. It does not alter iAP2/MFi, RTSP, H.264, CarLife, EasyConn/PXC/OpenCfMoto, touch, or video-output protocols.
- Static/source checks are not device acceptance. GitHub Actions must build the exact candidate, and an iPhone test must confirm Local Network access is allowed and each mode starts.

# 0.0.1 Build58

- Restore DerPlay's optional in-app AirPlay video output while retaining Build57's iPhone system Screen Mirroring scene fix. The two output paths remain separate and user-selected.
- Restore the AirPlay output mode in Interconnection Mode. Only when the user explicitly selects it and starts CarPlay does DerPlay create a session-scoped HLS URL, start AVPlayer, and install a video-prioritized `AVRoutePickerView`.
- Use the iOS-supported route picker API; do not access the macOS-only `player` property. Disable AVPlayer's automatic external playback when an external screen becomes active, so it does not silently take over Control Center Screen Mirroring. Users can still explicitly choose a media receiver from DerPlay's AirPlay output settings.
- Keep the AppDelegate/SceneDelegate guard that declines non-interactive external-display scenes; DerPlay does not create its own external window for system mirroring.
- Clarification: `NativeReceiver`'s runtime `_airplay._tcp` advertisement is the incoming CarPlay receiver service used by iPhone to discover DerPlay. It is not the app's outgoing HLS video sender advertisement and remains required for CarPlay input.
- Keep EasyConn/PXC/OpenCfMoto, Browser, CarLife, CarLink, vehicle profiles, touch, and local video rendering. HLS remains an experimental video-only output; UxPlay/TV interoperability and real-device AirPlay acceptance are pending.
- Static regression checks, HLS/fMP4 smoke, and Swift syntax parsing passed. No Apple Xcode/iOS SDK build, IPA, or iPhone/UxPlay device test was performed in this environment.

# 0.0.1 Build57

- Fix normal iPhone system Screen Mirroring being replaced by an app-owned external-display scene. `AppDelegate` assigns `SceneDelegate` only to `.windowApplication`; non-interactive external-display roles receive a configuration with no delegate, and `SceneDelegate` has a second role guard before creating a `UIWindow`.
- This addresses the iOS 16–26 UIScene behavior where attaching an app window to `windowExternalDisplayNonInteractive` stops mirroring the primary iPhone screen and instead shows a separate, non-interactive app window.
- Temporarily remove DerPlay's experimental AirPlay HLS sender entry from selectable output modes and migrate saved selections to Browser. Clarification: `NativeReceiver` still advertises `_airplay._tcp` as the incoming CarPlay receiver service discovered by iPhone; this is not the app's HLS sender advertisement. iOS Control Center continues to own system Screen Mirroring.
- Preserve CarPlay, EasyConn/PXC, browser output, CarLife, CarLink, vehicle profiles, touch, and local video rendering paths; no connection protocol changes.
- Static regression checks cover external-scene rejection, removal of the app-level HLS menu mode, saved-setting migration, and lazy video-layer creation. Apple Xcode build, iPhone installation, and UxPlay device acceptance remain pending.

# 0.0.1 Build56

- Defer creation of the local `AVSampleBufferDisplayLayer`: launching DerPlay and browsing the home screen no longer allocates or attaches the hardware video display layer. It is created only when incoming CarPlay video parameter sets are ready for local rendering.
- On CarPlay session reset, stop media requests, clear the displayed image, remove the layer and its notification observers; the next session creates a fresh layer on demand.
- Add AirPlay screen-mirroring diagnostics for `UIScreen.isCaptured`, app/scene lifecycle, audio-session category/mode/options, current output route, and whether the local display layer exists.
- Leave CarPlay iAP2/MFi/RTSP/H.264 protocol, browser streaming, AirPlay HLS packaging, and touch-coordinate logic unchanged.
- This candidate tests whether the idle hardware video layer is related to the reported “opening DerPlay freezes UxPlay” behavior. Static regression checks do not prove the device-side root cause; an iPhone + UxPlay test is still required.

# 0.0.1 Build55

- Bind `AVRoutePickerView.player` to DerPlay's active AVPlayer so route selection targets the HLS video player instead of only changing the app-wide audio route.
- Clear the route-picker player binding when the AirPlay session stops.
- Keep AVPlayer item/playback/external-video/route/error diagnostics in Release logs.
- Keep bounded AirPlay HLS HTTP request diagnostics in Release logs to verify whether a receiver requests the playlist, initialization segment, and media segments.
- This is an AirPlay routing and diagnostics fix; no Apple Xcode build, UxPlay/TV interoperability test, or physical-device acceptance has been performed yet.

# 0.0.1 Build54

- Follow OpenCfMoto's DashMemory approach: learn the negotiated generic PXC canvas per Wi-Fi SSID and use it as the next CarPlay source canvas, matching the dashboard's orientation and aspect ratio.
- Follow OpenCfMoto's canvas-coordinate model for touch: invert the same centered aspect-fit viewport used by video before forwarding contacts to CarPlay HID; black bars are not touch targets.
- Preserve the upstream PXC handshake, identity exchange, touch-frame decoding and GhostTouchFilter. No changes to the working connection or media protocol.
- Add tests for learned portrait canvases, SSID isolation and touch mapping on a 1072×2336 canvas.
- Source and runnable pure-logic/protocol regression tests completed. Xcode device build and physical-dashboard verification are still required, including the second launch after the canvas is learned.

# 0.0.1 Build53

- Fix the generic EasyConn/OpenCfMoto PXC session abort immediately after video-canvas negotiation: the bridge incorrectly applied a landscape-only 2160-pixel height cap to portrait canvases.
- Reuse the EasyConn output's shared per-edge and total-pixel validator, accepting the logged 1072×2336 canvas (each edge up to 4096; total pixels capped at 3840×2160).
- Add portrait/long-canvas coverage for 1072×2336 and 4096×2024 while continuing to reject dimensions exceeding the edge or pixel budget.
- Leave existing named CarWithin vehicle profiles, R518, BMS, audio core and other interconnect modes unchanged.
- Source, static and simulated tests completed; Apple Xcode build and physical dashboard retest remain pending.

# 0.0.1 Build52

- Fix the single generic EasyConn entry to use OpenCfMoto PXC discovery, automatic device-profile selection, session, media pull and touch path.
- Remove the active Ford-specific default, handshake selector and candidate scan from the user flow; a gateway address is no longer treated as a verified dashboard.
- Use the same OpenCfMoto Bonjour discovery for manual search; leave the address blank for full automatic discovery.
- Keep existing named vehicle profiles on their original CarWithin implementation.
- Align generic EasyConn source canvas to PXC 16-pixel capture dimensions and allow negotiated wide displays up to 3840×2160.
- Keep H.264 direct relay gated by Baseline/profile/canvas/FPS/bitrate/queue compatibility; fall back to the existing transcode path when needed.
- No Apple Xcode build, IPA, or physical dashboard acceptance is claimed.

# Release Changelog

**English** · [简体中文](CHANGELOG.md) · [Back to Project Home](README.en.md)

For release packages, checksums, and full release assets, see [GitHub Releases](https://github.com/xmz28/CarWithin/releases).

## DerPlay 0.0.1 Build51 candidate (unsigned; physical dashboard acceptance pending)

- Generic OpenCfMoto EasyConn first attempts H.264 access-unit passthrough. It is enabled only when Baseline profile, negotiated canvas, measured frame rate, and bitrate are compatible; otherwise, or after sustained queue overload, it falls back to the existing CarWithin transcode path.
- The relay preserves picture NAL units and prepends SPS/PPS to IDR frames. A bounded GOP queue avoids dropping dependent P-frames.
- Scope is limited to generic EasyConn PXC / Auto / generic Legacy presets. Existing named vehicle profiles retain their current CarWithin output implementations.
- Local display, browser, AirPlay, CarLife, and CarLink already use compressed-video passthrough or the native playback route; no duplicate media pipeline was added. AirPlay HLS is only AVPlayer input packaging and does not re-encode video; audio remains on the current iPhone/Bluetooth route.
- Added an FFmpeg smoke test for generic EasyConn H.264 relay: all 90 decoded frame hashes match, and canvas mismatch / sustained queue overload reject passthrough; added a no-transcode source audit for local, browser, AirPlay, CarLife, and CarLink outputs.
- Not yet built with Apple Xcode, signed, installed on iPhone, or accepted on a physical dashboard. This is not a published or install-ready release.

## DerPlay 0.0.1 Build50 candidate (unsigned; physical dashboard acceptance pending)

- Route generic PXC, automatic-profile and Legacy presets through the vendored OpenCfMotoCore session engine while keeping CarWithin's model-specific instrument protocols separate.
- Add OpenCfMoto Bonjour `_EasyConn._tcp` discovery, actual Wi-Fi gateway lookup where available, same-subnet probing and fallback port scanning; an explicitly configured target IP remains the only allowed peer.
- Restore OpenCfMoto's recoverable retry/reconnect behavior and remove the unconditional `forceNonTouch` setting from automatic profiles.
- Bridge OpenCfMoto instrument touch contacts into CarPlay HID with stable multi-touch IDs, normalized canvas coordinates and release-on-disconnect behavior.
- This candidate contains only the PXC integration and required build metadata. Apple Xcode build, signing, iPhone installation and physical dashboard acceptance remain pending; it is not a published or install-ready release.

## 1.1.2 Updates

- Added an experimental preset for the 2025 Wuyang Honda NWT150 Pro 7-inch dashboard.
- Fixed reconnect loops on the NWG150, improved frame pacing on the Voge 250RR, and adjusted the CFMOTO 800MT-X portrait layout.
- Added Debug Mode for viewing, exporting, and clearing diagnostic logs. Fixed stale primary data after an auxiliary read times out on YanYang BMS.

## 1.1.1 Updates

- **Importable vehicle presets:** Import `.cwprofile` packages from files, GitHub links, or QR codes under Settings → Vehicle Presets, with single or grouped menus, swipe-to-delete, and automatic GitHub Release update checks.
- **Declarative protocol engine:** Describe bounded TCP/UDP control handshakes, heartbeats, length-framed replies, UDP video packetization (H.264 or JPEG), and an independent CarPlay source canvas. See the [vehicle preset specification](docs/vehicle-presets.md).
- Verified on-vehicle video output with a declarative preset on a Ninebot 5-inch dashboard. Reconnection, extended sessions, and other models and display sizes still need testing.

## 1.1.0 Updates

- Start or stop CarPlay directly from Shortcuts. Fixed the overlay left behind when closing Picture in Picture.
- Added experimental CFMOTO 800MT-X, Voge 250RR, and direct CarLink output. Expanded dashboard auto-start.
- Improved CarPlay startup and ANT reconnection, and reduced the download size.

## What’s new in iOS 1.0.11

- Added experimental presets for TAILG 7-inch, Zontes 150D, and ZEEHO AE3 / AE3i 5-inch dashboards.
- Corrected the initial canvas for ZEEHO AE5i Pro and the generic 2024 Benelli 552X preset.
- Improved reconnects for Ninebot 5- and 7-inch dashboards, handling of Shouqu connection loss, and auto-start after CFMoto and ZEEHO 6.2-inch recovery timeouts.
- Live Activities are off by default on new installations. Existing preferences are retained.

See [source builds and MFi identity](SOURCE-BUILD.md#ios) for development.

## What’s new in iOS 1.0.10

- Added ZXMOTO 820R and ZEEHO AE6 Pro, plus experimental presets for Wuyang Honda NWG150 and Haojue UFR150 VVL. The two experimental presets still need extended vehicle testing.
- Improved reconnection on KOVE 450RR Isle of Man II (H.264), ZEEHO 6.2-inch, and CFMOTO 5- and 6.2-inch dashboards.
- Added Shortcuts and Live Activities, independent BMS display options, and customizable volume-button controls.
- Stabilized the order of Bluetooth scan results and extended support for legacy ANT battery telemetry.

## What’s new in 1.0.9

- **Ninebot auto-start and reconnect:** Once auto-start is enabled, return to the vehicle, connect your iPhone to the dashboard Wi-Fi, and open CarWithin to start CarPlay automatically. Pair the vehicle first if it requires Bluetooth wake-up. Automatic recovery after returning to the vehicle was tested on 4.3-inch and 5-inch dashboards. The 4.3-inch, 5-inch, and 7-inch profiles save paired vehicles separately and select them automatically after pairing.
- The browser receiver retries unresponsive connections and requests fresh video on reconnect. Repeated background reconnects were tested.
- **Dashboard auto-start:** Available on supported ZEEHO, CFMOTO, and Ninebot models, plus 4.3-inch Tailing and Shouqu dashboards. Turn it on in Connection Settings or Diagnostics & Experiments. It is off by default.
- Added a KOVE 800X Hard profile with 592×800 portrait H.264 output. The contributor confirmed projection on a vehicle with the public iOS release.
- Updated Shouqu recovery and experimental profiles. Vehicle testing is still pending.
- Improved first-frame recovery and ANT data reconnection. First-frame compatibility passed on a newer iPhone. Older iPhones and ANT hardware still need testing.

## What’s new in 1.0.8

- Shouqu 4.3-inch resends static JPEG frames. Experimental 5-inch and 6.2-inch profiles are available. The 6.2-inch profile accepts 1024×512 or 1024×544 as reported by the dashboard. Sustained projection still needs vehicle testing.
- Reduced frame scheduling delay on Ninebot 4.3-inch, verified on a vehicle.
- Fixed an early disconnect on dashboards using the ZEEHO AE4i Pro+ preset. Added ZEEHO AE5i Pro, Honda NS150GX (2025), Cyclone RT150E, ten experimental dashboard presets contributed by Leon, and a separate KOVE 450RR Isle of Man II H.264 preset.
- Renamed the vehicle settings page and updated contributor credits.

## What’s new in 1.0.7

- Fixed the KOVE 625X dashboard handshake. Projection was confirmed on one bike.
- Ninebot 4.3-inch adds BLE pairing and auto-wake. Video starts after a valid dashboard heartbeat and stops if contact is lost.
- Set per-output margins in Settings → Display → CarPlay display area.
- Added experimental dashboard profiles for Honda NS150LA, NS125LA ABS with the 5-inch TFT, and 2025/2026 ZXMOTO 500RR.
- BMS cards add large-value and draggable layouts and remaining/total capacity. Added read-only Dianling support and Xiaoha battery-level broadcasts.
- Fixed a case where Picture in Picture could not reopen after being closed.

Contributors reported successful projection on both Honda models. Long-running Ninebot black screens, ZXMOTO variants, and the new BMS devices still require hardware follow-up.

## What’s new in 1.0.6

- Added support for Shouqu 480×208 instrument projection.
- Added a ZEEHO AE4i Pro+ profile and improved CFMOTO dimension negotiation, connection retries and encoder recovery.
- Expanded optional BMS cards and access for multiple battery brands. New models still require hardware validation.
- Added more motorcycle instrument profiles and improved connection diagnostics.

The Shouqu report covers the tested instrument only. Other models, firmware, lock-screen behavior and extended use need separate testing.

## What is new in 1.0.5

- Added output profiles for ZEEHO SE+ 5/5.5-inch, AE2 Pro 5-inch, and CFMOTO 5/6.2-inch dashboards, with a reorganized output menu.
- Added optional ANT BMS telemetry and battery cards, disabled by default.
- Added English app and browser-receiver interfaces; some new dashboard messages still fall back to Chinese.
- Improved saved Wi-Fi passwords, CarLife discovery and AirPlay recovery, and added supporter and contributor views.
- Added Feedback & Suggestions between Diagnostics and experiments and About.

The maintainer checked existing functionality for regressions. The new ZEEHO, CFMOTO and ANT BMS paths still need corresponding hardware testing by the maintainer; builds and simulated protocol tests do not establish compatibility with every model.
