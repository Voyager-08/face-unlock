#requires -Version 5.1
<#
    首次运行：没配密码就配密码，没录人脸就录人脸，然后重启代理并打开状态面板。
    -Root 默认取脚本所在目录的上一级（即安装目录）。
#>
param([string]$Root)

$ErrorActionPreference = 'Continue'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path

$LogDir     = Join-Path $Root 'logs'
$AppDir     = Join-Path $Root 'app'
$PythonW    = Join-Path $Root 'runtime\Scripts\pythonw.exe'
$EnrollPy   = Join-Path $AppDir 'enroll.py'
$StatusPy   = Join-Path $AppDir 'status_ui.py'
$ConfigPath = Join-Path $Root 'data\credential.json'
$Template   = Join-Path $Root 'data\face_template.json'
$LogPath    = Join-Path $LogDir 'first_run.log'

New-Item -ItemType Directory -Force $LogDir | Out-Null

function Write-Log([string]$msg) {
    Add-Content -Path $LogPath -Encoding utf8 `
        -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg)
}

Write-Log "first run start root=$Root"

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    Write-Log 'account setup'
    & (Join-Path $Root 'scripts\setup_credential.ps1') -Root $Root
} else {
    Write-Log 'account already configured'
}

if (-not (Test-Path -LiteralPath $Template)) {
    Write-Log 'face enrollment'
    Push-Location $AppDir
    try { & $PythonW $EnrollPy } finally { Pop-Location }
} else {
    Write-Log 'template already exists'
}

Write-Log 'restarting agent'
Stop-ScheduledTask -TaskName 'FaceUnlockAgent' -ErrorAction SilentlyContinue
Start-ScheduledTask -TaskName 'FaceUnlockAgent' -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2

Write-Log 'opening status panel'
Start-Process -FilePath $PythonW -ArgumentList @("`"$StatusPy`"") -WorkingDirectory $AppDir

Write-Log 'first run done'
