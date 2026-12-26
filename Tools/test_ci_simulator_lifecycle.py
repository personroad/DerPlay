#!/usr/bin/env python3
"""Actual simulator shell and timeout helper, with disposable simctl fixtures only."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[1]
helper = root / 'Tools/run_timed_command.py'
launcher = root / 'Tools/launch_engine_absent_host.sh'
with tempfile.TemporaryDirectory() as d:
    t = Path(d)
    def timed(seconds, code, *args):
        return subprocess.run([sys.executable, str(helper), str(seconds), 'fixture', sys.executable, '-c', code, *args], capture_output=True, text=True, timeout=10)
    ok = timed(5, 'print("value")')
    assert ok.returncode == 0 and ok.stdout == 'value\n' and 'FINISHED exit=0' in ok.stderr
    bad = timed(5, 'raise SystemExit(7)')
    assert bad.returncode == 7 and 'FINISHED exit=7' in bad.stderr
    late = t/'late'
    slow = subprocess.run([sys.executable, str(helper), '1', 'fixture', 'bash', '-c', '(sleep 2; touch "$1") & wait', '--', str(late)], capture_output=True, text=True, timeout=15)
    assert slow.returncode == 124 and 'TIMEOUT' in slow.stderr
    time.sleep(1.3)
    assert not late.exists(), 'timed-out child survived'
    print('PASS: command output isolation, real nonzero status, timeout and descendant retirement', flush=True)
    bin_dir = t/'bin'; bin_dir.mkdir()
    xcrun = bin_dir/'xcrun'
    xcrun.write_text('''#!/bin/bash
set -eu
[[ "$1" == simctl ]]; shift
op="$1"; shift
printf '%s\\n' "$op" >> "$FIXTURE/calls"
uid=11111111-2222-3333-4444-555555555555
case "$op" in
list) echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17","isAvailable":true}]}}'; exit 0;;
create) if [[ "$CASE" == invalid-create ]]; then echo invalid; exit 7; fi; echo "$uid"; exit 0;;
esac
[[ "$1" == "$uid" ]]
if [[ "$op" == bootstatus && "$CASE" == retry && ! -f "$FIXTURE/retried" ]]; then touch "$FIXTURE/retried"; exit 124; fi
if [[ "$op" == "$CASE" || ( "$CASE" == delete-failed && "$op" == delete ) ]]; then exit 9; fi
if [[ "$op" == get_app_container ]]; then echo "$FIXTURE/container"; fi
exit 0
'''); xcrun.chmod(0o755)
    app=t/'Mock App.app';app.mkdir();(app/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'com.derplay.app'}))
    cache=t/'container'/'Library'/'Caches';cache.mkdir(parents=True)
    marker=cache/'DerPlayEngineAbsentReady.txt';marker.write_text('source=absent\nscene=visible\nprojection=unavailable\nautostart=disabled\n')
    for case in ('success','retry','install','launch','get_app_container','delete-failed','invalid-create'):
        (t/'calls').write_text('')
        result=subprocess.run(['bash',str(launcher),'--built-app',str(app)],env=dict(os.environ,PATH=str(bin_dir)+os.pathsep+os.environ['PATH'],FIXTURE=str(t),CASE=case),capture_output=True,text=True,timeout=60)
        ops=(t/'calls').read_text().splitlines()
        if case in ('success','retry'):
            assert result.returncode==0,(case,result.stderr)
            assert 'PASS: actual engine-excluded' in result.stdout and 'scene-handshake: FINISHED' in result.stderr
            assert ops.count('create')==(2 if case=='retry' else 1)
            assert ops.count('delete')==ops.count('create')
        else:
            assert result.returncode!=0,(case,result.stdout,result.stderr)
            if case=='invalid-create':assert ops==['list','create'],ops
            else:assert ops[-2:]==['shutdown','delete'],ops
        assert 'START timeout=' in result.stderr and 'FINISHED exit=' in result.stderr
        print(f'PASS: {case}: {ops}; exit={result.returncode}',flush=True)
print('PASS: disposable simulator lifecycle fixtures only; no real Apple simulator used')
