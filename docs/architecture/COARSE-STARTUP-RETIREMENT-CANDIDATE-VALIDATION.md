# Build65 checkpoint 111 — startup retirement and candidate validation

Baseline `b73af577c4ed8137e2e7b11961f1314bbf32f97c`. Retain all 11 modules, the coarse engine boundary, existing SDK, original upstream snapshots and pins. No new queues, buffer, protocol rewrite, or public provider contract.

## Runtime (A/C/D/F/I)

A synchronous output startup callback can retire the entire run while the original output startup traversal is still on the stack. Core now rejects nested startup, captures its generation and checks it before each subsequent output group; after retirement no further group starts in the old run. The host checks the selected source immediately before invoking the engine start method; a replacement provider that does not honor its `isCurrent` callback cannot be invoked after output startup retired it. Core also suspends direct session admission from the beginning of whole-runtime teardown, including listener and output callbacks, until ordered teardown ends. This preserves the existing listener/output/transport/session order and independent subsequent startup. Existing session EOF/terminal bodies and wire protocols unchanged. Two Core regressions failed on the 110 baseline (3 assertions), then passed (63/63); actual host replacement/exclusion fixture includes stop during output startup, with retired source never started.

Review of NativeReceiver origin links: the only App source change is the guard at the beginning of `startCarWithin`; original `start` and `listen` links now include this guard; `reportStartupMilestone`, `stopOnQueue`, `fail`, `notifyFailure`, `requestKeyFrame` anchors and method bodies are unchanged. Two Core `stop` links include the suspension covering the existing order; four EOF/terminal links retain identical method bodies with admission suspension earlier in the whole-runtime lifecycle. `OutputLifecycle.start` checks run ownership between groups; no order or cleanup change. Exact current target hashes and shifted `requestKeyFrame` line anchors rebound after this review. This is not semantic equivalence or Apple acceptance.

## Upstream (J)

The read-only review rejects empty candidate archives and file/directory path collisions before they can be interpreted as an upstream deletion or valid source tree. The candidate Markdown report now includes unmapped explicit candidate origins, including new files with no destination, instead of only historical pinned origins. The JSON already contained candidate records. Duplicate origin identities are omitted from the Markdown listing. Synthetic candidate fixtures validate these paths; no actual newer upstream snapshot has been imported and no pin promoted.

## Remaining gates

Whole engine replacement, independent host launch, Apple compilation, device/authentication/media/BLE and performance, actual upstream upgrade and rollback, IPA/Windows installation and formal delivery remain unaccepted. The current source fixes and local fixture checks do not substitute for them. See checkpoint 111 logs for executed checks and status.
