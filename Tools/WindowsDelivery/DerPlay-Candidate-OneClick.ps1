# Windows PowerShell 5.1+ / Git / GitHub CLI. Menu 1 authorizes a candidate-only branch push and CI dispatch.
# Never force-push, merge, publish, sign, or install. Save as UTF-8 with BOM for Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$m = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'manifest.json') | ConvertFrom-Json
$bundle = Join-Path $root $m.bundle
$targetBranch = [string]$m.branch
# Build138 follows the existing maintenance candidate ref by fast-forward; never accept develop/main/master.
if ($m.candidateOnly -ne $true -or $m.release -ne $false -or $m.stableBranch -cne 'develop' -or
    $targetBranch -cne 'takeover/build135-maintenance' -or
    $m.build -ne 138 -or $m.commit -cnotmatch '^[0-9a-f]{40}$' -or $m.tree -cnotmatch '^[0-9a-f]{40}$' -or
    $m.stableCommit -cnotmatch '^[0-9a-f]{40}$' -or $m.repository -cne 'personroad/DerPlay' -or
    $m.bundle -cne 'History/derplay.bundle' -or @($m.workflows).Count -ne 1 -or $m.workflows[0] -cne 'ios-build.yml' -or
    @($m.resultWorkflows).Count -ne 1 -or $m.resultWorkflows[0] -cne 'ios-build.yml') { throw '候选清单不合法，禁止部署' }
