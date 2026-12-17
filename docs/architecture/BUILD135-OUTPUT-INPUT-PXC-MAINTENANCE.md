# Build135 maintenance — output callback isolation and PXC pull state

Baseline: `b4e2ac7`, candidate-only, stable Build132 and original Build135 candidate unchanged.

## Output input ownership

The concrete NativeReceiver CarLife/CarLink direct/CarLink relay input bindings previously forwarded touches and controls without their installation generation. A real-source fixture compiles those bindings and NativeReceiver delivery methods against the real Core and SDK with a recording endpoint. On the baseline it reproduces stale `.home` and `.back` in the replacement session (expected-failure exit 1); after the change all three bindings reject both pre-retirement queued events and late old releases while delivering new input. `makeOutputInputCallbacks` captures the installing generation, and existing queue-owned `touches` and `press` check it at delivery. KOVE24 uses the same control binding (removes a redundant queue hop). Ninebot navigation and CarLink pairing initiation now check the captured run on the main queue. The latter two plus KOVE wiring are source-checked, not hardware-tested. The pairing-ended cleanup remains unchanged, since stopping CarLink must still dismiss pending pairing. UI/log output is not claimed fully isolated. No queue or SDK API is added.

## Native PXC state

The existing AutomotiveEasyConn package owns `PxcPullState` (pending requests, generation, last pull timestamp). `PxcConnection` still owns NSCondition, socket/heartbeat/transport, authentication, variant routing and write locks. Coalescing vs every-pull vs 64-bounded every-pull policies preserve the existing dialect decision. The Voge restart discards pending requests and advances the generation; `waitForH264Request` consumes a ticket and `hasQueuedVogePull` uses the same state. Timing diagnostics preserve the original timestamp across restart. The exact socket and wire formats remain unchanged. Existing standalone TCP and Apple smoke source lists include PxcSessionPolicies (previous extraction omitted it).

## Evidence

- AutomotiveEasyConn Release 18/18 (three new state cases: coalescing/unbounded, bounded overflow, restart invalidation).
- Actual native PXC six TCP loopback invocations pass, including UFR overflow, QJ and standard heartbeat, Honda and socket release. The added Voge TCP fixture verifies restart rejects an acquired old-generation ticket, discards pending pulls, emits no stale frame and accepts a fresh-generation frame. Automotive/Ford fixture 16 invocations pass (the existing Ford scenario is repeated). Linux uses temporary POSIX spelling adaptations, fixture identities or no identity; no RSA/device acceptance.
- Actual three host input binding fixtures pass; baseline fails with stale controls. Swift frontend parse passes.
- Candidate standalone gates now independently run output binding, AutomotiveEasyConn, PXC pull and Ford TCP tests after failed engine builds and preserve logs. The regular architecture workflow also includes the output test.
- Source-map review: existing declaration anchors are unchanged except line displacement; native waitForH264Request now also maps to PxcPullState.take, with existing wait, health and lock retained. All touched destinations and smoke source lists reviewed against the stated scope. Original origin hashes, pins and earlier evidence remain unchanged.

Full output resource composition and PXC socket/variant engine boundaries remain open. Apple native compilation, Ninebot native H264/JPEG, real engine replacement/rollback, no-engine App launch, device/BLE and performance acceptance remain pending. This is candidate source and portable integration evidence, not a formal release.
