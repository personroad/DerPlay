#!/usr/bin/env python3
"""Deterministic API fixtures and executable gate evidence checks (no remote requests)."""
import importlib.util, json, datetime as dt, tempfile
from pathlib import Path
from unittest.mock import patch
from verify_ci256_results import MANIFEST, verify
R=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deploy',R/'Tools/Windows/derplay_deploy.py');d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
now=dt.datetime(2026,12,30,1,30,tzinfo=dt.timezone.utc)
T=lambda minute:(now-dt.timedelta(minutes=minute)).isoformat()
info={'run_attempt':1,'created_at':T(28),'run_started_at':T(28),'status':'queued'}
pre={'id':1,'name':'01 · Ubuntu 平台无关预检','status':'completed','conclusion':'success','completed_at':T(20),'steps':[{'name':'Set up job','status':'completed','conclusion':'success','started_at':T(27),'completed_at':T(26)}]}
mac={'id':2,'name':'02 · 统一 macOS 编译与回归','status':'queued','started_at':T(20),'runner_name':None,'labels':['macos-26'],'steps':[]}
report=d.queue_report(info,{'jobs':[pre,mac],'total_count':2},now=now)
assert report['mac_jobs']==1 and report['mac_queue_job_seconds_estimate']==1200 and report['mac_execution_job_seconds']==0
assert report['jobs'][1]['long_wait'] and report['jobs'][1]['reason_code']=='queued'
# Global status alone cannot classify the individual job.
assert d.queue_report(info,{'jobs':[pre,mac]},platform={'status':{'indicator':'major'}},now=now)['jobs'][1]['reason_code']=='queued'
for message,expected in [('Due to capacity constraints','capacity'),('Waiting for concurrency group','concurrency'),('Spending limit reached','billing'),('The job was not acquired by Runner','allocation')]:
    assert d.queue_report(info,{'jobs':[pre,mac]},messages={'2':message},now=now)['jobs'][1]['reason_code']==expected
running=dict(mac,status='in_progress',runner_name='GitHub Actions 1',steps=[{'name':'Set up job','status':'completed','conclusion':'success','started_at':T(10),'completed_at':T(9)},{'name':'Xcode','status':'in_progress','started_at':T(5)}])
r=d.queue_report(info,{'jobs':[pre,running]},now=now);assert r['mac_queue_job_seconds_estimate']==600 and r['mac_execution_job_seconds']==600 and r['jobs'][1]['steps'][1]['elapsed_s']==300
old=dict(mac,name='old build',status='completed',conclusion='success',completed_at=T(1),steps=running['steps']);r=d.queue_report(info,{'jobs':[old]},now=now);assert r['mac_queue_job_seconds_estimate'] is None
assert d.queue_report(info,{},now=now)['jobs_complete'] is False
# Build276 actual failure shape: completed gate failure plus generic arm64
# capacity annotation. Preserve both evidence classes, prioritizing the failure.
warning='Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.'
failed_step={'name':'CarPlay原生协议恢复及首页圆角隔离检查','status':'completed','conclusion':'failure','started_at':T(2),'completed_at':T(1)}
failed=dict(old,conclusion='failure',steps=[running['steps'][0],failed_step])
for message in (warning,'Process completed with exit code 1.\n'+warning,'spending limit; '+warning,''):
    j=d.queue_report(info,{'jobs':[failed]},messages={'2':message},now=now)['jobs'][0]
    assert j['reason_code']=='failure' and failed_step['name'] in j['reason']
    assert j['platform_message']==(message or None)
for conclusion,code in [('success','success'),('cancelled','cancelled'),('skipped','skipped'),('timed_out','timeout')]:
    job=dict(old,conclusion=conclusion)
    assert d.queue_report(info,{'jobs':[job]},messages={'2':warning},now=now)['jobs'][0]['reason_code']==code
