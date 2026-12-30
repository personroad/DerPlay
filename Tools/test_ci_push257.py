#!/usr/bin/env python3
"""Actual local bare Git repositories; GitHub/transport faults are deterministic fixtures."""
import importlib.util, json, os, subprocess, tempfile
from pathlib import Path
from unittest.mock import patch
R=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deploy257',R/'Tools/Windows/derplay_deploy.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)

def git(cwd,*args):
    return subprocess.check_output(['git','-C',str(cwd),*args],text=True,stderr=subprocess.STDOUT).strip()

def reject(fn, text):
    try: fn()
    except RuntimeError as e: assert text in str(e), str(e)
    else: raise AssertionError('Expected rejection: '+text)

with tempfile.TemporaryDirectory() as t:
    root=Path(t); src=root/'src';src.mkdir();git(src,'init','-qb','build257');git(src,'config','user.name','fixture');git(src,'config','user.email','fixture@example.invalid')
    (src/'README.md').write_text('one');git(src,'add','.');git(src,'commit','-qm','first');first=git(src,'rev-parse','HEAD')
    (src/'README.md').write_text('two');git(src,'commit','-qam','second');sha=git(src,'rev-parse','HEAD')
    (root/'Git').mkdir();(root/'Windows').mkdir();bundle=root/'Git/derplay.bundle';git(src,'bundle','create',str(bundle),'build257')
    (root/'Windows/deployment-manifest.json').write_text(json.dumps({'version':'DerPlay0.9.9bulid257','branch':'build257','sourceCommit':sha,'bundleSHA256':m.sha256(bundle)}))
    d=m.Deploy(root,'owner/repo');assert d.restore()==sha
    (d.workspace/'cd').write_text('accidental 1');(d.workspace/'git').write_text('accidental 2')
    assert d.restore()==sha;backups=list((d.workspace.parent/'Backups').iterdir());assert len(backups)==1
    assert (backups[0]/'cd').read_text()=='accidental 1' and (backups[0]/'git').read_text()=='accidental 2'
    assert git(d.workspace,'status','--porcelain')=='' and not (d.workspace/'cd').exists()
    (d.workspace/'README.md').write_text('user edit');(d.workspace/'cd').write_text('not deleted')
    reject(d.restore,'Workspace contains changes');assert (d.workspace/'README.md').read_text()=='user edit' and (d.workspace/'cd').read_text()=='not deleted'
    (d.workspace/'cd').unlink();git(d.workspace,'restore','README.md')
    print('PASS real Bundle: untracked cd/git preserved in complete backup; tracked edits still rejected')
    meta={'id':42,'full_name':'owner/repo','private':True,'permissions':{'push':True},'default_branch':'main'}
    with patch.object(m,'run',return_value=json.dumps(meta)): assert d.repository_info(42)['id']==42;reject(lambda:d.repository_info(41),'已删除重建')
    for visibility in (True,False,None):
        candidate=dict(meta,private=visibility)
        if visibility is None: candidate.pop('private')
        with patch.object(m,'run',return_value=json.dumps(candidate)):
            assert d.repository_info(42)['id']==42
            reject(lambda:d.repository_info(41),'已删除重建')
    for changes in ({'full_name':'other/repo'},{'id':0}):
        with patch.object(m,'run',return_value=json.dumps(dict(meta,**changes))):reject(d.repository_info,'仓库身份')
    with patch.object(m,'run',return_value=json.dumps(dict(meta,archived=True))):reject(d.repository_info,'只读')
    print('PASS Build258: visibility true/false/absent accepted; wrong identity, recreation, archive still rejected')
    with patch.object(m,'run',return_value=json.dumps(dict(meta,permissions={'push':False}))):reject(d.repository_info,'上传权限')
    remote='https://github.com/owner/repo.git';ssh='ssh://git@ssh.github.com:443/owner/repo.git'
    real=m.transport_result
    def scenario(name, mode, initial=None):
        bare=root/(name+'.git');git(root,'init','--bare','-q',str(bare));url=bare.as_uri()
        if initial:git(d.workspace,'push',url,initial+':refs/heads/main')
        attempts=[];calls=[]
        def transport(args,cwd,ssh_command=None,timeout=180):
            calls.append((args[:],ssh_command));mapped=[url if x in (remote,ssh) else x for x in args]
            if 'push' in args:
                attempts.append((args[:],ssh_command));assert '--no-follow-tags' in args and '--no-recurse-submodules' in args
                assert args[-1]==sha+':refs/heads/main' and not any(x.startswith('--force') or x.startswith('+') for x in args)
                if mode=='lost-ack':
                    code,out=real(mapped,cwd,timeout=timeout);assert code==0,(code,out);return 1,'RPC failed; unexpected eof'
                if mode=='fallback' and len(attempts)==1:return 1,'curl 56 schannel: missing close_notify'
                if mode=='ssh' and ssh not in args:return 1,'unexpected eof while reading'
                if mode=='reject':return 1,'remote rejected: protected branch (RPC failed)'
                if mode=='unknown':return 1,'RPC failed; unexpected eof'
                if mode=='always-fail':return 1,'RPC failed; unexpected eof'
            if mode=='unknown' and attempts and 'ls-remote' in args:return 1,'network unreachable'
            return real(mapped,cwd,timeout=timeout)
        d._ssh_checked=False;d._ssh_command=None
        with patch.object(d,'repository_info',return_value=meta),patch.object(m,'transport_result',side_effect=transport),patch.object(m,'ssh_commands',return_value=iter([] if mode in ('unknown','always-fail') else ['fixture-ssh'])):
            if mode in ('reject','unknown','always-fail'):
                reject(lambda:d.upload_verified(sha,remote,42),{'reject':'明确拒绝','unknown':'无法确认远端','always-fail':'未完成上传'}[mode])
                assert git(root,'ls-remote',url)==''
            else:
                d.upload_verified(sha,remote,42);assert git(root,'ls-remote',url,'refs/heads/main').split()[0]==sha
        expect={'lost-ack':1,'fallback':2,'ssh':3,'reject':1,'unknown':1,'always-fail':2,'skip':0,'incremental':1}[mode]
        assert len(attempts)==expect,(mode,attempts)
        if mode=='ssh':assert attempts[-1][1]=='fixture-ssh' and d._ssh_command=='fixture-ssh'
        if mode=='fallback':assert 'http.sslBackend=openssl' in attempts[1][0]
        print('PASS actual bare repo + fault fixture:',name,'pushes',len(attempts))
    for name,mode,initial in [('lost','lost-ack',None),('retry','fallback',None),('ssh','ssh',None),('deny','reject',None),('unknown','unknown',None),('all-fail','always-fail',None),('exact','skip',sha),('incremental','incremental',first)]:scenario(name,mode,initial)
    # Unknown/nonancestor head and non-main refs stop without a push.
    with patch.object(m,'transport_result',return_value=(0,'a'*40+'\trefs/heads/other')):reject(lambda:d.read_remote(remote,ssh),'非空但无main')
    with patch.object(m,'transport_result',return_value=(1,'')):reject(lambda:d.ensure_ancestor('b'*40,sha),'禁止覆盖')
    assert not m.transient_push('RPC failed; protected branch') and m.transient_push('curl 56 unexpected eof')
    assert 'http.sslVerify=true' in m.HTTPS_OPTIONS and 'http.postBuffer=67108864' in m.COMPAT_OPTIONS
    req={'repo':'owner/repo','repository_id':42,'sha':sha,'request_id':'c'*32,'runner':'macos-26-intel','profile':'full','carlink':True,'xcode_cache':False}
    args=(42,sha,'macos-26-intel','full',True,False)
    d.save_state(req);with_id=dict(req,run_id=101)
    with patch.object(d,'find_run',return_value=None):reject(lambda:d.existing_request(*args),'防重复提交')
    runinfo={'databaseId':101,'displayTitle':'DerPlay (full, macos-26-intel) ['+'c'*32+']','headSha':sha,'status':'queued'}
    with patch.object(d,'find_run',return_value=runinfo):assert d.existing_request(*args)
    assert json.loads(d.state.read_text())['run_id']==101
    with patch.object(m,'run',return_value=json.dumps(runinfo)):assert d.existing_request(*args)
    with patch.object(m,'run',return_value=json.dumps(dict(runinfo,status='completed'))):assert not d.existing_request(*args)
    assert not d.existing_request(43,*args[1:]);assert not d.state.exists();assert list(d.state.parent.glob('deployment-state-old-*.json'))
    print('PASS pending/queued duplicate suppression, completed rerun allowed, recreated repo old request archived')
