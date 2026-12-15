# Build65 — provider-stop retirement and line-bound provenance

Baseline: `c51a2f869abd61cfe08df45b159f7ff34a8c45ea`. The full bundle and both pinned upstream snapshots are preserved. This is an internal development slice, not Apple/device or whole-provider acceptance.

## Runtime change (A/C/D)

`DerPlayRuntime.stop` invalidates its generation before invoking `listener.cancel`, then resets outputs and shuts down sessions. Before this slice, the host's transport-current/receiving predicates and EOF/terminal callbacks checked only the session ticket. A replacement engine calling them synchronously during its own `stop()` could still retire the live ticket in the middle of the Core shutdown sequence, bypassing the intended ordering. The actual host callbacks now also require the captured run to be current. The existing generation value and session ticket are reused; no new runtime, queue, package or protocol implementation.

Regression: `Tools/test_coarse_carwithin_engine.py` compiles the actual host start/attach branch and Core with recording Apple endpoints. The replacement engine calls both predicates and deliberately invokes EOF/terminal during `stop()`. The new fixture fails on the unmodified c51a2f8 source at the predicate assertion, and passes with the fix. It verifies that normal source retirement still works and Core, rather than retired callbacks, performs shutdown. `Tools/test_preview_run_retirement.py` initially failed to compile because its test double lacked the `stop()` method added by c51a2f8. Its recording double now implements and asserts rejected-source stop; production logic was not weakened to make the test pass.

The nine previously reviewed NativeReceiver declaration records were compared against the c51a2f8 file. Only the body of `startCarWithin` changed: transport-current and receiving predicates and EOF/terminal callbacks now reject a retired generation. Other previously reviewed anchors and bodies (`start`, `reportStartupMilestone`, `stopOnQueue`, `fail`, `notifyFailure`) are unchanged. Existing NativeReceiver review references and ledger destination hash are rebound to the new exact bytes with this evidence; no unrelated hashes are refreshed.

## Explicit declaration review (J)

Some declarations have identical text within one target file (e.g. three AppIntent `perform` methods, multiple media socket `deinit` methods). A reviewed target may now include its exact 1-based `line`, in addition to path, exact declaration text and SHA256. A legacy link without `line` must still resolve uniquely. Invalid line, missing match or changed hash remains stale; no lexical match is automatically accepted. Regression test covers duplicate declaration text, correct selection, invalid coordinates and stale hash.

Compared pinned source against the current implementation. The following are manual source-location reviews, not general semantic or runtime acceptance. Each listed origin is recorded separately against both pinned commits (`ffc00a14` and `75d6b348`); the CarPlayMediaSession deinitializer shifted between the two original revisions. All reviewed target lines are hash-bound in `Upstream/SourceMap.json`.

| Origin | Origin lines (base/reviewed) | Current target lines | Evidence of identity / adaptation |
|---|---|---|---|
| `App/ANTBMSController.swift` | 62 | same file 74 | Controller's observer removal in `deinit`; distinct from BLE client cleanup. |
| `App/AppDelegate.swift` | 10, 22, 34 | same file 13, 25, 37 | Open intent returns result; Start and Stop each route their corresponding projection command. Original three bodies retained, unrelated new intents excluded. |
| `App/BMSCardPreviewView.swift` | 45, 86, 92, 94 | same file 45, 86, 92, 94 | Existing normal BMS card preview initializer/accessibility, anchor nudge, unsupported coder initializer, and road-background draw remain in the original type; not the later reserved-area preview. |
| `App/BackgroundKeepAlive.swift` | 74 | same file 74 | Original background keepalive stop body, adapted audio session cleanup takes existing background-hold policy closure; not CarPlayAudio stream stop. |
| `App/CarPlayMediaSession.swift` | 341/352 | same file 370 | Media session deinitializer calls its own stop, not transport listener/connection/timing or datagram stop. |
| `App/MediaSockets.swift` | 9, 33, 34 | `Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/MediaSockets.swift` 9, 33, 34 | MediaTCPListener TCP socket initializer, stop and deinit. Initializer adds injected malformed-peer and output-limit errors; address filtering and socket lifetime remain in original type. |
| same | 46, 80, 81 | same destination 47, 81, 82 | MediaTCPConnection DispatchIO initializer, stop and deinit. Added injected output-limit error; stop body retained. |
| same | 103, 149, 150 | same destination 104, 150, 151 | MediaTiming UDP timing initializer, timer/socket stop and deinit. Added injected malformed-peer error, original socket/timer ownership retained. |
| `App/NinebotProtocol.swift` | 51, 129 | `Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift` 52, 130 | H264 packetizer 20-byte heartbeat vs JPEG packetizer 16-byte heartbeat, wire bodies unchanged except public visibility. |

These 21 origin declarations per snapshot (42 records) resolve previously ambiguous links. No edits to these runtime implementations, no new engine or BMS protocol. Remaining ambiguous records are not considered resolved merely by matching a name or signature. No new upstream candidate or pin promotion.
