# Checkpoint 122 — AppIntents metadata export repair

## Owner-supplied Apple evidence

Archive `20261216-112755-8da2a882.zip`, exact tested commit `0697c16a6996223bba734523ec3f7369b303338c`. Both recorded conclusions are failure: iOS Build run `49707046227`, Architecture boundaries run `49707045176`. The normal device-target and architecture simulator builds reach `appintentsmetadataprocessor` and fail at metadata export, not the prior Swift instrument-name diagnostics. The processor reports for both imported AppEnum extensions: `typeDisplayRepresentation` must be compile-time static; `allCases` must be implemented with a compile-time static value; enum cases implemented in an imported framework or library are unsupported. The architecture workflow's real native provider gate reports `PASS: externally linked actual CarWithin provider, /info declaration and non-advertised listener startup/stop`. Core 65/65, contracts 7/7 and independent OpenCfMoto 146/146 pass in that run. No new absent-host launch or IPA acceptance in this archive.

## Repair and scope

Declare `DerPlayAutomotiveIntentState` and `DerPlayCarPlayIntentState` directly in the app target with String raw values, explicit cases, static literal metadata and synthesized CaseIterable. Exhaustive conversion from the existing `AutomotiveEasyConnAdapter` live states retains all seven raw values, case order, labels and fallback behavior. Return the app-owned enum from each existing state-query intent. Keep intent names, titles, shortcuts, command routing, foreground behavior, provider/Core state ownership and all runtime behavior unchanged. The shortcut result type identity necessarily changes; compatibility of existing saved Shortcuts must be checked on a device. The 119 public-witness-only repair did not address imported-enum metadata extraction.

## Verification

- The actual enum declarations and actual separately compiled EasyConn module pass the seven-state mapping test, using stand-ins for Apple's metadata protocol and labels. This is not metadata extraction. The test now runs in Architecture boundaries before product compilation.
- Swift parser, project contract wiring, architecture ownership, pinned upstream snapshots and active engine source lock pass locally.
- All 12 previously reviewed AppDelegate target anchors remain exact (24-line offset for the unchanged scene/route code; three existing intent methods unchanged). Update only their destination hashes and line anchors. Provenance test 12/12 and historical review gate pass: 558 reviewed links, 2 retired declarations, 0 stale, 103 historical decisions, 0 pending.
- Preserve all engine/adapter files, both pins, 11 packages, Build65, develop branch. No new runtime, SDK API, provider or queue. No remote push, merge or release. No whole A–L line closed.
- Actual Apple metadata export, full product build, unsigned IPA, engine-absent build/launch and device/Shortcuts acceptance remain open. Local environment has no Xcode. Rebuild both workflows on the exact new commit.
