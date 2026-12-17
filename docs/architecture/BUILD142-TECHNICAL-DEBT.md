# Build142 technical-debt first integration

Base: `329b1d4bc8b4a84c3b0406d46343650ead2af6a1` (Build141 Fix1). Build139 Fix3 and Build141 quick CI binaries remain historical rollback evidence. No feature expansion, no upstream pin promotion, no release, no global optimization change.

## Source review

- Siri probe: runs only on `RunLoop.main`; explicit synchronous MainActor isolation, generation token, weak capture and stale/deallocated timer invalidation. No changes to volume mapping, 150 ms sampling, route logic or volume restoration. Portable extraction test compiles actual methods with strict concurrency and warnings as errors and tests lifecycle; Apple audio/device tests remain open.
- KCP vendor local adaptation: `_itimediff` returns its existing 32-bit modular difference instead of widening to long. RTT smoothing uses 64-bit intermediate arithmetic and clamps RTO before narrowing. Nonnegative RTT input invariant follows the existing ACK guard. Replace legacy null-pointer member offset expression with standard `offsetof`. No wire, public function signatures, congestion constants, or license changes. Clang `-Werror=shorten-64-to-32`, UBSan RTT/wrap/retransmit test covers actual C source. Physical Ninebot remains open.
- SettingsUI: `var path` -> `let path`; UIBezierPath is a reference type and is still appended to. No declaration line changes. All existing hash-bound SettingsUI declaration targets were checked against identical old/new line content before renewing destination hashes; no new semantic-equivalence claim. App Info.plist only version 141 -> 142; both existing deferred upstream dispositions remain deferred.
- Audio `showsRouteButton`: intentionally retain behavior; AVRoutePickerView is not a drop-in replacement for offscreen MPVolumeView volume adjustment. Actual routing audit and iOS version/device acceptance required before API migration. No warning suppression.
- AppIntents: prior CI warnings arose from framework targets without AppIntents; app metadata generation separately succeeded. Keep actual metadata extraction and do not add an artificial dependency. Record warning until correct target-level review; no filtering.

| Changed source | Baseline SHA256 | New SHA256 |
|---|---|---|
| `App/HandlebarBluetoothControl.swift` | `0ee2db96e759d15bdfd51b68641eb0775d81491ce1fdfafa91a2ac306577bcdc` | `dd3250ae735d684378e35da4e49cc3412beb6dcef118c07b648ffd880130a824` |
| `App/SettingsUI.swift` | `d10a1df3502d1f230b3e9d8a75efeeb77964562c4b78cbd6b50653999b916503` | `96c815cf3e53f1e68c4865e91d7cb1f6b7ea26d7b8c94f71bdad80946da03035` |
| `App/ikcp.c` | `7f57503422414af824bc8d3c9d27daa886899c3839b89811507403745f0daee4` | `ed16bede8acff56d9c02df56e17f7cdb77a3597b1b971d9cd1404cb2e5d6dff0` |
| `App/ikcp.h` | `7763d81b9a210021c6ed03daba7528ae0b106b93375a02ab436411334acca5a2` | `4c78e828e08654d23b34111356390499df98eacab75b8a0f040192f1376837ad` |
| `App/Info.plist` | `76b8902bd9cc7d46c72511f71b58211fc014dde31031d9dc52a8fbb34fd72a89` | `812fe25db9bb996f5a99c6910bfd00e2de3ae0fcef58eb849657b5f6d5c0b9a9` |

## ABI migration discipline

CarWithinNativeUnit already uses Library Evolution; production SDK and NativeBoundary are not resilient. The existing historical provider replacement test requires exact identical SDK/native shared source hashes and the same toolchain. Changing the ABI in place risks old binaries, and merely editing the source-hash admission rule would invalidate the historical evidence. Keep production ABI configuration and admission gate intact for this first integration.

Added an isolated trial: compile real SDK at the pinned baseline and current sources with `-enable-library-evolution`, export `.swiftinterface` and Swift API/ABI Digester JSON, compare declarations, and run both independently linked client executables against both trial libraries. Both source revisions are byte-identical in Build142; this establishes a starting baseline, not compatibility of changed ABI or old non-resilient binaries. Linux Foundation emits its own non-resilient module warnings; do not suppress them. Full Apple CI independently runs the unchanged historical cycle, SDK trial and a separate disposable clone iPhoneOS provider build with both SDK and NativeBoundary evolution settings enabled. Trial libraries never ship; genuine Apple evidence and a compatibility migration design are required before production switch. Capture raw interface/ABI descriptors and explicitly report missing interfaces in normal delivery. No cross-toolchain guarantee.

## Build efficiency

Quick mode uses native Xcode 26 content-addressed compilation cache in `build/compilation-cas`, separate from fresh DerivedData and evidence. Key contains host architecture, exact OS/Xcode/Swift/SDK fingerprint and commit; restoration prefix never crosses toolchain/host, compiler validates source content. Cache contains no App, signed output or final Frameworks; all existing final product, symbol, identity and packaging gates still run. Full mode remains uncached for now and keeps every prior gate. Both runners remain user-selectable. Timing summary and 30-second process/CPU/RSS/disk/memory snapshots are included in the native App build log. No runtime optimization flags changed. Cache hit rates, upload overhead and actual Apple time are unverified. Separate prebuilt provider reuse and elimination of full-mode duplicate App build remain open pending ABI migration and safe provenance binding.

## Acceptance

Local tests are not iPhoneOS compilation. Do not claim Apple CI, Windows deployment or physical device success. Existing full gates remain mandatory; additional ABI trial failures must not be hidden. Historical source and IPA rollback points remain immutable. Real iOS app, SDK evolution trial, dual Runner, KCP/BT device and cache timings require actual Apple/vehicle tests.
