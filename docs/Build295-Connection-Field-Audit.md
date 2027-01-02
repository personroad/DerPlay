# Build295 pending — connection field inventory and boundary audit

This is a static inventory of the existing snapshot contract, not a claim of exhaustive UIKit/device coverage. `Tools/audit_connection_field_coverage.py` is called by the existing connection profiles gate. Unclassified fixed keys fail that check. The script classifies 64 explicit keys and checks the 42 mode bank keys, 10 dynamic namespaces and 25 literal detached-editor binding keys against the existing model. The script is the exact machine-readable key inventory. No new protocol capability or new default is inferred.

| Scope | Read/write ownership and default source |
|---|---|
| Mode, iPad role, historical mode flags | Existing profile parser and migration; sender edits detached values, non-sender role keeps its own behavior |
| Connection name and artwork | Detached draft, saved profile, explicit staged snapshot; legacy text projection validates value type |
| Browser and HTTPS ordinary configuration | Detached draft; production browser enable default true, HTTP 9888, optional HTTPS port, existing HTTPS local scheme and empty domain defaults |
| Display, sound, Dock, canvas, input | Existing DisplaySettingsStore, SoundSettingsStore and mode-specific profile rules; keep existing automatic/standard fallbacks, fixed compatibility and dedicated mode boundaries |
| Retired width/screen keys | Decode/migration compatibility, not newly exposed control |
| Auto start | Existing bool false fallback and bound-network policy; reset suppression only after successful apply |
| Dedicated address, media and discovery | Existing mode-specific draft and original protocol defaults; do not invent unreported capabilities |
| Ninebot auto wake | Existing suffix-scoped preference; actual pairing is independent |
| BMS and Live Activity fields | Protected device/presentation settings, not new generic sender controls |
| Dynamic namespaces | Existing audio, address/BLE, BMS, view area, Dock, raster, motorcycle and handlebar scopes; static check is not exhaustive runtime coverage of each suffix |

## Transaction and access boundaries

- Save/add/update cannot activate a connection. Whole-target `applyTarget` is the activation path; delete may clear invalid active identity. Reject duplicate profile IDs. Low-level library persistence is internal storage, not an editor entry point.
- Sender legacy vehicle/output/network/preset page factories route to the detached draft or fail closed; sender diagnostic settings entry edits a detached snapshot; sender dismissal cannot write back old name/address fields. Staging flushes text editing first. Known old name and port keys project to typed drafts; do not guess an ambiguous legacy scope.
- HTTPS ordinary scheme, port and domain are edited with connection parameters. Sender credential page reads applied values, edits token only with explicit Save and stopped/role/domain checks. DNS/certificate operations use saved credentials, and certificate file/password completion rechecks state. Existing certificate validation remains authoritative. Non-sender HTTPS path remains distinct. No secrets enter snapshots. Shared credentials are not per-connection draft properties.
- Intentional exceptions remain: actual Wi-Fi records, pairing, certificate/Keychain, BMS and system volume, calibration, QR device imports and user-confirmed sent-record/bound-network restoration carry device evidence or real side effects. Keep existing guards; they are not generic draft setters. Do not remove non-sender iPad flows or still-referenced key-level transactions. Full equivalence and complete bypass exclusion remain unproven for these paths.
- Source-only checks and Foundation fixture tests cannot certify actual UI navigation, Keychain, device behavior or end-to-end transport. No Apple SDK, real vehicle, Full CI or remote push. Build295 unchanged.
