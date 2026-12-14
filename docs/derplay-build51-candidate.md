> Superseded by Build52. The current generic EasyConn route is OpenCfMoto PXC automatic discovery/profile selection; this file records the previous Build51 candidate only.

# DerPlay 0.0.1 Build51 candidate

## Base and scope

- Base: Build50 candidate at `f090ba4` (`Integrate OpenCfMotoCore for generic PXC in Build50`).
- Build number: 50 → 51. Marketing version remains `0.0.1`.
- Product boundary: CarWithin remains the receiver/session/audio/HID core; DerPlay remains the R518 shell and extension business.
- Existing named vehicle profiles are frozen for this change. Their `MotorcycleProfile`, per-model adapters, video sizing, audio route, touch behavior, and output classes are not modified.
- No new protocol family, user-facing connection mode, or global media framework is introduced.

## Workstreams and decisions

### 1. Local CarPlay display

- Keep the existing `H264Surface` / CoreMedia sample-buffer display path.
- The received compressed stream is displayed natively; no decode-and-re-encode cycle is added.

### 2. Browser

- Keep `VideoOutputServer` and its existing MSE / WebCodecs delivery.
- H.264 / HEVC access units are repackaged as fragmented MP4 or WebCodecs packets; video is not re-encoded.
- Browser audio remains the existing optional PCM path; touch and key events continue through the existing HID bridge.

### 3. AirPlay

- Keep the existing iOS `AVPlayer` + `AVRoutePickerView` route. iOS performs the actual AirPlay transport; DerPlay does not implement the AirPlay wire protocol.
- HLS means HTTP Live Streaming: an `.m3u8` playlist references fragmented-MP4 media segments. It is an AVPlayer-compatible media input, not AirPlay itself.
- The HLS packager takes the incoming compressed H.264 / HEVC samples and writes container/playlist metadata. It does not decode or re-encode the video, so it does not add a generation of lossy video compression.
- Segment buffering adds live latency. The current HLS smoke uses a three-segment startup window; actual delay depends on source keyframe cadence and AirPlay receiver buffering.
- Current AirPlay output is video-only. Sound remains on the existing iPhone / Bluetooth route; this candidate does not claim AirPlay audio-track forwarding.
- No second sample-buffer AirPlay pipeline was added: keep the already-working AVPlayer route until real-device latency measurements show that HLS buffering is unacceptable.

### 4. CarLife

- Keep `CarLifeOutput`.
- It parses H.264 Annex-B access units, retains parameter sets, and sends picture NAL units through the CarLife channel. It does not decode or re-encode video.
- Sound remains on the phone / vehicle Bluetooth route; touch and controls continue through the existing CarLife input parser.

### 5. CarLink

- Keep `CarLinkDirect` and the existing relay implementation.
- It updates the codec configuration record and repackages access units for the CarLink transport. It does not decode or re-encode video.
- Sound remains on the phone / vehicle Bluetooth route; touch and keys continue through the existing CarLink input bridge.

### 6. Generic EasyConn / PXC

- Only generic OpenCfMoto PXC, Auto, and generic Legacy profiles attempt the new compressed-frame relay.
- Existing named vehicle profiles—including named Legacy profiles—do not enter this new path.
- Direct relay is accepted only when:
  - input is H.264 Baseline;
  - the SPS-derived display canvas exactly matches the PXC negotiated canvas;
  - measured source FPS and bitrate stay within 15% of the negotiated budget;
  - the bounded GOP queue does not repeatedly overflow.
- The relay preserves picture NAL units and prepends the cached SPS/PPS to IDR frames. It never drops an arbitrary P-frame from a dependent GOP.
- A canvas/profile mismatch, unsupported slice type, sustained over-budget stream, or repeated queue overflow returns to the existing CarWithin VideoToolbox decode/encode compatibility path.
- OpenCfMotoCore remains responsible for generic PXC discovery, session, authentication, media pull pacing, and touch. CarWithin remains the CarPlay media source and existing HID destination.

## Code changes

- `App/CfmotoOutput.swift`: add the guarded direct H.264 relay for generic OpenCfMoto profiles and retain the old transcode fallback.
- `App/TailingDisplayProfile.swift`: expose a read-only `hasFrames` property on the existing bounded GOP FIFO; existing users of the FIFO are behaviorally unchanged.
- `App/Info.plist`, Xcode widget build metadata: bump build number to 51.
- Add a real H.264 FFmpeg relay smoke and a Build50 vehicle-profile snapshot guard.
- No changes to `MotorcycleProfile.swift`, `NativeReceiver.swift`, `CarPlayAudio.swift`, `VideoOutputServer.swift`, `FragmentedMP4.swift`, `CarLifeOutput.swift`, `CarLinkDirect.swift`, or `H264Surface.swift`.

## Validation

Passed in the available Linux environment:

- Generic EasyConn relay smoke: 90 H.264 access units relayed; FFmpeg decoded all 90 frames with identical pixel hashes.
- Direct relay rejects a mismatched canvas, sustained FIFO overload, and over-budget bitrate.
- Existing automotive H.264 relay smoke: 15 decoded pixel hashes identical; compatibility/fallback checks passed.
- Existing generic EasyConn/profile compatibility suite: 353 media/parser checks plus 64 output identity/routing checks passed.
- Existing OpenCfMoto integration compatibility smoke: 11 assertions passed.
- AirPlay HLS smoke: playlist readiness, segment scoping, format recovery, eviction, and variable-rate timing passed.
- Static output audit: local display, browser, AirPlay, CarLife, and CarLink source paths remain free of VideoToolbox decode/re-encode calls.
- Vendored OpenCfMotoCore package tests: 144 passed, 0 failed.
- Changed Swift files passed `swiftc -parse`; `git diff --check` passed.

Not run / not claimed:

- Apple Xcode iOS target build, signing, IPA generation, or installation.
- Real iPhone + AirPlay receiver latency/audio synchronization test.
- Real generic PXC dashboard test proving direct mode is selected and remains stable.
- Real CarLife / CarLink head-unit test.

**Status: Build51 source candidate, not a signed or physically accepted release.**
