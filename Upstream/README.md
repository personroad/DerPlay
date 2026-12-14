# Pinned CarWithin upstream evidence

This folder contains immutable source snapshots and review evidence supplied for the DerPlay integration effort.

- Baseline: `ffc00a1409a19f1339804aefcafa33602ce229ad`
- Reviewed candidate: `75d6b348406041adefd43aeea2d4b73543571dc9`
- Repository: https://github.com/xmz28/CarWithin

The ZIP snapshots are reference inputs, not app build roots. The active Build65 worktree is a composed source tree; the reviewed snapshot is not a fully accepted engine pin. Use `Tools/audit_upstream_sync.py` to perform a three-way ownership comparison before changing the upstream pin.

Do not overwrite the active `App/` tree with `CarWithin-75d6b348.zip`. The review identified 21 overlapping paths requiring semantic separation. The snapshot hashes are recorded in `manifest.json` and checked by `Tools/verify_upstream_snapshots.py`.

See `../docs/architecture/CARWITHIN-SYNC-DISCIPLINE.md` and `../docs/architecture/UPSTREAM-SYNC-PLAYBOOK.md`. `SourceMap.json` provides explicit migration review locations; `IntegrationLedger.json` preserves hash-bound dispositions. Run `Tools/upstream_provenance.py` together with the legacy three-way audit; it includes split/moved modules and outstanding historical changes. No automatic merge or pin promotion.
