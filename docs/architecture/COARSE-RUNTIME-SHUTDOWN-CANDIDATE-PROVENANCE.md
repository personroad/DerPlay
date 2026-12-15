# Build65 checkpoint 110 — runtime shutdown ownership and candidate provenance

Baseline `4b7252fe05140f6b606944c0cdc413af4efcc7d7`. No new module, platform abstraction, queue, media copy, protocol implementation, or SDK change.

## Runtime (A/B/C/D/E/F)

Core `DerPlayRuntime.stop` now ignores synchronous nested stop, rejects source installation and skips output startup during active teardown. It retains the existing sequence: invalidate generation and selected source, stop listener, reset before outputs, stop outputs, reset after outputs, cancel transports then stop sessions. Sequential repeated cleanup still executes normally. `SessionManager.shutdown` moves registered transports and all sessions (including detached legacy sessions) out of the registry before callbacks and rejects admission until shutdown completes. Synchronous terminal/EOF cannot steal session retirement or admit a replacement during cleanup. This extends checkpoint 109 single-session retirement to whole-runtime teardown. Protocol behavior and ordinary legacy two-phase EOF remain unchanged. Two new Core tests failed on baseline with 24 assertions and passed on the fixed tree (61 tests total).

Source map: re-reviewed the two original NativeReceiver `stopOnQueue` anchors (ffc00a14:649 / 75d6b348:676) against actual Core stop changes and the four original `finishReceive` and `closeMediaSession` anchors (ffc00a14:749/753, 75d6b348:776/780) whose individual method declarations and bodies remain unchanged; only the enclosing SessionManager shutdown/admission change affects their file hash. Rebound exact reviewed target hashes; re-reviewed the NativeReceiver historical adapted path disposition. No equivalence, real engine or device claim.

## Upstream (J)

Previously an explicit candidate produced only historical pinned full-file provenance and a changed-path candidate delta. Candidate unchanged files had no origin record under their own candidate commit. The report now separately emits `candidateProvenance` for all explicit candidate files, including unchanged files, and candidate-specific counts. Historical provenance and counters retain their meaning. A candidate declaring either known pinned commit must have identical extracted file content; repacking identical file content is allowed but the archive SHA256 and ledger snapshot-pair identity remain distinct. The ordinary file-disposition gate remains separate from declaration-location review. A declared unknown candidate commit is still not independently authenticated by this tool. No actual newer upstream snapshot has been obtained and no pin has been promoted. The synthetic fixture is not an engine upgrade.

## Remaining gates

Full Apple compilation, full engine boundary/replacement, engine-absent host launch, real upstream upgrade and rollback, protocol/authentication/BLE, actual UI and media performance, installation and formal delivery remain open. Linux tests and recording endpoints do not substitute for any of them. See checkpoint 110 raw logs for actual statuses.
