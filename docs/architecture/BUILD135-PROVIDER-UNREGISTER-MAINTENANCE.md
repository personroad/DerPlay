# Build135 maintenance — reentrant output unregister and independent source gate

Baseline `e005185ac1b73972f09acf79c96624ae4af6e475`, branch `takeover/build135-maintenance`. No numbered build or formal promotion.

## A/D/E/F — provider removal

`MediaRouter.unregister(id:)` previously destroyed the registered output closure during an exclusive array mutation and before removing its provider descriptor. The new Core regression actually failed on the baseline (exit 1): the released provider saw its stale descriptor, then re-registration from its deinitializer triggered Swift `Fatal access conflict` (signal 6). Remove the single unique output by index, retain its closure locally until both collections are updated, and then permit release. A reentrant replacement may register the same ID without stale metadata or an exclusive-access conflict. Existing ordered publish snapshot semantics, retired-run guard, per-frame route behavior, SDK and data are unchanged. Core Release 68/68 passed on Linux after the fix. This is a Core regression, not real device/Apple runtime acceptance.

## C/J/K/L — candidate source review

The candidate dispatch previously excluded the ordinary architecture workflow, including required provenance and ownership gates. Add an independent Linux `candidate-source-review` job for candidate and takeover branches, with exact existing snapshot/lock checks, historical `--require-reviewed`, Build28 `--require-reviewed --require-resolved-declarations`, provenance tool tests, Core boundary and ownership checks. It does not depend on any Apple build. Preserve reports even on failure; individual steps continue after a failed gate, without ignoring failure. Stable dispatch and four Apple modes unchanged. Actual portable routing/boundary/ownership tests passed. The strict candidate provenance command rejected the unbound change (two stale reviewed links, one historical and one candidate path pending); re-review both unchanged `DerPlayRuntime.stop` anchors and rebind only the two file-level links and two path dispositions, retaining their historical evidence and scope. No upstream source, provider, adapter, formal pin or historical evidence file changed. Local CI commands are tested; remote CI execution remains unverified.

Apple native build, source-absent launch, actual whole-engine binary replacement, vehicles/BLE, media performance, Windows and signed installation remain open. No new package, remote push, stable merge or release.
