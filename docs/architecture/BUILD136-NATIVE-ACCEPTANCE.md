# Build136 candidate — actual Apple CI failure correction

Input: GitHub Actions run 49951936515, exact Build135 commit `e1b4a575f9dd427e3a302b396e06d11701cb7f37`, branch `takeover/build135-maintenance`. This is a candidate increment, not a release.

## Observed Build135 results

- Bundled Release iPhoneOS, prebuilt Release iPhoneOS (both provider framework and host), and absent Debug simulator: Xcode reports BUILD SUCCEEDED. The acceptance scripts stop afterwards with `SDK dynamic binary is not embedded`. `otool` evidence shows the app and native boundary link `@rpath/DerPlayIntegrationContracts.framework/DerPlayIntegrationContracts`; Xcode logs show SwiftPM emitted that framework at `BUILT_PRODUCTS_DIR/PackageFrameworks/DerPlayIntegrationContracts.framework` without copying it into the app. Absent scene launch and subsequent binary-owner checks did not run.
- Standalone actual CarWithin macOS library and external consumer compile/run successfully, with dual-display declaration and two real listener lifetimes under Core. The independently compiled SDK/host/output adapter consumer passes on macOS. The Native Ninebot H264/JPEG, recorded host/media, output/resource, PXC TCP, GATT queue and product-protection logs report passing gates; product protection results.tsv records five zero exit codes. These are scoped Apple/loopback/fixture results, not physical device acceptance.
- Historical/current/rollback job fails building exact historical provider `1bef236`: Swift interface verification cannot find `CTDSCarKitCrypto`. Historical MFiSAP uses a public C import; current source uses an internal import in the native build. No historical source rewriting is authorized.

## Build136 fixes and bounded validation

1. Generated bundled, prebuilt and absent projects explicitly embed the one actual SwiftPM SDK framework via a built-products reference to the exact PackageFrameworks path observed on Xcode 26.6. Link dependency and signed copy attributes retained. Native graph regression asserts presence in all three modes and exact single copy reference. Existing native-link runtime checks are not weakened.
2. Historical provider build obtains the exact SwiftPM binary directory and passes `-Xswiftc -I -Xswiftc <bin>/CTDSCarKitCrypto.build`, where SwiftPM generates the module map. It verifies the map exists after successful build and preserves its text in evidence. Actual historical source bytes, library-evolution and module-interface verification retained. A real Swift 6.2.1 portable fixture with transitive C dependency and a public import reproduces the same compiler diagnostic before the flag and builds after the flag. Full Apple provider revision cycle remains unverified until rerun.
3. App metadata and both Widget generated build configurations increment from 135 to 136. The checked-in source-linked project differs only in Widget version settings; no stable branch promotion, no version-string change or provider lock change. The existing App and Widget/version/IPA metadata fixture passes with Build136.

No BMS, CarWithin provider/adapter, codec, protocol, UI or SDK production implementation was changed. Upstream decision scopes are retained; rebind only the four affected version/project destination hash records. Actual Build136 Apple linkage, absence launch and historical swap, device, performance, signing and installation gates remain open.
