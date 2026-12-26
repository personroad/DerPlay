#!/usr/bin/env python3
"""Real Git offline bundle restore; mocked GitHub listing, no real remote or Windows run."""
from pathlib import Path
import importlib.util, json, os, subprocess, tempfile
os.environ.update(GIT_TERMINAL_PROMPT="0", GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
r=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deploy',r/'Tools/Windows/derplay_deploy.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
with tempfile.TemporaryDirectory() as t:
 root=Path(t); repo=root/'repo'; repo.mkdir()
 def git(*args):return subprocess.check_output(['git','-C',str(repo),*args],text=True).strip()
 git('init','-q','-b','build002');git('config','user.email','fixture@example.invalid');git('config','user.name','fixture')
 (repo/'README.md').write_text('fixture');git('add','.');git('commit','-qm','fixture');sha=git('rev-parse','HEAD')
 (root/'Git').mkdir();(root/'Windows').mkdir();bundle=root/'Git/derplay.bundle';git('bundle','create',str(bundle),'build002')
 (root/'Windows/deployment-manifest.json').write_text(json.dumps({'version':'0.9.9 Build002','branch':'build002','sourceCommit':sha,'bundleSHA256':m.sha256(bundle)}))
 d=m.Deploy(root,'owner/repo'); assert d.restore()==sha;assert d.restore()==sha
 (d.workspace/'README.md').write_text('dirty')
 try:d.restore();raise AssertionError('dirty workspace accepted')
 except RuntimeError as e:assert 'changes' in str(e)
 request='a'*32;title=f'DerPlay (full, macos-26) [{request}]'
 runs=[{'headSha':sha,'displayTitle':title,'databaseId':321,'status':'completed','conclusion':'failure'},
       {'headSha':'0'*40,'displayTitle':title,'databaseId':999}, {'headSha':sha,'displayTitle':'other','databaseId':888}]
 assert m.matching_run(runs,sha,request,'macos-26','full')['databaseId']==321
 assert m.matching_run(runs,sha,'b'*32,'macos-26','full') is None
 try:m.matching_run(runs+[runs[0]],sha,request,'macos-26','full');raise AssertionError('ambiguous runs accepted')
 except RuntimeError:pass
 state={'repo':'owner/repo','sha':sha,'request_id':request,'runner':'macos-26','profile':'full'}
 old=m.run;m.run=lambda *a,**k:json.dumps(runs)
 try: assert d.find_run(state)['databaseId']==321
 finally:m.run=old
 assert json.loads(d.state.read_text())['run_id']==321
 # Integrity must be checked before restore.
 with bundle.open('ab') as f:f.write(b'corrupt')
 try:d.verify();raise AssertionError('corrupt bundle accepted')
 except RuntimeError as e:assert 'SHA256' in str(e)
 print('PASS: real offline bundle restore; clean/dirty and corruption checks; exact SHA/request Run ID, no remote push')
