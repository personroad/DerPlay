# DerPlay 0.0.1 Build52 — EasyConn connection repair

## User-visible problem

The supplied DerPlay log showed CarPlay itself completing iAP2, Pair-Setup, Pair-Verify, RTSP and H.264 reception. The EasyConn output then attempted `192.168.1.1:10930`, which was only an unverified gateway candidate, and selected a retired Ford plain-handshake path. TCP returned connection refused before any PXC handshake began.

## What changed

1. The single generic `亿连` profile now sets `usesOpenCfMotoCore = true` and `automaticBikeProfile = true`. It enters `OpenCfMotoPxcBridge` instead of the old native/Ford adapter route.
2. The active flow uses OpenCfMoto's automatic profile selection, Bonjour `_EasyConn._tcp` discovery, gateway probing and same-subnet fallback scan. A gateway address is not persisted or treated as a verified dashboard.
3. The settings search uses the same OpenCfMoto Bonjour discovery as the runtime engine. If no Bonjour result is found, the IP can remain blank and the runtime still performs its full discovery ladder.
4. The active UI no longer offers a brand-specific preset, handshake selector or separate relay switch. The existing entry is simply `亿连`; the obsolete brand-specific invitation QR parser was also removed while normal EasyConn Wi-Fi QR import remains.
5. `NativeReceiver` passes the configured EasyConn FPS cap into the OpenCfMoto profile. `CfmotoOutput` now uses the generic OpenCfMoto media path, guarded H.264 relay, existing CarWithin transcode fallback and OpenCfMoto touch callback.
6. Reconnect address validation uses the active Wi-Fi/bridge local address instead of assuming only `en0`. Connection state updates continue through the existing status callback.
7. The OpenCfMoto bridge accepts negotiated canvases up to 3840×2160. This fixes the previous 1920-pixel guard that would reject wide car displays such as the logged 2016×756 request. PXC rounds capture dimensions to 16-pixel boundaries; the generic EasyConn source canvas now applies the same alignment (2016×752 for the 2016×756 preset) to improve the chance of exact H.264 canvas matching.
8. Existing named vehicle profiles remain unchanged and continue using their existing CarWithin paths. CarPlay receiver, audio, R518 shell, BMS, and the other output modes were not redesigned.

## Video policy

OpenCfMoto owns PXC discovery/session/authentication/media pull and normalized touch events. CarWithin remains the CarPlay source. H.264 direct relay is attempted only when Baseline profile, SPS canvas, negotiated canvas, FPS/bitrate budget and GOP queue are compatible. The supplied log previously reported `avc1.640028` (High profile); the current OpenCfMoto encoder profiles force Baseline, so High-profile input must use the existing decode/re-encode compatibility path unless a target-specific capability is established. This is a compatibility fallback, not an arbitrary extra transcode.

## Validation completed in this environment

- Changed Swift files: `swiftc -frontend -parse` passed.
- `Tools/test_derplay_settings_fusion.sh`: passed, including the existing profile, settings, media and new OpenCfMoto route checks.
- OpenCfMoto bridge loopback smoke: passed with automatic profile selection, a 2016×756 capture request rounded to 2016×752, PXC media pull, reconnect and touch DOWN/UP mapping to normalized CarPlay coordinates/release.
- OpenCfMotoCore selected end-to-end tests: Bonjour result probing, CFDL16 session/touch/reconnect, and discovery rearm passed. The complete unfiltered suite was not claimed as passing; an earlier full run exceeded the available 300-second window.
- H.264 relay FFmpeg tests: 90 access units decoded with identical pixel hashes; incompatibility and queue/budget fallback checks passed.
- Existing automotive media smoke and static output passthrough audit passed.
- `git diff --check` passed.

## Not completed / not claimed

- No Apple Xcode/iOS SDK build, signing, IPA generation, or iPhone installation was performed.
- No physical connection to the user's dashboard has yet been verified with Build52.
- No real vehicle video/touch stability, audio routing, or reconnect acceptance has been performed.

## Deployment

The single package entry remains `DerPlay-OneClick.cmd`. The package deploys the exact Build52 candidate to the configured `develop` branch only when the user runs it and authorizes GitHub. It does not force-push, merge, publish, or sign.
