#requires -Version 5.1
<#
    保存当前登录账户的密码（DPAPI 机器级加密），供凭据提供程序解锁时提交。
    -Root 默认取脚本所在目录的上一级（即安装目录）。
    保存前会用 LogonUser 校验；密码不正确或系统禁止密码登录时不会覆盖旧配置。
#>
param(
    [string]$UserName,
    [string]$Domain,
    [string]$Root
)

$ErrorActionPreference = 'Stop'

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path
$DataDir    = Join-Path $Root 'data'
$LogDir     = Join-Path $Root 'logs'
$ConfigPath = Join-Path $DataDir 'credential.json'
$LogPath    = Join-Path $LogDir 'setup.log'
$PasswordLessKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\PasswordLess\Device'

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
$isMsa = $Domain -eq 'MicrosoftAccount'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ('FaceUnlockNativeV2' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class FaceUnlockNativeV2 {
    [StructLayout(LayoutKind.Sequential)]
    struct BLOB { public int cbData; public IntPtr pbData; }

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool LogonUser(string lpszUsername, string lpszDomain, string lpszPassword,
        int dwLogonType, int dwLogonProvider, out IntPtr phToken);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr hObject);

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
}

function Show-Info([string]$text, [string]$title = '人脸解锁') {
    [System.Windows.Forms.MessageBox]::Show($text, $title,
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
}

function Test-PasswordLessOnly {
    try {
        $v = Get-ItemProperty -Path $PasswordLessKey -Name 'DevicePasswordLessBuildVersion' -ErrorAction Stop
        return ([int]$v.DevicePasswordLessBuildVersion -eq 2)
    } catch {
        return $false
    }
}

function Disable-PasswordLessOnly {
    New-Item -Path $PasswordLessKey -Force | Out-Null
    New-ItemProperty -Path $PasswordLessKey -Name 'DevicePasswordLessBuildVersion' -Value 0 `
        -PropertyType DWord -Force | Out-Null
    return ([int](Get-ItemProperty -Path $PasswordLessKey -Name 'DevicePasswordLessBuildVersion').DevicePasswordLessBuildVersion -eq 0)
}

function Test-Credential([string]$User, [string]$Dom, [string]$Pass) {
    $token = [IntPtr]::Zero
    $ok = [FaceUnlockNativeV2]::LogonUser($User, $Dom, $Pass, 2, 0, [ref]$token)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($ok -and $token -ne [IntPtr]::Zero) {
        [FaceUnlockNativeV2]::CloseHandle($token) | Out-Null
    }
    return [pscustomobject]@{ Ok = [bool]$ok; Error = [int]$err }
}

if ($isMsa -and (Test-PasswordLessOnly)) {
    Write-Log 'passwordless-only is enabled'
    $msg = @"
检测到系统启用了「仅允许 Windows Hello 登录 Microsoft 账户」。

这会禁止第三方凭据提供程序用密码自动解锁，即使密码完全正确也会提示“凭据无效”。

是否现在关闭这个限制？
（关闭后可能需要注销或重启一次，密码登录才会恢复。）
"@
    $r = [System.Windows.Forms.MessageBox]::Show($msg, '人脸解锁 - 关闭 Windows Hello 专用登录',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
        if (Disable-PasswordLessOnly) {
            Write-Log 'passwordless-only disabled'
            Show-Info "已关闭「仅允许 Windows Hello 登录」。`r`n`r`n如果下面验证密码仍然失败，请先注销或重启一次，再重新运行本窗口保存密码。"
        } else {
            Write-Log 'failed to disable passwordless-only'
            Show-Info '关闭失败，请手动到「设置 → 账户 → 登录选项」关闭「仅允许 Windows Hello 登录」。'
        }
    } else {
        Write-Log 'user kept passwordless-only'
    }
}

$plain = $null
$validated = $false
while (-not $validated) {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = '人脸解锁 - 保存登录密码'
    $form.Size = New-Object System.Drawing.Size(480, 250)
    $form.StartPosition = 'CenterScreen'
    $form.TopMost = $true
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false

    $label = New-Object System.Windows.Forms.Label
    $label.Text = "将保存此账户的登录密码，用于人脸识别后自动解锁：`r`n$Domain\$UserName"
    $label.SetBounds(18, 15, 440, 40)
    $form.Controls.Add($label)

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.UseSystemPasswordChar = $true
    $tb.SetBounds(18, 65, 430, 26)
    $form.Controls.Add($tb)

    $hint = New-Object System.Windows.Forms.Label
    if ($isMsa) {
        $hint.Text = '请输入 Microsoft 账户密码（不是 PIN，也不是本地旧密码）。保存前会校验。'
    } else {
        $hint.Text = '请输入当前 Windows 账户密码。保存前会校验，密码仅以 DPAPI 加密形式保存在本机。'
    }
    $hint.ForeColor = [System.Drawing.Color]::DimGray
    $hint.SetBounds(18, 98, 440, 36)
    $form.Controls.Add($hint)

    $link = New-Object System.Windows.Forms.LinkLabel
    $link.Text = '忘记密码？到 account.microsoft.com 重置'
    $link.SetBounds(18, 136, 440, 20)
    $link.add_Click({ Start-Process 'https://account.microsoft.com/security' })
    $form.Controls.Add($link)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = '校验并保存'
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.SetBounds(270, 170, 90, 30)
    $form.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = '取消'
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $cancel.SetBounds(368, 170, 80, 30)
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
        Show-Info '密码不能为空。'
        continue
    }

    Write-Log 'validating credential'
    $check = Test-Credential $UserName $Domain $plain
    if ($check.Ok) {
        $validated = $true
        Write-Log 'credential validated'
        break
    }

    Write-Log ("credential validation failed error=" + $check.Error)
    switch ($check.Error) {
        1326 { $reason = '密码不正确，或系统仍然禁止密码登录。' }
        1331 { $reason = '该账户已被禁用。' }
        1907 { $reason = '需要先修改密码才能登录。' }
        1327 { $reason = '账户限制（例如不允许空密码）。' }
        1328 { $reason = '账户策略限制了登录。' }
        default { $reason = "登录失败，错误码 $($check.Error)。" }
    }
    $extra = ''
    if ($isMsa) {
        $extra = "`r`n`r`n请输入 Microsoft 账户密码（不是 PIN，也不是本地旧密码）。`r`n如果刚刚关闭了「仅允许 Windows Hello 登录」，请先注销或重启再试。"
    }
    Show-Info ($reason + $extra) '密码验证失败'
}

$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$bytes = [System.Text.Encoding]::Unicode.GetBytes($plain)
$blob = [FaceUnlockNativeV2]::Protect($bytes)
$b64 = [Convert]::ToBase64String($blob)

$obj = [ordered]@{
    version        = 1
    created        = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    username       = $UserName
    domain         = $Domain
    sid            = $sid
    password_dpapi = $b64
}
$json = $obj | ConvertTo-Json
[System.IO.File]::WriteAllText($ConfigPath, $json, (New-Object System.Text.UTF8Encoding($false)))

& icacls $ConfigPath /inheritance:r /grant:r "NT AUTHORITY\SYSTEM:(F)" "BUILTIN\Administrators:(F)" "$env:USERDOMAIN\$env:USERNAME:(R)" | Out-Null

Write-Log "saved verified credential root=$Root user=$Domain\$UserName sid=$sid bytes=$($blob.Length)"
Write-Host "已保存（已校验）：$ConfigPath"
Write-Host "账户：$Domain\$UserName"
Show-Info "密码校验通过并已保存。`r`n`r`n现在可以锁屏（Win+L）测试人脸自动解锁。" '人脸解锁'
