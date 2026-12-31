#!/usr/bin/env python3
"""Portable Build006 CI/deploy regression. Real subprocess groups, fake gh transport; no real macOS/GitHub/Windows."""
import importlib.util, io, json, os, pathlib, plistlib, re, subprocess, sys, tempfile, time, zipfile
from unittest.mock import patch
R=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deploy',R/'Tools/Windows/derplay_deploy.py'); d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
with tempfile.TemporaryDirectory() as tmp:
    t=pathlib.Path(tmp)
    def stage(name,code,timeout=10):
        return subprocess.run([sys.executable,str(R/'Tools/ci_run.py'),'--name',name,'--log',str(t/(name+'.log')),'--timeout',str(timeout),'--heartbeat','.1','--',sys.executable,'-u','-c',code],capture_output=True,text=True,timeout=15)
    ok=stage('success','import sys,time;print("out");print("err",file=sys.stderr);time.sleep(.25)')
    assert ok.returncode==0 and 'HEARTBEAT' in ok.stdout and 'out' in ok.stdout and 'err' in ok.stdout
    assert (t/'success.log').read_text()==ok.stdout
    fail=stage('failure','raise SystemExit(7)');assert fail.returncode==7 and 'exit=7' in fail.stdout
    marker=t/'escaped'
    # Child and grandchild ignore TERM; the group must be killed, not just leader.
    grand='import time,signal,pathlib;signal.signal(signal.SIGTERM,signal.SIG_IGN);time.sleep(5);pathlib.Path('+repr(str(marker))+').write_text("escaped")'
    code='import subprocess,sys,time,signal;signal.signal(signal.SIGTERM,signal.SIG_IGN);subprocess.Popen([sys.executable,"-c",'+repr(grand)+']);print("started");time.sleep(60)'
    stuck=stage('timeout',code,.5);assert stuck.returncode==124 and 'TIMEOUT' in stuck.stdout and 'exit=124' in stuck.stdout, (stuck.returncode,stuck.stdout[-1024:],stuck.stderr[-1024:])
    time.sleep(1.8);assert not marker.exists(), 'timed-out descendant escaped cleanup'
    print('PASS: real stage output/stderr, heartbeat, nonzero exit and timeout kills resistant child group')
    (t/'Windows').mkdir();(t/'Windows/deployment-manifest.json').write_text('{}')
    (t/'bin').mkdir();fake=t/'bin/gh'
    fake.write_text('#!'+sys.executable+'\n'+r'''
import sys,os,json,pathlib,zipfile,shutil
args=sys.argv[1:]; mode=os.environ['FIXTURE_GH_MODE']; rid='51951011780'
if args[:2]==['run','view'] and '--json' in args:
 print(json.dumps({'databaseId':int(rid),'headSha':'a'*40,'displayTitle':'DerPlay (full, macos-26-intel) [fixture]','status':'in_progress' if mode=='running' else 'completed','conclusion':'failure'}))
elif args[:2]==['api','repos/owner/repo/actions/runs/'+rid+'/jobs?per_page=100']:
 print(json.dumps({'total_count':1,'jobs':[{'id':160622736104,'name':'build','status':'completed','conclusion':'failure','steps':[]}]}))
elif args[:2]==['api','repos/owner/repo/actions/runs/'+rid+'/artifacts?per_page=100']:
 if mode=='api-failure': raise SystemExit(1)
 print(json.dumps({'total_count':1 if mode in ('ipa','running') else 0,'artifacts':[{'name':'DerPlay-unsigned-ipa','expired':False}] if mode in ('ipa','running') else []}))
elif args[:2]==['run','download']:
 if mode in ('ipa','running'):
  target=pathlib.Path(args[args.index('--dir')+1]);target.mkdir(parents=True,exist_ok=True)
  for p in pathlib.Path(os.environ['FIXTURE_IPA']).iterdir(): shutil.copy2(p,target/p.name)
 else: print('no valid artifacts found to download',file=sys.stderr);raise SystemExit(1)
elif args[:2]==['run','view'] and '--log' in args:
 if mode in ['ipa','api-failure']: print('2026-12-26T12:58:28Z actual fixture log')
 else: print('log not found: 160622736104',file=sys.stderr);raise SystemExit(1)
elif args[:2]==['api','repos/owner/repo/actions/runs/'+rid+'/logs']:
 import io
 b=io.BytesIO()
 with zipfile.ZipFile(b,'w') as z:
  if mode in ['ipa','api-failure']:z.writestr('build.txt','fixture log')
 sys.stdout.buffer.write(b.getvalue())
elif args[:2]==['api','repos/owner/repo/actions/jobs/160622736104/logs']:
 if mode=='running': print('completed job fixture log')
 else: print('log not found: 160622736104',file=sys.stderr);raise SystemExit(1)
else: raise SystemExit(3)
''');fake.chmod(0o755)
    fixtures=t/'ipa';fixtures.mkdir();ipa=fixtures/'DerPlay-0.9.9-Build006-unsigned.ipa'
    with zipfile.ZipFile(ipa,'w') as z:
        base='Payload/DerPlay.app/';info={'CFBundleShortVersionString':'0.9.9','CFBundleVersion':'6','CFBundleIdentifier':'com.derplay.app'}
        z.writestr(base+'DerPlay',bytes.fromhex('cffaedfe')+b'fixture-not-real-mach-o')
        z.writestr(base+'Info.plist',plistlib.dumps(info));z.writestr(base+'PlugIns/ProjectionWidget.appex/Info.plist',plistlib.dumps(dict(info,CFBundleIdentifier='com.derplay.app.ProjectionWidget')))
    (fixtures/'SHA256.txt').write_text(f'{d.sha256(ipa)}  {ipa.name}\n')
    dep=d.Deploy(t,'owner/repo')
    with patch.dict(os.environ,{'PATH':str(t/'bin')+os.pathsep+os.environ['PATH'],'FIXTURE_IPA':str(fixtures)}), patch.object(d,'github_status',return_value={'status':{'description':'fixture only'}}):
        for mode in ('missing','api-failure','ipa','running'):
            with patch.dict(os.environ,{'FIXTURE_GH_MODE':mode}): dest=dep.download('51951011780')
            assert (dest/'jobs.json').is_file() and (dest/'run-info.json').is_file()
            archive=next(t.glob(f'DerPlay-*-{dest.name}*-Logs.zip'))
            with zipfile.ZipFile(archive) as packed:
                assert packed.testzip() is None and {'jobs.json','run-info.json'}.issubset(packed.namelist())
                assert not any(n.lower().endswith('.ipa') for n in packed.namelist())
                assert {'download-summary.json','timing-report.json'}.issubset(packed.namelist())
                if mode=='missing': assert 'run-raw.zip.invalid' in packed.namelist()
            summary=json.loads((dest/'download-summary.json').read_text());assert summary['conclusion']=='failure'
            if mode=='running':
                assert summary['partial'] and summary['verified_ipas'] and (dest/'job-160622736104.log').is_file()
                assert '-Partial-Logs.zip' in archive.name and not (dest/'run-raw.zip').exists()
                continue
            assert not summary['partial']
            if mode=='missing':
                assert not summary['raw_zip'] and not summary['raw_text'] and not summary['verified_ipas']
                assert (dest/'run-raw.zip.invalid').stat().st_size==22
                assert (dest/'job-160622736104.log.error.txt').exists()
            else:
                assert summary['raw_zip'] and summary['raw_text']
                assert bool(summary['verified_ipas'])==(mode=='ipa')
        with patch.dict(os.environ,{'FIXTURE_GH_MODE':'missing'}):
            try:dep.download('1234');raise AssertionError('wrong run accepted')
            except RuntimeError as e:assert 'identity mismatch' in str(e)
    assert d.valid_zip(dest/'run-raw.zip') is False # running path has no ZIP
    (fixtures/'SHA256.txt').write_text('0'*64+'  '+ipa.name)
    try:d.verify_ipa(ipa);raise AssertionError('incorrect SHA accepted')
    except ValueError:pass
    print('PASS: explicit Run ID, failed/no-artifact and empty-ZIP recovery, API fallback, jobs evidence, running status, IPA SHA and identity fixture')
