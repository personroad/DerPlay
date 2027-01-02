# Build295

Consolidate all nine post-Build294 capability, preflight, native SETUP, record-level codec, scoped audio lifetime, touch, buffer retirement, control-write stall recovery and scheduling increments. Preserve protected protocols and historical task IDs. See docs/Build295-Handover.md, docs/Build294-Pending-Capability-Stage1-3.md and docs/Build295-Verification.md. Apple Full and device acceptance pending; no production IPA or raw logs.

---

# Build294

Approved exact menu vector icons; gray historical OEM image experiment; standard quality and automatic shared codec/FPS defaults, fixed local native-audio off, Free Canvas grouping. CarLife rotation moved; other modes remain automatic/read-only pending native canvas validation. Runtime mode-scoped settings editing remains unresolved. Targeted checks only; Apple Full/device pending. No standalone raw logs in delivery.

---

# Build293

Fix two Build292 Apple SDK compilation errors by replacing nonexistent UIListContentConfiguration.attributedSecondaryText with native UILabel attributed text and a self-sizing stack for rich guide/profile rows. Preserve the existing formatting, normal settings controls, profile persistence and protocols. Five targeted Linux checks passed; Apple Full and device validation pending. No standalone raw logs in delivery.

---

# Build292

Fix missing conditional CoreGraphics imports in three geometry test fixtures after Build291 Apple Full attempt 2 failed before Xcode compilation. No production Swift changes; all four targeted local test scripts passed. No Apple SDK or production IPA verification. Standalone raw logs are omitted from delivery per user request; complete Git history and task documents remain.

---

# Build291

Fix stale home-glass crop entry assertion observed in Build290 Apple Silicon Full run 53145647273. No production Swift changes. Apple Full not yet rerun. Pending mode-specific settings isolation remains unresolved.

# Build290

详见 `docs/Build290-Tasks.md`。累计补丁交付，运行中互联模式设置同步尚未完成，Apple Full 待验。

## 0.9.9 Build289

- Integrate pending compact settings, independent default themes and music following, staged Wi-Fi edits, BMS overlay retirement and full local BMS settings, adaptive lyric-style status, edge navigation and outside-tap dismissal.
- Reorder picture quality, codec and frame rate; match generic vehicle artwork; retire browser screen-history management and CarLink legacy handlebar settings.
- Targeted Linux regressions passed; Apple Full and device acceptance pending.

## 0.9.9 Build288

- Fix the Build287 theme interpolation actor-isolation compilation failure and strengthen actor-aware semantic tests. No visual changes. Apple Full rerun pending.

## 0.9.9 Build287

- Group embedded settings within the existing Regular glass, resolve icon appearance before first load, and hide menu content before collapse.
- Add ten persistent gradient themes with automatic artwork and custom backgrounds retained; adapt logs and the QR card wrapper.
- Native device rendering remains unverified.

## 0.9.9 Build286

- Native Clear home and dark Regular menus; retire tint/opacity experiments.
- Synchronize drag geometry, preserve the fixed controls, simplify settings and adapt feedback/contact pages. Artwork and playback glass are enabled by default.
- Device optics and full Apple builds remain unverified.

## 0.9.9 Build285

- Remove the failed local backing; retain one tinted native Clear glass surface and underlying home elements. Improve embedded menu contrast and native switch geometry.
- Add bounded startup, artwork render and menu motion observations; Apple Full and device acceptance pending.

## 0.9.9 Build284

- Keep the selected native glass style across expansion; add local adaptive contrast backing and stronger secondary menu ink.
- Preserve shared menus and geometry; device optics remain unverified.

## 0.9.9 Build283

- Animate Clear to Regular native glass on the existing home card, with reversible drag, fixed bottom controls and symmetric outer margins subject to safe area.
- Embed favorites in the same settings container; preserve stored profiles and legacy accessibility fallbacks.
- Update the outdated media assertion without changing media production code. Apple Full and device validation remain pending.

## 0.9.9 Build279