print('PASS Build257 CI upload regression (no real GitHub write, no real TLS/SSH authentication)')

# Full deployment orchestration with a local Git remote and simulated GitHub API.
# This executes the same dispatch code as menus 1/2/6/7; never contacts GitHub.
for initial_private in (True,False):
    with tempfile.TemporaryDirectory() as t:
        root=Path(t);src=root/'src';src.mkdir();git(src,'init','-qb','build257');git(src,'config','user.name','fixture');git(src,'config','user.email','fixture@example.invalid');(src/'README.md').write_text('release');git(src,'add','.');git(src,'commit','-qm','release');sha=git(src,'rev-parse','HEAD')
        (root/'Git').mkdir();(root/'Windows').mkdir();bundle=root/'Git/derplay.bundle';git(src,'bundle','create',str(bundle),'build257')
        (root/'Windows/deployment-manifest.json').write_text(json.dumps({'version':'DerPlay0.9.9bulid257','branch':'build257','sourceCommit':sha,'bundleSHA256':m.sha256(bundle)}))
        d=m.Deploy(root,'owner/repo');remote='https://github.com/owner/repo.git';bare=root/'remote.git';git(root,'init','--bare','-q',str(bare));url=bare.as_uri()
        meta={'id':42,'full_name':'owner/repo','private':initial_private,'permissions':{'push':True},'default_branch':'main'};policy={'enabled':True}
        calls=[];runs=[];pushes=[];real_run=m.run;real_transport=m.transport_result
        def simulated_run(args,**kwargs):
            if args[0]=='git':return real_run(args,**kwargs)
            assert args[0]=='gh',args;calls.append(args[:])
            if args[1:3]==['auth','status']:return ''
            if args[1:3]==['api','repos/owner/repo']:return json.dumps(meta)
            if args[1:3]==['api','repos/owner/repo/actions/permissions']:return json.dumps(policy)
            if args[1:3]==['workflow','view']:return 'workflow_dispatch:'
            if args[1:3]==['workflow','run']:
                request=next(x.split('=',1)[1] for x in args if x.startswith('request_id='));runs.append({'databaseId':101,'headSha':sha,'displayTitle':f'DerPlay (full, macos-26-intel) [{request}]','status':'queued','conclusion':''})
                raise subprocess.CalledProcessError(1,args) # dispatch accepted but response lost
            if args[1:3]==['run','list']:return json.dumps(runs)
            if args[1:3]==['run','view']:return json.dumps(runs[0])
            raise AssertionError(args)
        def simulated_transport(args,cwd,ssh_command=None,timeout=180):
            mapped=[url if x==remote else x for x in args]
            if 'push' in args:pushes.append(args[:]);code,out=real_transport(mapped,cwd,timeout=timeout);assert code==0,(code,out);return 1,'RPC failed; unexpected eof'
            return real_transport(mapped,cwd,timeout=timeout)
        with patch.object(m,'run',side_effect=simulated_run),patch.object(m,'transport_result',side_effect=simulated_transport):
            policy['enabled']=False;reject(lambda:d.dispatch('macos-26-intel','full',True,False),'Actions已关闭');assert not pushes and not runs;policy['enabled']=True
            (d.workspace/'git').write_text('untracked');d.dispatch('macos-26-intel','full',True,False)
            assert len(pushes)==1 and len(runs)==1 and json.loads(d.state.read_text())['run_id']==101
            assert git(root,'ls-remote',url,'refs/heads/main').split()[0]==sha
            meta['private']=not initial_private
            d.dispatch('macos-26-intel','full',True,False);assert len(pushes)==1 and len(runs)==1
        assert len([x for x in calls if x[1:3]==['workflow','run']])==1
        assert git(d.workspace,'status','--porcelain')==''
        print(f'PASS full dispatch orchestration (initial private={initial_private}, then changed): disabled Actions stop, dirty backup, lost Git + workflow acknowledgements, exact Run ID, no duplicate')
