# Checkpoint 124 — upstream acquisition and iPhoneOS native linkage

Base `5dd30112b6b90b8fe33b77f77ed41e8eaee0e227`. Product implementation unchanged from 122. Internal Build65 only.

## Upstream acquisition

Public release: https://github.com/xmz28/CarWithin/releases/tag/v1.2.0 ; exact release commit https://github.com/xmz28/CarWithin/commit/2b17cab402d4fd8b9a16480211a870d42e471d7f . Release notes are orientation only; no source fusion is claimed. The full source is unavailable locally: Git fetch fails with `Could not resolve host: github.com` (128); public source archive download also failed.

Run `python3 Tools/capture_carwithin_candidate.py <new-output-dir> --revision <full-commit>` in a network-enabled environment (HEAD optional). No checkout, no remote write, no source execution. Capture binds the exact fetched commit and tree to complete raw Git blobs, checks path membership and hashes, retains ordinary file modes and emits a deterministic archive and `capture.json`. The existing provenance tool compares the candidate with the pinned latest-reviewed source; capture success does not establish review or acceptance. The raw capture archive is not the reviewed provider archive accepted by `carwithin_engine_revisions.py apply`. The latter still needs actual per-file dispositions, adapter compatibility, evidence and a real rollback. The existing pins, SourceMap, IntegrationLedger and provider/adapter locks are unchanged.

One consolidated iOS workflow dispatch runs this read-only acquisition in parallel with the existing product and architecture jobs. Default is the above exact release commit; the workflow input permits a different full commit or explicit HEAD. The Windows collector passes the specifically named candidate ZIP in the result archive, not IPA or arbitrary build files. A capture failure is recorded separately; it does not suppress the IPA build. Architecture uses `--require-reviewed` for pinned history.

## iPhoneOS independent native link

The provider staging keeps the exact same 72 Swift files and shared native/crypto dependencies as the existing standalone macOS path. Adds an iOS platform declaration and a distinct external iPhoneOS dynamic-library consumer, with no changes to the app target or runtime implementation. `bash Tools/build_carwithin_ios_link.sh` builds actual provider and consumer for generic iOS, requires a dynamic dependency reference and checks platform evidence. `collect_apple_acceptance.sh` logs this gate separately. It does not run the consumer, sign anything, or prove production app linkage/shared native state ownership.

## Actual local evidence

- Bundle restored and verified, current product/provider/adapter bytes unchanged.
- Small local Git fixture: same-pin check, exact commit fetch, changed and added files, export-ignore path preservation, deterministic archive hash, pending review, blocked read and clean host; passed.
- Full pinned snapshot reconstruction fixture: 769 byte-identical pinned source files (Git clean filters disabled), one deliberately added file; 770 captured, 1 candidate delta pending, 0 prior pending, 558 valid historical declaration links, 2 retired declarations, 0 stale. Fixture commits are synthetic and not upstream provenance. Initial reconstruction with normal Git clean filters detected a second delta in `android/gradlew.bat`; corrected fixture to preserve exact archived bytes. No fixture archive or candidate pin shipped.
- 72-file native staging, all three package manifests accepted by `swift package dump-package`, Swift parser, shell syntax, YAML parse, project wiring, ownership, engine source lock, and pinned upstream snapshot checks passed. Actual iOS link command returned 127 because Xcode is unavailable. Neither new workflow nor modified PowerShell result collection has been exercised on real GitHub Actions/Windows.
- No normal iOS runtime source changed and no new Apple/device result. No A–L whole line formally accepted. No remote push or release.
