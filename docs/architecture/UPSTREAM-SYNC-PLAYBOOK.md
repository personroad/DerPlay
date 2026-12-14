# CarWithin upstream sync playbook

## Pinned evidence

The reviewed source package is CarWithin `75d6b348406041adefd43aeea2d4b73543571dc9`, compared against common baseline `ffc00a1409a19f1339804aefcafa33602ce229ad`. Exact snapshot hashes and patch hash are in `Upstream/manifest.json`.

## Safe update procedure

1. Download a clean upstream source snapshot and record its exact commit.
2. Run `Tools/audit_upstream_sync.py` against the common base, new upstream snapshot and active DerPlay source.
3. Review `overlap_requires_review` first. Do not auto-merge these files.
4. Port upstream-only changes in isolated commits grouped by behavior (transport, media, vehicle profile, UI/docs).
5. Keep DerPlay-only changes in their owned directories or adapter modules.
6. Re-run architecture, package, protocol and Xcode checks.
7. Update `Upstream/manifest.json` only after review and acceptance.

## Conflict policy

- `App/NativeReceiver.swift`, `App/PxcConnection.swift`, `App/ReceiverViewController.swift`, `App/MotorcycleProfile.swift`, `App/ReceiverConfiguration.swift`, `App/CfmotoOutput.swift`, `App/DisplayViewArea.swift`, `App/SameDeviceProbe.swift`, `App/VideoOutputServer.swift`: manual semantic merge required.
- `App/Info.plist`, `TDSCarKit.xcodeproj/project.pbxproj`, entitlements: host-overlay merge required.
- README and changelog conflicts are documentation-only but still should not be resolved by wholesale replacement.
- Vehicle-specific upstream changes require matching hardware or remain explicitly experimental.

## No silent update

A new upstream commit is a candidate, not an automatic production update. The active pin changes only after CI and physical-device acceptance.
