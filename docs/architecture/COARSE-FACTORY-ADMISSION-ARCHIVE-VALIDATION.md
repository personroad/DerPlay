# Build65 checkpoint 112 — factory admission retirement and archive entry validation

Baseline `f6ee08f45a4409714000f5bb862ee91162382c7a`. Existing 11 Modules packages, coarse engine and SDK contracts retained. No new provider interface, queue, media copy or protocol rewrite.

## A/C/D/I — session factory crossing teardown

The replacement engine's synchronous `makeSession` may trigger runtime shutdown before returning a new session. Previously `SessionManager.admitControl` checked capacity again but did not distinguish the retired admission generation. The old session could enter the newly reopened manager and be attached to the retired engine. Core now invalidates an admission generation when suspending admission or beginning standalone shutdown, checks that generation after constructing the session, and invokes a discard callback if a constructed state was not admitted. The actual NativeReceiver supplies its existing `stopMedia(retire: true)` cleanup; the existing rejection path cancels the transport. Admitted session retirement and output ordering are unchanged. No provider SDK change. No new high-frequency work.

One new regression on checkpoint 111 failed with four assertions. Core now passes 64/64; the actual host composition recording fixture additionally triggers stop inside a replacement session factory, verifies one cancellation and one media stop, no attachment or stale state, and subsequent admission on restart. SDK 7/7. Recording endpoints are not real Network/Apple authentication/media acceptance.

## J — source archive entry checks

The read-only provenance tool previously skipped directory entries before checking paths and treated ZIP Unix symlink metadata as ordinary source bytes. It now validates explicit directory paths, rejects file/directory collisions including empty directories, rejects unsupported Unix entry types instead of pretending link contents are file bytes, and rejects the root-dot path. One synthetic archive regression had three failing subcases on 111 (unsafe directory, collision, symlink), now passes. Existing wrapped GitHub snapshots and ordinary repacked files remain supported. Actual pinned archives are regular files/directories, unchanged. Provenance tests 11/11. This is candidate audit correctness, not an actual upgraded engine.

## Source review

`NativeReceiver.swift` changes only the cleanup callback in `startCarWithin`; `start`, `reportStartupMilestone`, `stopOnQueue`, `fail`, `notifyFailure`, `requestKeyFrame` bodies remain unchanged. `SessionManager.swift` changes admission generation, admission rejection and shutdown invalidation; `finishControlRead` and `finishControlTransport` bodies remain unchanged. 15 affected declaration links reviewed against the exact diff and anchors, one historical path disposition rebound to actual hashes and this evidence. Historical 103 paths (32 direct, 25 adapted, 46 deferred), 43 routes, 504 reviewed links, 2 reviewed retirements, 0 stale, 0 lexical ambiguities, 21 deferred no-destination origins, 0 pending. These are pinned-source review results, not equivalence or full integration.

## Verification and remaining acceptance

Core, SDK, host replacement/exclusion, media integration, coarse BMS, GATT, protocol and product settings fixtures, source ownership, Core boundary, upstream snapshots, version and provenance checks pass locally. Normal and excluded-source App build invocations both return 127 because xcodebuild is missing. Real Apple builds and engine-absent scene launch, complete independent engine, real new upstream version upgrade/rollback, vehicle/BMS/authentication, audio/video performance and actual IPA/Windows deployment remain open. All A–L lines remain open. No new pin, version, release, push or main merge. See checkpoint 112 raw logs for exact outcomes.
