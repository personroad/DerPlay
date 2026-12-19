#!/usr/bin/env python3
"""Check actual dispatch predicates and stale evidence rejection without Xcode."""
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
workflow = (root / '.github/workflows/ios-build.yml').read_text()

def condition(job, branch, profile="full"):
    block = re.search(rf'^  {re.escape(job)}:\n(.*?)(?=^  [\w-]+:\n|\Z)', workflow, re.M | re.S)[1]
    expression = re.search(r'^    if: (.+)$', block, re.M)[1].strip()
    expression = expression.removeprefix('${{').removesuffix('}}').strip()
    for suffix, expected in ((" && inputs.profile != 'quick'", profile != 'quick'), (" && inputs.profile == 'quick'", profile == 'quick')):
        if expression.endswith(suffix):
            branch_expression = expression[:-len(suffix)]
            assert branch_expression.startswith('(') and branch_expression.endswith(')'), expression
            expression = branch_expression[1:-1]
            if not expected:
                return False
            break
    # Evaluate only the supported boolean branch-prefix grammar, fail closed on changes.
    def term(value):
        match = re.fullmatch(r"(!?)startsWith\(github\.ref_name, '([^']+)'\)", value.strip())
        assert match, value
        return branch.startswith(match[2]) != bool(match[1])
    return any(all(term(value) for value in clause.split('&&')) for clause in expression.split('||'))

for branch, candidate in [('develop', False), ('main', False), ('candidate/independent-link-build135', True), ('takeover/build135-maintenance', True)]:
    assert condition('native-link-candidate', branch) == candidate, branch
    assert condition('native-provider-revision-cycle', branch) == candidate, branch
    assert condition('candidate-source-review', branch) == candidate, branch
    assert condition('candidate-product-protection', branch) == candidate, branch
    assert condition('candidate-ipa-delivery', branch) == candidate, branch
    assert condition('candidate-quick-delivery', branch, 'quick') == candidate
    assert condition('candidate-quick-regressions', branch, 'quick') == candidate
    assert not condition('candidate-quick-regressions', branch)
    assert not condition('candidate-quick-delivery', branch)
    assert condition('candidate-source-review', branch, 'quick') == candidate
    for job in ('native-link-candidate', 'native-provider-revision-cycle', 'candidate-product-protection', 'candidate-ipa-delivery'):
        assert not condition(job, branch, 'quick'), (branch, job)
    for job in ('baseline', 'architecture', 'upstream-candidate'):
        assert condition(job, branch) == (not candidate), (branch, job)
assert 'mode: [bundled, absent, standalone, prebuilt]' in workflow
resource_gate = workflow.split('      - name: Output resource retirement regression\n', 1)[1].split('      - name:', 1)[0]
assert "!cancelled() && matrix.mode == 'standalone'" in resource_gate
assert 'python3 Tools/test_output_resource_retirement.py' in resource_gate
core_gate = workflow.split('      - name: Core lifecycle and media regression suite\n', 1)[1].split('      - name:', 1)[0]
assert "!cancelled() && matrix.mode == 'standalone'" in core_gate
assert 'swift test --package-path Modules/DerPlayCore -c release' in core_gate
assert 'set -o pipefail' in core_gate and 'core-tests.log' in core_gate
review = workflow.split('  candidate-source-review:\n', 1)[1].split('  native-link-candidate:\n', 1)[0]
assert 'runs-on: ubuntu-latest' in review and 'needs:' not in review
for command in ('verify_upstream_snapshots.py', 'carwithin_source_unit.py --verify-lock',
                'test_upstream_provenance.py', 'test_native_provider_artifact.py', 'verify_derplay_core_boundary.py', 'verify_architecture_ownership.py'):
    assert command in review, command
assert review.count('--require-reviewed') == 2 and '--require-resolved-declarations' in review
assert '--candidate-commit 2b17cab402d4fd8b9a16480211a870d42e471d7f' in review
assert 'if: always()' in review and 'path: build/candidate-source-review/' in review
assert review.count("!cancelled() && steps.checkout.outcome == 'success'") == 6
print('PASS: candidate source review is independent of Apple builds and preserves strict path/declaration gates')
print('PASS: stable and candidate/takeover dispatch are mutually exclusive; four candidate modes retained')
quick_f04 = workflow.split('      - name: Run independent F04 audio regressions\n', 1)[1].split('      - name:', 1)[0]
assert '!cancelled()' in quick_f04
assert 'bash Tools/test_f04_regressions.sh build/quick-tests/f04' in quick_f04
assert 'continue-on-error' not in quick_f04
aggregate = (root / 'Tools/test_f04_regressions.sh').read_text()
for cmd in ('verify_projection_audio_policy.py', 'test_audio_session_dispatch.py',
            'test_pip_audio_lease.py', 'test_browser_pcm_precision.py',
            'test_browser_run_retirement.py', 'test_browser_audio_receive.py',
            'test_handlebar_volume_context.py', 'test_audio_capability_admission.py', 'test_audio_policy_privacy.py',
            'test_media_setup_preflight.py', 'test_browser_native_pcm_path.py', 'test_derplay_dock.sh',
            '--apple-cross-module', 'test_audio.sh', 'test_kove450rr_source.sh'):
    assert cmd in aggregate, cmd
