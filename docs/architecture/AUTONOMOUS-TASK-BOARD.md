# Active autonomous architecture task ledger — Build65 internal worktree

Supersedes the execution status in BUILD65-AUTONOMOUS-CORE.md, which remains historical. Baseline ae846cf42d036532d915ae5d3c5de1da5b30fb76. Product version 0.0.1 Build65 retained; not a release. DerPlayCore owns global policy and SDK; CarWithin and other concrete engines must be extensions. No new scope, no reopening canceled A05/F02/F04. Preserve R518, existing protocol behavior, profile IDs, settings, and original references. Implement actual wiring and cleanup, verify before closure; no artificial workstream or version fragmentation. No remote operations.

| Line | New source result and evidence | Outstanding acceptance/work |
|---|---|---|
| A Core | SessionManager, typed VehicleDataHub, AudioRouter, TouchSlots; existing independent core tests pass | device/global recovery and configuration ownership; full runtime integration |
| B SDK | Real video output providers and decoded audio packet wired; SDK tests pass | complete source/audio/touch/geometry capability and version negotiation |
| C CarWithin | Actual CarPlay media callback adapter, uses original parser, nil PTS preserved; fixture passes | move actual protocol implementation and listener into independent provider; no-CarWithin app build |
| D Runtime | Core session registry replaces transport/session dictionaries; preserve two-phase retirement and cleanup order | network listener and actual protocol objects remain in NativeReceiver; complete global lifecycle ownership |
| E Media | Per-session ordered registered video route; browser audio; original touch slot algorithm migrated without duplicate; route fixture and existing touch regressions pass | geometry, full audio/mic, local preview, touch dispatch and performance; independent output backpressure not implemented |
| F Outputs | Actual video provider registry and route selection; existing IDs unchanged | transport ownership, discovery and concrete lifecycle provider migration |
| G Vehicle protocols | Existing PXC and EasyConn paths preserved, source route/engine checks pass | extract engine boundaries, transport and real device tests; no new protocol implementation this round |
| H BMS | Actual ANTBMSClient full native sample storage and 5s freshness in Core; real accessor fixture passes | BLE provider extraction, standalone app data/UI wiring and full BMS protocol suite on Apple |
| I Application/Host | App adapter references regenerated in Xcode project; original UI untouched | split AppHost and product UI; independent no-CarWithin target and launch |
| J Upgrade | ownership/dependency guard and CI extended; no vendor modification | independent provider pin/build, replacement and rollback rehearsal |
| K Verification | core, SDK, route/BMS accessor fixture, settings/geometry/touch, ownership and existing policy checks pass in Linux | full Apple build, instrumentation, hardware and performance baseline acceptance |
| L Delivery | consolidated internal checkpoint; version unchanged | formal release only after complete milestone/gates; Xcode/IPA/Windows deployment/device acceptance not run |

Source slices completed for session registry replacement, route wiring, touch slot extraction, and typed BMS sample storage. Source-level fixtures passed; integrated iOS build and real device acceptance pending, so no entire A–L line is closed. Avoid reimplementing these slices absent a demonstrated defect. Core models are queue-confined: retain existing receiver queue and main BMS queue; no new actor hops, video copy, synthetic PTS, buffering or transcoding. Output routing is synchronous and preserves original order, not a claim of nonblocking fan-out. Registry entries are app-bundled adapters, not independently versioned vendor providers. No simultaneous dual state for replaced dictionaries, touch algorithm or BMS sample. Legacy local playback/mic and actual network transport objects remain in App. No automatic auth downgrade or upstream replacement.

## Blockers and evidence
- Linux has Swift but not Apple SDK/Xcode. The full BMS suite fails at C compilation on missing CommonCrypto/CommonCryptor.h; no protocol tests from that command passed. The separate actual native sample accessor fixture does not use crypto or BLE and passes; not equivalent to BMS hardware validation.
- iOS whole-app type check/build, no-CarWithin target acceptance, IPA/signing, Windows OneClick execution and physical dashboard/BLE/latency tests require their actual environments. Swift syntax parse and Linux fixture tests cannot substitute.
- Remaining source extraction tasks are not all environmental blockers. They remain open for development; this checkpoint is not a final architectural completion or formal Build66 release.
