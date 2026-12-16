# Build28 checkpoint 128 — external recovery and declaration review

Base: `7b6c25a08fbe77de5621e50b4ddbc38c0398222d`; candidate `2b17cab402d4fd8b9a16480211a870d42e471d7f`. No new upstream archive, formal pin change, engine/adapter source change, package, Core or SDK API. Retain the acceptance-first freeze on production binary migration.

## Scoped functional changes

- NativeReceiver now uses a common external keyframe request on the existing receiver queue, including browser, instrument reconnect and KOVE450RR token-checked recovery. Thirteen existing output callback sites capture the installing generation. Local preview recovery requests only primary; external map requests only secondary; external fallback uses existing primary recovery. Preserve Ninebot's navigation-specific reconnect policy. No new queue or buffering.
- Restore the upstream LuXing rescan cleanup, timeout and rediscovery diagnostic messages in the existing coarse BMS client. Retain prior actual reconnect policy and BLE ownership.

## Scoped declaration review

Carry 114 declaration dispositions from the already reviewed older snapshot only after comparing the full lexical declaration span and previous reviewed mapping (including a retired declaration). Manually review the other eight against actual old/new declarations and target source: ANT discovery; media-session deinit; outer and session Honda mirror requests; clock initializer; receiver listener responsibility; sound enum; controller deinit. Rebind affected target hashes and line anchors in the historical and candidate maps. This resolves the known candidate ambiguous/unmapped set, not every possible semantic difference. Unique lexical candidates remain lexical evidence, not automatically reviewed links. A separate declaration completeness gate is wired into pinned candidate CI, distinct from the existing file-disposition gate.

## Actual local evidence

Linux recording fixtures: browser/output generation retirement and main/map keyframe requests (including fallback and local isolation); autonomous runtime integration with dual-screen routing; instrument recovery boundary; coarse BMS provider. All exit 0. Swift parser, project contract wiring, Core boundary, ownership, engine lock and runtime inventory checks pass. Fixture verification is not a real encrypted Apple video decode, UIKit build, BLE or vehicle test. Full provenance gate and unit-test results are recorded in checkpoint verification summary. No Apple tools available. Real candidate promotion, complete production linking and full device/compatibility acceptance remain open. No remote operations or release.
