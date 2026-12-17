# Build135 V3 — convergence and external acceptance handoff

Baseline `c05486d` (candidate only). No production Swift, CarWithin provider/adapter, SDK, BMS, protocol, UI, version, or upstream lock change in this checkpoint. The bounded source conditions already implemented remain retained. Do not infer whole-line acceptance from this review or invent additional development solely to touch every A–L line.

## Retained existing product and BMS

On Linux the existing `test_derplay_transplants.sh`, `test_derplay_settings_fusion.sh` and `test_coarse_bms_provider.py` actually pass (exit 0). Product checks cover original home, vehicle presentation, Dock/persistence, display/interaction policy, settings, automotive routes and version/unsigned-IPA metadata fixtures. BMS check exercises the existing coarse factory/client and HBB parser with recording BLE; no Apple BLE/crypto/Keychain or physical battery acceptance. The independent candidate product-protection Apple job collects these gates and the existing real BMS protocol and native display gates, including failures, without depending on candidate engine build success. No remote workflow executed.

## External gate handoff

The full local `bash Tools/collect_apple_acceptance.sh <fresh-output-dir>` now includes existing candidate build modes, historical/current/rollback native binary gate, and product/BMS gates. `--architecture-only` includes the actual binary revision gate but omits the product-protection checks. Historical gate requires a clean full-history checkout. Linux cannot execute the Apple binary or simulator gates; a missing SDK is a blocker, not a passing result.

The candidate-only Windows script is derived from the original owner-approved candidate delivery entry (not the tracked legacy develop deployment script), and allows only the exact Build135 original or maintenance candidate branch, validates the bundle HEAD/tree and preserved stable reference, refuses stable branch deployment, and retrieves only exact-commit, exact-branch manually dispatched workflow results. Menu 1 is the owner's explicit authorization for a normal candidate-only push/CI dispatch; this checkpoint did not push or dispatch. Menu 3 checks the package; menu 4 restores offline. Windows PowerShell/gh and remote Apple CI execution are still required to validate the actual external path. It never creates a signed product or production release.

## Remaining mandatory gates

- Full Apple bundled/prebuilt/absent app build and actual absent simulator scene; complete standalone macOS engine and iPhoneOS external consumer linkage; real historical/current/rollback native engine run; actual independent engine integration. The macOS cycle of local Build134/135 provider revisions is not a substitute for actual upstream-version review and runtime acceptance.
- Verify all approved remaining upstream deltas through the existing review/sync process; 21 deferred origins are not counted as implemented. Do not reopen explicitly canceled fine-grained tasks.
- Real Apple audio/video/touch and named vehicles, BLE/BMS/Security, product UI/persistence, actual performance, Windows deployment, legal signing and installation. No claim of final release.

A/D source-activation and B portable independent SDK conditions were closed before this checkpoint; no additional business feature or whole A–L line is closed by this handoff. The new capability is candidate-only deployment/collection and consolidated external acceptance coverage, not a change to existing mature functionality.