$targetRef = "refs/heads/$targetBranch"
function Check-Exit([string]$task) { if ($LASTEXITCODE -ne 0) { throw "$task 失败（退出码 $LASTEXITCODE）" } }
function Verify-Package {
    foreach ($line in (Get-Content -Encoding UTF8 -LiteralPath (Join-Path $root 'SHA256.txt'))) {
        if ($line -notmatch '^([a-f0-9]{64})  (.+)$') { throw "校验清单格式错误：$line" }
        $expected = $Matches[1]; $relative = $Matches[2]
        $file = Join-Path $root $relative
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "缺少文件：$relative" }
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant() -ne $expected) { throw "文件 SHA256 不一致：$relative" }
    }
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $bundle).Hash.ToLowerInvariant() -ne $m.bundleSHA256) { throw 'Git Bundle 校验失败' }
    Write-Host '通过：交付包完整性校验。' -ForegroundColor Green
}
function Restore-Source([string]$destination) {
    if (Test-Path -LiteralPath $destination) { throw '目标目录已存在，为保护本地文件，不覆盖。' }
    Get-Command git | Out-Null
    & git clone --config core.autocrlf=false --branch $targetBranch -- $bundle $destination; Check-Exit '恢复 Git Bundle'
    $head = (& git -C $destination rev-parse HEAD).Trim(); Check-Exit '读取 HEAD'
    $tree = (& git -C $destination rev-parse 'HEAD^{tree}').Trim(); Check-Exit '读取源码树'
    if ($head -ne $m.commit -or $tree -ne $m.tree) { throw '源码提交或源码树与清单不一致' }
    & git -C $destination fetch --no-tags $bundle '+refs/remotes/origin/*:refs/remotes/origin/*'; Check-Exit '恢复历史远端引用'
    $stable = (& git -C $destination rev-parse refs/remotes/origin/develop).Trim(); Check-Exit '读取保留的稳定基线'
    if ($stable -cne $m.stableCommit) { throw '稳定基线与交付清单不一致' }
    & git -C $destination fsck --full; Check-Exit 'Git 历史完整性'
    & git -C $destination remote set-url origin "https://github.com/$($m.repository).git"; Check-Exit '配置远端地址（不联网）'
    Write-Host "通过：源码及完整 Git 历史已恢复至 $destination" -ForegroundColor Green
}
# A transport failure may occur after the remote has committed the update.
# Always reconcile the exact remote ref before retrying or dispatching.
function Get-CandidateRemoteHead([string]$url) {
    $remote = @(& git -c http.version=HTTP/1.1 ls-remote --heads $url $targetRef)
    Check-Exit '检查远端候选分支（无法确认时禁止继续）'
    if ($remote.Count -eq 0) { return $null }
    if ($remote.Count -ne 1) { throw '远端候选引用结果异常' }
    $fields = $remote[0] -split '\s+'
    if ($fields.Count -ne 2 -or $fields[0] -cnotmatch '^[0-9a-f]{40}$' -or $fields[1] -cne $targetRef) { throw '远端候选引用身份异常' }
    return [string]$fields[0]
}
function Push-CandidateSafely([string]$work, [string]$url, [string]$head) {
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $remoteHead = Get-CandidateRemoteHead $url
        if ($remoteHead -ceq $head) {
            Write-Host '远端已是精确目标提交，无需重复上传。' -ForegroundColor Green
            return
        }
        if ($remoteHead) {
            & git -c http.version=HTTP/1.1 -C $work fetch --no-tags $url $targetRef
            Check-Exit '读取远端候选分支'
            $fetchedHead = (& git -C $work rev-parse FETCH_HEAD).Trim()
            Check-Exit '读取远端候选提交'
            & git -C $work merge-base --is-ancestor $fetchedHead $head
            Check-Exit '候选分支存在不兼容更新，拒绝推送'
        }
        Write-Host "候选普通推送：第 $attempt/3 次（HTTP/1.1）"
        & git -c http.version=HTTP/1.1 -C $work push $url "${head}:$targetRef"
        $pushExit = $LASTEXITCODE
        # Never infer success from the push output, including Everything up-to-date.
        $actual = Get-CandidateRemoteHead $url
        if ($actual -ceq $head) {
            Write-Host "远端精确提交确认通过（推送退出码 $pushExit）。" -ForegroundColor Green
            return
        }
        if ($pushExit -eq 0) { throw '推送返回成功，但远端提交不符，停止触发编译' }
        if ($attempt -eq 3) { throw "候选推送三次后仍未达到目标提交（最后退出码 $pushExit）。请检查网络后重试菜单 1；不会强推。" }
        Write-Host "推送退出码 $pushExit，远端未到达目标；将重新检查祖先关系后重试。" -ForegroundColor Yellow
        Start-Sleep -Seconds (3 * $attempt)
    }
}
function Get-LatestRun([string]$flow) {
    $raw = & gh run list --repo $m.repository --workflow $flow --branch $targetBranch --commit $m.commit --limit 30 --json databaseId,headSha,headBranch,status,conclusion,createdAt,workflowName,event
    Check-Exit "查询工作流 $flow"
    $runs = @(($raw -join "`n") | ConvertFrom-Json | Where-Object { $_.headSha -ceq $m.commit -and $_.headBranch -ceq $targetBranch -and $_.event -ceq 'workflow_dispatch' } | Sort-Object createdAt -Descending)
    if ($runs.Count -eq 0) { return $null }
    return $runs[0]
}
function Verify-IPAs([string]$destination) {
    Get-ChildItem -LiteralPath $destination -Recurse -Filter '*.ipa' -File | ForEach-Object {
        $ipa = $_
        if ($ipa.Name -cne "DerPlay-Build$($m.build)-unsigned.ipa") { throw "IPA 名称与构建编号不一致：$($ipa.Name)" }
        $sums = @('IPA-SHA256.txt','SHA256.txt') | ForEach-Object { Join-Path $ipa.DirectoryName $_ } | Where-Object { Test-Path -LiteralPath $_ }
        if (-not $sums) { throw "IPA 缺少校验清单：$($ipa.FullName)" }
        $hash = (Get-FileHash -LiteralPath $ipa.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $expected = (Get-Content -LiteralPath ($sums | Select-Object -First 1) | Select-Object -First 1) -split '\s+'
        if ($hash -ne $expected[0].ToLowerInvariant()) { throw "IPA SHA256 不一致：$($ipa.FullName)" }
        Write-Host "通过：未签名 IPA 校验 $($ipa.FullName)" -ForegroundColor Green
    }
}
function Retrieve-Results {
    $base = Join-Path $env:USERPROFILE "DerPlay-Results\Build$($m.build)"
    $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)
    $dest = Join-Path $base $stamp
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    $summary = @()
    $allPassed = $true
    foreach ($flow in $m.resultWorkflows) {
        $record = [ordered]@{ workflow = $flow; expectedCommit = $m.commit; status = 'unknown'; conclusion = ''; runId = ''; logExit = $null; artifactExit = $null; error = '' }
        try {
            Write-Host "正在查找当前提交的最新运行：$flow"
            $latest = Get-LatestRun $flow
            if ($null -eq $latest) { $record.status = 'not-found'; $allPassed = $false; Write-Host '尚未找到该提交的运行记录。' -ForegroundColor Yellow; continue }
            $id = [string]$latest.databaseId
            if ($id -notmatch '^\d+$') { throw '工作流运行 ID 格式错误' }
            $viewRaw = & gh run view $id --repo $m.repository --json headSha,headBranch,event,status,conclusion,workflowName
            Check-Exit '确认工作流运行身份'
            $run = ($viewRaw -join "`n") | ConvertFrom-Json
            if ($run.headSha -cne $m.commit -or $run.headBranch -cne $targetBranch -or $run.event -cne 'workflow_dispatch' -or $run.workflowName -cne $latest.workflowName) { throw '运行提交或工作流身份不一致' }
            $record.runId = $id; $record.status = $run.status; $record.conclusion = $run.conclusion
            if ($run.status -ne 'completed') { $allPassed = $false; Write-Host "仍在执行（ID $id），编译结束后再次选择菜单 2。" -ForegroundColor Yellow; continue }
            $runDir = Join-Path $dest (([IO.Path]::GetFileNameWithoutExtension($flow)) + '-' + $id)
            New-Item -ItemType Directory -Path $runDir | Out-Null
            $run | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $runDir 'run.json')
            & gh run view $id --repo $m.repository --log | Set-Content -Encoding UTF8 (Join-Path $runDir 'run.log')
            $record.logExit = $LASTEXITCODE
            & gh run download $id --repo $m.repository --dir $runDir
            $record.artifactExit = $LASTEXITCODE
            if ($record.logExit -ne 0) { Write-Host '完整日志下载失败，已记录退出码。' -ForegroundColor Yellow }
            if ($record.artifactExit -ne 0) { Write-Host '附件不存在或下载失败，仍保留已取得的日志。' -ForegroundColor Yellow }
            Verify-IPAs $runDir
            if ($run.conclusion -eq 'success') {
                $ipaDir = Join-Path $runDir "DerPlay-Build$($m.build)-unsigned"
                $ipaFile = Join-Path $ipaDir "DerPlay-Build$($m.build)-unsigned.ipa"
                if (-not (Test-Path -LiteralPath $ipaFile -PathType Leaf)) { throw '成功运行缺少目标 IPA' }
                $delivery = Get-Content -Raw -LiteralPath (Join-Path $ipaDir 'delivery.json') | ConvertFrom-Json
                if ($delivery.commit -cne $m.commit -or [string]$delivery.runId -cne $id -or $delivery.build -ne $m.build -or $delivery.mode -cne 'bundled' -or $delivery.signing -cne 'unsigned' -or $delivery.ipa -cne (Split-Path -Leaf $ipaFile)) { throw 'IPA 交付身份不一致' }
            }
            if ($run.conclusion -ne 'success' -or $record.logExit -ne 0 -or $record.artifactExit -ne 0) { $allPassed = $false }
            Write-Host "运行结果：$($run.conclusion)；运行 ID：$id；日志：$runDir"
        } catch {
            $allPassed = $false; $record.error = $_.Exception.Message
            Write-Host "获取失败：$($record.error)" -ForegroundColor Red
        } finally { $summary += [pscustomobject]$record }
    }
    ConvertTo-Json -InputObject @($summary) -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $dest 'results.json')
    # Package diagnostics and the exact upstream candidate archive (if captured), never the IPA or compiled products.
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('DerPlay-Logs-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage | Out-Null
    try {
        Get-ChildItem -LiteralPath $dest -Recurse -File | Where-Object { ($_.Extension.ToLowerInvariant() -in @('.log','.json','.tsv','.txt','.md','.xml','.xcactivitylog','.sha256')) -or ($_.Directory.Name -eq 'upstream-candidate' -and $_.Name -cmatch '^CarWithin-candidate-[0-9a-f]{40}\.zip$') } | ForEach-Object {
            $relative = $_.FullName.Substring($dest.Length + 1)
            $target = Join-Path $stage $relative
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-Item -LiteralPath $_.FullName -Destination $target
        }
        $zip = Join-Path $dest "DerPlay-Build$($m.build)-编译日志.zip"
        Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
        Write-Host "可直接上传给开发助手的日志包：$zip" -ForegroundColor Cyan
    } finally { Remove-Item -LiteralPath $stage -Recurse -Force }
    if ($allPassed) { Write-Host '候选验收工作流及结果下载成功；不表示稳定分支已升级，真机、性能、签名及安装仍待最终验收。' -ForegroundColor Green }
    else { Write-Host '尚未全部通过或下载完成；请查看结果摘要。' -ForegroundColor Yellow }
    Start-Process explorer.exe -ArgumentList ('"' + $dest + '"')
}
Write-Host "DerPlay $($m.version) Build$($m.build) · 检查点 $($m.checkpoint)"
Write-Host "候选分支 $targetBranch 提交：$($m.commit)"
Write-Host '1. 候选一键编译（仅普通推送目标候选分支；不推送 develop、不生成生产 IPA）'
Write-Host '2. 自动获取编译结果和日志（不需要输入任务 ID）'
Write-Host '3. 仅校验交付文件'
Write-Host '4. 仅恢复本地源码及完整 Git 历史（离线）'
$choice = Read-Host '请选择'
if ($choice -eq '3') { Verify-Package; exit 0 }
if ($choice -eq '4') { Verify-Package; Restore-Source (Join-Path $root 'DerPlay'); exit 0 }
if ($choice -notin @('1','2')) { throw '无效选项' }
Get-Command git,gh | Out-Null
& gh auth status; Check-Exit 'GitHub 登录检查'
Verify-Package
if ($choice -eq '1') {
    $work = Join-Path ([IO.Path]::GetTempPath()) ('DerPlay-' + [Guid]::NewGuid().ToString('N'))
    try {
        Restore-Source $work
        $head = $m.commit
        $url = "https://github.com/$($m.repository).git"
        Write-Host "候选目标：$targetBranch；提交：$head；稳定 develop 不变。"
        Push-CandidateSafely $work $url $head
        $actual = Get-CandidateRemoteHead $url
        if ($actual -cne $head) { throw '远端提交发生变化，停止触发编译' }
        foreach ($flow in $m.workflows) {
            & gh workflow run $flow --repo $m.repository --ref $targetBranch -f runner=macos-26; Check-Exit "触发 $flow"
        }
        Write-Host '编译已触发。编译结束后选择菜单 2 自动下载结果，无需输入任务 ID。' -ForegroundColor Green
        Start-Process "https://github.com/$($m.repository)/actions"
    } finally { if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force } }
} else { Retrieve-Results }
