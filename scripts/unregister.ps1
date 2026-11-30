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
# reg.exe 显式删两个视图，与进程位数无关；经 cmd 吞 stderr 防 PS 5.1 EAP=Stop 误报终止
foreach ($view in @('/reg:64', '/reg:32')) {
    foreach ($key in @(
        "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid",
        "HKLM\SOFTWARE\Classes\CLSID\$Guid",
        'HKLM\SOFTWARE\FaceUnlockCP')) {
        & cmd.exe /c "reg delete `"$key`" /f $view 2>nul" | Out-Null
    }
}

Write-Host '已卸载，密码/PIN 登录不受影响。' -ForegroundColor Green
