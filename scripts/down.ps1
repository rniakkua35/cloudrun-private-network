#Requires -Version 7
<#
.SYNOPSIS
  検証環境を destroy し、課金されるものが GCP に残っていないかを確かめる。

.DESCRIPTION
  Direct VPC egress で使ったサブネットは、Cloud Run を消してから 1〜2 時間たたないと削除できない。
  そのため destroy が失敗したら、RetryMinutes ごとに MaxHours までやり直す。
  手動でも、up.ps1 が予約した自動 destroy のタスクからも実行される。ログは logs/ に残る。

.EXAMPLE
  ./scripts/down.ps1
#>
param(
  [int]$RetryMinutes = 10,
  [int]$MaxHours = 3,
  [switch]$FromTask # up.ps1 が予約したタスクから呼ばれたとき
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$taskName = 'crpn-auto-destroy'

$logDir = Join-Path $root 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir ('down-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
Start-Transcript -Path $log | Out-Null

# 終わるまで PC がスリープに入らないようにする（このプロセスが終われば元に戻る）
if (-not ('Crpn.Power' -as [type])) {
  Add-Type -Namespace Crpn -Name Power -MemberDefinition @'
[DllImport("kernel32.dll")]
public static extern uint SetThreadExecutionState(uint esFlags);
'@
}
[Crpn.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null # ES_CONTINUOUS | ES_SYSTEM_REQUIRED

# terraform.tfvars から値を読む（gcloud での残りもの確認に使う）
function Get-TfVar([string]$Name, [string]$Default) {
  $hit = Select-String -Path terraform.tfvars -Pattern "^\s*$Name\s*=\s*`"([^`"]+)`"" -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($hit) { $hit.Matches[0].Groups[1].Value } else { $Default }
}
$project = Get-TfVar 'project_id' $null
$region = Get-TfVar 'region' 'asia-northeast1'
$prefix = Get-TfVar 'prefix' 'crpn'
if (-not $project) {
  Stop-Transcript | Out-Null
  throw 'terraform.tfvars から project_id を読めませんでした。'
}

if (-not (Test-Path .terraform)) {
  terraform init -input=false
}

# --- destroy（失敗したら時間をおいてやり直す） ---
$deadline = (Get-Date).AddHours($MaxHours)
$attempt = 0
$destroyed = $false
while ($true) {
  $attempt++
  Write-Host "`n=== [$(Get-Date -Format 'HH:mm:ss')] terraform destroy（$attempt 回目）==="
  terraform destroy -auto-approve -input=false
  if ($LASTEXITCODE -eq 0) {
    $destroyed = $true
    break
  }

  Write-Host 'Terraform 上でまだ残っているもの:'
  terraform state list | ForEach-Object { Write-Host "  $_" }

  if ((Get-Date).AddMinutes($RetryMinutes) -gt $deadline) {
    Write-Warning "$MaxHours 時間やり直しても消しきれませんでした。"
    break
  }
  Write-Host "Direct VPC egress のサブネットの解放待ちかもしれません。$RetryMinutes 分後にやり直します。"
  Start-Sleep -Seconds ($RetryMinutes * 60)
}

# --- GCP に残りものがないかを gcloud で確かめる（Terraform の外で作られたものも拾うため） ---
function Find-Leftover {
  param(
    [string]$Label,
    [string[]]$GcloudArgs,
    [scriptblock]$Where,
    [scriptblock]$Name = { $_.name }
  )
  $raw = & gcloud @GcloudArgs "--project=$project" '--format=json' '--quiet' 2>$null
  if ($LASTEXITCODE -ne 0) {
    return "${Label}: 確認できませんでした（gcloud $($GcloudArgs -join ' ')）"
  }
  $json = $raw -join "`n"
  if ([string]::IsNullOrWhiteSpace($json)) { return }
  @($json | ConvertFrom-Json) |
    Where-Object $Where |
    ForEach-Object $Name |
    ForEach-Object { "${Label}: $_" }
}

$vpcPattern = "*/networks/$prefix-vpc"

# 課金されるもの
$billable = @(
  Find-Leftover 'VM' @('compute', 'instances', 'list') { $_.name -like "$prefix-*" }
  Find-Leftover 'ディスク' @('compute', 'disks', 'list') { $_.name -like "$prefix-*" }
  Find-Leftover 'Cloud NAT のルーター' @('compute', 'routers', 'list') { $_.name -like "$prefix-*" }
  Find-Leftover 'PSC エンドポイント' @('compute', 'forwarding-rules', 'list', '--global') { $_.network -like $vpcPattern }
  Find-Leftover 'Cloud Run' @('run', 'services', 'list', "--region=$region") { $_.metadata.name -like "$prefix-*" } { $_.metadata.name }
  Find-Leftover 'Cloud DNS ゾーン' @('dns', 'managed-zones', 'list') {
    $_.name -like "$prefix-*" -or @($_.privateVisibilityConfig.networks.networkUrl) -like $vpcPattern
  }
  Find-Leftover 'Artifact Registry' @('artifacts', 'repositories', 'list', "--location=$region") {
    $_.name -like "*/repositories/$prefix-*"
  } { ($_.name -split '/')[-1] }
)

# 無料だが残っているもの（サブネットの解放待ちで残りやすい）
$free = @(
  Find-Leftover 'ファイアウォール' @('compute', 'firewall-rules', 'list') { $_.network -like $vpcPattern }
  Find-Leftover 'サブネット' @('compute', 'networks', 'subnets', 'list') { $_.network -like $vpcPattern }
  Find-Leftover 'VPC' @('compute', 'networks', 'list') { $_.name -eq "$prefix-vpc" }
  Find-Leftover '内部 IP アドレス' @('compute', 'addresses', 'list') { $_.name -like "$prefix-*" }
)

Write-Host "`n=== 結果（プロジェクト: $project） ==="
if ($billable.Count -eq 0 -and $free.Count -eq 0 -and $destroyed) {
  Write-Host 'すべて削除しました。課金されるものは残っていません。' -ForegroundColor Green
}
else {
  if ($billable.Count -gt 0) {
    Write-Host '課金されるものが残っています:' -ForegroundColor Red
    $billable | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
  }
  else {
    Write-Host '課金されるものは残っていません。' -ForegroundColor Green
  }
  if ($free.Count -gt 0) {
    Write-Host '無料ですが、まだ残っているもの:' -ForegroundColor Yellow
    $free | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    Write-Host '  → 時間をおいて ./scripts/down.ps1 をもう一度実行してください。'
  }
}
Write-Host "ログ: $log"
Stop-Transcript | Out-Null

# 手動で先に消したときは、予約済みの自動 destroy を取り消す
if (-not $FromTask -and $destroyed -and (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) {
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
  Write-Host "予約していた自動 destroy（$taskName）を取り消しました。"
}

if ($billable.Count -gt 0 -or -not $destroyed) { exit 1 }
