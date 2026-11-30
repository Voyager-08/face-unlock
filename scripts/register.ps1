#requires -Version 5.1
<#
    注册人脸解锁凭据提供程序 + 识别代理登录自启。
    -Root 默认取脚本所在目录的上一级（即安装目录），不写死盘符。
#>
param([switch]$SkipAgent, [string]$Root)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path

# 安装器是 32 位进程，它拉起的 PowerShell 会落在 32 位注册表视图；
# LogonUI 是 64 位，只读 64 位视图，这里强制切到 64 位 PowerShell 再执行。
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $ps64 = Join-Path $env:SystemRoot 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    $relaunch = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Root', "`"$Root`"")
    if ($SkipAgent) { $relaunch += '-SkipAgent' }
    & $ps64 @relaunch
    exit $LASTEXITCODE
}

$Dll        = Join-Path $Root 'cp\FaceUnlockCP.dll'
$DataDir    = Join-Path $Root 'data'
$LogDir     = Join-Path $Root 'logs'
$ConfigPath = Join-Path $DataDir 'credential.json'
$LogPath    = Join-Path $LogDir 'cp.log'
$AppDir     = Join-Path $Root 'app'
$AgentPy    = Join-Path $AppDir 'agent.py'
$PythonW    = Join-Path $Root 'runtime\pythonw.exe'
$Guid       = '{3F4A8C21-9D6B-4E57-8A2C-1B5E9F7D3A64}'
$PipeName   = '\\.\pipe\faceunlock'
$TaskName   = 'FaceUnlockAgent'

function Write-Log([string]$msg) {
    New-Item -ItemType Directory -Force $LogDir | Out-Null
    Add-Content -Path (Join-Path $LogDir 'install.log') -Encoding utf8 `
        -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg)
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

if (-not (Test-Path -LiteralPath $Dll)) { throw "找不到凭据提供程序 DLL：$Dll" }

New-Item -ItemType Directory -Force $DataDir | Out-Null
New-Item -ItemType Directory -Force $LogDir | Out-Null
# 识别进程以登录用户身份运行，data / logs 需要可写
& icacls $DataDir /grant '*S-1-5-32-545:(OI)(CI)M' /T /C | Out-Null
& icacls $LogDir  /grant '*S-1-5-32-545:(OI)(CI)M' /T /C | Out-Null

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    Write-Host '警告：尚未保存登录密码，安装结束后请完成账户配置。' -ForegroundColor Yellow
}

Write-Host '注册 COM 组件…'
New-Item -Path "HKLM:\SOFTWARE\Classes\CLSID\$Guid" -Force | Out-Null
Set-ItemProperty -Path "HKLM:\SOFTWARE\Classes\CLSID\$Guid" -Name '(default)' -Value 'Face Unlock Credential Provider'
New-Item -Path "HKLM:\SOFTWARE\Classes\CLSID\$Guid\InprocServer32" -Force | Out-Null
Set-ItemProperty -Path "HKLM:\SOFTWARE\Classes\CLSID\$Guid\InprocServer32" -Name '(default)' -Value $Dll
Set-ItemProperty -Path "HKLM:\SOFTWARE\Classes\CLSID\$Guid\InprocServer32" -Name 'ThreadingModel' -Value 'Apartment'

Write-Host '注册凭据提供程序…'
New-Item -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid" -Force | Out-Null
Set-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid" -Name '(default)' -Value '人脸解锁'

Write-Host '写入配置…'
New-Item -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'InstallPath' -Value $Root
Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'ConfigPath' -Value $ConfigPath
Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'LogPath' -Value $LogPath
Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'PipeName' -Value $PipeName
Set-ItemProperty -Path 'HKLM:\SOFTWARE\FaceUnlockCP' -Name 'Enabled' -Value 1 -Type DWord

# 清理旧版经 32 位 PowerShell 误写到 WOW6432Node 的残留
foreach ($p in @(
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid",
    "HKLM:\SOFTWARE\WOW6432Node\Classes\CLSID\$Guid",
    'HKLM:\SOFTWARE\WOW6432Node\FaceUnlockCP')) {
    Remove-Item -Path $p -Recurse -Force -ErrorAction SilentlyContinue
}

if (-not $SkipAgent) {
    if (-not (Test-Path -LiteralPath $PythonW)) { throw "找不到运行时：$PythonW" }
    Write-Host '注册识别代理登录自启…'
    Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match 'agent\.py|worker\.py' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    $user = "$env:USERDOMAIN\$env:USERNAME"
    $action = New-ScheduledTaskAction -Execute $PythonW -Argument "`"$AgentPy`"" -WorkingDirectory $AppDir
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal `
        -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 2
}

Write-Log "registered root=$Root guid=$Guid dll=$Dll"
Write-Host ''
Write-Host '注册完成。' -ForegroundColor Green
Write-Host '按 Win+L 锁屏，登录界面出现“人脸解锁”磁贴即生效。'
Write-Host '如有异常仍可用密码/PIN 登录，然后运行 unregister.ps1 回滚。'
