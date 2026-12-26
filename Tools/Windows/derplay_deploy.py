#!/usr/bin/env python3
"""Build002+ private handover deployment; no force push, no guessed run ID."""
import argparse, hashlib, json, pathlib, re, subprocess, tempfile, time, uuid

WORKFLOW = 'ios-build.yml'
MENUS = {'1': ('macos-26-intel', 'quick'), '2': ('macos-26', 'quick'),
         '6': ('macos-26-intel', 'full'), '7': ('macos-26', 'full')}

def run(args, cwd=None, capture=True):
    result = subprocess.run(args, cwd=cwd, check=True, text=True,
                            stdout=subprocess.PIPE if capture else None)
    return result.stdout.strip() if capture else ''

def sha256(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b''):
            h.update(chunk)
    return h.hexdigest()

def matching_run(runs, sha, request_id, runner, profile):
    title = f'DerPlay ({profile}, {runner}) [{request_id}]'
    exact = [r for r in runs if r.get('headSha') == sha and r.get('displayTitle') == title]
    if len(exact) > 1:
        raise RuntimeError('Multiple matching runs; refusing to guess a Run ID.')
    return exact[0] if exact else None

class Deploy:
    def __init__(self, root, repo):
        if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', repo):
            raise ValueError('Repository must be OWNER/NAME')
        self.root = root.resolve(); self.repo = repo
        self.bundle = self.root / 'Git/derplay.bundle'
        self.manifest = json.loads((self.root/'Windows/deployment-manifest.json').read_text(encoding='utf-8'))
        self.workspace = self.root/'Workspace/DerPlay'
        self.state = self.root/'Windows/deployment-state.json'

    def verify(self):
        sha = self.manifest['sourceCommit']; branch = self.manifest['branch']
        if not re.fullmatch('[0-9a-f]{40}', sha) or not re.fullmatch(r'build[0-9]+', branch):
            raise RuntimeError('Invalid manifest branch or commit')
        if sha256(self.bundle) != self.manifest['bundleSHA256']:
            raise RuntimeError('Bundle SHA256 mismatch')
        heads = run(['git', 'bundle', 'list-heads', str(self.bundle)])
        if f'{sha} refs/heads/{branch}' not in heads.splitlines():
            raise RuntimeError('Bundle does not contain expected deployment head')
        with tempfile.TemporaryDirectory() as d:
            run(['git','init','-q',d]); run(['git','-C',d,'bundle','verify',str(self.bundle)])
        print(f'Verified {self.manifest["version"]} {sha} / {branch}')
        return sha, branch

    def restore(self):
        sha, branch = self.verify()
        self.workspace.parent.mkdir(parents=True,exist_ok=True)
        if not self.workspace.exists():
            run(['git','clone','-b',branch,str(self.bundle),str(self.workspace)],capture=False)
            run(['git','branch','-M','main'],cwd=self.workspace)
            run(['git','remote','remove','origin'],cwd=self.workspace)
        if run(['git','status','--porcelain'],cwd=self.workspace):
            raise RuntimeError('Workspace contains changes; not overwriting them')
        current = run(['git','rev-parse','HEAD'],cwd=self.workspace)
        if current != sha:
            run(['git','fetch',str(self.bundle),f'refs/heads/{branch}'],cwd=self.workspace)
            run(['git','merge','--ff-only','FETCH_HEAD'],cwd=self.workspace)
        if run(['git','rev-parse','HEAD'],cwd=self.workspace) != sha:
            raise RuntimeError('Workspace HEAD does not match verified source commit')
        print(f'Restored {self.workspace}')
        return sha

    def dispatch(self, runner, profile, carlink):
        sha = self.restore()
        run(['gh','auth','status'],capture=False)
        remote=f'https://github.com/{self.repo}.git'
        remotes = run(['git','remote'],cwd=self.workspace).splitlines()
        if 'origin' not in remotes:
            run(['git','remote','add','origin',remote],cwd=self.workspace)
        elif run(['git','remote','get-url','origin'],cwd=self.workspace) != remote:
            raise RuntimeError('Existing origin differs from chosen repository; refusing to push')
        # No force, no deletion, no replacement of a divergent remote history.
        run(['git','push','origin','HEAD:refs/heads/main'],cwd=self.workspace,capture=False)
        remote_head=run(['git','ls-remote','origin','refs/heads/main'],cwd=self.workspace).split()
        if not remote_head or remote_head[0]!=sha:
            raise RuntimeError('Remote head does not match verified source; dispatch cancelled')
        request_id=uuid.uuid4().hex
        state={'repo':self.repo,'sha':sha,'request_id':request_id,'runner':runner,'profile':profile,'carlink':carlink}
        self.state.write_text(json.dumps(state,indent=2),encoding='utf-8')
        run(['gh','workflow','run',WORKFLOW,'--repo',self.repo,'--ref','main','-f',f'runner={runner}',
             '-f',f'profile={profile}','-f',f'carlink_native={str(carlink).lower()}','-f',f'request_id={request_id}'],capture=False)
        for _ in range(20):
            found=self.find_run(state)
            if found: return
            time.sleep(3)
        print('Run not yet visible. Use menu 3 to resolve the exact request; no guessed ID was saved.')

    def find_run(self, state):
        if state['repo']!=self.repo: raise RuntimeError('Saved request belongs to a different repository')
        runs=json.loads(run(['gh','run','list','--repo',self.repo,'--workflow',WORKFLOW,'--branch','main',
                             '--event','workflow_dispatch','--limit','100','--json','databaseId,displayTitle,headSha,status,conclusion']))
        found=matching_run(runs,state['sha'],state['request_id'],state['runner'],state['profile'])
        if found:
            state['run_id']=found['databaseId']; self.state.write_text(json.dumps(state,indent=2),encoding='utf-8')
            print(f"Run ID {state['run_id']}: {found['status']} {found.get('conclusion','')}")
        return found

    def download(self):
        state=json.loads(self.state.read_text(encoding='utf-8'))
        if state['repo']!=self.repo: raise RuntimeError('Saved request belongs to a different repository')
        if 'run_id' not in state and not self.find_run(state):
            print('Exact run not visible yet.'); return
        rid=str(state['run_id']); info=json.loads(run(['gh','run','view',rid,'--repo',self.repo,
                     '--json','displayTitle,headSha,status,conclusion,databaseId']))
        if not matching_run([info],state['sha'],state['request_id'],state['runner'],state['profile']):
            raise RuntimeError('Run identity mismatch; refusing to download')
        print(f"Run {rid}: {info['status']} {info['conclusion']}")
        if info['status']!='completed': return
        dest=self.root/'Downloads'/rid; dest.mkdir(parents=True,exist_ok=True)
        # Logs can exist even if the build failed. Do not infer IPA success from a log download.
        run(['gh','run','download',rid,'--repo',self.repo,'--dir',str(dest)],capture=False)
        print(f'Downloaded actual artifacts to {dest}; conclusion={info["conclusion"]}')

