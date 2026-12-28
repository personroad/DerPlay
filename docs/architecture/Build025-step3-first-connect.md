# Build025 Step 3 — First-connection diagnostics and EasyConn canvas preflight

- Base: `4f0dc5e` (Build024 Hotfix1, branch `build024`)
- Target: Build025 cumulative candidate
- Git commit/push: not performed
- Final Build025 package: not generated

## Task 12 — formal iOS build

The current execution host is Linux x86_64 with Swift 6.2.1. `xcodebuild`, `xcrun`, `cargo`, `rustc`, and `gh` are unavailable. Therefore this environment cannot run the iPhoneOS Xcode build, compile the CarLink Rust static library, or dispatch the repository's macOS GitHub Actions workflow.

Historical Build024 CI evidence records an iPhoneOS Release failure on commit `a559514` caused by the missing `motoplaySettingsKey` member. Build024 Hotfix1 commit `4f0dc5e` restored that member. A fresh formal build of the cumulative Build025 changes is still required; the historical failure is not evidence that Hotfix1 or Build025 currently fails.

Portable Release tests executed in this environment:

- DerPlayCore: 88 tests, 0 failures.
- DerPlayIntegrationContracts: 9 tests, 0 failures.
- DerPlayAutomotiveEasyConn: 22 tests, 0 failures.
- 28 modified Swift files passed frontend syntax parsing.
- `test_build001_architecture.py` passed; 154 app Swift files are included once in the generated Xcode project.
- All 24 scripts in the current CI validation matrix exist.

The full portable quick script exceeded this environment's 180-second single-command window while running sequential compilation-heavy gates. This is a runner timeout, not a reported assertion failure. Its relevant gates were then run individually; results are recorded in the accompanying evidence summary.

## Task 13 — CarLife first connection

Historical Build023 diagnostic summary:

- A discovery attempt targeted 255 UDP destinations; 248 sends failed.
- No TCP callback arrived during the failing attempts.
- After app reinitialization, seven TCP channels connected and authentication/video succeeded.
- The historical summary does not retain the per-destination errno histogram, so it does not prove whether the cause was route selection, interface state, socket lifecycle, or listener cancellation.

Current change is diagnostic-only. It preserves UDP 7999, UDP 8999, the existing seven TCP ports, the existing broadcast/subnet sweep targets, and the two-second beacon cadence. It adds:

- local interface name, IPv4 address, netmask and broadcast snapshot;
- UDP socket creation, broadcast-option and nonblocking setup errors;
- successful/failed datagram counts, errno histogram and sample failed destinations;
- TCP listener cancellation request count and UDP 7999/8999 close results.

No discovery route, protocol payload, port, retry cadence, or automatic reconnect policy was changed. Task 13 remains open until a fresh first-start/stop/restart vehicle log supplies the new errno and resource-lifecycle evidence.

## Task 14 — generic EasyConn first canvas negotiation

Historical log summary showed the first native source using `2016x752`; the head unit then requested `1080x2340`; DerPlay restarted the native source shortly after; the correctly sized first frame followed later. The issue was that the old preflight waited for `CLIENT_INFO` but not for the actual PXC `REQ16` canvas.

Current source change is limited to same-device generic EasyConn auto-match mode:

1. Start the existing PXC output before the native CarPlay source.
2. Poll the PXC connection's acknowledged `peerVideoReport` (from the actual `REQ16` canvas), and also wait for `CLIENT_INFO` when the existing audio preflight is enabled.
3. Bound the wait to four seconds. On a valid canvas, configure the first native `/info` using the effective acknowledged raster and the peer FPS subject to the existing user maximum. On timeout or invalid canvas, retain the previous configured fallback and the existing one-shot correction behavior.
4. Explicit/manual canvas selections are not overridden. No new reconnect loop, media queue, encoder, decoder, frame pacing, or audio policy is introduced.

The PXC protocol rounds requested width and height down to multiples of 16. Thus a raw request of `1080x2340` corresponds to an effective encoded raster of `1072x2336`; the native source must use the acknowledged effective raster, not the unrounded request.

A race guard handles a `REQ16` callback arriving just before the bounded poll times out: if the normal negotiation callback was deferred while preflight was pending, the timeout callback reuses the existing one-shot correction rather than silently dropping that update.

Portable tests cover the actual configuration-application method, effective raster, FPS maximum, unknown/excessive FPS, invalid dimensions, manual-canvas protection, PXC acknowledgement source, bounded wait and UI correction guard. Real vehicle validation is still required.

## Task 15 — cumulative regression and delivery

Not started. No Git commit, no remote push, and no final Build025 full handover package have been created. These remain gated on the formal macOS build and the fresh CarLife/EasyConn vehicle logs.

## Protected behavior

- Build018 system audio fallback remains unchanged.
- Native dynamic frame rate and compressed H.264 passthrough remain unchanged.
- Existing CarLife TCP/audio/video paths remain unchanged apart from discovery diagnostics.
- Existing generic EasyConn audio and video queues remain unchanged.
- Explicit EasyConn canvas selections remain unchanged.
- CarLink transport remains unchanged in this step.
- Frame-rate setting labels remain unchanged.
