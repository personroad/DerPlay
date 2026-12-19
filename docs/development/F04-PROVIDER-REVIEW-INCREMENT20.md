# F04 Increment20 local provider source review

- Base DerPlay commit: `eae33f49620a0f7271c4a37811e05b1d0390fec9` (Increment19)
- Source change commit: `3770f48dc266e91d053660a10bb9ec62b0834c02`
- Previous provider revision: `derplay-f04-audio-route-checkpoint16`
- New local-integrated revision: `derplay-f04-audio-route-checkpoint20`
- Provider unit SHA256: `83d8e62bb4d0ed545379da13731f298b6eddf7b41039466d23c708d21ed6637c`
- Adapter unit SHA256 (unchanged): `c7743ed3d224dfa47f68a1b5927d7388a71e9cac5d83207f27be5d795688dd5f`
- Exact provider diff SHA256 (`git diff eae33f49620a0f7271c4a37811e05b1d0390fec9 3770f48dc266e91d053660a10bb9ec62b0834c02 -- Engines/CarWithin/Source/CarPlayAudio.swift`): `df90dcdc5daa1ac691bd746d0f86e297043214b386698fc3ae211cc776a7f344`

## Review scope and decision

Only `CarPlayAudio.swift` changes within the six-file provider unit. The user authorized continued local F04 development, including provider review. This is a local integration change, not a reviewed upstream candidate or an upstream release. The pinned upstream archives, source map, license, adapter bytes, public SDK/NativeBoundary signatures, and upstream candidate application/adapter-only revision gates are unchanged. The local revision metadata and byte lock are recorded against the actual source commit using the existing local-integrated checkpoint convention. No fabricated upstream commit or approval is asserted. The previous provider source remains in Git ancestry.

1. Remove the blanket `portType == .carAudio` suppression before and after shared session activation. Port type does not establish receiver identity; the old rule rejects even a physical output selected by the user. Do not force speaker or classify devices by UID/name.
2. Retain authenticated RTP decode, SETUP-time single-sink routing, browser early return, private playback/capture isolation, interruption denial, bounded playback admission, stale completion generations, and full media-session lease retirement. Local-only projection remains audio-disabled by host admission. The browser/native branch exclusivity is not proof against iOS device-level loopback.
3. Observe media-services reset for native streams, retire the graph and cancel pending private capture; rebuild on the next admitted packet only if the existing interruption gates permit. Remove the observer on stream teardown. No automatic microphone restart.
4. Shared host session owner retires its own duplex category only after full successful retirement and on a later playback-only activation; preserve pre-existing host duplex/HFP and do not alter the category during teardown.

## Acceptance boundary

Portable Swift fixtures and source assertions verify routing separation, interruption, ownership, and source identity; no AVFoundation device runtime or Apple ABI evidence exists in this environment. This candidate is not release-approved. Before normal use, test the original no-sound/control-center bounce reproduction and actual same-device feedback loop at low volume while parked. Stop the test immediately if repeated audio, feedback, or unstable routing occurs; disable the audio channel and reconnect. Do not mark C06 complete until the physical/virtual route matrix passes. Existing upstream review/apply gates remain fail-closed; this local review does not certify upstream compatibility.

## Related PXC source review

`App/CfmotoOutput.swift` changes only add a lock-protected negotiated/transmitting readiness snapshot and a weak session-bound reader; no codec, PXC handshake, legacy wait-for-video, touch, or frame delivery algorithm is changed. Old file SHA256 `4b4250255008a7d25429881cd15113f44ec9dd4a5710d390dc16d6422dd51617`, new `b634693ca0b05635fd9b9c7407b8d51d3de22a7ad3702e713185c2caf3303a1f`. All 15 previously reviewed declaration anchors in this file were verified against identical declaration lines using the exact old/new diff, including both `requestMirrorPage` methods. The three existing adapted file decisions referencing this file are rebound to the exact new hash, with this review as additional evidence; no previously pending unrelated decision is promoted. Existing upstream gate failures on Increment19 are not waived.