# A job that never ran can still have real allocation or capacity evidence.
never_ran=dict(mac,status='completed',conclusion='failure',completed_at=T(1))
for message,code in [(warning,'capacity'),('failed to acquire a runner','allocation'),('','failure')]:
    assert d.queue_report(info,{'jobs':[never_ran]},messages={'2':message},now=now)['jobs'][0]['reason_code']==code
print('PASS: 11 completed failure/terminal/allocation precedence cases; capacity annotations retained')
with patch.object(d,'run',return_value='{"jobs":[],"total_count":0}') as m:
    d.fetch_jobs('owner/repo','123',2);assert '/attempts/2/jobs?' in m.call_args.args[0][-1]
    d.fetch_jobs('owner/repo','123');assert '/runs/123/jobs?' in m.call_args.args[0][-1]
with patch.object(d.urllib.request,'urlopen',side_effect=OSError('fixture offline')):
    assert 'error' in d.github_status()
class Response:
    def __enter__(self):return self
    def __exit__(self,*args):pass
    def read(self):return b'{"status":{"indicator":"none"},"components":[{"name":"Actions","status":"operational"}],"incidents":[]}'
with patch.object(d.urllib.request,'urlopen',return_value=Response()) as m:
    assert d.github_status()['actions']==[{'name':'Actions','status':'operational'}]
    assert m.call_args.args[0].full_url=='https://www.githubstatus.com/api/v2/summary.json'
with patch.object(d,'run',side_effect=['{"output":{"summary":"Waiting for a runner","annotations_count":1}}','[{"message":"Due to capacity constraints"}]']):
    messages=d.diagnostic_messages('owner/repo',{'jobs':[dict(mac,check_run_url='https://api.github.com/repos/owner/repo/check-runs/2')]})
    assert 'capacity constraints' in messages['2']
with patch.object(d,'run') as m:
    assert not d.diagnostic_messages('owner/repo',{'jobs':[dict(mac,check_run_url='https://example.com/check-runs/2')]});m.assert_not_called()
print('PASS: queue/actual execution split, unknown historical timing, explicit reasons, attempts, official status and safe annotation route')

def evidence(path,gate,code=0):
    path.mkdir(parents=True,exist_ok=True);(path/(gate+'.log.status.json')).write_text(json.dumps({'stage':gate,'event':'end','exit_code':code}))
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    for profile in ('quick','full'):
        for rust in (False,True):
            path=root/(profile+str(rust));path.mkdir()
            for group in ('mac_preflight','build','media','independent')+ (('rust',) if rust else ())+(('rust_full',) if rust and profile=='full' else ()):
                for gate in MANIFEST[group]:evidence(path,gate)
            if profile=='full':
                for i in range(1,5):
                    shard=path/'f04'/str(i);shard.mkdir(parents=True);gates=list(MANIFEST['f04'])[i-1::4]
                    for gate in gates:evidence(shard,gate)
                    (shard/'results.tsv').write_text('gate\texit_code\n'+''.join(f'{g}\t0\n' for g in gates))
            assert not verify(path,profile,rust)['errors']
            # Historical alias logs must never satisfy a current functional gate.
            current=path/'video-media-pipeline.log.status.json'
            original=current.read_text(); current.unlink()
            evidence(path,'build011-media') # historical evidence only
            assert any('video-media-pipeline: missing/invalid evidence' in e for e in verify(path,profile,rust)['errors'])
            current.write_text(original); (path/'build011-media.log.status.json').unlink()
            if profile=='full':
                t=path/'f04/1/results.tsv';original=t.read_text();t.write_text(original+original.splitlines()[1]+'\n');assert verify(path,profile,rust)['errors'];t.write_text(original)
            evidence(path,'version',7);assert verify(path,profile,rust)['errors']
            (path/'version.log.status.json').unlink();assert verify(path,profile,rust)['errors']
    for gate in MANIFEST['portable']:evidence(root,gate)
    assert not verify(root,'quick',False,True)['errors']
print('PASS: quick/full × Rust off/on, all 22+19 gates, failed/missing/duplicate gate evidence rejected')