- Consume each fresh generic EasyConn fallback image once; isolate media revisions and require an actual waiting consumer for producer-side overflow recovery.
- Reuse bounded release preview timing instead of duplicate DEBUG statistics.
- Retire old CarLife video workers and queues at connection boundaries. Preserve pause semantics, native negotiation and required compatibility. Apple Full/device validation pending.

## 0.9.9 Build278

- Bound local preview IDR backlog at the existing 12-delivery limit; recover only after drain.
- Generic EasyConn native relay: do not rearm recovery without a new real 114 pull. Preserve GOP, compatibility and native declarations.
- Log outstanding CarLife writes at existing timeout retirement; no timeout or codec changes.
- Stop unverified dynamic/minimum FPS investigations. Actual Apple CI and device validation pending.

## 0.9.9 Build277

- Reconcile the reviewed Build275 generic EasyConn FPS declaration change with the pinned native protocol gate, requiring exact current bytes and historical reconstruction.
- Prioritize recorded execution-step failures over runner capacity hints; update the historical CarLife feedback wiring check. No native media changes or Full gate changes. Apple Full on both architectures remains pending.

## 0.9.9 Build276

- Reset the RTSP framing buffer only when a new CarPlay event TCP connection is admitted, so incomplete retired-stream responses cannot contaminate the replacement. Preserve verification, CSeq, encryption, keyframe and media policies.
- Phase four feedback research: no unverified dynamic bitrate, quality or FPS commands; Apple Full and device acceptance remain pending.

## 0.9.9 Build275

- Separate generic EasyConn peer FPS, native relay reference, fallback encoder target and TCP output; skip unused private rate windows when no explicit limit exists. Standard generic preflight preserves selected native maximum; dedicated profiles unchanged.

## 0.9.9 Build274

- Generic EasyConn pulls cancel resolved timeout tasks after frame delivery or queue closure; preserve genuine timeout, NO_FRAME, FIFO/GOP bounds and local TCP completion.
- Report handled 114 cadence, queued-at-pull count, completion-to-next-handled-pull interval and queued payload snapshots using the existing telemetry window.
- Keep dedicated profiles, audio and native negotiation unchanged; device backlog and Apple Full acceptance remain pending.

## 0.9.9 Build273

- CarLife music PCM retires an empty worker without an extra timer callback, retaining the next sample boundary.
- Report planned versus additional local queue wait; preserve pacing, bounds and compatibility.
- Device playback/buffer and Apple Full acceptance remain pending.

## 0.9.9 Build271

- Replace two removed FFmpeg frame-sync options in media regression tests while preserving per-frame equivalence checks.
- Use functional gate names and synchronized log/evidence manifests; preserve all 22 independent and 19 F04 gates. No production media changes.
- Native Apple CoreMedia execution, Full CI and device acceptance remain pending.

## 0.9.9 Build270

- Fix deferred CoreMedia allocation (-12707) while retaining direct final-buffer writes and random-access recovery after sample preparation failure.
- Separate native Darwin CoreMedia tests from the Linux lazy-allocation fixture; correct Intel lipo argument ordering and pending-audio admission regression tests. Keep all gates.
- Local media and portable F04 gates pass. Apple SDK, Full CI, physical display and performance acceptance remain pending.

## 0.9.9 Build269

- Add a paired Build261/268 physical-device measurement plan, blank evidence manifest and offline validation/summary tool. Media runtime unchanged.
- Physical Apple device and head-unit measurements remain pending.

## 0.9.9 Build268

- Preserve local browser-output ingress time across the asynchronous queue and guard GOP freshness against inverted/future timestamps; retain existing WebCodecs, timed MSE and fMP4 behavior.
- Audit native media timing without inventing video PTS, wire fields or a shared clock; retain RTP, CoreMedia, CarLife and EasyConn timing policies.
- Targeted regression checks passed; Apple SDK, physical synchronization, performance and unverified protocol mappings remain open.

## 0.9.9 Build267

