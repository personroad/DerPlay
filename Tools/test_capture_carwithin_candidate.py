#!/usr/bin/env python3
"""Offline end-to-end capture from real Git commits, not an upstream release claim."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

from capture_carwithin_candidate import ROOT, capture, git
from upstream_provenance import archive_files, digest


class CaptureTests(unittest.TestCase):
    def test_full_git_candidate_capture_and_audit(self):
        with tempfile.TemporaryDirectory() as tmp:
            temp = Path(tmp)
            remote = temp / 'upstream'; remote.mkdir()
            host = temp / 'derplay'; host.mkdir()
            git(remote, 'init', '-q')
            git(host, 'init', '-q')
            def commit(repo):
                git(repo, 'add', '.')
                git(repo, '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', 'commit', '-qm', 'fixture')
                return git(repo, 'rev-parse', 'HEAD').decode().strip()
            (remote / 'Source.swift').write_bytes(b'func original() {}\n')
            (remote / '.gitattributes').write_text('Source.swift export-ignore\n')
            pin = commit(remote)
            upstream = host / 'Upstream'; upstream.mkdir()
            snapshot = upstream / 'baseline.zip'
            with zipfile.ZipFile(snapshot, 'w') as z:
                z.writestr('Source.swift', (remote / 'Source.swift').read_bytes())
                z.writestr('.gitattributes', (remote / '.gitattributes').read_bytes())
            pinned = {'commit': pin, 'archive': 'Upstream/baseline.zip', 'sha256': digest(snapshot.read_bytes())}
            (upstream / 'manifest.json').write_text(json.dumps({'repository': str(remote), 'baseline': pinned, 'latestReviewed': pinned}))
            (upstream / 'SourceMap.json').write_text(json.dumps({'schemaVersion': 1, 'routes': {}}))
            (upstream / 'IntegrationLedger.json').write_text(json.dumps({'schemaVersion': 1, 'batches': {}}))
            (host / 'Source.swift').write_bytes((remote / 'Source.swift').read_bytes())
            tools = host / 'Tools'; tools.mkdir()
            (tools / 'upstream_provenance.py').write_bytes((ROOT / 'Tools/upstream_provenance.py').read_bytes())
            host_head = commit(host)
            same = capture(host, temp / 'same')
            self.assertEqual(same['status'], 'already-reviewed')
            self.assertFalse(list((temp / 'same').glob('*.zip')))
            (remote / 'Source.swift').write_bytes(b'func original() {}\nfunc newMethod() {}\n')
            (remote / 'Added.swift').write_bytes(b'struct Added {}\n')
            candidate = commit(remote)
            out = temp / 'new'
            record = capture(host, out)
            self.assertEqual(record['status'], 'candidate-captured-review-required')
            self.assertEqual(record['candidateCommit'], candidate)
            self.assertEqual(record['derplayCommit'], host_head)
            archive = out / record['archive']
            self.assertEqual(archive_files(archive)['Source.swift'], (remote / 'Source.swift').read_bytes())
            self.assertEqual(set(archive_files(archive)), {'.gitattributes', 'Source.swift', 'Added.swift'})
            self.assertEqual(record['archiveSHA256'], digest(archive.read_bytes()))
            audit = json.loads((out / 'candidate-provenance.json').read_text())
            self.assertEqual(audit['summary']['pendingDecisions'], 2)
            repeat = capture(host, temp / 'repeat', revision=candidate)
            self.assertEqual(repeat['archiveSHA256'], record['archiveSHA256'])
            self.assertEqual(git(host, 'status', '--porcelain'), b'')
            # A user-supplied GitHub archive may have different ZIP metadata.
            # Fetch the real commit, then use its canonical hash for the ledger.
            canonical = upstream / 'candidate.zip'
            with zipfile.ZipFile(canonical, 'w', compression=zipfile.ZIP_DEFLATED) as z:
                for path, data in archive_files(archive).items():
                    z.writestr('CarWithin-main/' + path, data)
            manifest_path = upstream / 'manifest.json'
            manifest = json.loads(manifest_path.read_text())
            manifest['reviewCandidates'] = [{'commit': candidate, 'archive': 'Upstream/candidate.zip', 'sha256': digest(canonical.read_bytes())}]
            manifest_path.write_text(json.dumps(manifest))
            commit(host)
            matched = capture(host, temp / 'canonical', revision=candidate)
            self.assertEqual(matched['archiveSHA256'], digest(canonical.read_bytes()))
            self.assertEqual(matched['canonicalArchive'], 'Upstream/candidate.zip')
            self.assertFalse(list((temp / 'canonical').glob('*.zip')))
            self.assertEqual(json.loads((temp / 'canonical/candidate-provenance.json').read_text())['candidateSHA256'], digest(canonical.read_bytes()))
            # Network/read failure is explicit and cannot become an upgrade success.
            failed = temp / 'failed'
            with self.assertRaises(subprocess.CalledProcessError):
                capture(host, failed, str(temp / 'missing'))
            self.assertEqual(json.loads((failed / 'capture.json').read_text())['status'], 'blocked')
            self.assertFalse(list(failed.glob('*.zip')))


if __name__ == '__main__':
    unittest.main()