workflow=(R/'.github/workflows/ios-build.yml').read_text();f04=(R/'Tools/test_f04_regressions.sh').read_text()
assert workflow.index('  build:') < workflow.index('独立协议门禁 · version') < workflow.index('F04 完整回归分片 1/4')
assert 'needs: preflight' in workflow and 'cancel-in-progress: false' in workflow
assert workflow.count('test_derplay_build_version.py')==1 and workflow.count('LinkEndToEndTests')==0 and f04.count('LinkEndToEndTests')==1
assert all(f'DERPLAY_F04_SHARD: {i}/4' in workflow for i in range(1,5)) and len(re.findall(r'^\s*run_gate [\w-]+ ',f04,re.M))==19
assert workflow.index('Upload DerPlay-unsigned-ipa')<workflow.index('独立协议门禁 · version') and 'if-no-files-found: error' in workflow
assert 'COMPILATION_CACHE_CAS_PATH' in workflow and 'build/compilation-cas' in workflow and 'hashFiles(' in workflow
assert 'test -s "$app/DerPlay"' in workflow and 'shasum -a 256 -c SHA256.txt' in workflow
assert 'DerPlay-xcode-preparation-logs' in workflow and 'DerPlay-rust-preparation-logs' in workflow
assert 'verify_ci256_results.py' in workflow and 'DerPlay-carlink-static' not in workflow
print('PASS: single Mac build-before-validation graph, one PXC gate, all 19 Apple gates, artifact checkpoints and cache isolation')
