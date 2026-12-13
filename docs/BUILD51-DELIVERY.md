> Superseded by Build52. Build51's generic automotive EasyConn route was found to select an unverified gateway and a retired plain-handshake path. Build52 replaces the active route with OpenCfMoto PXC automatic discovery/profile selection. This file is retained as historical delivery evidence.

# Build51 delivery note

## What changed

Build51 is a small, scoped continuation of Build50. It does not replace CarWithin or refactor the existing named vehicle outputs.

1. Generic OpenCfMoto EasyConn PXC now attempts direct H.264 access-unit relay after PXC canvas negotiation.
2. Direct mode is guarded by Baseline profile, exact SPS-derived display dimensions, measured FPS/bitrate budget, supported slice types, and a bounded GOP queue.
3. SPS/PPS are prepended to IDR frames. Dependent P-frames are not arbitrarily dropped. Repeated overload or incompatibility falls back to the previous CarWithin VideoToolbox path.
4. The new path is gated by `usesOpenCfMotoCore` and excludes Automotive adapters. The Build50 profile regression fixture verifies that only the three generic PXC profiles enter it; named Legacy vehicle profiles remain on their prior path.
5. Local display, browser, AirPlay, CarLife and CarLink were audited and left unchanged because their current code already forwards compressed video or uses the native AVPlayer route without VideoToolbox decode/re-encode.

## HLS and AirPlay

HLS (HTTP Live Streaming) is not AirPlay. HLS is a media packaging/streaming format: an `.m3u8` playlist references fragmented-MP4 media segments. Build50/51 uses AVPlayer and AVRoutePickerView; iOS handles the actual AirPlay route and protocol.

The AirPlay HLS packager takes the original CarPlay H.264/HEVC access units and repackages them into fMP4 segments. It does not decode and re-encode the video. This preserves compressed picture data, but segment buffering adds latency. The current HLS implementation is video-only; sound remains on the existing iPhone/Bluetooth route. We did not add a second AirPlay sample-buffer pipeline without device evidence that the existing AVPlayer path is too latent.

If the user instead chooses iOS Control Center > Screen Mirroring, iOS mirrors the whole DerPlay screen natively. That is separate from the in-app AVPlayer/AirPlay media route and cannot be programmatically started by the app.

## Validation completed

- Generic PXC H.264 relay: 90 access units relayed; FFmpeg decoded 90 output frames with identical frame hashes.
- Direct relay rejected a mismatched canvas, sustained queue overload, and over-budget bitrate.
- Existing automotive H.264 relay smoke: 15 decoded frame hashes identical; fallback/recovery checks passed.
- EasyConn profile/menu compatibility fixture: 353 media/parser checks and 64 output identity/routing checks passed.
- OpenCfMoto integration compatibility smoke: 11 assertions passed.
- AirPlay HLS smoke: playlist readiness, session scoping, format recovery, rolling eviction and variable-rate timing passed.
- Static output audit: local display, browser, AirPlay, CarLife and CarLink source paths contain no VideoToolbox decode/re-encode calls.
- OpenCfMotoCore package test suite: 144 passed, 0 failed.
- Swift syntax parse, plist/project lint, and `git diff --check` passed.

## Not completed / not claimed

- No Apple Xcode iOS build, code signing, IPA, or iPhone installation was performed in this environment.
- No physical dashboard has yet confirmed generic PXC direct mode.
- No physical AirPlay receiver test has measured video latency or audio synchronization.
- No physical CarLife/CarLink head-unit test was performed.

Build51 is therefore a source candidate, not a signed or physically accepted release.
