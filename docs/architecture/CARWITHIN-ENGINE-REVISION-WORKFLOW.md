# CarWithin provider revision, upgrade and rollback workflow

This workflow separates upstream-owned provider implementation from DerPlay-owned host adapters. It is a source-revision transaction, not a claim that the provider is an independently linked binary. The Apple standalone native dynamic-library build/external consumer linkage and product builds remain separate acceptance gates.

## Ownership boundary

`Engines/CarWithin/EngineSources.json` schema 2 declares two independent sets:

- `providerSources`: complete local CarWithin implementation. Only this set may be replaced by an upstream-integrated candidate.
- `hostAdapters`: DerPlay-owned configuration, `/info` and AppHost adapters. Candidate archives must not include or alter these files.

`Version.lock.json` records separate provider and host-adapter hashes as well as a combined source-unit hash. The Xcode project generator and source-exclusion build derive membership from both sets.

The active `Revision.json` identifies the local integrated revision. `activeUpstreamCommit: null` is intentional: the currently reviewed upstream snapshot is evidence, not an accepted active whole-engine pin.

## Candidate archive contract

A prepared candidate ZIP contains exactly:

```text
EngineSources.json
revision.json
review.json
Engines/CarWithin/Source/<every provider source file>
```

`EngineSources.json` lists the complete provider file set. Its `hostAdapters`, `sharedHostSources` and `sharedDependencies` must match the active manifest. No adapter bytes are accepted in a provider candidate.

`revision.json` contains:

- `schemaVersion: 1`, unique `revisionID`, and `kind: reviewed-upstream`;
- `upstreamRepository`, full `upstreamCommit`, and `upstreamSnapshotSHA256`;
- `baseRevisionID`, `baseProviderUnitSHA256` and `baseAdapterUnitSHA256` for the exact installed provider and DerPlay adapter base;
- `providerUnitSHA256` for every candidate provider file.

`review.json` binds the same provider and adapter base hashes and candidate provider hash and includes:

- the current `SourceMap.json` and `IntegrationLedger.json` hashes;
- a path and SHA256 for the generated upstream provenance report;
- one decision for every changed, added or removed provider path, and no extra decisions;
- each decision's `direct-sync`, `adapted` or `equivalent` disposition, reason, origin Git commit, origin path/hash, and a hash-bound review-evidence file.

A changed path marked `deferred` cannot be installed. The installer checks origin bytes against the immutable baseline/latest-reviewed snapshot, checks the origin-to-provider destination in `SourceMap.json`, and verifies every referenced review artifact. The candidate commit and archive hash must exactly match `Upstream/manifest.json` `latestReviewed`; lexical similarity alone is not sufficient.

## Commands

Run from a clean `develop` worktree:

```bash
# Verify active provider, adapter and revision identity.
python3 Tools/carwithin_engine_revisions.py verify

# Save the current provider + DerPlay adapter pair before changing adapters.
python3 Tools/carwithin_engine_revisions.py snapshot
# Commit the snapshot, then make/commit the adapter-only source and lock changes.

# Record the new DerPlay-owned adapter-only revision.
python3 Tools/carwithin_engine_revisions.py record-local <local-revision-id>

# Inspect a prepared candidate; this is read-only.
python3 Tools/carwithin_engine_revisions.py inspect /path/to/CarWithin-candidate.zip

# Install only after upstream snapshots, SourceMap, IntegrationLedger,
# provenance report and per-path review evidence are committed and hash-bound.
python3 Tools/carwithin_engine_revisions.py apply /path/to/CarWithin-candidate.zip

# Restore a stored provider/adapter pair ONLY if its committed shared context matches.
python3 Tools/carwithin_engine_revisions.py rollback <revisionID>

# List locally stored revisions.
python3 Tools/carwithin_engine_revisions.py list
```

`apply` and `rollback` require a clean `develop` branch. The upstream candidate archive contains provider files only, so `apply` never lets upstream bytes overwrite DerPlay adapters. Before installation it archives the current provider/adapter pair. After installation it stores a reviewed active snapshot containing both provider and adapter bytes. A rollback snapshot restores that exact pair only when its original committed runtime/shared-source and upstream integration context still matches (checkpoint 130 gate). If not, use full project restoration below; do not mix a historical provider with an incompatible host. If DerPlay adapters need a separate change, commit the adapter files and regenerated `Version.lock.json`, then run `record-local`; commit the resulting `Revision.json` and paired snapshot before applying an upstream candidate.

