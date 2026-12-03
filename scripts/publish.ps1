param(
  [string]$Message,
  [string[]]$Paths = @(),
  [switch]$CheckOnly,
  [switch]$UseConfiguredProxy,
  [ValidateRange(1, 60)][int]$TimeoutMinutes = 20
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location $repo

$reports = Join-Path $repo 'work/deploy-reports'
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logPath = Join-Path $reports "$stamp.log"
$reportPath = Join-Path $reports "$stamp.json"
$installLogPath = Join-Path $reports "$stamp-npm-ci.log"
$buildLogPath = Join-Path $reports "$stamp-build.log"
$report = [ordered]@{
  started_at = (Get-Date).ToString('o')
  status = 'running'
  mode = $(if ($CheckOnly) { 'check' } else { 'publish' })
  source_commit = $null
  changed_files = @()
  action_url = $null
  action_conclusion = $null
  jobs = @()
  live_commit = $null
  home_status = $null
  error = $null
  log = $logPath
  install_log = $installLogPath
  build_log = $buildLogPath
}

function Invoke-Git {
  param([string[]]$GitArguments)
  $prefix = @()
  if (-not $UseConfiguredProxy) { $prefix = @('-c', 'http.proxy=') }
  & git @prefix @GitArguments
  if ($LASTEXITCODE -ne 0) {
    throw "Git 命令失败：git $($GitArguments -join ' ')"
  }
}

function Get-RequestOptions {
  $options = @{ TimeoutSec = 15; Headers = @{ 'User-Agent' = 'medusha-publish-script' } }
  if (-not $UseConfiguredProxy) { $options.NoProxy = $true }
  return $options
}

Start-Transcript -Path $logPath | Out-Null
try {
  if (-not $CheckOnly -and [string]::IsNullOrWhiteSpace($Message)) {
    throw '发布时必须提供 -Message，说明这次改动。'
  }

  $branch = (Invoke-Git -GitArguments @('branch', '--show-current') | Select-Object -Last 1).Trim()
  if ($branch -ne 'master') { throw "当前分支为 $branch；只允许从 master 发布。" }

  Write-Host '1/5 核对远端 master...'
  Invoke-Git -GitArguments @('fetch', 'origin', 'master') | Out-Null
  $localHead = (Invoke-Git -GitArguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
  $remoteHead = (Invoke-Git -GitArguments @('rev-parse', 'origin/master') | Select-Object -Last 1).Trim()
  if ($localHead -ne $remoteHead) {
    throw '本地与远端 master 不一致。请先检查差异并同步，脚本不会自动合并或覆盖提交。'
  }

  Write-Host '2/5 安装锁定依赖并构建...'
  & npm ci --no-audit --no-fund 2>&1 | Tee-Object -FilePath $installLogPath
  if ($LASTEXITCODE -ne 0) { throw 'npm ci 失败。' }
  & npm run build 2>&1 | Tee-Object -FilePath $buildLogPath
  if ($LASTEXITCODE -ne 0) { throw 'npm run build 失败。' }
  foreach ($page in @('index.html', 'creative-lab.html', 'creative-work.html', 'resume.html')) {
    $file = Join-Path $repo "dist/$page"
    if (-not (Test-Path $file) -or (Get-Item $file).Length -eq 0) {
      throw "构建产物缺失：$page"
    }
  }

  if ($CheckOnly) {
    $report.status = 'success'
    Write-Host '检查通过；未提交或发布。'
  } else {
    Write-Host '3/5 提交指定改动...'
    $alreadyStaged = @(& git diff --cached --name-only | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0) { throw '读取暂存区失败。' }
    if ($Paths.Count -gt 0) {
      if ($alreadyStaged.Count -gt 0) { throw '暂存区已有文件。请先检查或取消暂存，再使用 -Paths。' }
      Invoke-Git -GitArguments (@('add', '--') + $Paths) | Out-Null
    }
    $staged = @(& git diff --cached --name-only | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0 -or $staged.Count -eq 0) {
      throw '没有待提交的文件。用 -Paths 指定文件，或先手动 git add。'
    }
    $report.changed_files = $staged
    Invoke-Git -GitArguments @('diff', '--cached', '--check') | Out-Null
    Invoke-Git -GitArguments @('commit', '-m', $Message) | Out-Host
    $sha = (Invoke-Git -GitArguments @('rev-parse', 'HEAD') | Select-Object -Last 1).Trim()
    $report.source_commit = $sha

    Write-Host '4/5 推送并等待 GitHub Actions...'
    Invoke-Git -GitArguments @('push', 'origin', 'master') | Out-Host
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $requestOptions = Get-RequestOptions
    $run = $null
    while ((Get-Date) -lt $deadline) {
      try {
        $runs = Invoke-RestMethod -Uri 'https://api.github.com/repos/Mr-Lan13/project_personal_website_01/actions/runs?per_page=20' @requestOptions
        $run = @($runs.workflow_runs | Where-Object { $_.head_sha -eq $sha -and $_.name -eq 'Build and publish website' } | Select-Object -First 1)
        if ($run.Count -gt 0) {
          $run = $run[0]
          $report.action_url = $run.html_url
          if ($run.status -eq 'completed') { break }
        }
      } catch {
        Write-Warning "读取 Actions 状态失败，稍后重试：$($_.Exception.Message)"
      }
      Start-Sleep -Seconds 30
    }
    if ($null -eq $run -or $run.status -ne 'completed') { throw '等待 GitHub Actions 超时。' }
    $report.action_conclusion = $run.conclusion
    $jobResponse = Invoke-RestMethod -Uri "https://api.github.com/repos/Mr-Lan13/project_personal_website_01/actions/runs/$($run.id)/jobs" @requestOptions
    $report.jobs = @($jobResponse.jobs | ForEach-Object {
      [ordered]@{
        name = $_.name
        conclusion = $_.conclusion
        steps = @($_.steps | ForEach-Object { [ordered]@{ name = $_.name; conclusion = $_.conclusion } })
      }
    })
    if ($run.conclusion -ne 'success') { throw "GitHub Actions 未通过：$($run.conclusion)。详情：$($run.html_url)" }

    Write-Host '5/5 核对线上版本与首页...'
    $live = Invoke-RestMethod -Uri "https://medusha.cn/deploy-version.json?check=$sha" @requestOptions
    $report.live_commit = $live.commit
    if ($live.commit -ne $sha) { throw "线上版本不一致：$($live.commit)；期望：$sha" }
    $homeResponse = Invoke-WebRequest -Uri 'https://medusha.cn/' @requestOptions
    $report.home_status = $homeResponse.StatusCode
    if ($homeResponse.StatusCode -ne 200) { throw "首页返回状态：$($homeResponse.StatusCode)" }
    $report.status = 'success'
    Write-Host "发布成功：$sha"
    Write-Host "Actions：$($run.html_url)"
  }
} catch {
  $report.status = 'failed'
  $report.error = $_.Exception.Message
  Write-Host "发布检查失败：$($report.error)" -ForegroundColor Red
  throw
} finally {
  $report.finished_at = (Get-Date).ToString('o')
  $report | ConvertTo-Json -Depth 8 | Set-Content -Path $reportPath -Encoding utf8
  Stop-Transcript | Out-Null
  Write-Host "报告：$reportPath"
  Write-Host "日志：$logPath"
}
