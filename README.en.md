# DerPlay

0.9.9 Build011 — browser fMP4 valid FPS range and generic EasyConn empty-pull compatibility; Build010 CI and working audio paths preserved.

DerPlay is a local CarPlay receiver with CarLife, EasyConn and CarLink output protocols. The four protocol folders under `App/Protocols` are peers. CarPlay connection, authentication, capabilities, media and transport sources compile directly into the single DerPlay app. Vehicle-specific configuration lives in `App/VehicleProfiles`.

## Build

On macOS with Xcode: run `python3 Tools/generate_project.py`, then build the DerPlay scheme. GitHub Actions `DerPlay Build` supports quick/full on Intel and Apple Silicon. CarLink native Rust is an optional local-source build (`Tools/build_carlink_direct.sh`); no upstream repository clone is required by that script. Local Cargo registry dependencies may still need fetching.

## Version

`App/Info.plist` is the canonical version source: 0.9.9 / numeric build 11. UI and IPA names display Build011, then Build012, etc. Release tags use canonical numeric form `v0.9.9-build11`.

## Scope

The app directly compiles its protocol implementations. Build002 separates acknowledged PXC canvas reports from provisional defaults and feeds current geometry and explicit FPS into the existing native planner. The supplied upstream archives are pinned in `Upstream/Build001-ProtocolSources.json`. Build003 recognizes unrestricted and absent CarLife FPS separately, forwards decoder RESET to native keyframe recovery, and preserves media header timestamps. Live native FPS adjustment and source timestamps are not verified; no fabricated acknowledgements or clocks. Existing compatibility boundaries and media paths require device verification before changes. Build006 Intel Xcode succeeded with Rust disabled; IPA packaging failed. Build007 Intel Rust and IPA succeeded; device findings remain open. Build008 Intel all 16 jobs succeeded; physical-device problems remain. Build009 Intel Rust succeeded; its Xcode run was manually cancelled after a prolonged stall. Build010 Intel CAS-off/on builds were reported successful by the user; raw CI evidence is pending. Build011 remote builds and physical-device acceptance pending.

## License

See LICENSE, THIRD_PARTY_NOTICES.txt, LICENSES/ and third-party source notices. Upstream copyright and license notices remain intact.
