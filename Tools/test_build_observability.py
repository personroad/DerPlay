#!/usr/bin/env python3
"""Verify the current Build025 workflow's observable, artifact-backed build stages."""
import json
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
workflow = (root / '.github/workflows/ios-build.yml').read_text()
runner = (root / 'Tools/ci_run.py').read_text()
carlink = (root / 'Tools/build_carlink_direct.sh').read_text()

for job in ('preflight:', 'carlink:', 'build:', 'media-validation:', 'validation:', 'full:', 'summary:'):
    assert job in workflow, job
for value in (
    'macos-26', 'macos-26-intel', 'profile', 'carlink_native', 'xcode_cache',
    'xcodebuild -project DerPlay.xcodeproj -scheme DerPlay -configuration Release -sdk iphoneos',
    'CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', '-showBuildTimingSummary',
    'name: DerPlay-xcode-compile-logs-attempt-', 'name: DerPlay-build-logs-attempt-',
    'DerPlay-unsigned-ipa', 'DERPLAY_F04_SHARD', 'generic-easyconn-canvas-preflight',
    'carlife-discovery-diagnostics', 'derplay-ffmpeg-static-v1-',
    'Tools/prepare_ci_ffmpeg.py', 'Tools/test_build011_media.py', 'Tools/test_recovery20_carlife_video.py',
):
    assert value in workflow, value
assert 'if: ${{ inputs.carlink_native }}' in workflow
assert 'cargo build --locked --release --manifest-path' in carlink
assert '--target aarch64-apple-ios' in carlink
assert 'git clone' not in carlink and 'git fetch' not in carlink
for value in ('--timeout', '--heartbeat', 'status.json', 'processes.jsonl', 'TIMEOUT', 'exit=' ):
    assert value in runner, value

with tempfile.TemporaryDirectory(prefix='derplay-ci-observability-') as temp:
    log = pathlib.Path(temp) / 'fixture.log'
    result = subprocess.run([
        sys.executable, str(root / 'Tools/ci_run.py'), '--name', 'fixture', '--timeout', '8',
        '--heartbeat', '0.1', '--log', str(log), '--', sys.executable, '-c',
        'print("fixture-output"); raise SystemExit(7)'
    ], capture_output=True, text=True, timeout=15)
    assert result.returncode == 7, (result.returncode, result.stdout, result.stderr)
    content = log.read_text()
    assert '[开始/START]' in content and 'fixture-output' in content and 'exit=7' in content
    assert log.with_suffix('.log.status.json').is_file()
    assert log.with_suffix('.log.processes.jsonl').is_file()
print('PASS: current workflow stage graph, Release iPhoneOS command, optional locked CarLink Rust build, CI artifact logs and real nonzero-status observability')
