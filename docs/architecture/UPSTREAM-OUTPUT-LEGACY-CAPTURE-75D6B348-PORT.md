# Build65 internal slice — typed output resources and pinned legacy capture

Parent: `4ce1c42087ffa4cc3a779e698a4fc15d623d5699`. No release or pin change.

## Live source changes

- `OutputLifecycle<ID, Resources>` owns the injected resource object; typed stop actions receive the exact owned object instead of capturing NativeReceiver. `DerPlayRuntime.outputResources` forwards that object. `ReceiverOutputResources` constructs the original 18 output instances and KOVE source lease, preserving eager versus lazy construction and queue ownership. NativeReceiver now has computed accessors, not separate stored resource objects. Start conditions, all 13 start groups and 19 stop entries stay in the original order. AppHost still assembles concrete implementations and NativeReceiver still configures startup and media callbacks; full independent provider packages are not complete.
- Pinned CarWithin `75d6b348` introduces an optional legacy capture override for Benelli 552X 2025. Port only that named-model exception using SDK `ProjectionCanvas` and the existing unified `OpenCfMotoPxcBridge`; do not resurrect the retired legacy bridge. The actual `CfmotoProfile` -> `PxcConnection` -> vendor `LinkOptions.captureCanvas` path supplies 800x480 and initial learned canvas; requested width/height/FPS metadata remains intact. No override on generic, automotive, 2024/test2 or 2026 modes; no advanced MotoPlay profile introduced. Remaining PXC/profile/legacy-bridge differences stay pending.
- `Tools/CfmotoNegotiationSmoke.swift` and `Tools/TailingProtocolSmoke.swift` imported byte-for-byte from the pinned candidate after baseline equality check. Source-only imports; their Apple smoke entry fails before compilation at macOS-specific `/private/tmp` on this Linux host. Do not mark those Apple tests passed.

## Verification

53 Core tests, 7 SDK tests, 146 vendor tests, 4 native PXC loopback scenarios (synthetic identity), profile comparison and 358 parser/policy checks, live bridge capture-option fixture (real vendor types with minimal app-owned stubs, no connection), live media/BMS route fixture, ordered lifecycle and architecture/source checks pass. Swift frontend parse and generated project source registration pass; not full Apple type-check/build. Independent real instrument/encoder/credentials validation remains open. Reviewed method bodies unchanged where hash refreshed; new partial origin mapping records only the legacy capture portion. No full provider upgrade/rollback, Apple App build, or release.