The installer stages and swaps source directories and lock/manifest metadata transactionally, regenerating Xcode source membership only when provider or adapter membership changes. On failure it restores both original source directories, manifest, lock, revision metadata and project file. It never changes Core, SDK, product settings, upstream pins, remote branches or release versions.

## Current state and acceptance limits

- Active local revision: `derplay-build65-114`.
- Active whole-upstream commit: none. The latest reviewed snapshot remains review evidence, not a promoted engine version.
- Provider and host-adapter source membership, hashes and ownership are independently recorded.
- The install/rollback transaction is exercised in an isolated Git worktree using a reviewed candidate fixture. The test verifies provider replacement, adapter byte preservation during apply, recording a later adapter-only revision, restoration of the exact provider/adapter pair, project membership regeneration and rejection of an unreviewed changed path.
- No new real upstream snapshot has been installed by this work package. A real upgrade/rollback rehearsal, Apple compilation, app launch, vehicle/auth/audio/BMS compatibility and device acceptance remain open.

## Checkpoint 116 native entry revision

The active local pair is `derplay-build65-116`; the archived 114 pair remains available for exact source/adapter restoration. Provider bytes are identical between these two local revisions. The new public native entry and declaration adapters belong to the local pair, not the upstream candidate. `Tools/build_carwithin_source_unit.sh` now attempts a real standalone macOS library build, external executable linkage inspection and listener start/stop. Apple execution remains pending. A rollback to 114 restores the historical adapter membership (two files) and its production source-integration path; the newer standalone entry gate requires the 116 adapters. For whole project rollback including provenance/test tools and historical gates, use the matching Git checkpoint rather than only switching the source pair. See [116 evidence](CARWITHIN-NATIVE-ENTRY-116.md).


## Checkpoint 123 — full historical project rollback

Use this when the archived provider/adapter pair predates current shared source, SourceMap, tests or project wiring. Unlike `rollback`, this restores an entire matching local Git checkpoint in a new detached worktree and checks its provider/adapter bytes against the stored archive before checkout. It cannot overwrite an existing directory or switch the active branch. For example, from the current checkout:

```bash
python3 Tools/carwithin_engine_revisions.py restore-checkpoint derplay-build65-114 efc455e0a43f562d426348e58333f67fa501668e ../DerPlay-rollback-114
python3 Tools/carwithin_engine_revisions.py restore-checkpoint derplay-build65-116 294f09863f87e6058f4da1f36c13f32d6d43bf94 ../DerPlay-rollback-116
```

Both commands were actually exercised at checkpoint 123 with the retained real Git commits. Historical source ownership, immutable upstream snapshot/patch checks, project wiring and paired revision locks passed in each checkout. Current production tree stayed untouched. Use the historical checkout's own verification/build tools; do not substitute newer tools or stale source-map files. A detached checkout is not a deployment, a release or a destructive branch reset. To remove it after testing, use `git worktree remove <path>` when clean. A full provider/adapter rollback or checkpoint recovery does not prove compatibility of a new upstream provider; those Apple/device and actual upstream upgrade gates remain mandatory. The provider installation recovery also now preserves the live source/adapter if staging or the first directory rename fails before a backup exists.

## Checkpoint 130 — actual integrated Build28 source transition

The real Build28 integration changes shared sources and application wiring, so an in-place pair-only rollback to the old engine is rejected. Use the exact installed 122 checkpoint (`7afdb8fea5456349f7ec3b9f65e65a27e098621a`, revision `derplay-build65-116`) for a coherent whole-project rollback. The actual transition rehearsal uses a disposable checkout and the active complete Build28 Git checkpoint:

```bash
python3 Tools/rehearse_build28_upgrade.py build/build28-transition
# On Apple, also compile the restored historical unsigned iOS app:
python3 Tools/rehearse_build28_upgrade.py build/build28-transition-apple --apple
```

These commands do not push, change the active branch, promote the upstream pin or install anything on a device. The final CI already performs the current product/native/host gates and now runs the actual historical rollback build in the same workflow. See [130 evidence](BUILD28-UPGRADE-130.md).