- Generic EasyConn navigation tail waits for the existing writer completion instead of 5 ms polling. Dedicated instrument paths retain the original behavior.
- Preserve sample pacing, partial PCM tails, STOP ordering and call preemption; add Swift Core end-to-end regression coverage for blocked writes, failure, disconnect and same-source extension.
- Apple SDK build, physical playback and performance verification remain pending.

## 0.9.9 Build266

- Write local preview samples directly into the final CMBlockBuffer, removing the intermediate length-prefixed Data and its second full-payload copy. Preserve CoreMedia sample format, Host Clock timing, native display layer, format transitions and keyframe recovery.
- Add a bounded AVCC/HVCC direct-memory writer and real H.264/H.265 byte/decode-pixel equivalence tests.
- Apple SDK compilation, iOS device rendering and measured memory/performance gains remain pending; the Linux CommonCrypto limitation is not an Apple build result.

## 0.9.9 Build025

- Unify output-picture telemetry using confirmed send/write completion evidence; unknown values remain unknown and do not imply vehicle acknowledgement or display.
- Hide the local BMS overlay in generic projection modes while preserving BMS acquisition and recording.
- Add CarLife first-discovery diagnostics for network interfaces, UDP send results/errno and socket retirement without changing discovery protocol or cadence; real-device root-cause confirmation remains pending.
- Add generic EasyConn first-canvas preflight to use the head unit's actual canvas before native CarPlay startup when available; preserve the compatibility fallback on timeout. Physical-device validation remains pending.
- Add focused CI gates and regression checks. Formal Apple Xcode/Rust builds and vehicle acceptance remain required.

## 0.9.9 Build024

- Consolidate connection settings and mode-specific video controls; refine Wi-Fi presets, Live Activities/BMS and project feedback; retire standalone video casting and HLS while preserving system mirroring and native CarPlay; fix EasyConn status, vehicle information and local frame-rate/codec telemetry.

## 0.9.9 Build023

- Replace CarLife 10 ms audio backlog polling with actual send completion or the existing head expiry deadline. Preserve sample pacing, limits and audio fallback.
- Publish retirement of stalled audio links immediately.
- Add focused Swift regression for production transport and audio pump; Apple build and device validation remain pending.

## 0.9.9 Build022

- Current CarLife: do not drop a real access unit solely by local source age when no TCP bytes are outstanding; preserve actual backlog, GOP recovery and legacy behavior.
- Extend the real relay fixture and add an independent CI gate; no extra queue, clock, retry or synthesized frame.
- Preserve Build019/020 EasyConn simplifications and Build018 audio policy. Other local strategies remain pending evidence, Apple and physical validation.

## 0.9.9 Build021

- Fix the misplaced `@discardableResult` attribute in `PxcConnection`; restore it to `waitForH264Request()`.
- Add a focused Swift 5 semantic type-check gate for the PXC property/function declaration shape, including a negative compiler control. The full iOS target remains semantically checked by the Release Xcode build.
- Preserve Build020's single bounded EasyConn H.264 FIFO and its GOP/session-generation/114 behavior. Do not change CarLife audio pacing or caches.
- Freeze the Build018 device-accepted audio fallback policy. This compiler fix alone does not establish a successful Apple build or device acceptance.

## 0.9.9 Build017

- Prefer the previously observed vehicle playback compatibility profile for peers reporting no microphone. Add opt-in explicit-zero input-field trials; keep accessory capture blocked, and log actual serialized fields. Native voice routing remains unverified.

## 0.9.9 Build016

- Preflight live microphone evidence for standard CarLife and generic EasyConn; unknown remains compatibility.
- Bound native declaration correction to one guarded reconnect per manual start, outside active voice/call.
- Preserve Wi-Fi downlink, manual geometry and working accessory capture; actual OS input routing requires device testing.

## 0.9.9 Build015 — Native system voice routing (device validation pending)

- Standard CarLife and generic EasyConn: omit accessory input formats when the live peer reports no admitted vehicle input; retain output formats and freeze the declaration per native control session.
- Do not start application capture or force a microphone for scoped Siri/telephony; log unresolved native negotiation conflicts. Native OS routing remains unverified.
- Preserve permission and interruption gates, working vehicle capture, Wi-Fi downlink, manual orientation and generic call ownership.

