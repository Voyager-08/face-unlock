#requires -Version 5.1
<#
    切换凭据提供程序使用的认证包 / 消息类型。
    默认 Negotiate + auto（本地账户）；使用微软账户登录时改为 CloudAP。
#>
param(
    [string]$AuthPackage = 'CloudAP',
    [string]$MessageType = 'auto',
    [string]$Root
)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path
$LogDir = Join-Path $Root 'logs'

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -Verb RunAs -Wait -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"",
        '-AuthPackage', $AuthPackage, '-MessageType', $MessageType, '-Root', "`"$Root`"")
    exit
}

Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'AuthPackage' -Value $AuthPackage
Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'MessageType' -Value $MessageType

New-Item -ItemType Directory -Force $LogDir | Out-Null
Add-Content -Path (Join-Path $LogDir 'install.log') -Encoding utf8 `
    -Value ("[{0}] set AuthPackage={1} MessageType={2}" -f (Get-Date -Format 'HH:mm:ss'), $AuthPackage, $MessageType)

Write-Host "已设置 AuthPackage=$AuthPackage MessageType=$MessageType"
