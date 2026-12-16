# Build135 maintenance — atomic route retirement and candidate gate isolation

Baseline `a31fbe340df7ede9fc6a582b91866b23556aaef4` on `takeover/build135-maintenance`. Separate maintenance slice, not a new numbered build or a release. Stable `271a009` and original candidate `c25e908` unchanged.

## A/D/E/F: actual Core runtime defect and repair

The newly added `testRuntimeRetiresEveryRouteBeforeReleasingAnyProvider` executed against the original Core and failed (exit 1, three assertions): second route `isRetired == false`, second route descriptors not empty, and retired provider received a frame. Provider deinitialization is executable provider code, not a passive release; retiring and releasing routes one by one permits cross-route publication after the runtime generation changes.

Core snapshots live weakly tracked routes only during shutdown. First mark all retired and clear metadata; then release output closures; then perform the existing listener/output/session teardown. Reject retired publish/unregister before touching the collection, including same-route reentry during closure release. Keep normal synchronous ordered frame dispatch, unregister snapshot semantics, provider identity, queues, media data and SDK unchanged. No per-frame copying or new buffering. The strengthened regression also exercises same-route publish/unregister/registration during release. Linux Swift 6.2.1 full Core Release suite: 67 tests, 0 failures. Actual Core boundary checker updated to require both phases before listener cancellation. This is a Core capability-level proof, not physical multi-output performance evidence.

## C/K/L: candidate validation isolation

The iOS dispatch workflow previously treated `takeover/*` as a normal source-linked branch, bypassing four native candidate modes and permitting source-linked IPA packaging. Route both `candidate/*` and `takeover/*` into the existing four-mode matrix; stable branch behavior stays unchanged. The native candidate script previously rejected only an existing `build.log`; an interrupted provider-only build or blocked Apple attempt could reuse its evidence directory. Reject any existing contents, including hidden files, before writing evidence. New portable test checks actual workflow predicates, matrix, and real script rejection preserving existing files. On Linux the fresh Apple invocation exits 127, and retry into that directory exits 2 without modifying previous evidence. No remote workflow execution or Apple binary claimed.

## J: scoped provenance review

Only two reviewed stopOnQueue -> DerPlayRuntime.stop target records (original baseline and 75d6b348) and their two candidate path dispositions require rebind. Stop declaration remains line 75, host NativeReceiver stop remains unchanged; the Core ordering now invalidates all routes before releasing any of them. Keep original origin bytes/anchors, review decisions and historic evidence. Formal upstream pin, provider/adapter bytes and paired revision remain unchanged. This local lifecycle fix is not an upstream feature import.

Physical media/vehicle/BLE, full Apple native linkage, actual source-absent launch, cross-revision binary replacement, Windows/signing and final acceptance remain open. No new package, no remote push or release.
