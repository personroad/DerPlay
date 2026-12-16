# Build135 takeover revalidation — 2026-12-16

This is a separate maintenance record. The original `NATIVE-LINK-CANDIDATE-135.md` remains byte-identical because it is a hash-bound evidence artifact referenced by `Upstream/IntegrationLedger.json`.

## Revalidated scope

The recovered candidate was rechecked on Linux with Swift 6.2.1. DerPlayCore Release tests passed 66/66 and DerPlayIntegrationContracts passed 7/7. The actual bundled/absent/prebuilt PBX graph fixture passed all three modes; the portable provider consumer passed two real RTSP request/response exchanges with the private transport module removed before host compilation, and the retained legacy geometry/media suite passed 1,529 assertions. Actual recording-endpoint host route/BMS and provider-auth fixtures, preview/run retirement, project wiring, media-channel retirement, receiver recovery, output passthrough, build identity, Core boundary, ownership, snapshot integrity, candidate capture and provider revision transaction/rollback checks passed.

## Validation-tool maintenance

Takeover found two maintenance issues in validation tooling, not product runtime behavior.

- `Tools/test_preview_run_retirement.py` had not modeled the current composition-level `requiresAccessoryIdentity` property or the `ReceiverProjectionSource.implementation` wrapper. Its fixture now models an alternate provider that owns its authentication, and the actual extracted source test passes.
- `Tools/upstream_provenance.py` repeatedly scanned every destination declaration for each origin symbol. It now indexes declarations by `(kind, name)` and `(path, declaration)` while preserving target/declaration order and exact-match semantics. All 13 provenance tests pass. The historical audit completes in about 3 seconds on this environment and reports 1,510 origin records, 46 explicit routes, 103 changed paths, zero pending decisions, 571 reviewed links, two reviewed retirements and zero stale links.

The explicit user-supplied `2b17cab` candidate audit reports 50 changed paths, zero pending decisions and zero ambiguous, unmapped or stale declaration links. Its 21 unmapped origin records remain explicit deferrals. The archive's declared commit is not independently fetched or promoted. The original upstream pins and hash-bound evidence were not changed.

## Remaining acceptance boundary

The full top-level Swift package cannot build on Linux because Apple CommonCrypto headers are unavailable. `xcodebuild`/`xcrun` are absent and the actual prebuilt Apple candidate command returns 127. No Apple framework link, simulator launch, complete engine-absent app startup, real-device/auth/BLE/media/performance, Windows, signing, IPA installation, upstream promotion, remote push or release is claimed.