## 0.9.9 Build014 — Microphone admission and audio ownership (device validation pending)

- Honor CarLife VOICE_MIC and generic EasyConn supportMic before attempting external capture.
- Separate capture retirement from Siri playback; retry pending system input only on permitted interruption recovery.
- Protect generic EasyConn call ownership against late music packets, without changing TCP queue or pacing.
- Preserve manual orientation, Wi-Fi playback and codecs. Add authentication-stage diagnostics; legacy connection and startup remain open.

## 0.9.9 Build013 — CarLife regression work (device acceptance pending)

- Authenticated INIT preflight for same-device automatic CarLife; deferred early INIT for 4.0, without authentication bypass.
- Explicit CarLife automatic-size canvas direction: reported/landscape/portrait; not automatic rotation detection, no video scaling or re-encoding.
- One bounded recovery for explicit native startup failure, control listener recovery; audio path unchanged.
- Browser PCM fixture, CI timeout/log capture, Windows Git mode and artifact retry fixes.
- Portable tests do not establish Apple compilation or physical vehicle acceptance.

# 0.9.9 Build011

- Browser: remove legacy 30–60 / multiple-of-five fMP4 restriction; accept the existing native 1–60 integer FPS declaration range. Exact nominal sample duration using the LCM of the old container timescale and selected rate; no new source clock or FPS controller. Browser page revision 1.0.20.
- Preserve the previous native FPS declaration only through a necessary automatic browser restart with an unknown refresh rate for the same screen profile. Never report the retained value as a new measurement.
- Generic EasyConn only: based on supplied AA-Bridge 0x72/NO_FRAME behavior, wait up to 200 ms for an actual requested frame, then send a four-byte zero-length protocol response. Do not count it as a video frame or request an IDR. Dedicated instrument behavior unchanged; Wi-Fi peer compatibility remains to be verified.
- Recheck current authorized media connection after asynchronous frame wait; add empty-response counters and qualified closure diagnostics. Do not infer the close initiator.
- Preserve existing CarLife geometry/touch, audio capture and playback, native CarPlay, CarLink and CI monitoring. CarLife physical display-area and iOS call microphone limitations remain open. Add independent media-format regression gate. Actual Apple build and physical-device verification pending.

# 0.9.9 Build010

- CI-only: independent compiler deadline, bounded console relay, CPU/RSS/process snapshots and local atomic status. Timeout/cancellation cleanup and fault injection tests.
- Xcode CAS off by default for diagnosis; optional on/off comparison, existing Release iPhoneOS target and signing settings unchanged. Preserve 42-minute Job and 27-minute Step ceilings; reserve tail budget.
- Upload compile log checkpoint immediately after compile exits, including timeout; live heartbeat and local evidence during compile. Hard runner loss can still prevent upload.
- Record actual Run Attempt where available, separate attempt-specific diagnostic artifacts and log ZIPs; preserve Rust artifact identity for failed-job reruns.
- All application and protocol business sources identical to Build009. Only App/Widget version metadata advances. Intel/Apple Silicon real builds and device tests pending.

# 0.9.9 Build009

- Remove Build008 per-114 forced IDR strategy; keep actual-frame waits, existing timeout, GOP recovery and session isolation.
- Remove EasyConn music fixed 45ms start/resume lead; preserve existing sample-duration pacing, navigation and telephony branches and TCP protections.
- Coalesce initial browser refresh/codec capability, retire stale MSE callbacks, and report actual stall state; no new media clock or buffer. Browser page revision 1.0.19.
- Distinguish diagnostic Bonjour callbacks, report voice nonzero-input local submission counts and interruption state. No new capability, input permission bypass, RTP format or manual raster guess.
- Build008 Intel all 16 jobs succeeded; Build009 Apple/Rust and device acceptance pending.

# 0.9.9 Build008

