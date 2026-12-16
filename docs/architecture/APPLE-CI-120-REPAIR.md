# Build65 checkpoint 121 — repair from owner-supplied checkpoint 120 Apple CI logs

Input: owner-supplied `DerPlay-Build65-120-编译日志.zip`. Both workflows completed on exact commit `f9ee00710a0072afcba60fcdb5ef4cd41ef34f64`: iOS Build `49702452656`, Architecture boundaries `49702451446`, Xcode 26.6 / Apple Swift 6.3.3.

## Actual CI findings

| Gate | Result | Evidence |
|---|---:|---|
| Architecture source ownership checks | 0 | 21 overlapping upstream paths, 56 integration package sources and 17 retired migration paths checked; CarWithin core has no DerPlay/UI imports |
| Independent CarWithin native engine | 0 | Real provider dynamic library linked by external consumer; `/info` declaration and non-advertised listener start/stop passed |
| Normal Release iPhoneOS app | 65 | Four compile errors in `ReceiverViewController.swift` for `ReconnectingInstrument.name` |
| Engine-absent simulator host | 65 | Same compile errors; build did not complete |
| Engine-absent simulator launch | 65 | Blocked by preceding compile failure; launch not reached |
| Architecture simulator app build | 65 | Same compile errors |

The reported compiler locations were lines 1280, 1295, 4173 and 4299. Source inspection found a fifth use at line 1304 that was not emitted in the truncated compiler diagnostics. `DerPlayCore.ReconnectingInstrument` defines `displayName`, not `name`.

## Repair

- Replace all five `instrument.name` / `recoveringInstrument.name` accesses with the existing public `displayName` property.
- No Core API alias, new property, localization change, enum case change, vehicle behavior or CarWithin provider/adapter change was introduced.
- Extended the existing receiver recovery boundary test to assert the UI consumes the public `displayName` contract and does not reference the nonexistent `name` member.
- Revalidated all 43 reviewed destination declarations in `App/ReceiverViewController.swift` at their exact recorded line and declaration text; both deliberately retired `onOff` helper declarations remain absent.
- Refreshed only the SHA256 bindings for this exact destination file in SourceMap and IntegrationLedger to reflect the five call-site corrections. Historical upstream origin hashes, destination declaration anchors, other destination hashes, source snapshots and pins are unchanged.

## Local verification

- `swift test --package-path Modules/DerPlayCore`: 65 tests passed on Linux.
- `Tools/test_project_contract_wiring.py`: passed.
- `Tools/test_carwithin_engine_revisions.py`: passed.
- `Tools/test_upstream_provenance.py`: 12 tests passed after refreshing the exact changed-file hash bindings; 558 reviewed links, 0 stale links, 0 pending decisions.
- Full root package test cannot run on Linux because the package requires Apple `CommonCrypto/CommonCryptor.h`; this is an environment/platform limitation, not a test pass.
- Actual iOS product, engine-absent host and simulator launch require the next Apple CI run. No claim of IPA or device acceptance is made.

No provider snapshot, version lock, adapter, package count, product version, branch or release state changed. No remote push, main/master merge or release.
