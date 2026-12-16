# CarWithin upstream review — snapshot 75d6b348

## Input evidence

The review uses the user-supplied `Upstream-Analysis-75d6b3484060-20261214142013.zip`, especially:

- `Upstream-state.json`
- `Pending-commits.txt`
- `Changed-paths.txt`
- `Merge-rehearsal.txt`
- `upstream.patch`

The exact commit list, changed-path inventory, merge rehearsal, and patch are retained under `Upstream/review-evidence/75d6b348/` (the canonical evidence; duplicate copies formerly under `docs/upstream-review/` were removed at delivery checkpoint 118).

## Scope and overlap

The analysis package reports 82 upstream commits pending from the pinned upstream base to `75d6b348`, 188 DerPlay-only changed paths, and 21 paths modified on both sides with different final contents. The supplied merge rehearsal exits with conflicts. This is not a safe candidate for a wholesale merge.

### Upstream changes grouped by purpose

1. **Shared iOS media/transport correctness and performance**: Annex-B range parsing and bounds checks; WebSocket frame-header validation; browser video-frame copy reduction; PXC close/port-release serialization; Ninebot decoder recovery and memory pressure handling; iOS 16 first-video startup diagnostics; PXC heartbeat/reconnect changes.
2. **Vehicle-specific additions and fixes**: new Honda, Gaojin, Voge, CFMOTO, QJ, Benelli and other experimental instrument profiles; Ninebot, Zeeho, Kove and ZXMoto discovery/output changes; model-specific canvas, heartbeat and reconnect adjustments.
3. **OpenCfMotoCore API evolution**: optional capture-canvas override and revised capture reply path, plus corresponding tests. This overlaps DerPlay's generic EasyConn/OpenCfMoto integration and was not copied wholesale.
4. **Android-only changes**: Android app, decoder, transport, tests, manifests and Android release metadata. These do not belong in the current iOS DerPlay build.
5. **Documentation/release/maintenance**: README, contributor/supporter metadata, experimental-profile notes, Android release updates and merge commits.

## Ported into DerPlay Build60

- `AnnexB.swift`: checked NAL ranges, bounds/size validation, range-based AVCC and Annex-B assembly.
- `VideoCodec.swift`: first-byte NAL type, random-access and parameter-set helpers.
- New `WebSocketFraming.swift`: server-side WebSocket frame header encoder.
- `VideoOutputServer.swift`: use NAL ranges and assemble media WebSocket frames without first concatenating a second full payload buffer. Preserve DerPlay's `playerStats` support and settings page, which upstream removes.
- `PxcConnection.swift`: serialize concurrent close operations and wait for old sockets to close before a new session can bind the same ports. Preserve DerPlay's automotive/Ford/OpenCfMoto-specific code paths.
- Protocol boundary tests and a CI structural regression test.

## Not ported in this pass

- No wholesale replacement of the 21 overlapping files, especially `NativeReceiver.swift`, `PxcConnection.swift`, `ReceiverViewController.swift`, `ReceiverConfiguration.swift`, `SameDeviceProbe.swift`, `MotorcycleProfile.swift`, `Info.plist`, `VideoOutputServer.swift`, or `TDSCarKit.xcodeproj/project.pbxproj`.
- No new experimental vehicle profiles or discovery code without the matching hardware and a separate acceptance scope.
- No Ninebot decoder recovery, Zeeho memory/profile work, OpenCfMotoCore capture-canvas API change, or broad TailingConnection/TailingDiscovery rewrite in this pass. These are useful candidates for later, separately tested ports.
- No Android changes.

## Priority: Build59 shared listener authorization

The supplied Build58 device log reports `NWError -65555 - NoAuth` in the shared `NativeReceiver` listener before protocol-specific media sessions start. The log predates the Build59 commit. Build59 already adds the missing `_airplay._tcp` service to `NSBonjourServices` and adds a targeted diagnostic. Upstream snapshot `75d6b348` does not provide a further fix to that shared service-registration path.

If NoAuth persists with Build59/60, the user must enable iPhone Settings → Privacy & Security → Local Network → DerPlay. App code cannot bypass a user-denied iOS Local Network permission.

## Validation boundary

Build60 local checks: selected upstream-port regression, Bonjour privacy declaration, screen-mirroring compatibility, app AirPlay route binding, build metadata, app/widget identity, Swift syntax parsing, Annex-B/WebSocket executable smoke, FFmpeg H.264 relay/pixel-hash tests, and PXC TCP protocol fixture cases passed. The full SwiftPM suite could not build in this Linux environment because Apple's `CommonCrypto/CommonCryptor.h` is unavailable. The macOS-only Tailing smoke could not compile here because `CoreGraphics` is unavailable. The full PXC TCP fixture's `cancelProbe` case timed out in this environment; the other listed TCP fixture cases passed when run without that case.

No Apple Xcode/iOS SDK build, IPA, iPhone installation, Local Network permission prompt, or real vehicle acceptance was performed. GitHub Actions and physical-device acceptance remain mandatory.
