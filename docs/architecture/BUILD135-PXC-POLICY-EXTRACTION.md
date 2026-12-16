# Build135 maintenance — PXC lifecycle and route policy extraction

Baseline: `32ac09c` on `takeover/build135-maintenance`.

## Change

The native PXC connection retained two pure policy types beside its socket-owning implementation: first-failure/close-phase state and the explicit OpenCfMoto / legacy-unavailable / Ford-plain / authenticated-native route choice. These types have no socket, condition, UI, crypto, or product dependencies.

Moved both types into `Modules/DerPlayAutomotiveEasyConn/PxcSessionPolicies.swift` as public package policies. `PxcConnection` continues to own its `NSCondition`, socket and timer collections, heartbeat teardown and network operations. It still reads and mutates the same lifecycle state under the same condition lock, waits for socket release before `finishClose`, and uses the same route-selection priority. Authentication failure does not select Ford plain mode; only the explicit plain adapter selection does. No wire format, port, reconnect, authentication or SDK behavior changed.

## Validation

- DerPlayAutomotiveEasyConn Release: 15 tests passed, including four new policy tests.
- Route selection covers all 16 boolean input combinations.
- Lifecycle tests cover first-failure retention, close without failure, idempotent close and rejection of failure after close.
- `Tools/test_build64_runtime_boundaries.py` now validates the actual package-owned policies and unchanged socket teardown order.
- PXC and NativeReceiver Swift frontend parse, Core and ReceiverSupport package tests, project wiring, ownership and provenance gates passed.

This is a pure policy extraction and package-level validation. It does not claim native PXC socket, crypto, Xcode, vehicle, or real authentication acceptance. The actual connection, transport topology and socket ownership remain in AppHost.

No upstream pin, stable reference, provider source, product version or release state changed.
