#requires -Version 5.1
<#
    只停识别进程，不注销凭据提供程序。安装/升级前调用。
#>
param([string]$Root)

$ErrorActionPreference = 'SilentlyContinue'

Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe'" |
    Where-Object { $_.CommandLine -match 'agent\.py|worker\.py' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Stop-ScheduledTask -TaskName 'FaceUnlockAgent' -ErrorAction SilentlyContinue
