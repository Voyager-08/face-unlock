#requires -Version 5.1
<#
    卸载：删除凭据提供程序注册、计划任务，识别进程全部退出。
    -Root 默认取脚本所在目录的上一级（即安装目录）。
#>
param([string]$Root)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Guid     = '{3F4A8C21-9D6B-4E57-8A2C-1B5E9F7D3A64}'
$TaskName = 'FaceUnlockAgent'

# 与 register.ps1 同理：强制 64 位 PowerShell，保证删到 64 位视图
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $ps64 = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    & $ps64 @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Root', "`"$Root`"")
    exit $LASTEXITCODE
}

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -Verb RunAs -Wait -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Root', "`"$Root`"")
    exit
}

Write-Host '停止识别进程…'
Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match 'agent\.py|worker\.py' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

Write-Host '移除凭据提供程序注册…'
foreach ($view in @('HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node')) {
    Remove-Item -Path "$view\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path "$view\Classes\CLSID\$Guid" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path "$view\FaceUnlockCP" -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '已卸载，密码/PIN 登录不受影响。' -ForegroundColor Green
