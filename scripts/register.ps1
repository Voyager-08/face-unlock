#requires -Version 5.1
<#
    注册人脸解锁凭据提供程序 + 识别代理登录自启。
    -Root 默认取脚本所在目录的上一级（即安装目录），不写死盘符。
#>
param([switch]$SkipAgent, [string]$Root)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path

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
# reg.exe /reg:64 显式指定 64 位视图，与调用进程位数无关（LogonUI 是 64 位，只读 64 位视图）
function Reg-Write([string]$Key, [string]$Name, [string]$Data, [string]$Type = 'REG_SZ') {
    if ($Name -eq '(default)') {
        & reg.exe add $Key /ve /d $Data /t $Type /f /reg:64 | Out-Null
    } else {
        & reg.exe add $Key /v $Name /d $Data /t $Type /f /reg:64 | Out-Null
    }
    if ($LASTEXITCODE -ne 0) { throw "注册表写入失败：$Key -> $Name" }
}
function Reg-Delete([string]$Key) {
    foreach ($view in @('/reg:64', '/reg:32')) {
        # 经 cmd 吞 stderr：PS 5.1 在 EAP=Stop 下会把原生命令 stderr 重定向变成终止错误
        & cmd.exe /c "reg delete `"$Key`" /f $view 2>nul" | Out-Null
    }
}

# 先清掉两个视图的旧注册，包括指向已删除目录的残留（否则 LogonUI 加载旧路径必然失败）
Write-Host '清理旧注册…'
Reg-Delete "HKLM\SOFTWARE\Classes\CLSID\$Guid"
Reg-Delete "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid"
Reg-Delete 'HKLM\SOFTWARE\FaceUnlockCP'

Reg-Write "HKLM\SOFTWARE\Classes\CLSID\$Guid" '(default)' 'Face Unlock Credential Provider'
Reg-Write "HKLM\SOFTWARE\Classes\CLSID\$Guid\InprocServer32" '(default)' $Dll
Reg-Write "HKLM\SOFTWARE\Classes\CLSID\$Guid\InprocServer32" 'ThreadingModel' 'Apartment'

Write-Host '注册凭据提供程序…'
Reg-Write "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\$Guid" '(default)' '人脸解锁'

Write-Host '写入配置…'
Reg-Write 'HKLM\SOFTWARE\FaceUnlockCP' 'InstallPath' $Root
Reg-Write 'HKLM\SOFTWARE\FaceUnlockCP' 'ConfigPath' $ConfigPath
Reg-Write 'HKLM\SOFTWARE\FaceUnlockCP' 'LogPath' $LogPath
Reg-Write 'HKLM\SOFTWARE\FaceUnlockCP' 'PipeName' $PipeName
Reg-Write 'HKLM\SOFTWARE\FaceUnlockCP' 'Enabled' '1' 'REG_DWORD'

# 回读校验：64 位视图里的 DLL 路径必须等于本次安装路径
$readback = (& reg.exe query "HKLM\SOFTWARE\Classes\CLSID\$Guid\InprocServer32" /ve /reg:64) -join ' '
if ($readback -notmatch [regex]::Escape($Dll)) { throw "注册校验失败：64 位视图 DLL 路径不是 $Dll" }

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
