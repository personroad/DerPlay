#!/usr/bin/env python3
"""Build007 regressions: strict CLI fixtures for actual dispatch and both current lipo commands."""
import importlib.util, json, os, pathlib, plistlib, re, subprocess, sys, tempfile, zipfile
from unittest.mock import patch
R=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deploy',R/'Tools/Windows/derplay_deploy.py'); d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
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

with tempfile.TemporaryDirectory() as tmp:
    t=pathlib.Path(tmp);(t/'Windows').mkdir();(t/'Workspace/DerPlay').mkdir(parents=True)
    sha='a'*40;(t/'Windows/deployment-manifest.json').write_text(json.dumps({'version':'0.9.9 Build007','sourceCommit':sha}));dep=d.Deploy(t,'owner/repo')
    for runner,profile in [*d.MENUS.values(), *((d.SELF_HOSTED[r],p) for r,p in d.MENUS.values())]:
        for rust in (False,True):
            calls=[];state={}
            def strict(args,**kw):
                calls.append(args)
                preflight=deployment_preflight_fixture(args)
                if preflight is not None:return preflight
                if args[:3]==['gh','workflow','view']:
                    assert args==['gh','workflow','view','ios-build.yml','--repo','owner/repo','--ref','main','--yaml'];return 'workflow yaml'
                if args[:3]==['gh','workflow','run']:
                    assert args[:8]==['gh','workflow','run','ios-build.yml','--repo','owner/repo','--ref','main']
                    state.update(dict(x.split('=',1) for x in args[9::2]));assert state['runner']==runner and state['profile']==profile and state['carlink_native']==str(rust).lower();return ''
                if args[:3]==['gh','run','list']:
                    return json.dumps([{'databaseId':123,'displayTitle':f'DerPlay ({profile}, {runner}) [{state["request_id"]}]','headSha':sha,'status':'queued','conclusion':''}])
                if args[:2]==['git','remote']:return ''
                if args[:2]==['git','ls-remote']:return sha+'\trefs/heads/main'
                return ''
            with patch.object(dep,'restore',return_value=sha),patch.object(d,'run',side_effect=strict),patch.object(d,'transport_result',side_effect=upload_transport_fixture):dep.dispatch(runner,profile,rust)
            assert sum(x[:3]==['gh','workflow','run'] for x in calls)==1 and json.loads(dep.state.read_text())['run_id']==123
    print('PASS: all sixteen hosted/self-hosted dispatch combinations, strict workflow --ref/--yaml and exact Run ID')
    dest=t/'Downloads/123/test';dest.mkdir(parents=True);(dest/'jobs.json').write_text('{}');(dest/'raw.log').write_text('fixture');(dest/'missing.zip.invalid').write_bytes(b'PK\x05\x06'+bytes(18));(dest/'fixture.ipa').write_bytes(b'not actual IPA');(dest/'static.a').write_bytes(b'not actual archive')
    info={'databaseId':123,'headSha':sha,'displayTitle':'DerPlay (full, macos-26-intel) [fixture]'}
    target=dep.archive_logs(dest,info,'first')
    assert target.parent==t.resolve() and 'Build007-Intel-Full-123' in target.name
    alias=t/'launcher-alias';alias.symlink_to(t,target_is_directory=True)
    linked=d.Deploy(alias,'owner/repo').archive_logs(dest,info,'symlink')
    assert linked.parent==t.resolve() and linked.is_file()
    with zipfile.ZipFile(target) as z:assert set(z.namelist())=={'jobs.json','raw.log','missing.zip.invalid'} and z.testzip() is None
    assert (dest/'fixture.ipa').exists() and (dest/'raw.log').exists()
    historical=dep.archive_logs(dest,dict(info,headSha='b'*40),'second');assert 'HistoricalRun' in historical.name and historical!=target
    try: dep.archive_logs(dest,info,'first');raise AssertionError('overwrote existing log ZIP')
    except RuntimeError as e: assert '拒绝覆盖' in str(e)
    print('PASS: verified launcher-directory log ZIP, historical identity, evidence inclusion, IPA exclusion, no overwrite')
    # Execute the actual extracted shell bodies with strict xcrun mock. No fake IPA enters delivery.
    workflow=(R/'.github/workflows/ios-build.yml').read_text(); bodies=[x.split("-- bash -ec '",1)[1].rsplit("'",1)[0] for x in workflow.splitlines() if 'xcrun lipo' in x];assert len(bodies)==2
    (t/'bin').mkdir();mock=t/'bin/xcrun';mock.write_text('#!/bin/bash\nset -eu\n[[ $# == 4 && "$1" == lipo && -s "$2" && "$3" == -verify_arch && "$4" == arm64 ]]\n');mock.chmod(0o755)
    repo=t/'repo';repo.mkdir();subprocess.run(['git','init','-q',str(repo)],check=True);subprocess.run(['git','-C',str(repo),'-c','user.name=fixture','-c','user.email=fixture@example.invalid','commit','--allow-empty','-qm','fixture'],check=True)
    env=dict(os.environ,PATH=str(t/'bin')+os.pathsep+os.environ['PATH'],GITHUB_SHA=subprocess.check_output(['git','-C',str(repo),'rev-parse','HEAD'],text=True).strip())
    local=repo/'.local/carlink-direct';lib=local/'target/aarch64-apple-ios/release/libderplay_carlink.a';lib.parent.mkdir(parents=True);lib.write_bytes(b'fixture');(local/'output.xcconfig').write_text('fixture')
    subprocess.run(['bash','-ec',bodies[0]],cwd=repo,env=env,check=True);assert lib.read_bytes()==b'fixture'
    lib.unlink();assert subprocess.run(['bash','-ec',bodies[0]],cwd=repo,env=env).returncode!=0;lib.write_bytes(b'fixture')
    app=repo/'build/source/Build/Products/Release-iphoneos/DerPlay.app';app.mkdir(parents=True);(app/'DerPlay').write_bytes(b'fixture');(repo/'Tools').mkdir();(repo/'Tools/package_unsigned_ipa.sh').write_text('#!/bin/bash\nset -eu\n[[ -s "$1/DerPlay" && "$2" == build/artifacts && "$3" == SHA256.txt ]]\n')
    (repo/'Tools/verify_build_commit.py').write_bytes((R/'Tools/verify_build_commit.py').read_bytes())
    (app/'Info.plist').write_bytes(plistlib.dumps({'DerPlaySourceCommit':env['GITHUB_SHA']}))
    subprocess.run(['bash','-ec',bodies[1]],cwd=repo,env=env,check=True)
    (app/'Info.plist').write_bytes(plistlib.dumps({'DerPlaySourceCommit':'0'*40}))
    assert subprocess.run(['bash','-ec',bodies[1]],cwd=repo,env=env).returncode!=0
    print('PASS: actual workflow rejects mismatched built commit')
    # Bad original argument order must fail fixture.
    assert subprocess.run(['xcrun','lipo','-verify_arch','arm64',str(app/'DerPlay')],env=env).returncode!=0
    print('PASS: actual two in-place workflow shell bodies accept strict lipo file-first order; original rejected; no real Apple tool invoked')
