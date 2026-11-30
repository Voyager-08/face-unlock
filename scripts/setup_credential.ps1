#requires -Version 5.1
<#
    保存当前登录账户的密码（DPAPI 机器级加密），供凭据提供程序解锁时提交。
    -Root 默认取脚本所在目录的上一级（即安装目录）。
#>
param(
    [string]$UserName,
    [string]$Domain,
    [string]$Root,
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path
$DataDir    = Join-Path $Root 'data'
$LogDir     = Join-Path $Root 'logs'
$ConfigPath = Join-Path $DataDir 'credential.json'
$LogPath    = Join-Path $LogDir 'setup.log'

function Write-Log([string]$msg) {
    New-Item -ItemType Directory -Force $LogDir | Out-Null
    Add-Content -Path $LogPath -Encoding utf8 `
        -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg)
}

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argv = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Root', "`"$Root`"")
    if ($UserName) { $argv += @('-UserName', "`"$UserName`"") }
    if ($Domain) { $argv += @('-Domain', "`"$Domain`"") }
    Start-Process -FilePath $ps -Verb RunAs -Wait -ArgumentList $argv
    exit
}

New-Item -ItemType Directory -Force $DataDir | Out-Null

if (-not $UserName -or -not $Domain) {
    $msa = Get-ChildItem 'HKCU:\Software\Microsoft\IdentityCRL\UserExtendedProperties' -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -like '*@*' } | Select-Object -First 1
    if ($msa) {
        $Domain = 'MicrosoftAccount'
        $UserName = $msa.PSChildName
    } else {
        $Domain = $env:USERDOMAIN
        $UserName = $env:USERNAME
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$form = New-Object System.Windows.Forms.Form
$form.Text = '人脸解锁 - 保存登录密码'
$form.Size = New-Object System.Drawing.Size(460, 210)
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false

$label = New-Object System.Windows.Forms.Label
$label.Text = "将保存此账户的登录密码，用于人脸识别后自动解锁：`r`n$Domain\$UserName"
$label.SetBounds(18, 15, 420, 40)
$form.Controls.Add($label)

$tb = New-Object System.Windows.Forms.TextBox
$tb.UseSystemPasswordChar = $true
$tb.SetBounds(18, 65, 410, 26)
$form.Controls.Add($tb)

$hint = New-Object System.Windows.Forms.Label
$hint.Text = '密码仅以 DPAPI 加密形式保存在本机，不会上传。'
$hint.ForeColor = [System.Drawing.Color]::DimGray
$hint.SetBounds(18, 98, 420, 20)
$form.Controls.Add($hint)

$ok = New-Object System.Windows.Forms.Button
$ok.Text = '确定'
$ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
$ok.SetBounds(250, 130, 80, 30)
$form.Controls.Add($ok)

$cancel = New-Object System.Windows.Forms.Button
$cancel.Text = '取消'
$cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$cancel.SetBounds(348, 130, 80, 30)
$form.Controls.Add($cancel)

$form.AcceptButton = $ok
$form.CancelButton = $cancel
$form.Add_Shown({ $tb.Focus() })

$result = $form.ShowDialog()
if ($result -ne [System.Windows.Forms.DialogResult]::OK) {
    Write-Log 'cancelled by user'
    exit 1
}

$plain = $tb.Text
$form.Dispose()
if ([string]::IsNullOrEmpty($plain)) {
    Write-Log 'empty password'
    exit 1
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class FaceUnlockDpapi {
    [StructLayout(LayoutKind.Sequential)]
    struct BLOB { public int cbData; public IntPtr pbData; }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CryptProtectData(ref BLOB pDataIn, string szDataDescr, IntPtr pOptionalEntropy,
        IntPtr pvReserved, IntPtr pPromptStruct, int dwFlags, out BLOB pDataOut);

    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr hMem);

    public static byte[] Protect(byte[] data) {
        IntPtr buf = Marshal.AllocHGlobal(data.Length);
        try {
            Marshal.Copy(data, 0, buf, data.Length);
            BLOB inBlob = new BLOB();
            inBlob.cbData = data.Length;
            inBlob.pbData = buf;
            BLOB outBlob;
            if (!CryptProtectData(ref inBlob, "face-unlock", IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 0x4, out outBlob))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            try {
                byte[] result = new byte[outBlob.cbData];
                Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
                return result;
            } finally {
                LocalFree(outBlob.pbData);
            }
        } finally {
            Marshal.FreeHGlobal(buf);
        }
    }
}
'@

$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$bytes = [System.Text.Encoding]::Unicode.GetBytes($plain)
$blob = [FaceUnlockDpapi]::Protect($bytes)
$b64 = [Convert]::ToBase64String($blob)

$obj = [ordered]@{
    version        = 1
    created        = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    username       = $UserName
    domain         = $Domain
    sid            = $sid
    password_dpapi = $b64
}
$obj | ConvertTo-Json | Set-Content -Path $ConfigPath -Encoding utf8

& icacls $ConfigPath /inheritance:r /grant:r "NT AUTHORITY\SYSTEM:(F)" "BUILTIN\Administrators:(F)" "$env:USERDOMAIN\$env:USERNAME:(R)" | Out-Null

Write-Log "saved credential root=$Root user=$Domain\$UserName sid=$sid bytes=$($blob.Length)"
Write-Host "已保存：$ConfigPath"
Write-Host "账户：$Domain\$UserName"
