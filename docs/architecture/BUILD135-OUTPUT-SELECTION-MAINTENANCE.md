# Build135 maintenance — selected receiver output startup

Baseline: `32ac09c` on `takeover/build135-maintenance`.

## Change

The AppHost previously constructed a complete dictionary of output startup closures and asked Core to execute the entire historical startup plan. Each closure then repeated its own configuration guard. Provider activation policy therefore remained embedded in `NativeReceiver`, even though the stable startup order and shutdown ownership had already moved to `DerPlayReceiverSupport` and `DerPlayCore`.

`ReceiverOutputRegistry.Selection` now owns the pure configuration-to-provider selection policy and returns selected startup groups in the existing compatibility order. AppHost retains all platform/address resolution and concrete callback construction; it filters the action dictionary to the exact selected IDs. `DerPlayRuntime.startSelectedOutputs` and `OutputLifecycle.startSelected` validate unique selected IDs, require every selected action exactly once, reject unknown providers, and execute only the selected subset in the original startup order.

The complete shutdown plan is deliberately unchanged and remains unconditional, including inactive or partially started outputs and separately owned leases. Runtime generation checks, the existing serial owner queue, nested-start rejection and stop ordering remain in Core. No provider resource was moved, no output transport was changed, and no new queue or asynchronous work was introduced.

## Validation

- DerPlayCore Release: 72 tests passed (three new selected-startup tests).
- DerPlayReceiverSupport Release: 5 tests passed (three new selection-policy tests).
- DerPlayNinebotProtocol Release: 7 tests passed; the existing H264/JPEG sliced-payload fixes remain green.
- `swiftc -frontend -parse App/NativeReceiver.swift`: passed.
- Build64 runtime boundary, Core boundary, project contract wiring, candidate acceptance routing, and three-mode native graph fixtures: passed.
- Architecture ownership: passed (21 overlapping upstream paths, 56 extracted package sources, 17 retired paths, one tombstone, 34 DerPlay files covered).

The App target was not type-checked or built on Apple in this Linux environment. Native Ninebot VideoToolbox/CoreGraphics smoke, Xcode/iOS build, hardware and vehicle acceptance remain Apple/device gates. Portable protocol tests are not a substitute for those gates.

No SDK surface, wire protocol, provider implementation, source pin, stable reference, product version, or release state changed.