assert 'results.tsv' in aggregate and 'exit failed?1:0' in aggregate
full_upload = workflow.split('      - name: Preserve native link and launch evidence', 1)[1].split('\n  native-provider-revision-cycle:', 1)[0]
assert 'if: always()' in full_upload
for path in ('*.log', '*.txt', 'results.tsv'):
    assert 'build/candidate-${{ matrix.mode }}/f04/' + path in full_upload

f04_runner = root / 'Tools/test_f04_regressions.sh'
with tempfile.TemporaryDirectory(prefix='DerPlay F04 ') as tmp:
    out = Path(tmp)
    commit, tree = subprocess.check_output(
        ['git', 'rev-parse', 'HEAD', 'HEAD^{tree}'], cwd=root, text=True
    ).splitlines()
    result = subprocess.run(
        ['bash', str(f04_runner), str(out / 'mismatch')],
        capture_output=True, text=True, env=dict(os.environ, GITHUB_SHA='0' * len(commit)),
    )
    assert result.returncode == 2 and 'F04 checkout mismatch' in result.stderr, result
    assert not list((out / 'mismatch').iterdir())

    # Fixture only: don't compile Swift or invoke Apple SDK commands in this runner test.
    # The real aggregate has to preserve every gate's status and fail for an early error.
    fixture = out / 'fixture'
    commands = fixture / 'bin'
    commands.mkdir(parents=True)
    for name in ('bash', 'python3'):
        command = commands / name
        command.write_text('#!/bin/sh\nprintf "fixture ran %s\\n" "$*"\n'
                           'case "$1" in *test_audio_session_dispatch.py) exit 9 ;; esac\n')
        command.chmod(0o755)
    result = subprocess.run(
        [shutil.which('bash'), str(f04_runner), str(fixture / 'evidence'), '--apple'],
        capture_output=True, text=True,
        env=dict(os.environ, GITHUB_SHA=commit, PATH=str(commands) + os.pathsep + os.environ['PATH']),
    )
    evidence = fixture / 'evidence'
    assert result.returncode == 1, result
    assert (evidence / 'commit.txt').read_text() == commit + '\n'
    assert f'profile=apple\ntree={tree}\n' in (evidence / 'environment.txt').read_text()
    rows = dict(line.split('\t') for line in (evidence / 'results.tsv').read_text().splitlines()[1:])
    assert rows['session-dispatch'] == rows['apple-audio-boundary'] == '9', rows
    assert rows['negotiated-info'] == rows['apple-media-setup'] == '0', rows
    assert all((evidence / (name + '.log')).read_text().startswith('fixture ran ') for name in rows)
print('PASS: quick and full F04 routing, checkout mismatch rejection, complete failure evidence and full artifact retention')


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

# Native Ninebot gates must still run and preserve logs when the independent
# CarWithin engine or another media gate fails. No continue-on-error bypass.
for name, command, log in (
    ('Output input retirement regression', 'python3 Tools/test_output_input_retirement.py', 'output-input.log'),
    ('Browser media retirement and PCM wire regression', 'python3 Tools/test_browser_run_retirement.py', 'browser-media.log'),
    ('F04 audio regression and Apple boundary compile', 'bash Tools/test_f04_regressions.sh build/candidate-standalone/f04 --apple', 'f04.log'),
    ('Autonomous host media route integration', 'python3 Tools/test_autonomous_runtime_integration.py', 'host-media.log'),
    ('Automotive PXC state regression', 'swift test --package-path Modules/DerPlayAutomotiveEasyConn -c release', 'pxc-state.log'),
    ('Native PXC pull and heartbeat regression', 'python3 Tools/test_pxc_pull_compatibility.py', 'pxc-pull.log'),
    ('Automotive Ford TCP regression', 'python3 Tools/test_derplay_automotive_tcp.py', 'automotive-tcp.log'),
    ('GATT transport write queue regression', 'python3 Tools/test_gatt_write_queue.py', 'gatt-write-queue.log'),
    ('Ninebot independent wire regression', 'swift test --package-path Modules/DerPlayNinebotProtocol -c release', 'ninebot-wire.log'),
    ('Ninebot H264 and actual loopback media regression', 'bash Tools/test_ninebot43.sh', 'ninebot-h264.log'),
    ('Ninebot native JPEG canvas regression', 'bash Tools/test_ninebot_canvas.sh', 'ninebot-jpeg.log'),
):
    step = workflow.split(f'      - name: {name}\n', 1)[1].split('      - name:', 1)[0]
    assert "!cancelled() && matrix.mode == 'standalone'" in step
    assert command in step and 'set -o pipefail' in step and log in step
    assert 'continue-on-error' not in step