- Bind CarLife Siri playback and microphone ownership to each negotiated stream; preserve call priority and report native uplink evidence without recording content.
- Generic EasyConn: one native keyframe request on an unsatisfied live pull, within the existing deadline; report rejected GOP admission; preserve genuine mic capabilities.
- CarLife: re-arm existing automatic correction only for changed valid peer dimensions; physical presentation remains unverified.
- Fix macOS symlink path assertion and download available artifacts/complete Job logs while a run is active.
- Build007 Intel IPA/Rust and F04 passed; deployment gate canceled, tool assertion failed. Build008 actual Apple/Rust and device acceptance pending.

# 0.9.9 Build007

- Restore exact upstream CarLink placeholder resources and test vectors; relocate only resource paths.
- Correct all three Apple lipo verification argument orders; merge gh workflow view --yaml fix.
- Automatically verify and compress diagnostic logs into a ZIP beside the launcher, keep IPA separate.
- Build006 Intel Xcode succeeded with Rust disabled; no real Build007 Apple/Rust compile yet.

# 0.9.9 Build006

- CI: isolate preflight, optional Rust, real IPA build and post-build regressions; per-stage timeouts, streaming output, log checkpoints.
- Windows: Chinese seven-menu deployment; independent artifact/raw log/API/job downloads; detect empty archives.
- No media processing changes. Actual macOS/Windows verification pending.

# 0.9.9 Build005

- Remove the fixed 25 ms CarLife PCM/AAC startup/long-gap lead while preserving existing sample boundaries, bounded backpressure and session retirement.
- Apple/Rust builds and device acceptance remain unverified.

# 0.9.9 Build004

- Read native H.264 presentation dimensions from CoreMedia parameter sets once per format change; use observed geometry in a genuine CarLife INIT reply and retain the announced touch coordinate space until a reply succeeds. No new decoder, clock or rate controller.
- Share the native geometry reader with existing CarLink and automotive EasyConn paths. Real Apple builds and physical-device verification pending.

# 0.9.9 Build003

- CarLife: distinguish unrestricted/absent FPS, report configured native FPS, forward decoder RESET to native keyframe recovery, recognize dynamic FPS requests without false acknowledgement, preserve raw media header timestamps. Native timing and live rate control remain unverified.

# 0.9.9 Build002

- Feed acknowledged EasyConn capture raster and raw FPS to native planning; no provisional report or stale FPS.
- Reuse the bounded foreground correction only for a real mismatch.
- Clarify current protocol descriptions and adapt fresh-repository deployment.
- Apple/Rust/device acceptance remains pending.

# 0.9.9 Build001

- Reset development build sequence.
- Integrate the CarPlay receiver and transport in one app source target; retire legacy provider entry files and binary ABI build modes.
- Pin four uploaded protocol source archives. Localize CarLink source dependencies.
- Preserve vehicle profiles, existing protocol behavior, authentication and third-party licensing.
- Apple build and physical-device acceptance pending.

## Build018
- Retire no-microphone mask experiments; restore the observed Build016 system-audio fallback for explicit unavailable input. Explicit CarLife Bluetooth transport selection also requests fallback; unknown output capabilities stay compatible.

## Build019
- Generic native EasyConn: the existing protocol engine owns 114 replies, no-frame responses and first-live-frame detection. Remove the upper-layer extra empty-encoder-frame timeout/reconnect and locally encoded startup placeholder on that route; no new timeout or buffer.
- Freeze Build018 audio fallback and existing audio/video, manual orientation, dedicated profiles and real link-failure handling. CarLife pacing and two-stage queues remain pending evidence, not speculative changes.
- Repair the old CarLife control fixture and test generic no-frame branch/scope. Apple build and physical acceptance pending.

## Build020

- Generic and automotive generic EasyConn native H.264 now submits directly to the protocol FIFO instead of retaining a second compressed-frame queue; retain the six-frame and 8 MiB bounds, media epochs and real dependency-loss recovery. No per-empty-pull IDR retry. Dedicated profiles and compatibility encoding unchanged.
- Audit CarLife audio clock, buffering, and timestamps; retain audio scheduling pending receiver evidence. Build018 audio fallback unchanged. Apple and physical validation pending.
