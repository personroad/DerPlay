# CarWithin upstream sync playbook

## Pinned evidence

The reviewed source package is CarWithin `75d6b348406041adefd43aeea2d4b73543571dc9`, compared against common baseline `ffc00a1409a19f1339804aefcafa33602ce229ad`. Exact snapshot hashes and patch hash are in `Upstream/manifest.json`.

## Mandatory continuity discipline

Follow [CARWITHIN-SYNC-DISCIPLINE.md](CARWITHIN-SYNC-DISCIPLINE.md) on every migration. The reviewed snapshot is not a fully accepted engine pin.

## Safe update procedure

1. Download a clean upstream source snapshot and record its exact commit.
2. Run `Tools/audit_upstream_sync.py` against the common base, new upstream snapshot and active DerPlay source.
3. Also run the provenance/candidate audit below. Review moved paths, unresolved declarations, historical backlog and `overlap_requires_review` first. Do not auto-merge these files.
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

## Required provenance and review workflow

Historical replay with the supplied immutable snapshots:

```sh
python3 Tools/upstream_provenance.py --json build/architecture/provenance.json --report build/architecture/provenance.md
```

For a real new candidate, supply its original ZIP and the independently verified full Git commit (the tool binds that declared identity to the archive hash; it does not retrieve or authenticate the Git commit):

```sh
python3 Tools/upstream_provenance.py --candidate-zip /path/to/CarWithin-candidate.zip \
  --candidate-commit FULL_40_HEX_GIT_COMMIT \
  --json build/architecture/candidate.json --report build/architecture/candidate.md
```

This compares the last reviewed snapshot to the candidate and retains the older baseline-to-reviewed backlog. The JSON report separately includes the complete `candidateProvenance` file-origin set under the candidate commit, including unchanged paths; candidate counters are distinct from historical pinned counters. If the supplied candidate claims a known pinned commit, its extracted file tree must match that pin. Repacked identical files are allowed but the archive hash still identifies the ledger pair. Neither rule authenticates a previously unknown upstream commit. Do not advance `latestReviewed` to discard unresolved history. Keep each previous original snapshot, exact pin and ledger batch as immutable evidence; extend the historical chain explicitly before changing pins.

For each changed path, review the actual semantic delta and its mapped destinations. Add/update the corresponding batch in `Upstream/IntegrationLedger.json` using the report's `ledgerKey`, base/candidate commits, `beforeSHA256`, `afterSHA256`, current `destinationHashes`, `decision`, nonempty `reason` and `evidence` entries with root-relative `path` and `sha256`. A `direct-sync` entry requires exact bytes (or confirmed absent deletion); `adapted` and `equivalent` need an active destination and evidence; `deferred` records a deliberate non-port, not an implemented feature. A changed source or evidence hash invalidates the disposition until reviewed again.

Run the same command with `--require-reviewed` for the file-level promotion gate; exit 2 means pending current or historical changes. This gate cannot establish symbol equivalence, full feature completeness, SDK compatibility or actual provider upgrade. CI normally generates reports and checks the audit tool without promoting a candidate or failing solely on the known historical backlog.

Use separate candidate and rollback Git worktrees with immutable version pins and a verified provider build. Run the full SDK, protocol, UI, settings, performance, Apple and hardware checks; demonstrate an actual candidate replacement and return to the previous stable provider, preserving the DerPlay core/product tree and settings. Record evidence before promotion. This actual upgrade/rollback gate is still open.
