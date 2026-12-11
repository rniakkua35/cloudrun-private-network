#Requires -Version 7
<#
.SYNOPSIS
  検証環境を作り、指定した時間がたったら自動で down.ps1（destroy）が走るように Windows のタスクに登録する。

.EXAMPLE
  ./scripts/up.ps1            # 3 時間後に自動で消す
  ./scripts/up.ps1 -Hours 5   # 5 時間後に自動で消す。作ったあとにもう一度実行すると期限を付け直せる
  ./scripts/up.ps1 -AutoApprove   # apply の確認（yes の入力）を省く
#>
param(
  [ValidateRange(1, 12)]
  [int]$Hours = 3,
  [switch]$AutoApprove
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not (Test-Path terraform.tfvars)) {
  throw 'terraform.tfvars がありません。terraform.tfvars.example をコピーして project_id を書いてください。'
}

# 先に自動 destroy を予約する（apply が途中で失敗しても、できた分は期限が来れば消える）
$taskName = 'crpn-auto-destroy'
$at = (Get-Date).AddHours($Hours)
$pwsh = (Get-Process -Id $PID).Path
$down = Join-Path $PSScriptRoot 'down.ps1'

$action = New-ScheduledTaskAction -Execute $pwsh `
  -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$down`" -FromTask" `
  -WorkingDirectory $root
$trigger = New-ScheduledTaskTrigger -Once -At $at
$settingsArgs = @{
  WakeToRun                  = $true # スリープ中なら起こして実行する
  StartWhenAvailable         = $true # その時刻に PC が切れていたら、次に起動してログオンしたときに実行する
  AllowStartIfOnBatteries    = $true
  DontStopIfGoingOnBatteries = $true
  ExecutionTimeLimit         = New-TimeSpan -Hours 4
}
$settings = New-ScheduledTaskSettingsSet @settingsArgs

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings `
  -Description "Cloud Run 閉域網の検証環境（$root）を自動で destroy する" `
  -Force | Out-Null
Write-Host "自動 destroy を $($at.ToString('M/d HH:mm')) に予約しました（タスク名: $taskName）" -ForegroundColor Cyan

terraform init -input=false
if ($LASTEXITCODE -ne 0) { throw 'terraform init に失敗しました。' }

if ($AutoApprove) { terraform apply -auto-approve -input=false } else { terraform apply }
if ($LASTEXITCODE -ne 0) {
  Write-Warning "apply が途中で止まりました。できた分も $($at.ToString('M/d HH:mm')) に自動で消えます。すぐ消すなら ./scripts/down.ps1"
  exit 1
}

Write-Host ''
Write-Host "自動 destroy: $($at.ToString('M/d HH:mm'))（延長するなら ./scripts/up.ps1 -Hours <時間> をもう一度）" -ForegroundColor Cyan
Write-Host '保険として、VM は作られてから vm_max_run_hours（既定 6 時間）で GCP 側で自動削除されます。'
Write-Host '使い終わったら ./scripts/down.ps1 で今すぐ消せます。'
