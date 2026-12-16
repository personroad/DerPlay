# Build65 checkpoint 120 — actual CI output-routing and preview fixture repair

Owner supplied `DerPlay-Build65-119-编译日志.zip`. Both runs are completed on exact commit `02a5d659266c203222d546e2a7115976719f4e1f`: iOS Build `49700193328`, Architecture boundaries `49700193795`. Windows automatic exact-commit collection of both workflows and diagnostic ZIP is owner-verified by the delivered archive. Architecture artifact download exit 1 is recorded; its actual run log is present. Do not infer the artifact existed or was downloaded.

| Gate | Result on 119 |
|---|---|
| environment / source_checks / project / native_engine | 0 / 0 / 0 / 0 |
| normal iPhoneOS build | 65, missing keyframe at NativeReceiver.swift:891:92 |
| absent_host / absent_launch | 65 / 65, same compile error; launch not reached |
| Architecture boundaries | 1, preview fixture SelectionHost has no generation member (three diagnostics); subsequent steps not established |

Previous AppEnum public witness diagnostics absent from supplied logs. No additional product compiler error found in this run; later errors may emerge after fix. Independent actual macOS provider build/link/consumer still passes; no iOS binary or device acceptance yet.

## Repair and verification

- Forward the existing routed `keyframe` Boolean into `ZxMotoOutput.append(_:codec:keyframe:)`. Actual output accepts H264 and forwards that flag to its session. No changes to output internals, source/adapter lock, Core/SDK or pin. Other 17 output calls reviewed against their existing signatures.
- Preview SelectionHost recording fixture forwards `generation` to its actual Core runtime, matching production; no production behavior change for this fixture.
- Strengthen autonomous runtime integration fixture: build each of 18 recorded output properties using its actual production file's append signature, rather than exposing both overloads on every recorder. Verify ZXMoto receives false for a delta and true for a keyframe. The strengthened fixture before production fix reproduces the exact missing-keyframe compile diagnostic; original preview fixture reproduces missing generation. Both pass after repair on Linux (actual route code and Core, recording endpoints only).
- A downstream architecture source check (not reached in the failed 119 architecture job) also failed locally because it still expected the pre-117 inline mode availability expression. Update it to verify actual UI delegation and the three-mode AppHost policy, and rerun the actual normal/excluded host fixture. Both pass. Remaining related downstream Linux fixtures (media channel, browser retirement, recovery boundary, Build64 runtime boundary, runtime inventory) pass. This repairs a stale test, not the product policy.
- Re-review NativeReceiver changed target: exactly one route call, no other source changes, mapped declarations and line positions unchanged. Update file-bound SourceMap and affected historical disposition hash with this evidence. No new upstream merge or claimed whole-line closure.

Keep separate CI workflows for this repair; no unverified CI redesign. Windows menu remains Chinese, no typed confirmation or task ID. No push, release, merge or version change. Next run must establish normal iOS, absent-host build/launch and remaining architecture checks; real vehicle, BMS, media and performance validation remain open.
