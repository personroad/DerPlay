# Build65 checkpoint 113 — source registration and previous-origin review scope

Baseline `14039ef11cfb88285ec914c457b0cf652488deb3`. Existing 11 Modules packages and coarse contracts remain. No new provider interface, queue, copy or protocol rewrite.

## A/C/D/I — source construction/registration across retirement

Provider metadata is a protocol getter, not necessarily inert stored data. Core now binds source registration to the current run across that getter and rejects nested registration while the getter is executing. The actual NativeReceiver also captures the run before invoking its injected source factory, stops an unregistered candidate if construction retires that run, and suppresses registration-failure reporting after the run was retired. Normal rejection still stops the candidate and reports failure; no output starts on rejected/retired candidates. Existing session, media and teardown order remain unchanged. The new Core regression failed three assertions on 112, before the fix. Recording endpoint fixture exercises both construction and descriptor interruption, cleanup, no output/start or stale failure, and subsequent restart. No real Apple network or UI behavior is inferred.

## J — review both origin revisions

The difference gate formerly obtained the candidate origin record only for modified files. A previous commit-specific route may still point to active implementation even when the candidate route no longer names that target. Review now exposes `previousMapping` and binds `previousOnlyDestinationHashes` separately from candidate `destinationHashes`. This preserves the exact candidate-byte rule for direct sync while requiring every previous-only active target to be explicitly reviewed; any changed hash reopens that decision. Added/deleted paths retain their single-side mapping. A new synthetic regression showed an incorrect direct-sync disposition on 112. The fixed gate actually identified `App/EylinkOutput.swift` as pending due to `App/ProjectionMemory.swift`, not merely a hypothetical fixture. The prior source map links the old memory helper to the new shared diagnostic helper. Rechecked current Eylink and ProjectionMemory against the exact candidate bytes, existing calls to `ProjectionMemory.footprintMiB()` and `Tools/test_memory_upstream_port.py` (passed); the source-only direct-sync classification is retained with the additional hash and evidence. No performance or device claim. The original pins remain unchanged.

## Provenance review

NativeReceiver diff is confined to source construction/registration guards in `start`; reportStartupMilestone, fail, stopOnQueue, requestKeyFrame and other linked bodies remain unchanged. DerPlayRuntime diff is confined to source registration, with the linked stop method unchanged. Eleven affected reviewed declaration records rechecked against exact target anchors and hashes. NativeReceiver and Eylink dispositions re-reviewed; no unrelated hashes refreshed. Historical file and declaration location review is not semantic equivalence or whole-engine upgrade.

## Acceptance boundary

Actual full Apple builds and engine-excluded app launch, complete independent engine, real new upstream upgrade/rollback, physical vehicles/BMS, authentication, end-to-end media and measured performance, IPA and Windows installation remain open. No line fully accepted, no pin/version change, push, main merge or release. See current raw logs for actual results.
