# Checkpoint 119 — real Apple CI failure repair

Input: owner-supplied GitHub Actions iOS Build #17 (run 49695657545), `eebddc236deeab5b9b098b9ba8871e467d04fff4`, Xcode 26.6 (17F113), Apple Swift 6.3.3, arm64 macOS. `run.json` reports completed/failure. The separate Architecture boundaries #2 failure is visible in the owner's screenshot, but its own job log is not in the supplied archive; no specific diagnosis is claimed for that run.

## Recorded Apple gate evidence (on checkpoint 118)

| Gate | Exit | Evidence |
|---|---:|---|
| environment | 0 | apple-acceptance-evidence/environment.log |
| source_checks | 0 | pinned snapshots, revision and ownership |
| project | 0 | generated Xcode project |
| native_engine | 0 | real `libCarWithinNativeUnit.dylib`, external consumer linked and executed |
| absent_host | 65 | AppDelegate four public-witness errors |
| absent_launch | 65 | same compile failure; launch not reached |
| normal iPhoneOS Release | 65 | iOS-build-log/ios-build.log, same errors |

Native consumer evidence: `PASS: externally linked actual CarWithin provider, /info declaration and non-advertised listener startup/stop`. The linkage report shows `@rpath/libCarWithinNativeUnit.dylib`. This closes the bounded standalone macOS native engine compilation/link/external-consumer gate for the unchanged provider and adapter pair `derplay-build65-116`. It is not production iOS binary integration, real CarPlay authentication, a vehicle session or whole-line acceptance.

## Actual fix

`App/AppDelegate.swift:48,49,55,56`: the publicly declared imported `ProjectionState` and `SourceState` conform to `AppEnum`. The compiler requires their `typeDisplayRepresentation` and `caseDisplayRepresentations` witnesses to be public. Add exactly four `public` modifiers; preserve state cases, display labels, shortcut behavior, scene wiring, provider and adapter bytes. The existing retroactive/Sendable warnings are not these blocking errors; do not change protocol or concurrency design speculatively. Rebind the twelve affected declaration targets after verifying their declarations and line positions remain unchanged. No changed historical path disposition, no new package, no engine-source edits, no upstream pin change.

Source syntax, project wiring, architecture ownership and historical provenance (558 valid links, 103 reviewed paths, 12 tests) passed in Linux after the change. This is not an Apple recompilation. Actual CI rerun is required to establish whether these were the only compilation failures. Original log ZIP retained by owner; daily handoff includes this summary, not repeated full test logs.

## Delivery behavior

The canonical Windows launcher and PowerShell script are in `Tools/WindowsDelivery/`. The bundle-only handoff copies them to the top-level CMD and `Update/` respectively (UTF-8 BOM for PowerShell 5.1). Menu selection 1 is the owner's authorization to deploy normally to develop; no typed confirmation, no force push, no release/merge. Menu 2 queries the latest exact-commit run separately for ios-build.yml and architecture-boundaries.yml, verifies run identity, downloads available logs/artifacts, checks IPA hashes, writes results.json and one diagnostic ZIP without IPA, and opens the results folder. Running/missing jobs are not treated as passed. Existing two workflows are retained for this repair to preserve the separate architecture gate and avoid introducing unverified CI changes. Windows launcher worked on checkpoint 118 after process-only execution policy fix; new automation has not been executed in Windows yet.