def main():
    p=argparse.ArgumentParser(); p.add_argument('--root',type=pathlib.Path,default=pathlib.Path(__file__).resolve().parents[1]); p.add_argument('--repo',default='personroad/DerPlay'); p.add_argument('--verify',action='store_true'); a=p.parse_args()
    d=Deploy(a.root,a.repo)
    if a.verify: d.verify(); return
    while True:
        print('\n1 Intel quick | 2 Apple Silicon quick | 3 Status/download | 4 Verify | 5 Offline restore | 6 Intel full | 7 Apple Silicon full | 0 Exit')
        choice=input('> ').strip()
        try:
            if choice=='0': break
            if choice=='4': d.verify()
            elif choice=='5': d.restore()
            elif choice=='3': d.download()
            elif choice in MENUS:
                runner,profile=MENUS[choice]
                if input(f'Push verified source to {d.repo}/main and dispatch {profile} on {runner}? [y/N] ').lower()!='y': continue
                default=profile=='full'
                answer=input(f'Compile native CarLink Rust? [{"Y/n" if default else "y/N"}] ').lower()
                d.dispatch(runner,profile,default if not answer else answer=='y')
            else: print('Unknown option')
        except (OSError,ValueError,RuntimeError,subprocess.CalledProcessError) as e: print(f'ERROR: {e}')

if __name__=='__main__': main()
