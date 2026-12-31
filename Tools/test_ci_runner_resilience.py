#!/usr/bin/env python3
"""Actual POSIX subprocess/pipe fault injection plus CI/Windows fixtures (no Apple build)."""
import importlib.util
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
from unittest.mock import patch

R = Path(__file__).resolve().parents[1]
RUN = R/'Tools/ci_run.py'
def upload_transport_fixture(args,cwd,ssh_command=None,timeout=180):
    if args[:3]==['git','config','--get-regexp']: return 1,''
    if 'ls-remote' in args and '--refs' in args: return 0,'a'*40+'\trefs/heads/main'
    raise AssertionError('unexpected upload transport for already-current fixture: '+repr(args))

def deployment_preflight_fixture(args):
    if args==['gh','api','repos/owner/repo']:
        return json.dumps({'id':42,'full_name':'owner/repo','private':True,'permissions':{'push':True},'default_branch':'main'})
    if args==['gh','api','repos/owner/repo/actions/permissions']: return '{"enabled":true}'
    if args[:3]==['git','remote','get-url'] or args[:3]==['git','ls-remote','--get-url']: return 'https://github.com/owner/repo.git'
    return None

with tempfile.TemporaryDirectory() as td:
    t = Path(td)
    def launch(name, code, limit=2, output=subprocess.PIPE):
        return subprocess.Popen([sys.executable, '-u', str(RUN), '--name', name,
                                 '--log', str(t/(name+'.log')), '--timeout', str(limit),
                                 '--heartbeat', '.2', '--', sys.executable, '-u', '-c', code],
                                stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
    p=launch('normal', 'import time;print("SwiftCompile fixture",flush=True);time.sleep(.8)', 10)
    out,_=p.communicate(timeout=15)
    assert p.returncode==0 and out==(t/'normal.log').read_bytes(), (p.returncode,out[-200:])
    metrics=[json.loads(x) for x in (t/'normal.log.processes.jsonl').read_text().splitlines()]
    assert any(x['phase']=='SwiftCompile' and x['processes'] and x['cpu_percent'] is not None and x['rss_kib'] is not None for x in metrics)
    assert json.loads((t/'normal.log.status.json').read_text())['exit_code']==0
    print('PASS: live log, process snapshots, phase, CPU/RSS and atomic status',flush=True)
    # stdout is never consumed while the monitor runs: the relay fills its pipe.
    marker=t/'escaped-marker'
    grand='import time,signal,pathlib;signal.signal(signal.SIGTERM,signal.SIG_IGN);time.sleep(9);pathlib.Path('+repr(str(marker))+').write_text("escaped")'
    code='import subprocess,sys,signal,time,os;signal.signal(signal.SIGTERM,signal.SIG_IGN);subprocess.Popen([sys.executable,"-c",'+repr(grand)+'],start_new_session=True);os.write(1,b"x"*1048576);print("LOCAL_MARKER",flush=True);time.sleep(60)'
    started=time.monotonic(); p=launch('blocked',code,2)
    try:
        assert p.wait(timeout=12)==124
    finally:
        if p.poll() is None: os.killpg(p.pid,signal.SIGKILL);p.wait()
    assert time.monotonic()-started<12
    p.stdout.close()
    raw=(t/'blocked.log').read_bytes()
    conditions={'LOCAL_MARKER':b'LOCAL_MARKER' in raw,'TIMEOUT':b'TIMEOUT' in raw,'exit=124':b'exit=124' in raw,'relay incomplete':b'relay incomplete' in raw,'1MiB':raw.count(b'x')>=1048576}
    assert all(conditions.values()), (conditions,len(raw),raw[-512:])
    assert json.loads((t/'blocked.log.status.json').read_text())['exit_code']==124
    print('PASS: unread stdout pipe, full local 1MiB capture, deadline exit124 and relay cleanup',flush=True)
    p=launch('cancel','import time; print("ready",flush=True);time.sleep(60)',30)
    for _ in range(100):
        if (t/'cancel.log').exists() and b'ready' in (t/'cancel.log').read_bytes():break
        time.sleep(.05)
    p.send_signal(signal.SIGTERM);out,_=p.communicate(timeout=12)
    assert p.returncode==143 and b'CANCEL' in out and b'exit=143' in out
    assert not marker.exists(), 'detached child escaped termination'
    print('PASS: SIGTERM produces exit143 and detached child did not survive',flush=True)
    # Cache selection and exact attempt labels are exercised without invoking gh.
    spec=importlib.util.spec_from_file_location('deploy',R/'Tools/Windows/derplay_deploy.py')
    d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
    (t/'Windows').mkdir();(t/'Workspace/DerPlay').mkdir(parents=True)
    sha='a'*40;(t/'Windows/deployment-manifest.json').write_text(json.dumps({'version':'0.9.9 Build010','sourceCommit':sha}))
    dep=d.Deploy(t,'owner/repo')
    for runner,profile in [*d.MENUS.values(), *((d.SELF_HOSTED[r],p) for r,p in d.MENUS.values())]:
        for rust in (False,True):
            for cache in (False,True):
                state={}
                def fake(args,**kw):
                    preflight=deployment_preflight_fixture(args)
                    if preflight is not None:return preflight
                    if args[:3]==['gh','workflow','run']:
                        state.update(dict(x.split('=',1) for x in args[9::2]));return ''
                    if args[:3]==['gh','run','list']:
                        return json.dumps([{'databaseId':123,'displayTitle':f'DerPlay ({profile}, {runner}) [{state["request_id"]}]','headSha':sha,'status':'queued'}])
                    if args[:2]==['git','ls-remote']:return sha+'\trefs/heads/main'
                    return ''
                with patch.object(dep,'restore',return_value=sha),patch.object(d,'run',side_effect=fake),patch.object(d,'transport_result',side_effect=upload_transport_fixture):dep.dispatch(runner,profile,rust,cache)
                assert state['xcode_cache']==str(cache).lower() and state['carlink_native']==str(rust).lower()
                assert json.loads(dep.state.read_text())['xcode_cache']==cache
    dest=t/'evidence';dest.mkdir();(dest/'run-info.json').write_text('{}')
    base={'databaseId':123,'headSha':sha,'displayTitle':'DerPlay (full, macos-26-intel) [fixture]','status':'completed'}
    for attempt in (1,2):
        archive=dep.archive_logs(dest,dict(base,run_attempt=attempt),'same-stamp')
        assert f'-Attempt{attempt}-' in archive.name
    assert len(list(t.glob('*Attempt*-Logs.zip')))==2
    print('PASS: 32 hosted/self-hosted dispatch combinations and distinct Run Attempt archives',flush=True)
workflow=(R/'.github/workflows/ios-build.yml').read_text()
assert 'COMPILATION_CACHE_ENABLE_CACHING=NO' in workflow and 'if: ${{ inputs.xcode_cache }}' in workflow
assert 'timeout-minutes: 330' in workflow and 'limit=1500' in workflow and 'timeout-minutes: 27' in workflow
assert workflow.index('Checkpoint Xcode compile logs')<workflow.index('验证真实可执行文件及正式IPA打包')
assert 'DerPlay-carlink-static' not in workflow and 'derplay-rust-target-v2-' in workflow and 'CAS_CACHE_HIT' in workflow
print('PASS: cache off/on, independent compile deadline, post-compile checkpoint and same-runner Rust target cache',flush=True)
subprocess.run([sys.executable, '-u', str(R/'Tools/test_ci_ffmpeg_preparation.py')], check=True, timeout=30)