# Exercise actual collector/standalone fresh-directory guards without Xcode.
collector = root / 'Tools/collect_apple_acceptance.sh'
standalone = root / 'Tools/build_carwithin_source_unit.sh'
with tempfile.TemporaryDirectory(prefix='DerPlay collector ') as tmp:
    out = Path(tmp)
    for name in ('partial.log', '.interrupted'):
        marker = out / name
        marker.write_text('previous evidence')
        # The collector's branch must be explicit in detached CI checkouts.
        env = dict(os.environ, GITHUB_REF_NAME='candidate/test', GITHUB_SHA=subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip())
        result = subprocess.run(['bash', str(collector), str(out)], cwd=root, env=env, capture_output=True, text=True)
        assert result.returncode == 2 and 'fresh evidence directory' in result.stderr, result.stderr
        result = subprocess.run(['bash', str(standalone)], cwd=root, env=dict(env, DERPLAY_NATIVE_UNIT_EVIDENCE_DIR=str(out)), capture_output=True, text=True)
        assert result.returncode == 2 and 'fresh evidence directory' in result.stderr, result.stderr
        assert list(out.iterdir()) == [marker] and marker.read_text() == 'previous evidence'
        marker.unlink()
    if not shutil.which('xcodebuild') and not shutil.which('xcrun'):
        branch = subprocess.run(['git', 'symbolic-ref', '--quiet', '--short', 'HEAD'], cwd=root, capture_output=True, text=True).stdout.strip()
        if not branch or branch.startswith(('candidate/', 'takeover/')):
            result = subprocess.run(['bash', str(collector), str(out), '--architecture-only'], cwd=root, env=env, capture_output=True, text=True)
            assert result.returncode == 127, (result.returncode, result.stderr)
            rows = dict(line.split('\t') for line in (out / 'results.tsv').read_text().splitlines()[1:])
            assert set(rows) == {'environment', 'source_checks', 'candidate_bundled', 'candidate_absent', 'candidate_standalone', 'candidate_prebuilt', 'candidate_binary_revision'}, rows
            assert rows['candidate_binary_revision'] == '127'
            assert (out / 'candidate-binary-revision' / 'source-identities.json').is_file()
            assert (out / 'candidate-binary-revision' / 'BLOCKED.txt').is_file()
            for mode in ('bundled', 'absent', 'standalone', 'prebuilt'):
                evidence = out / f'candidate-{mode}'
                assert rows['candidate_' + mode] == '127'
                assert (evidence / 'BLOCKED.txt').is_file()
                assert (evidence / 'commit.txt').read_text() == (out / 'commit.txt').read_text()
            assert (out / 'worktree-after.txt').is_file()
            before = {p.relative_to(out):p.read_bytes() for p in out.rglob('*') if p.is_file()}
            result = subprocess.run(['bash', str(collector), str(out)], cwd=root, env=env, capture_output=True, text=True)
            assert result.returncode == 2 and before == {p.relative_to(out):p.read_bytes() for p in out.rglob('*') if p.is_file()}
        for name in ('test_ninebot43.sh', 'test_ninebot_canvas.sh'):
            result = subprocess.run(['bash', str(root / 'Tools' / name)], capture_output=True, text=True)
            assert result.returncode == 127 and 'macOS SDK required' in result.stderr
print('PASS: collector/standalone evidence isolation, candidate gate routing, independent Ninebot media gates')

