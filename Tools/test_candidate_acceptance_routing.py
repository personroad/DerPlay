#!/usr/bin/env python3
"""Check actual dispatch predicates and stale evidence rejection without Xcode."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
workflow = (root / '.github/workflows/ios-build.yml').read_text()

def condition(job, branch):
    block = re.search(rf'^  {re.escape(job)}:\n(.*?)(?=^  [\w-]+:\n|\Z)', workflow, re.M | re.S)[1]
    expression = re.search(r'^    if: (.+)$', block, re.M)[1].strip()
    expression = expression.removeprefix('${{').removesuffix('}}').strip()
    # Evaluate only the supported boolean branch-prefix grammar, fail closed on changes.
    def term(value):
        match = re.fullmatch(r"(!?)startsWith\(github\.ref_name, '([^']+)'\)", value.strip())
        assert match, value
        return branch.startswith(match[2]) != bool(match[1])
    return any(all(term(value) for value in clause.split('&&')) for clause in expression.split('||'))

for branch, candidate in [('develop', False), ('main', False), ('candidate/independent-link-build135', True), ('takeover/build135-maintenance', True)]:
    assert condition('native-link-candidate', branch) == candidate, branch
    for job in ('baseline', 'architecture', 'upstream-candidate'):
        assert condition(job, branch) == (not candidate), (branch, job)
assert 'mode: [bundled, absent, standalone, prebuilt]' in workflow
core_gate = workflow.split('      - name: Core lifecycle and media regression suite\n', 1)[1].split('      - name:', 1)[0]
assert "!cancelled() && matrix.mode == 'standalone'" in core_gate
assert 'swift test --package-path Modules/DerPlayCore -c release' in core_gate
assert 'set -o pipefail' in core_gate and 'core-tests.log' in core_gate
print('PASS: stable and candidate/takeover dispatch are mutually exclusive; four candidate modes retained')

script = root / 'Tools/build_native_link_candidate.sh'
with tempfile.TemporaryDirectory(prefix='DerPlay evidence ') as tmp:
    out = Path(tmp)
    for name in ('BLOCKED.txt', 'provider-build.log', '.interrupted'):
        marker = out / name
        marker.write_text('previous run\n')
        result = subprocess.run(['bash', str(script), 'prebuilt', str(out)], capture_output=True, text=True)
        assert result.returncode == 2, (name, result.returncode, result.stderr)
        assert 'fresh evidence directory' in result.stderr
        assert list(out.iterdir()) == [marker] and marker.read_text() == 'previous run\n'
        marker.unlink()
    # No fake Xcode: only exercise fresh blocked path if Apple tools really absent.
    if not shutil.which('xcodebuild') or not shutil.which('xcrun'):
        result = subprocess.run(['bash', str(script), 'prebuilt', str(out)], capture_output=True, text=True)
        assert result.returncode == 127 and (out / 'BLOCKED.txt').is_file()
        before = {p.name: p.read_bytes() for p in out.iterdir()}
        result = subprocess.run(['bash', str(script), 'prebuilt', str(out)], capture_output=True, text=True)
        assert result.returncode == 2 and before == {p.name: p.read_bytes() for p in out.iterdir()}
print('PASS: incomplete/blocked/hidden evidence rejects reuse before Apple tools; original files unchanged')
