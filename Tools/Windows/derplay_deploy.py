#!/usr/bin/env python3
"""Build002+ private handover deployment; no force push, no guessed run ID."""
import argparse, datetime, hashlib, json, pathlib, plistlib, re, shutil, subprocess, sys, tempfile, time, uuid, zipfile
import urllib.request

WORKFLOW = 'ios-build.yml'
MENUS = {'1': ('macos-26-intel', 'quick'), '2': ('macos-26', 'quick'),
         '6': ('macos-26-intel', 'full'), '7': ('macos-26', 'full')}
SELF_HOSTED = {'macos-26-intel': 'self-hosted-macos-intel', 'macos-26': 'self-hosted-macos-arm64'}

def run(args, cwd=None, capture=True, timeout=180):
    started=time.monotonic(); title=' '.join(str(x) for x in args[:3]); status='失败'
    print(f'  [{datetime.datetime.now().strftime("%H:%M:%S")}] 执行 {title}',flush=True)
    try:
        result = subprocess.run(args, cwd=cwd, check=True, text=True, encoding='utf-8', errors='replace',
                                stdout=subprocess.PIPE if capture else None, timeout=timeout)
        status='通过'; return result.stdout.strip() if capture else ''
    finally:
        print(f'  [{status}] {title} | {time.monotonic()-started:.1f}s',flush=True)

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
        # Mutable local request/Run ID history; never include in delivery SHA256SUMS.
        self.state = self.root/'Windows/deployment-state.json'

    def verify(self):
        sums=self.root/'SHA256SUMS.txt'
        if sums.is_file():
            started=time.monotonic(); count=0
            for line in sums.read_text(encoding='utf-8').splitlines():
                if not line.strip(): continue
                digest, sep, name=line.partition('  ')
                if not sep or not re.fullmatch(r'[0-9a-f]{64}',digest): raise RuntimeError('无效SHA256清单记录')
                file=(self.root/name).resolve()
                if file == self.state.resolve():
                    raise RuntimeError('交接清单打包错误：deployment-state.json 是运行记录，不应列入固定 SHA256 清单；请使用修正版交接包。')
                if self.root not in file.parents or not file.is_file() or sha256(file)!=digest:
                    raise RuntimeError(f'SHA256校验失败或文件缺失：{name}')
                count+=1
            if count==0: raise RuntimeError('SHA256清单为空')
            print(f'[通过] 交接包SHA256文件：{count}项 | {time.monotonic()-started:.1f}s')
        else: print('[提示] 无完整包SHA256清单，继续校验Bundle及部署清单。')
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
        print(f'[通过] {self.manifest["version"]} | Git提交 {sha} | Bundle分支 {branch}', flush=True)
        return sha, branch

    def restore(self):
        sha, branch = self.verify()
        self.workspace.parent.mkdir(parents=True,exist_ok=True)
        if not self.workspace.exists():
            run(['git','clone','-b',branch,str(self.bundle),str(self.workspace)],capture=False)
            run(['git','branch','-M','main'],cwd=self.workspace)
            run(['git','remote','remove','origin'],cwd=self.workspace)
        # Windows working trees cannot represent POSIX executable bits. This
        # local config does not change the index, tracked content or remote.
        if sys.platform == 'win32':
            run(['git','config','--local','core.filemode','false'],cwd=self.workspace)
        self.require_clean_workspace()
        current = run(['git','rev-parse','HEAD'],cwd=self.workspace)
        if current != sha:
            run(['git','fetch',str(self.bundle),f'refs/heads/{branch}'],cwd=self.workspace)
            run(['git','merge','--ff-only','FETCH_HEAD'],cwd=self.workspace)
        if run(['git','rev-parse','HEAD'],cwd=self.workspace) != sha:
            raise RuntimeError('Workspace HEAD does not match verified source commit')
        self.require_clean_workspace()
        print(f'[通过] 源码恢复路径：{self.workspace}', flush=True)
        return sha

    def require_clean_workspace(self):
        status = run(['git','status','--porcelain'],cwd=self.workspace)
        if status:
            summary = run(['git','diff','--summary'],cwd=self.workspace)
            staged = run(['git','diff','--cached','--summary'],cwd=self.workspace)
            raise RuntimeError(f'Workspace contains changes; not overwriting them\n{status}\n{summary}\n{staged}')

    def dispatch(self, runner, profile, carlink, xcode_cache=False):
        started=time.monotonic()
        print('[步骤 01/08] 校验交接包并恢复源码', flush=True)
        sha = self.restore()
        print('[步骤 02/08] 检查GitHub认证（不显示明文令牌）', flush=True)
        run(['gh','auth','status'],capture=False)
        print('[步骤 03/08] 检查远程仓库及origin', flush=True)
        remote=f'https://github.com/{self.repo}.git'
        remotes = run(['git','remote'],cwd=self.workspace).splitlines()
        if 'origin' not in remotes:
            run(['git','remote','add','origin',remote],cwd=self.workspace)
        elif run(['git','remote','get-url','origin'],cwd=self.workspace) != remote:
            raise RuntimeError('Existing origin differs from chosen repository; refusing to push')
        # No force, no deletion, no replacement of a divergent remote history.
        print('[步骤 04/08] 上传已验证源码（仅快进，不强制覆盖）', flush=True)
        run(['git','push','origin','HEAD:refs/heads/main'],cwd=self.workspace,capture=False,timeout=600)
        print('[步骤 05/08] 核对远端main与本地提交', flush=True)
        remote_head=run(['git','ls-remote','origin','refs/heads/main'],cwd=self.workspace).split()
        if not remote_head or remote_head[0]!=sha:
            raise RuntimeError('Remote head does not match verified source; dispatch cancelled')
        print('[步骤 06/08] 检查工作流是否存在', flush=True)
        # A newly pushed default branch may take a short time to register its workflow.
        for attempt in range(6):
            try:
                run(['gh','workflow','view',WORKFLOW,'--repo',self.repo,'--ref','main','--yaml']); break
            except subprocess.CalledProcessError:
                if attempt==5: raise
                time.sleep(5)
        request_id=uuid.uuid4().hex
        state={'repo':self.repo,'sha':sha,'request_id':request_id,'runner':runner,'profile':profile,'carlink':carlink,'xcode_cache':xcode_cache}
        self.state.write_text(json.dumps(state,indent=2),encoding='utf-8')
        print('[步骤 07/08] 提交编译任务', flush=True)
        run(['gh','workflow','run',WORKFLOW,'--repo',self.repo,'--ref','main','-f',f'runner={runner}',
             '-f',f'profile={profile}','-f',f'carlink_native={str(carlink).lower()}','-f',f'request_id={request_id}','-f',f'xcode_cache={str(xcode_cache).lower()}'],capture=False)
        print('[步骤 08/08] 匹配实际Run ID（提交+请求编号+Runner+模式）', flush=True)
        for _ in range(20):
            found=self.find_run(state)
            if found:
                print(f'任务已提交 | {self.manifest["version"]} | {runner} | {profile} | CarLink Rust={carlink} | Xcode CAS={xcode_cache} | 提交耗时 {time.monotonic()-started:.1f}s')
                print(f'https://github.com/{self.repo}/actions/runs/{found["databaseId"]}\n选择菜单3查看状态/下载；此处不是编译成功。'); return
            time.sleep(3)
        print('尚未查询到实际Run ID；请求已保存，菜单3可继续匹配。不要重复触发。')

    def find_run(self, state):
        if state['repo']!=self.repo: raise RuntimeError('Saved request belongs to a different repository')
        runs=json.loads(run(['gh','run','list','--repo',self.repo,'--workflow',WORKFLOW,'--branch','main',
                             '--event','workflow_dispatch','--limit','100','--json','databaseId,displayTitle,headSha,status,conclusion']))
        found=matching_run(runs,state['sha'],state['request_id'],state['runner'],state['profile'])
        if found:
            state['run_id']=found['databaseId']; self.state.write_text(json.dumps(state,indent=2),encoding='utf-8')
            print(f"Run ID {state['run_id']}：{found['status']} {found.get('conclusion','')}")
        return found

    def download(self, requested_id=None):
        # An explicit user-selected Run ID is verified against the selected repo,
        # not forced to match the latest local deployment (can recover older runs).
        state = None
        if requested_id:
            rid = str(requested_id).strip()
            if not re.fullmatch(r'[1-9][0-9]{0,19}', rid): raise ValueError('Run ID必须为正整数')
        else:
            if not self.state.exists(): raise RuntimeError('没有本地编译记录；请输入指定Run ID')
            state=json.loads(self.state.read_text(encoding='utf-8'))
            if state['repo']!=self.repo: raise RuntimeError('Saved request belongs to a different repository')
            if 'run_id' not in state and not self.find_run(state):
                print('尚未找到精确匹配的Run ID，请稍后通过菜单3查询。'); return
            rid=str(state['run_id'])
        info=json.loads(run(['gh','run','view',rid,'--repo',self.repo,
                     '--json','displayTitle,headSha,status,conclusion,databaseId']))
        if str(info['databaseId'])!=rid or (state and not matching_run([info],state['sha'],state['request_id'],state['runner'],state['profile'])):
            raise RuntimeError('Run identity mismatch; refusing to download')
        # REST metadata records actual attempt (same Run ID across reruns).
        # Failure is nonfatal; retain old-run and offline/mock compatibility.
        attempt_error = None
        try:
            detail=json.loads(run(['gh','api',f'repos/{self.repo}/actions/runs/{rid}']))
            if str(detail.get('id'))!=rid or detail.get('head_sha')!=info['headSha']:
                raise ValueError('Run attempt metadata identity mismatch')
            attempt=detail.get('run_attempt')
            if type(attempt) is not int or attempt<1: raise ValueError('Run attempt unavailable')
            info['run_attempt']=attempt
            info['created_at']=detail.get('created_at'); info['run_started_at']=detail.get('run_started_at')
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
            attempt_error=str(exc); info['run_attempt']=None
        print(f"Run Attempt：{info['run_attempt'] if info['run_attempt'] is not None else '未知'}")
        print(f"Run ID：{rid} | 状态：{info['status']} / {info['conclusion']} | Git：{info['headSha']}\n{info['displayTitle']}\nhttps://github.com/{self.repo}/actions/runs/{rid}")
        stamp=datetime.datetime.now().strftime('%Y%m%d-%H%M%S')+'-'+uuid.uuid4().hex[:6]
        dest=self.root/'Downloads'/rid/stamp; dest.mkdir(parents=True,exist_ok=False)
        (dest/'run-info.json').write_text(json.dumps(info,ensure_ascii=False,indent=2),encoding='utf-8')
        if attempt_error: (dest/'run-attempt-error.txt').write_text(attempt_error,encoding='utf-8')
        print('[步骤 01/05] 获取真实Job及各阶段状态')
        jobs=None
        try:
            jobs=fetch_jobs(self.repo,rid,info.get('run_attempt'))
            (dest/'jobs.json').write_text(json.dumps(jobs,ensure_ascii=False,indent=2),encoding='utf-8')
            if jobs.get('total_count',0)>len(jobs.get('jobs',[])): print('[警告] Job记录超过单页范围，仅保存了第一页。')
            for job in jobs.get('jobs',[]):
                print(f"  Job {job['id']} | {job['name']} | {job['status']} / {job.get('conclusion')} | {job.get('started_at')} → {job.get('completed_at')} | API Job时间字段（非实际编译耗时）")
                for step in job.get('steps',[]): print(f"    {step.get('number','?')} {step.get('name','?')} | {step.get('status','?')} / {step.get('conclusion')} | {step.get('started_at')} → {step.get('completed_at')} | 耗时 {duration(step.get('started_at'),step.get('completed_at'))}")
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
            (dest/'jobs-error.txt').write_text(str(exc),encoding='utf-8'); print(f'[警告] Job状态获取失败：{exc}')
        report=queue_report(info,jobs or {},diagnostic_messages(self.repo,jobs or {}),github_status())
        (dest/'timing-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
        print_queue_report(report)
        complete=info['status']=='completed'
        if not complete:
            print('任务尚未结束：下载目前已上传的产物和已完成Job日志，生成阶段性日志ZIP；未完成部分请在结束后再次下载。')
        print('[步骤 02/05] 下载已上传产物（独立于原始日志）')
        artifacts=[]
        try:
            listing=json.loads(run(['gh','api',f'repos/{self.repo}/actions/runs/{rid}/artifacts?per_page=100']))
            (dest/'artifacts.json').write_text(json.dumps(listing,indent=2),encoding='utf-8')
            if listing.get('total_count',0)>len(listing.get('artifacts',[])): print('[警告] Artifacts超过单页范围。')
            names=[x['name'] for x in listing.get('artifacts',[]) if not x.get('expired') and re.fullmatch(r'[A-Za-z0-9_.-]+',x.get('name','')) and x['name'] not in ('.','..','DerPlay-carlink-static')]
            if not names: print('[提示] 无可下载IPA/日志产物，继续独立获取原始日志。')
            for name in dict.fromkeys(names):
                try:
                    target=dest/'Artifacts'/name
                    download_artifact(['gh','run','download',rid,'--repo',self.repo,'--name',name], target,
                                      dest/(f'artifact-{name}-attempts.txt'))
                    artifacts.append(name); print(f'[通过] 产物 {name} → {target}')
                except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
                    print(f'[警告] 产物 {name} 下载失败：{exc}')
                    (dest/(f'artifact-{name}-error.txt')).write_text(str(exc),encoding='utf-8')
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
            (dest/'artifacts-error.txt').write_text(str(exc),encoding='utf-8'); print(f'[警告] 无法列出产物：{exc}；尝试普通下载。')
            try:
                download_artifact(['gh','run','download',rid,'--repo',self.repo], dest/'Artifacts',
                                  dest/'artifact-fallback-attempts.txt')
                artifacts.append('all (fallback)')
            except (OSError, RuntimeError, subprocess.SubprocessError) as err:
                (dest/'artifact-download-error.txt').write_text(str(err),encoding='utf-8'); print(f'[警告] 产物下载失败：{err}')
        print('[步骤 03/05] 独立获取GitHub原始文本日志' if complete else '[步骤 03/05] Run尚未结束，暂不请求整次原始文本日志')
        raw_text=complete and download_stream(['gh','run','view',rid,'--repo',self.repo,'--log'],dest/'run-raw.log',valid_text)
        print('[步骤 04/05] 独立获取GitHub API日志ZIP并校验非空' if complete else '[步骤 04/05] 暂不请求整次日志ZIP，改为获取已完成Job日志')
        raw_zip=complete and download_stream(['gh','api',f'repos/{self.repo}/actions/runs/{rid}/logs'],dest/'run-raw.zip',valid_zip)
        if not (raw_text or raw_zip):
            print('[警告] Run级日志不可用，尝试已完成Job的独立日志接口；即使失败仍保留Job状态。')
            for job in (jobs or {}).get('jobs',[]):
                jid=str(job.get('id',''))
                if re.fullmatch(r'[1-9][0-9]*',jid) and job.get('status')=='completed':
                    download_stream(['gh','api',f'repos/{self.repo}/actions/jobs/{jid}/logs'],dest/f'job-{jid}.log',valid_text)
        print('[步骤 05/05] 校验IPA并汇总实际下载结果')
        ipas=[]
        for ipa in (dest/'Artifacts').rglob('*.ipa'):
            try:
                verify_ipa(ipa, expected_commit=info.get("headSha")); ipas.append(str(ipa)); print(f'[通过] IPA校验 {ipa.name} | {ipa.stat().st_size:,} bytes | {ipa}')
            except (ValueError,OSError,TypeError,plistlib.InvalidFileException,zipfile.BadZipFile) as exc:
                print(f'[警告] IPA不可用：{ipa}：{exc}')
                ipa.with_name(ipa.name+'.error.txt').write_text(str(exc),encoding='utf-8')
        summary={'run_id':rid,'run_attempt':info.get('run_attempt'),'status':info['status'],'partial':not complete,'conclusion':info['conclusion'],'artifact_downloads':artifacts,'raw_text':raw_text,'raw_zip':raw_zip,'jobs_saved':jobs is not None,'verified_ipas':ipas}
        summary['timing_report']='timing-report.json'
        (dest/'download-summary.json').write_text(json.dumps(summary,ensure_ascii=False,indent=2),encoding='utf-8')
        print(f'{"最终" if complete else "阶段性"}工作流结果：{info["status"]}/{info["conclusion"]}；校验通过的IPA：{len(ipas)}；原始日志文本/ZIP：{raw_text}/{raw_zip}；Job状态：{jobs is not None}')
        if not ipas: print('未取得有效IPA。请将日志及Job状态交给开发者，不要视作编译成功。')
        elif not complete or info['conclusion']!='success': print('存在正式IPA，但工作流未全部通过；仅供诊断，不代表完整验收。')
        else: print('工作流成功且IPA校验通过；仍为未签名产物，尚不代表真机验收。')
        print(f'文件保存目录：{dest}\n文件清单：')
        for file in sorted(dest.rglob('*')):
            if file.is_file(): print(f'  {file.relative_to(dest)} | {file.stat().st_size:,} bytes')
        self.archive_logs(dest, info, stamp)
        return dest

    def archive_logs(self, dest, info, stamp):
        """One verified log ZIP in the launcher directory; never include IPA/static library binaries."""
        rid=str(info['databaseId'])
        version=self.manifest.get('version','') if info.get('headSha')==self.manifest.get('sourceCommit') else ''
        version=version.replace(' ','-') if re.fullmatch(r'(?:DerPlay)?[0-9]+\.[0-9]+\.[0-9]+(?: ?Build|bulid)[0-9]+',version) else 'HistoricalRun'
        m=re.match(r'^DerPlay \((quick|full), (macos-26(?:-intel)?|self-hosted-macos-(?:intel|arm64))\)',info.get('displayTitle',''))
        mode=('-'+('Intel' if m[2].endswith('intel') else 'AppleSilicon')+'-'+m[1].capitalize()) if m else ''
        phase='-Partial' if info.get('status') and info['status']!='completed' else ''
        attempt=f"-Attempt{info['run_attempt']}" if info.get('run_attempt') else ''
        prefix=version if re.fullmatch(r'(?:DerPlay)?[0-9]+\.[0-9]+\.[0-9]+(?:Build|bulid)[0-9]+',version) else f'DerPlay-{version}'
        target=self.root/f'{prefix}{mode}-{rid}{attempt}-{stamp}{phase}-Logs.zip'
        return archive_logs(dest,target)


def archive_logs(dest,target):
    # Keep originals and never replace an existing archive, including on repeat downloads.
    files=[p for p in sorted(dest.rglob('*')) if p.is_file() and not p.is_symlink()
           and p.suffix.lower() not in {'.ipa','.a','.dylib','.xcframework'}]
    if not files: raise RuntimeError('没有可压缩的日志；保留下载目录')
    names=[p.relative_to(dest).as_posix() for p in files]
    if target.exists(): raise RuntimeError(f'日志ZIP已存在，拒绝覆盖：{target}')
    temp=target.with_name(target.name+'.part')
    try:
        with zipfile.ZipFile(temp,'x',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
            for p,n in zip(files,names): z.write(p,n)
        with zipfile.ZipFile(temp) as z:
            if z.namelist()!=names or z.testzip() is not None or any(z.getinfo(n).file_size!=p.stat().st_size for p,n in zip(files,names)):
                raise RuntimeError('日志ZIP完整性校验失败')
        temp.rename(target)
    except (OSError,ValueError,RuntimeError,zipfile.BadZipFile) as exc:
        if temp.exists(): temp.unlink()
        raise RuntimeError(f'日志压缩失败，原始文件仍保存在 {dest}：{exc}') from exc
    print(f'[通过] 日志已自动压缩并校验：{target.name} | {target.stat().st_size:,} bytes | {len(files)}个文件')
    print(f'日志ZIP完整路径：{target}\n请直接上传此ZIP；IPA仍单独保存在下载目录。')
    return target


def fetch_jobs(repo, rid, attempt=None):
    # Historical runs retain original route when attempt metadata is unavailable.
    base=f'repos/{repo}/actions/runs/{rid}'
    if type(attempt) is int and attempt>0: base+=f'/attempts/{attempt}'
    return json.loads(run(['gh','api',base+'/jobs?per_page=100'],timeout=30))


def github_status():
    # Public official Statuspage, no repo or account data sent. Failure is nonfatal.
    try:
        req=urllib.request.Request('https://www.githubstatus.com/api/v2/summary.json',headers={'User-Agent':'DerPlay-CI-Diagnostics/256'})
        with urllib.request.urlopen(req,timeout=5) as response:
            data=json.load(response)
        actions=[{'name':c.get('name'),'status':c.get('status')} for c in data.get('components',[]) if 'actions' in str(c.get('name','')).lower()]
        return {'source':'GitHub Status (global only)','status':data.get('status',{}),'actions':actions,'incidents':[{'name':i.get('name'),'status':i.get('status'),'impact':i.get('impact')} for i in data.get('incidents',[])]}
    except (OSError,ValueError,TypeError) as e:
        return {'source':'GitHub Status (global only)','error':str(e)}


def diagnostic_messages(repo, listing):
    # Check-run summaries are GitHub-provided evidence, not inferred from a queue delay.
    result={}; requests=0
    for job in listing.get('jobs',[]):
        if job.get('status') not in ('queued','waiting','pending','requested') and job.get('conclusion') not in ('failure','cancelled','timed_out','startup_failure','action_required'):
            continue
        url=str(job.get('check_run_url',''))
        m=re.fullmatch(r'https://api\.github\.com/repos/'+re.escape(repo)+r'/check-runs/([1-9][0-9]*)',url,re.I)
        if not m or requests>=4: continue
        requests+=1
        try:
            check=json.loads(run(['gh','api',f'repos/{repo}/check-runs/{m[1]}'],timeout=12))
            output=check.get('output') or {}
            message='\n'.join(str(output.get(k) or '') for k in ('title','summary'))
            if output.get('annotations_count'):
                try:
                    annotations=json.loads(run(['gh','api',f'repos/{repo}/check-runs/{m[1]}/annotations?per_page=30'],timeout=12))
                    message+='\n'+'\n'.join(str(x.get('message','')) for x in annotations if isinstance(x,dict))
                except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):pass
            result[str(job.get('id'))]=message[:4000]
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
            pass
    return result


def instant(value):
    try:
        dt=datetime.datetime.fromisoformat(value.replace('Z','+00:00'))
        return dt if dt.tzinfo else None
    except (ValueError,AttributeError,TypeError):return None


def elapsed(start,end):
    return round((end-start).total_seconds(),1) if start is not None and end is not None and end>=start else None


def queue_reason(job, message):
    status=job.get('status'); conclusion=job.get('conclusion'); m=message.casefold()
    # Only explicit platform evidence can confirm an abnormal reason.
    for phrases,code,label in [
        (('capacity constraints','insufficient capacity','capacity shortage'),'capacity','平台提示Runner容量不足'),
        (('spending limit','billing limit','payment failed','account is past due'),'billing','平台提示账户额度或费用限制'),
        (('waiting for concurrency','concurrency limit reached','blocked by concurrency'),'concurrency','平台提示并发限制'),
        (('was not acquired by runner','failed to acquire a runner','runner was not acquired'),'allocation','平台提示Runner分配失败')]:
        if any(x in m for x in phrases):return code,label
    if status in ('queued','requested','pending'):
        return 'queued','等待Runner/调度；具体原因平台未公开'
    if status=='waiting':return 'waiting','等待执行条件或审批；具体原因平台未公开'
    if conclusion=='timed_out':return 'timeout','平台报告超时；需查看具体阶段日志'
    if status=='in_progress':return 'running','任务执行中' if job.get('runner_name') or job.get('runner_id') else '平台报告执行中，Runner身份未公开'
    if status=='completed':return str(conclusion or 'unknown'),'任务结束：'+str(conclusion or '未知')
    return 'unknown','平台未提供具体原因'


def queue_report(info, listing, messages=None, platform=None, now=None):
    now=now or datetime.datetime.now(datetime.timezone.utc)
    messages=messages or {}; jobs=listing.get('jobs',[]); records=[]
    # Current single-Mac graph has known dependencies; old runs have unknown graph.
    def find(prefix):return next((j for j in jobs if str(j.get('name','')).startswith(prefix)),None)
    pre=find('01 · Ubuntu 平台无关预检'); mac=find('02 · 统一 macOS 编译与回归'); final=find('03 · Ubuntu 最终验收汇总')
    unified=pre is not None and (mac is not None or final is not None)
    for job in jobs:
        steps=job.get('steps') or []; status=job.get('status'); conclusion=job.get('conclusion')
        starts=[instant(x.get('started_at')) for x in steps if x.get('conclusion')!='skipped' and x.get('status') in ('in_progress','completed')]
        starts=[x for x in starts if x is not None]
        # A queued Job's started_at may be its scheduling time. Never count it as execution.
        first=min(starts) if starts and status not in ('queued','waiting','pending','requested') else None
        end=instant(job.get('completed_at')) if status=='completed' else now
        run_seconds=elapsed(first,end)
        if first is None and status in ('queued','waiting','pending','requested'):run_seconds=0
        origin=instant(job.get('created_at')); basis='job.created_at 至首个执行步骤（可能含调度初始化）' if origin else None
        if job is mac and unified and pre.get('conclusion')=='success':
            dep=instant(pre.get('completed_at'))
            if dep is not None:
                origin=max(dep,origin) if origin else dep; basis='Ubuntu预检完成/Job创建至首个执行步骤（调度等待估算）'
        elif job is final and unified and mac is not None:
            dep=instant(mac.get('completed_at'))
            if dep is not None:
                origin=max(dep,origin) if origin else dep; basis='Mac结束/Job创建至首个执行步骤（调度等待估算）'
        elif job is pre and not origin and info.get('run_attempt')==1:
            origin=instant(info.get('created_at')); basis='Run创建至首个执行步骤（调度等待估算）'
        # API might provide only scheduling started_at; valid for elapsed queued observation,
        # not necessarily true queue entry. No inference for completed jobs without a known boundary.
        if origin is None and status in ('queued','waiting','pending','requested'):
            origin=instant(job.get('started_at')); basis='Job API started_at 至当前（等待观察值，非精确排队起点）' if origin else None
        wait=elapsed(origin,first or end) if first or status in ('queued','waiting','pending','requested') else None
        if conclusion=='skipped':wait=run_seconds=None
        message=messages.get(str(job.get('id')),'')
        code,label=queue_reason(job,message)
        records.append({'id':job.get('id'),'name':job.get('name'),'status':status,'conclusion':conclusion,'labels':job.get('labels') or [],'runner_id':job.get('runner_id'),'runner_name':job.get('runner_name'),'queue_estimate_s':wait,'queue_basis':basis if wait is not None else None,'execution_s':run_seconds,'execution_basis':'首个实际步骤至Job结束/当前','reason_code':code,'reason':label,'platform_message':message or None,'long_wait':wait is not None and wait>=600 and status in ('queued','waiting','pending','requested'),'steps':[{'name':x.get('name'),'status':x.get('status'),'conclusion':x.get('conclusion'),'elapsed_s':elapsed(instant(x.get('started_at')),instant(x.get('completed_at')) if x.get('status')=='completed' else now) if x.get('status') in ('in_progress','completed') and x.get('conclusion')!='skipped' else None} for x in steps]})
    mac_records=[r for r in records if r['name']=='02 · 统一 macOS 编译与回归' or any('macos' in str(x).lower() for x in r['labels'])]
    # For old parallel workflows these are job-seconds, not wall-clock sums.
    def sum_known(rows,k):return round(sum(r[k] for r in rows),1) if rows and all(r[k] is not None for r in rows) else None
    run_origin=instant(info.get('created_at')) if info.get('run_attempt')==1 else instant(info.get('run_started_at'))
    complete_times=[instant(j.get('completed_at')) for j in jobs]; complete_times=[x for x in complete_times if x]
    wall=elapsed(run_origin,max(complete_times) if complete_times and info.get('status')=='completed' else now) if info.get('status')!='completed' or complete_times else None
    return {'observed_at':now.isoformat(),'status':info.get('status'),'attempt':info.get('run_attempt'),'unified_mac_graph':unified,'jobs_complete':bool(listing) and listing.get('total_count',len(jobs))==len(jobs),'mac_jobs':len(mac_records),'mac_queue_job_seconds_estimate':sum_known(mac_records,'queue_estimate_s'),'mac_execution_job_seconds':sum_known(mac_records,'execution_s'),'workflow_wall_seconds_estimate':wall,'notes':'排队为可观察时间戳估算，历史并行Job之和非墙钟时间；未公开字段为null；全球状态不证明本次原因。','jobs':records,'github_status':platform or {}}


def print_queue_report(report):
    def fmt(value):return '未知' if value is None else str(datetime.timedelta(seconds=int(value)))
    print(f'\n[调度诊断] Mac Job {report["mac_jobs"]} | 排队估算 {fmt(report["mac_queue_job_seconds_estimate"])} | 实际执行 {fmt(report["mac_execution_job_seconds"])}')
    for j in report['jobs']:
        print(f'  {j["name"]} | Runner：{j["runner_name"] or "/".join(j["labels"]) or "未公开"} | {j["reason"]} | 等待 {fmt(j["queue_estimate_s"])} | 执行 {fmt(j["execution_s"])}')
        if j['queue_basis']: print('    时间依据：'+j['queue_basis'])
        if j['long_wait']:print('    [提示] 已观察到长期等待；未取得明确容量/并发/费用证据时不推断原因。')
        for x in j['steps']:
            if x['elapsed_s'] is not None:print(f'    {x["name"]}：{fmt(x["elapsed_s"])} | {x["status"]}/{x["conclusion"]}')
    print('工作流墙钟耗时估算：'+fmt(report['workflow_wall_seconds_estimate']))
    gs=report['github_status'];print('GitHub官方全球状态：'+str(gs.get('error') or gs.get('status') or '未知')+'；Actions组件：'+str(gs.get('actions',[])))
    for incident in gs.get('incidents',[]):print('  官方事件：'+str(incident.get('name'))+' / '+str(incident.get('status')))
    print(report['notes'])


def live_status(repo,rid):
    detail=json.loads(run(['gh','api',f'repos/{repo}/actions/runs/{rid}'],timeout=30))
    if str(detail.get('id'))!=rid:raise RuntimeError('Run identity mismatch')
    info={k:detail.get(k) for k in ('created_at','run_started_at','run_attempt','status','conclusion')}
    jobs=fetch_jobs(repo,rid,info['run_attempt'])
    print_queue_report(queue_report(info,jobs,diagnostic_messages(repo,jobs),github_status()))
    return info['status']


def duration(start,end):
    try:
        return f'{(datetime.datetime.fromisoformat(end.replace("Z","+00:00"))-datetime.datetime.fromisoformat(start.replace("Z","+00:00"))).total_seconds():.0f}s'
    except (AttributeError,ValueError,TypeError): return '未结束/未执行'


def valid_text(path):
    if not path.stat().st_size: return False
    with path.open('rb') as f: head=f.read(4096).strip().lower()
    return bool(head) and not head.startswith((b'log not found',b'gh: ',b'{"message":',b'<!doctype html',b'<html'))


def valid_zip(path):
    try:
        with zipfile.ZipFile(path) as z: return any(not x.is_dir() and x.file_size>0 for x in z.infolist()) and z.testzip() is None
    except (OSError,zipfile.BadZipFile,RuntimeError): return False


def download_artifact(args, target, evidence, attempts=3):
    """Retry in fresh directories. Never treat a partial download as complete."""
    target.parent.mkdir(parents=True,exist_ok=True)
    for attempt in range(1, attempts+1):
        with tempfile.TemporaryDirectory(prefix='artifact-',dir=target.parent) as tmp:
            try:
                result=subprocess.run([*args,'--dir',tmp],capture_output=True,text=True,
                                      encoding='utf-8',errors='replace',timeout=600,check=True)
                entries=list(pathlib.Path(tmp).iterdir())
                if not entries: raise RuntimeError('artifact download returned no files')
                if target.exists():
                    # Fallback may encounter already verified named artifacts;
                    # never overwrite their contents.
                    if any((target/f.name).exists() for f in entries):
                        raise RuntimeError('artifact target already contains files; refusing overwrite')
                target.mkdir(parents=True,exist_ok=True)
                for f in entries: shutil.move(str(f),str(target/f.name))
                with evidence.open('a',encoding='utf-8') as log:
                    log.write(f'attempt={attempt} exit=0\nstdout:\n{result.stdout}\nstderr:\n{result.stderr}\n')
                return
            except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
                with evidence.open('a',encoding='utf-8') as log:
                    log.write(f'attempt={attempt} {exc}\nstdout:\n{getattr(exc,"stdout",None)}\nstderr:\n{getattr(exc,"stderr",None)}\n')
                if attempt==attempts: raise
                print(f'[警告] 产物下载失败（{attempt}/{attempts}），重试：{exc}',flush=True)
                time.sleep(attempt)


def download_stream(args, path, validator):
    """Keep binary stdout separate from diagnostics; never treat empty ZIP as success."""
    temp=path.with_name(path.name+'.part'); err=path.with_name(path.name+'.stderr.txt')
    try:
        with temp.open('wb') as out,err.open('wb') as errors:
            r=subprocess.run(args,stdout=out,stderr=errors,timeout=180,check=False)
        if r.returncode!=0 or not validator(temp):
            raise RuntimeError(f'退出码 {r.returncode}，或响应为空/无效')
        temp.replace(path)
        if err.stat().st_size==0: err.unlink()
        print(f'[通过] {path.name} | {path.stat().st_size:,} bytes');return True
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
        if temp.exists(): temp.replace(path.with_name(path.name+'.invalid'))
        print(f'[警告] {path.name}：{exc}')
        path.with_name(path.name+'.error.txt').write_text(str(exc),encoding='utf-8')
        return False


def verify_ipa(path, expected_commit=None):
    manifest=path.parent/'SHA256.txt'
    if not manifest.is_file(): raise ValueError('缺少SHA256.txt')
    pairs=[line.split(maxsplit=1) for line in manifest.read_text(encoding='utf-8').splitlines() if line.strip()]
    expected=[row[0] for row in pairs if len(row)==2 and row[1].lstrip('*')==path.name]
    if len(expected)!=1 or expected[0].lower()!=sha256(path): raise ValueError('SHA256不匹配')
    with zipfile.ZipFile(path) as z:
        main='Payload/DerPlay.app/'
        widget=main+'PlugIns/ProjectionWidget.appex/Info.plist'
        if z.testzip() is not None or not {main+'DerPlay',main+'Info.plist',widget}.issubset(z.namelist()):
            raise ValueError('IPA损坏或缺少App/Widget成员')
        with z.open(main+'DerPlay') as binary: magic=binary.read(4).hex()
        if magic not in {'cffaedfe','feedfacf','cefaedfe','feedface','cafebabe','bebafeca','cafebabf','bfbafeca'}:
            raise ValueError('主可执行文件不是Mach-O格式')
        app=plistlib.loads(z.read(main+'Info.plist')); ext=plistlib.loads(z.read(widget))
        version=app.get('CFBundleShortVersionString','');build=app.get('CFBundleVersion','')
        if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+',version) or not re.fullmatch(r'[1-9][0-9]*',build) or app.get('CFBundleIdentifier')!='com.derplay.app' or ext.get('CFBundleIdentifier')!='com.derplay.app.ProjectionWidget' or ext.get('CFBundleShortVersionString')!=version or ext.get('CFBundleVersion')!=build or path.name not in ({f'DerPlay{version}bulid{int(build):03d}.ipa'} if int(build) >= 255 else {f'DerPlay{int(build):03d}.ipa'} if int(build) >= 253 else {f'{version}Build{int(build):03d}.ipa'} if int(build) >= 251 else {f'DerPlay-{version}-Build{int(build):03d}-unsigned.ipa', f'{version}Build{int(build):03d}.ipa'}):
            raise ValueError('IPA名称、App/Widget身份或版本不匹配')
        if int(build)>=251 and expected_commit and app.get('DerPlaySourceCommit') != expected_commit:
            raise ValueError('IPA内嵌Git提交与选定Run不一致')


def main():
    for stream in (sys.stdout,sys.stderr):
        if hasattr(stream,'reconfigure'): stream.reconfigure(errors='replace',line_buffering=True)
    p=argparse.ArgumentParser(); p.add_argument('--root',type=pathlib.Path,default=pathlib.Path(__file__).resolve().parents[1]); p.add_argument('--repo',default='personroad/DerPlay'); p.add_argument('--verify',action='store_true'); p.add_argument('--self-hosted',action='store_true',help='explicitly select dedicated private-repo macOS runner'); modes=p.add_mutually_exclusive_group(); modes.add_argument('--status-only',metavar='RUN_ID'); modes.add_argument('--watch-run',metavar='RUN_ID'); a=p.parse_args()
    d=Deploy(a.root,a.repo)
    if a.verify: d.verify(); return
    if a.status_only or a.watch_run:
        rid=a.status_only or a.watch_run
        if not re.fullmatch(r'[1-9][0-9]{0,19}',rid):p.error('Run ID必须为正整数')
        try:
            while True:
                status=live_status(d.repo,rid)
                if not a.watch_run or status=='completed':break
                time.sleep(30)
        except KeyboardInterrupt:print('已停止本地查询；没有取消远程任务。')
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
            print(f'[错误] 状态查询失败：{exc}；没有取消或重新提交远程任务。'); return 1
        return
    print('请确保已安装 Python 3、Git、GitHub CLI；首次登录使用 gh auth login / gh auth setup-git。')
    while True:
        print(f"\n{'='*64}\nDerPlay 一键编译与部署 | {d.manifest['version']} | {d.repo}\n{'='*64}\n[1] Intel 快速编译（正式IPA + 独立基础验证）\n[2] Apple Silicon 快速编译（正式IPA + 独立基础验证）\n[3] 查看编译进度 / 下载IPA及自动打包日志到脚本目录\n[4] 校验交接Bundle完整性\n[5] 离线恢复源码（不上传）\n[6] Intel 完整编译（另含F04全组回归）\n[7] Apple Silicon 完整编译（另含F04全组回归）\n[0] 退出\n{'='*64}")
        try:
            choice=input('请输入操作编号：').strip()
            if choice=='0': break
            if not choice: continue
            if choice=='4': d.verify()
            elif choice=='5': d.restore()
            elif choice=='3': d.download(input('请输入Run ID（直接回车使用本地最近一次编译）：').strip() or None)
            elif choice in MENUS:
                runner,profile=MENUS[choice]
                if a.self_hosted: runner=SELF_HOSTED[runner]; print('[提示] 显式自托管Mac：需专用私有仓库Runner及derplay标签；不自动回退。')
                print(f'目标：{d.repo}/main | Runner：{runner} | 模式：{profile}；不会删除或强推远端分支。')
                if input('确认上传并触发编译？[y/N] ').strip().lower() not in ('y','yes'): continue
                default=profile=='full'
                answer=input(f'编译本地CarLink Rust（启用后在同一Mac编译静态库及链接）？[{"Y/n" if default else "y/N"}] ').strip().lower()
                if answer not in ('','y','yes','n','no'): print('输入无效，已取消本次提交。');continue
                cache=input('启用Xcode CAS编译缓存（首次诊断建议关闭）？[y/N] ').strip().lower()
                if cache not in ('','y','yes','n','no'): print('输入无效，已取消本次提交。');continue
                d.dispatch(runner,profile,default if not answer else answer in ('y','yes'),cache in ('y','yes'))
            else: print('[提示] 请输入菜单中的数字；CMD命令需退出菜单后执行。')
        except (KeyboardInterrupt,EOFError): print('已结束当前工具。');break
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as e:
            print(f'[错误] {e}\n请检查工具安装、网络、gh登录或远端分支；保留本地状态，不自动重复提交。菜单3可输入Run ID恢复日志。')

if __name__=='__main__': sys.exit(main())