# New export/consumption modes have no implicit same-checkout fallback.
with tempfile.TemporaryDirectory(prefix='DerPlay external ') as tmp:
    out = Path(tmp)
    missing = subprocess.run(['bash', str(script), 'external-prebuilt', str(out / 'missing')], capture_output=True, text=True)
    assert missing.returncode == 2 and not (out / 'missing').exists()
    if not shutil.which('xcodebuild') or not shutil.which('xcrun'):
        for mode in ('provider-only', 'external-prebuilt'):
            dest = out / mode
            args = ['bash', str(script), mode, str(dest)]
            if mode == 'external-prebuilt':
                args.append(str(out))
            blocked = subprocess.run(args, capture_output=True, text=True)
            assert blocked.returncode == 127 and (dest / 'BLOCKED.txt').is_file()
            assert not (dest / 'prebuilt-frameworks').exists() and not (dest / 'provider-artifact.json').exists()
print('PASS: explicit external provider admission and missing Apple tool evidence')

revision_job = workflow.split('  native-provider-revision-cycle:\n', 1)[1].split('  candidate-product-protection:\n', 1)[0]
assert 'fetch-depth: 0' in revision_job and 'needs:' not in revision_job
assert 'python3 Tools/test_carwithin_binary_cycle.py' in revision_job
assert 'python3 Tools/test_carwithin_binary_revision_cycle.py' in revision_job
assert 'if: always()' in revision_job and 'continue-on-error' not in revision_job
print('PASS: true native binary revision cycle has independent macOS scheduling and full history')

product_job = workflow.split('  candidate-product-protection:\n', 1)[1].split('  candidate-ipa-delivery:\n', 1)[0]
assert 'needs:' not in product_job and 'if: always()' in product_job
for gate in ('test_derplay_transplants.sh', 'test_derplay_settings_fusion.sh', 'test_coarse_bms_provider.py', 'test_bms.sh', 'test_bms_display.sh'):
    assert gate in product_job and gate in collector.read_text(), gate
assert 'continue-on-error' not in product_job
print('PASS: existing product and BMS gates collected independently of candidate native builds')

delivery = workflow.split('  candidate-ipa-delivery:\n', 1)[1].split('  candidate-quick-delivery:\n', 1)[0]
quick = workflow.split('  candidate-quick-delivery:\n', 1)[1]
assert 'needs: [candidate-source-review, candidate-quick-regressions]' in quick
assert quick.count('build_native_link_candidate.sh bundled') == 1 and quick.count('package_candidate_ipa.sh') == 1
assert 'swift test --package-path' not in quick and 'test_quick_regressions.sh' not in quick
assert 'DERPLAY_VALIDATION_PROFILE: quick' in quick and 'DERPLAY_VALIDATION_PROFILE: full' in delivery
assert 'continue-on-error' not in quick and 'Upload development-only candidate IPA' in quick
assert quick.index('package_candidate_ipa.sh') < quick.index('Upload development-only candidate IPA')
assert 'needs: [candidate-source-review, native-link-candidate, native-provider-revision-cycle, candidate-product-protection]' in delivery
assert 'build_native_link_candidate.sh bundled' in delivery
assert 'package_candidate_ipa.sh' in delivery and 'continue-on-error' not in delivery
assert delivery.index('package_candidate_ipa.sh') < delivery.index('Upload candidate unsigned IPA')
for job in (delivery, quick):
    assert '--require-epoch' in job and job.index('audit_native_abi.py') < job.index('package_candidate_ipa.sh')
    assert 'continue-on-error' not in job

print('PASS: candidate IPA publication depends on every existing acceptance job')

# The Build number is not a reason to bypass or stale the upstream audit.
# Run the strict real-snapshot gates before creating each candidate delivery.
with tempfile.TemporaryDirectory(prefix='DerPlay review ') as tmp:
    for name, args in (('historical', ['--require-reviewed']), ('candidate', ['--candidate-zip', 'Upstream/snapshots/CarWithin-2b17cab.zip', '--candidate-commit', '2b17cab402d4fd8b9a16480211a870d42e471d7f', '--require-reviewed', '--require-resolved-declarations'])):
        subprocess.run(['python3', str(root / 'Tools/upstream_provenance.py'), *args, '--json', str(Path(tmp) / (name + '.json'))], cwd=root, check=True, capture_output=True)
print('PASS: historical and Build28 strict provenance gates (including current version destinations)')

# Structural Windows/runner checks; these do not substitute for PowerShell or Apple execution.
menu = (root / 'Tools/WindowsDelivery/DerPlay-Candidate-OneClick.ps1').read_text(encoding='utf-8-sig')
with (root / 'App/Info.plist').open('rb') as app_plist:
    build = plistlib.load(app_plist)['CFBundleVersion']
