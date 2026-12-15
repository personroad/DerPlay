# Build65 AppHost source replacement and exact-signature provenance slice

Baseline: `377d3a8af4b3890aed5ce21e32bc05f023002db6` (0.0.1 Build65, internal). Third architecture and all 11 existing `Modules` packages remain unchanged. No CarWithin, OpenCfMoto, BMS, BLE, PXC, EasyConn or vehicle protocol implementation was rewritten.

## AppHost source replacement

`ReceiverAppHost` now has a source-factory injection overload. The normal composition path still selects the existing `CarWithinEngine` by default. A future compatible projection engine can be selected by AppHost without changing `NativeReceiver` or `DerPlayCore`; the selected engine still passes through the existing `ReceiverProjectionSource`, Core descriptor validation, source registration, output lifecycle, and retirement path.

The compile-time `DERPLAY_EXCLUDE_LOCAL_ENGINE` gate is authoritative: it returns a receiver with no local source even when a replacement factory is supplied. This prevents a source-exclusion acceptance build from silently reintroducing an engine through dependency injection.

`Tools/test_coarse_carwithin_engine.py` now compiles the actual AppHost, actual erased source/session contracts, actual NativeReceiver start/attach path, and Core. A recording replacement provider is selected, registered, started, notified ready, and stopped through the same runtime; the source descriptor is retired. A rejected provider descriptor is stopped before output startup. The fixture also drives control callbacks after EOF and after replacement and verifies that stale callbacks cannot configure media, issue commands, or verify the new run. A separate compile with `DERPLAY_EXCLUDE_LOCAL_ENGINE` confirms that the default, `includeCarWithin: true`, and injected replacement factory all produce no source and start no outputs. This is a source/fixture acceptance, not a complete Apple app build or a real alternate engine.

The existing CarWithin engine remains the default and its original preflight, advertisement, session, control, RTSP response, authentication, codec and transport behavior remains unchanged. `NativeReceiver` now explicitly stops a rejected source candidate before reporting registration failure, and binds control-ready, media-configuration, command and verification callbacks to the current runtime generation and active receiving-session ticket. Late callbacks after EOF or source replacement are ignored. The engine implementation and all 11 package manifests are unchanged.

## Provenance matching quality

The lexical provenance audit previously matched Swift declarations only by declaration kind and name. This caused same-named overloads and lifecycle methods in separate types to appear ambiguous even when one destination preserved the exact declaration signature.

The audit now prefers exact declaration text among same-kind/name candidates. If no exact declaration survives (for example, a changed parameter label or adapted signature), it retains the broader candidate set for manual review. It never promotes a name-only match to semantic equivalence, and explicit reviewed links remain bound to origin line/declaration and destination file hashes.

The current pinned audit reports:

- 1,510 origin-file records across both pinned snapshots.
- 33 explicit source routes.
- 103 changed candidate paths: 32 direct-sync, 25 adapted, 46 deferred, 0 pending.
- 295 reviewed declaration links, 2 explicitly retired declarations, 0 stale links.
- Ambiguous lexical declarations reduced from 436 to 209 by exact-signature disambiguation.
- 21 origin files have no active iOS implementation destination. All 21 corresponding candidate paths already have explicit `deferred` decisions in the integration ledger; none is an unresolved candidate decision. They remain Android-only source/tests/license assets or the retained Android 625X experiment report/images, not iOS implementation claims.
- 0 unmapped Swift declarations.

The report now distinguishes “no active destination, explicitly deferred” from “no mapping, review required,” and exposes `deferredWithoutDestination` separately. The 209 remaining ambiguous lexical declarations still require review; exact signatures and lexical matches are not semantic equivalence.

## Verification performed in this slice

- DerPlayCore Swift tests: 57 passed.
- DerPlayIntegrationContracts Swift tests: 7 passed.
- DerPlayAutomotiveEasyConn Swift tests: 11 passed.
- DerPlayVehicleProfiles Swift tests: 4 passed.
- DerPlayReceiverSupport Swift tests: 2 passed.
- DerPlayKoveProtocol Swift tests: 5 passed.
- DerPlayNinebotProtocol Swift tests: 4 passed.
- Provenance tests: 8 passed, including exact-overload selection, signature-mismatch ambiguity preservation, current hash validation and the real pinned snapshots.
- Actual coarse CarWithin/AppHost fixture: passed, including replacement provider selection, rejected-provider cleanup, EOF/replacement callback suppression and compile-time exclusion of injected providers.
- Project contract wiring: passed.
- Core dependency boundary: passed.
- Architecture ownership manifest: passed (36 DerPlay Swift files covered; 56 extracted integration sources checked).
- Listener publication, preview retirement and browser run retirement fixtures: passed.
- Coarse BMS fixture: passed with recording BLE; not physical BLE/Keychain/crypto acceptance.
- Legacy media channel retirement fixture: passed with recording sockets; not Darwin socket/device acceptance.

The full autonomous media/BMS integration fixture was attempted but exceeded this execution window; no new pass is claimed for that invocation. Apple Xcode build, engine-absent simulator build/launch, IPA, real CarPlay/vehicle/BMS, Windows deployment and measured device performance remain unverified. `xcodebuild` is not installed in this Linux execution environment.

No Build increment, upstream pin promotion, remote operation, main merge, release or new Package was made.
