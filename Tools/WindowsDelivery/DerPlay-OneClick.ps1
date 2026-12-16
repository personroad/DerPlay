# Windows PowerShell 5.1+ / Git / GitHub CLI. Menu 1 authorizes a normal develop push and CI dispatch.
# Never force-push, merge, publish, sign, or install. Save as UTF-8 with BOM for Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$m = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'manifest.json') | ConvertFrom-Json
$bundle = Join-Path $root $m.bundle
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
    & git clone --config core.autocrlf=false --branch develop -- $bundle $destination; Check-Exit '恢复 Git Bundle'
    $head = (& git -C $destination rev-parse HEAD).Trim(); Check-Exit '读取 HEAD'
    $tree = (& git -C $destination rev-parse 'HEAD^{tree}').Trim(); Check-Exit '读取源码树'
    if ($head -ne $m.commit -or $tree -ne $m.tree) { throw '源码提交或源码树与清单不一致' }
    & git -C $destination fetch --no-tags $bundle '+refs/remotes/origin/*:refs/remotes/origin/*'; Check-Exit '恢复历史远端引用'
    & git -C $destination fsck --full; Check-Exit 'Git 历史完整性'
    & git -C $destination remote set-url origin "https://github.com/$($m.repository).git"; Check-Exit '配置远端地址（不联网）'
    Write-Host "通过：源码及完整 Git 历史已恢复至 $destination" -ForegroundColor Green
}
function Get-LatestRun([string]$flow) {
    $raw = & gh run list --repo $m.repository --workflow $flow --branch develop --commit $m.commit --limit 30 --json databaseId,headSha,status,conclusion,createdAt,workflowName,event
    Check-Exit "查询工作流 $flow"
    $runs = @(($raw -join "`n") | ConvertFrom-Json | Where-Object { $_.headSha -eq $m.commit } | Sort-Object createdAt -Descending)
    if ($runs.Count -eq 0) { return $null }
    return $runs[0]
}
function Verify-IPAs([string]$destination) {
    Get-ChildItem -LiteralPath $destination -Recurse -Filter '*.ipa' -File | ForEach-Object {
        $ipa = $_; $sums = @('IPA-SHA256.txt','SHA256.txt') | ForEach-Object { Join-Path $ipa.DirectoryName $_ } | Where-Object { Test-Path -LiteralPath $_ }
        if (-not $sums) { throw "IPA 缺少校验清单：$($ipa.FullName)" }
        $hash = (Get-FileHash -LiteralPath $ipa.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $expected = (Get-Content -LiteralPath ($sums | Select-Object -First 1) | Select-Object -First 1) -split '\s+'
        if ($hash -ne $expected[0].ToLowerInvariant()) { throw "IPA SHA256 不一致：$($ipa.FullName)" }
        Write-Host "通过：未签名 IPA 校验 $($ipa.FullName)" -ForegroundColor Green
    }
}
function Retrieve-Results {
    $base = Join-Path $env:USERPROFILE "DerPlay-Results\Build$($m.build)-$($m.checkpoint)"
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
            $viewRaw = & gh run view $id --repo $m.repository --json headSha,status,conclusion,workflowName
            Check-Exit '确认工作流运行身份'
            $run = ($viewRaw -join "`n") | ConvertFrom-Json
            if ($run.headSha -ne $m.commit -or $run.workflowName -ne $latest.workflowName) { throw '运行提交或工作流身份不一致' }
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
            if ($run.conclusion -ne 'success' -or $record.logExit -ne 0 -or $record.artifactExit -ne 0) { $allPassed = $false }
            Write-Host "运行结果：$($run.conclusion)；运行 ID：$id；日志：$runDir"
        } catch {
            $allPassed = $false; $record.error = $_.Exception.Message
            Write-Host "获取失败：$($record.error)" -ForegroundColor Red
        } finally { $summary += [pscustomobject]$record }
    }
    ConvertTo-Json -InputObject @($summary) -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $dest 'results.json')
    # Package only diagnostic text, never duplicate the IPA or compiled products in the upload ZIP.
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('DerPlay-Logs-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage | Out-Null
    try {
        Get-ChildItem -LiteralPath $dest -Recurse -File | Where-Object { $_.Extension.ToLowerInvariant() -in @('.log','.json','.tsv','.txt','.md','.xml','.xcactivitylog') } | ForEach-Object {
            $relative = $_.FullName.Substring($dest.Length + 1)
            $target = Join-Path $stage $relative
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-Item -LiteralPath $_.FullName -Destination $target
        }
        $zip = Join-Path $dest "DerPlay-Build$($m.build)-$($m.checkpoint)-编译日志.zip"
        Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
        Write-Host "可直接上传给开发助手的日志包：$zip" -ForegroundColor Cyan
    } finally { Remove-Item -LiteralPath $stage -Recurse -Force }
    if ($allPassed) { Write-Host '本次所需工作流及结果下载均成功。真机、签名及安装仍须单独验收。' -ForegroundColor Green }
    else { Write-Host '尚未全部通过或下载完成；请查看结果摘要。' -ForegroundColor Yellow }
    Start-Process explorer.exe -ArgumentList ('"' + $dest + '"')
}
Write-Host "DerPlay $($m.version) Build$($m.build) · 检查点 $($m.checkpoint)"
Write-Host "目标 develop 提交：$($m.commit)"
Write-Host '1. 一键编译（自动校验、部署并触发编译）'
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
        & git -C $work fetch --no-tags $url refs/heads/develop; Check-Exit '读取远端 develop'
        $remote = (& git -C $work rev-parse FETCH_HEAD).Trim(); Check-Exit '读取远端提交'
        & git -C $work merge-base --is-ancestor $remote $head; Check-Exit '远端存在不兼容的更新，拒绝推送'
        Write-Host "远端提交：$remote；目标提交：$head"
        Write-Host '已选择一键编译，开始普通快进部署；不会强制推送、发布或安装。'
        & git -C $work push $url "${head}:refs/heads/develop"; Check-Exit '普通快进推送'
        $actual = (& git ls-remote $url refs/heads/develop); Check-Exit '确认远端提交'
        if (($actual -split '\s+')[0] -ne $head) { throw '远端提交发生变化，停止触发编译' }
        foreach ($flow in $m.workflows) {
            & gh workflow run $flow --repo $m.repository --ref develop -f runner=macos-26; Check-Exit "触发 $flow"
        }
        Write-Host '编译已触发。编译结束后选择菜单 2 自动下载结果，无需输入任务 ID。' -ForegroundColor Green
        Start-Process "https://github.com/$($m.repository)/actions"
    } finally { if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force } }
} else { Retrieve-Results }
