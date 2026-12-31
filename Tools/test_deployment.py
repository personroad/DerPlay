#!/usr/bin/env python3
"""Real Git offline bundle restore; mocked GitHub listing, no real remote or Windows run."""
from pathlib import Path
import importlib.util, json, os, subprocess, tempfile
from unittest.mock import patch
os.environ.update(GIT_TERMINAL_PROMPT="0", GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
r=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deploy',r/'Tools/Windows/derplay_deploy.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
with tempfile.TemporaryDirectory() as t:
 root=Path(t); repo=root/'repo'; repo.mkdir()
 def git(*args):return subprocess.check_output(['git','-C',str(repo),*args],text=True).strip()
 git('init','-q','-b','build002');git('config','user.email','fixture@example.invalid');git('config','user.name','fixture')
 (repo/'README.md').write_text('fixture');(repo/'script.py').write_text('fixture mode');(repo/'script.py').chmod(0o755);git('add','.');git('commit','-qm','fixture');sha=git('rev-parse','HEAD')
 (root/'Git').mkdir();(root/'Windows').mkdir();bundle=root/'Git/derplay.bundle';git('bundle','create',str(bundle),'build002')
 (root/'Windows/deployment-manifest.json').write_text(json.dumps({'version':'0.9.9 Build002','branch':'build002','sourceCommit':sha,'bundleSHA256':m.sha256(bundle)}))
 d=m.Deploy(root,'owner/repo')
 # A release manifest covers immutable files only; the runtime state is absent initially.
 sums=root/'SHA256SUMS.txt'
 immutable=[bundle,root/'Windows/deployment-manifest.json']
 sums.write_text(''.join(f'{m.sha256(f)}  {f.relative_to(root).as_posix()}\n' for f in immutable))
 original_sums=sums.read_text()
 assert not d.state.exists()
 assert d.restore()==sha;assert d.restore()==sha
 (d.workspace/'script.py').chmod(0o644)
 if os.name!='nt':
  assert m.run(['git','status','--porcelain'],cwd=d.workspace)
 with patch.object(m.sys,'platform','win32'):
  assert d.restore()==sha
  assert not m.run(['git','status','--porcelain'],cwd=d.workspace)
  m.run(['git','update-index','--chmod=-x','script.py'],cwd=d.workspace)
  try:d.restore();raise AssertionError('staged mode change accepted')
  except RuntimeError as e:assert 'changes' in str(e) and 'script.py' in str(e)
  m.run(['git','reset','HEAD','--','script.py'],cwd=d.workspace)
  assert d.restore()==sha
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
 # Real verification after both a saved request and updated Run ID.
 (d.workspace/'README.md').write_text('fixture')
 assert d.verify()==(sha,'build002');assert d.restore()==sha
 d.state.write_text(json.dumps(state | {'run_id':322}))
 assert d.verify()==(sha,'build002');assert d.restore()==sha
 d.state.unlink();assert d.verify()==(sha,'build002')
 assert sums.read_text()==original_sums
 # Reject a bad package manifest instead of silently ignoring its entry.
 d.state.write_text('{}')
 sums.write_text(original_sums+f'{m.sha256(d.state)}  Windows/deployment-state.json\n')
 try:d.verify();raise AssertionError('mutable state included in delivery manifest')
 except RuntimeError as e:assert 'deployment-state.json' in str(e)
 sums.write_text(original_sums)
 # Immutable files remain strictly verified.
 manifest=immutable[1]; original=manifest.read_bytes();manifest.write_bytes(original+b' ')
 try:d.verify();raise AssertionError('modified manifest accepted')
 except RuntimeError as e:assert 'SHA256' in str(e) and 'deployment-manifest.json' in str(e)
 manifest.write_bytes(original)
 print('PASS: repeat verification and restore after state create/update/delete; immutable manifest and bad packaging rejected')
 # Integrity must be checked before restore.
 with bundle.open('ab') as f:f.write(b'corrupt')
 try:d.verify();raise AssertionError('corrupt bundle accepted')
 except RuntimeError as e:assert 'SHA256' in str(e)
 print('PASS: real offline bundle restore; clean/dirty and corruption checks; exact SHA/request Run ID, no remote push')

# Retry a real subprocess with partial file + nonzero exit; only the clean
# successful attempt is published and both attempts retain stderr.
import sys
with tempfile.TemporaryDirectory() as td:
 root=Path(td); marker=root/'counter'; dest=root/'artifact'; evidence=root/'attempts.txt'
 command=[sys.executable,'-c', '''import pathlib,sys
counter=pathlib.Path(sys.argv[1]); target=pathlib.Path(sys.argv[-1])
assert not list(target.iterdir())
n=int(counter.read_text())+1 if counter.exists() else 1; counter.write_text(str(n))
if n==1:
 (target/'partial').write_text('incomplete'); print('temporary download error',file=sys.stderr);raise SystemExit(1)
(target/'complete').write_text('valid');print('retry ok',file=sys.stderr)
''',str(marker)]
 m.download_artifact(command,dest,evidence,attempts=2)
 assert [x.name for x in dest.iterdir()]==['complete'] and (dest/'complete').read_text()=='valid'
 assert 'temporary download error' in evidence.read_text() and 'retry ok' in evidence.read_text()
 print('PASS: independent artifact retry, partial file discarded, both stderr records preserved')

# Build257: preserve the existing independent deployment gate and extend it
# with real local bare-repository and mocked GitHub upload fault scenarios.
subprocess.run([sys.executable,str(r/'Tools/test_ci_push257.py')],check=True)
