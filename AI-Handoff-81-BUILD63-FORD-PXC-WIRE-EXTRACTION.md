# AI Handoff — Build63 Ford plain PXC wire-policy extraction

## Baseline

Build62 candidate: `5cfba96` (`refactor: extract automotive EasyConn adapter package`).

## Actual migration

Extracted Ford-specific unauthenticated EasyConn wire helpers from the general `AutomotiveEasyConnAdapter` into `FordPlainProtocol.swift` within the `DerPlayAutomotiveEasyConn` Swift Package.

Moved responsibilities:

- Bonjour service-name matching (`EasyConn`, collision suffixes, `EC_MIRROR_*`).
- Ford `CLIENT_INFO` response construction.
- Ordinary 32-byte capture-layout validation.
- Ford auxiliary business-command reply policy.
- Numeric-only button diagnostic parsing and conservative single-click action mapping.
- Explicit fail-closed error for authentication challenges.

Updated `PxcConnection`, `EasyConnDiscovery`, and `CfmotoOutput` to use `FordPlainProtocol` directly. The generic automotive adapter no longer contains Ford wire helpers. The saved `Handshake.fordPlain` raw value remains in the compatibility preferences model so old records can still be decoded; this does not make it an automatic fallback.

## Protocol safety

- No fallback from secure/authenticated PXC to Ford plain mode was added.
- Unknown Ford business commands remain rejected or acknowledged according to the existing allowlist.
- Button mapping remains restricted to documented single-click events.
- Existing 10920/10921/10922 session and media lifecycle remains in `PxcConnection` unchanged.

## Tests run

- `swift test --package-path Modules/DerPlayAutomotiveEasyConn` — 11 passed.
- `python3 Tools/test_derplay_easyconn_generic.py` — passed; 64 mode identities and named profile signatures unchanged.
- `python3 Tools/test_derplay_automotive_tcp.py` — all 16 reported TCP scenarios passed, including Ford, Headlink, auth, buttons, auxiliary business and cancellation cases.
- `python3 Tools/test_derplay_automotive_media.py` — 15 FFmpeg-decoded frames had identical decoded-pixel hashes.
- `python3 Tools/test_derplay_open_cfmoto_route.py` — passed.
- `swiftc -frontend -parse App/PxcConnection.swift App/CfmotoOutput.swift App/EasyConnDiscovery.swift` — passed.
- `git diff --check` — passed.

`Tools/test_motorcycle.sh` and `Tools/test_tailing.sh` were attempted on Linux but cannot run there because the environment lacks Apple `Darwin` and `CoreGraphics` modules. These are platform limitations, not passing tests.

## Not completed

No Apple Xcode/iOS SDK build, IPA, device installation, or real Ford head-unit test. The stateful PXC session loop remains in `PxcConnection`; this migration isolates its Ford wire policy, not the entire session engine.