assert f'$m.build -ne {int(build)} ' in menu
for job in ('native-link-candidate', 'native-provider-revision-cycle', 'candidate-product-protection', 'candidate-ipa-delivery', 'candidate-quick-delivery'):
    block = re.search(rf'^  {job}:\n(.*?)(?=^  [\w-]+:\n|\Z)', workflow, re.M | re.S)[1]
    assert "runs-on: ${{ inputs.runner || 'macos-26-intel' }}" in block
    assert 'macos-26-intel:x86_64|macos-26:arm64)' in block
assert "default: macos-26-intel" in workflow and "options:\n          - macos-26-intel\n          - macos-26\n" in workflow
assert 'group: ios-build-${{ github.ref }}' in workflow
assert "options: [macos-26-intel, macos-26]" in (root / '.github/workflows/architecture-boundaries.yml').read_text()
for choice, runner, profile in (('1','macos-26-intel',''), ('2','macos-26',''), ('6','macos-26-intel'," 'full'"), ('7','macos-26'," 'full'")):
    assert f"($choice -eq '{choice}') {{ Start-CandidateBuild '{runner}'{profile} }}" in menu
assert "$choice -in @('1','2','3','6','7')" in menu
assert "if ($runner -cnotin @('macos-26-intel','macos-26'))" in menu
assert "-cnotin @('macos-26-intel:x86_64','macos-26:arm64')" in menu
assert '已暂停' not in menu
# Exercise the actual shell architecture gate using a fake uname in a subprocess.
arch_gate = next(line.strip() for line in workflow.splitlines() if 'case "$SELECTED_RUNNER:$(uname -m)"' in line)
for runner, arch, expected in [('macos-26-intel','x86_64',0),('macos-26','arm64',0),('macos-26-intel','arm64',1),('macos-26','x86_64',1),('unknown','arm64',1)]:
    result = subprocess.run(['bash','-c', 'uname() { printf "%s\\n" "$MOCK_ARCH"; }\n' + arch_gate, '--', runner, arch], env={**__import__('os').environ, 'SELECTED_RUNNER':runner, 'MOCK_ARCH':arch}, capture_output=True)
    assert result.returncode == expected, (runner, arch, result.returncode)
assert 'Stop-SupersededCandidateRuns $head $work' in menu and 'gh run cancel $id' in menu
assert 'merge-base --is-ancestor $run.headSha $targetCommit' in menu
assert menu.index('Push-CandidateSafely $work $url $head') < menu.index('Stop-SupersededCandidateRuns $head $work') < menu.index('gh workflow run $flow')
quick_regressions = workflow.split('  candidate-quick-regressions:\n', 1)[1].split('  native-link-candidate:\n', 1)[0]
assert 'runs-on: ubuntu-24.04' in quick_regressions
assert 'Tools/test_quick_regressions.sh' in quick_regressions
assert 'needs:' not in quick_regressions
assert 'swift test --package-path' not in quick
portable_tests = (root / 'Tools/test_quick_regressions.sh').read_text()
for package in ('DerPlayCore', 'DerPlayIntegrationContracts', 'DerPlayAutomotiveEasyConn'):
    assert f'Modules/{package}' in portable_tests
assert '-f "runner=$runner"' in menu and 'while ($true)' in menu
assert "if ($choice -eq '0') { break }" in menu and "finally { [void](Read-Host '按 Enter 返回主菜单') }" in menu
assert 'Join-Path $root $name' in menu and 'Get-OutputPath "DerPlay-Build$($m.build)-编译日志.zip"' in menu
assert '[IO.File]::Copy($tempZip, $zip, $false)' in menu and '[IO.File]::Copy($verifiedIpa, $ipaOut, $false)' in menu
assert 'gh run view --job $jobId' in menu and 'headSha,headBranch,event,status,conclusion,workflowName,jobs' in menu
assert 'DERPLAY_SELECTED_RUNNER' in delivery
packaging = (root / 'Tools/package_candidate_ipa.sh').read_text()
assert 'verify_candidate_ipa_binaries.py' in packaging
assert 'bash -x Tools/package_unsigned_ipa.sh' in packaging
assert 'timeout-minutes: 10' in delivery.split('      - name: Package verified unsigned candidate IPA', 1)[1].split('      - name:', 1)[0]
subprocess.run(['python3', str(root / 'Tools/test_candidate_ipa_packaging.py')], cwd=root, check=True)
print('PASS: runner selection, exact-run identity, menu loop and non-overwriting local output wiring (static only)')
