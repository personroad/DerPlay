#!/usr/bin/env python3
"""Read-only capture of an actual upstream Git revision for later integration.

No checkout, build, provider replacement, pin update or upload is performed here.
The snapshot is compared against its Git tree before producing the candidate audit.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

from upstream_provenance import ROOT, archive_files, digest, safe_rel


def git(repo: Path, *args: str) -> bytes:
    env = dict(os.environ, GIT_TERMINAL_PROMPT='0', GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL=os.devnull)
    return subprocess.check_output(['git', '-C', str(repo), *args], env=env, stderr=subprocess.PIPE, timeout=180)


def tree_blobs(repo: Path, commit: str) -> dict[str, tuple[str, int]]:
    expected = {}
    for entry in git(repo, 'ls-tree', '-rz', '--full-tree', commit).split(b'\0'):
        if not entry:
            continue
        meta, raw_path = entry.split(b'\t', 1)
        mode, kind, oid = meta.decode('ascii').split()
        path = safe_rel(raw_path.decode('utf-8'))
        if kind != 'blob' or mode not in ('100644', '100755'):
            raise ValueError(f'unsupported upstream Git tree entry: {path} ({mode}, {kind})')
        expected[path] = (oid, int(mode, 8))
    return expected


def write_tree(repo: Path, commit: str, archive: Path) -> int:
    expected = tree_blobs(repo, commit)
    # Git archive may honor export-ignore/export-subst attributes. Export raw
    # blob bytes instead, retaining every tracked file and deterministic ZIP metadata.
    with zipfile.ZipFile(archive, "x") as z:
        for path, (oid, mode) in sorted(expected.items()):
            data = git(repo, "cat-file", "blob", oid)
            info = zipfile.ZipInfo(path)
            info.create_system = 3
            info.external_attr = mode << 16
            # Stored entries give an identical archive hash across zlib versions.
            z.writestr(info, data, compress_type=zipfile.ZIP_STORED)
    files = archive_files(archive)
    if set(files) != set(expected):
        raise ValueError('archive and actual Git tree membership differ')
    for path, data in files.items():
        oid = hashlib.sha1(f'blob {len(data)}\0'.encode('ascii') + data).hexdigest()
        if oid != expected[path][0]:
            raise ValueError(f'archive bytes differ from Git blob: {path}')
    return len(files)


def capture(root: Path, out: Path, repository: str | None = None, revision: str = "HEAD") -> dict:
    root = root.resolve()
    out = out.resolve()
    manifest = json.loads((root / 'Upstream/manifest.json').read_text())
    reviewed = manifest['latestReviewed']
    repository = repository or manifest['repository']
    if revision != "HEAD" and not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("revision must be HEAD or an exact full upstream commit")
    # Only a fresh evidence directory is accepted; no pre-existing output can be overwritten.
    out.mkdir(parents=True, exist_ok=False)
    record = {'schemaVersion': 1, 'repository': repository, 'reviewedCommit': reviewed['commit'],
              'derplayCommit': git(root, 'rev-parse', 'HEAD').decode().strip(), 'requestedRevision': revision, 'status': 'blocked', 'upgradeAccepted': False}
    try:
        with tempfile.TemporaryDirectory(prefix='derplay-upstream-') as temp:
            repo = Path(temp)
            git(repo, 'init', '--quiet')
            # Fetch remote HEAD itself; use FETCH_HEAD (not an earlier ls-remote result).
            git(repo, '-c', 'protocol.file.allow=always', 'fetch', '--no-tags', '--depth=1', '--', repository, revision)
            commit = git(repo, 'rev-parse', 'FETCH_HEAD^{commit}').decode().strip()
            if revision != 'HEAD' and commit != revision:
                raise ValueError('fetched revision does not match requested exact commit')
            if not re.fullmatch(r'[0-9a-f]{40}', commit):
                raise ValueError('unsupported upstream commit identity')
            record['candidateCommit'] = commit
            record['candidateTree'] = git(repo, 'rev-parse', f'{commit}^{{tree}}').decode().strip()
            archive = out / f'CarWithin-candidate-{commit}.zip'
            try:
                record['fileCount'] = write_tree(repo, commit, archive)
            except Exception:
                archive.unlink(missing_ok=True)
                raise
            record['archiveSHA256'] = digest(archive.read_bytes())
            if commit == reviewed['commit']:
                pinned = root / reviewed['archive']
                if digest(pinned.read_bytes()) != reviewed['sha256'] or archive_files(pinned) != archive_files(archive):
                    raise ValueError('remote reviewed commit contradicts local pinned source')
                archive.unlink()
                record['status'] = 'already-reviewed'
            else:
                # Review decisions bind the exact canonical archive hash, not a
                # newly repacked ZIP of identical Git blobs. Verify the supplied
                # candidate against the fetched tree before reusing that archive.
                known = [item for item in manifest.get('reviewCandidates', []) if item['commit'] == commit]
                if len(known) > 1:
                    raise ValueError('duplicate canonical candidate commit')
                if known:
                    pinned = root / known[0]['archive']
                    if digest(pinned.read_bytes()) != known[0]['sha256'] or archive_files(pinned) != archive_files(archive):
                        archive.unlink()
                        raise ValueError('remote candidate contradicts local canonical snapshot')
                    record['fetchedArchiveSHA256'] = record['archiveSHA256']
                    record['archiveSHA256'] = known[0]['sha256']
                    record['canonicalArchive'] = known[0]['archive']
                    archive.unlink()  # already preserved in the repository
                    review_archive = pinned
                else:
                    record['archive'] = archive.name
                    review_archive = archive
                subprocess.run([sys.executable, str(root / 'Tools/upstream_provenance.py'),
                                '--active-root', str(root), '--candidate-zip', str(review_archive),
                                '--candidate-commit', commit, '--json', str(out / 'candidate-provenance.json'),
                                '--report', str(out / 'candidate-provenance.md')], check=True, timeout=300)
                audit = json.loads((out / 'candidate-provenance.json').read_text())
                record['candidateChanges'] = audit['summary']['candidateChanges']
                record['pendingDecisions'] = audit['summary']['pendingDecisions']
                record['status'] = 'candidate-captured-review-required'
    except Exception as exc:
        record['error'] = str(exc)
        if isinstance(exc, subprocess.CalledProcessError) and exc.stderr:
            record['diagnostic'] = exc.stderr.decode('utf-8', errors='replace') if isinstance(exc.stderr, bytes) else exc.stderr
        raise
    finally:
        (out / 'capture.json').write_text(json.dumps(record, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('out', type=Path)
    parser.add_argument('--revision', default='HEAD', help='Full upstream commit or HEAD; does not update reviewed pin')
    args = parser.parse_args()
    print(json.dumps(capture(ROOT, args.out, revision=args.revision), ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
