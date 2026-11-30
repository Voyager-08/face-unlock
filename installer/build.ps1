#requires -Version 5.1
<#
    打包：把「运行所需的文件」拷到 stage，再用 Inno Setup 生成安装包。
    只发布 app/ models/ scripts/ cp\FaceUnlockCP.dll + 虚拟环境（runtime）；
    源码、测试脚本、.obj/.cpp、__pycache__ 一律不进安装包。

    用法：
        powershell -ExecutionPolicy Bypass -File installer\build.ps1
    可选参数：
        -Source <仓库根>      默认本脚本上一级
        -Venv   <虚拟环境>    默认 <仓库根>\.venv
        -Iscc   <ISCC.exe>    默认自动查找 Inno Setup 6
#>
param(
    [string]$Source = '',
    [string]$Work = $PSScriptRoot,
    [string]$Venv = '',
    [string]$Iscc = ''
)

$ErrorActionPreference = 'Stop'

if (-not $Source) { $Source = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path }
$Source = (Resolve-Path -LiteralPath $Source).Path
if (-not $Venv) { $Venv = Join-Path $Source '.venv' }
$Venv = (Resolve-Path -LiteralPath $Venv -ErrorAction SilentlyContinue)
if (-not $Venv -or -not (Test-Path (Join-Path $Venv 'Scripts\python.exe'))) {
    throw "找不到虚拟环境：$Venv`n请先按 README 创建 .venv 并安装依赖。"
}

if (-not $Iscc) {
    foreach ($p in @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
                     "$env:ProgramFiles\Inno Setup 6\ISCC.exe")) {
        if ($p -and (Test-Path -LiteralPath $p)) { $Iscc = $p; break }
    }
}
if (-not $Iscc -or -not (Test-Path -LiteralPath $Iscc)) {
    throw '找不到 Inno Setup 6 的 ISCC.exe，请安装 Inno Setup 6 或用 -Iscc 指定路径。'
}

$stage = Join-Path $Work 'stage'
$out = Join-Path $Work 'output'
Write-Host "源码目录 : $Source"
Write-Host "虚拟环境 : $Venv"

if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage, $out | Out-Null

# ---- 1. 只暂存运行时代码 ------------------------------------------------
foreach ($d in 'app', 'models', 'scripts') {
    Copy-Item -LiteralPath (Join-Path $Source $d) -Destination (Join-Path $stage $d) -Recurse -Force
}
Get-ChildItem -LiteralPath $stage -Recurse -Directory -Filter '__pycache__' |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Get-ChildItem -LiteralPath $stage -Recurse -File -Filter '*.pyc' |
    Remove-Item -Force -ErrorAction SilentlyContinue
Write-Host '已暂存 app / models / scripts'

# ---- 2. 凭据提供程序 DLL ------------------------------------------------
$dll = Join-Path $Source 'cp\FaceUnlockCP.dll'
if (-not (Test-Path -LiteralPath $dll)) {
    Write-Host '未找到 FaceUnlockCP.dll，开始编译…'
    & cmd.exe /c "`"$(Join-Path $Source 'cp\build.bat')`""
    if (-not (Test-Path -LiteralPath $dll)) { throw '凭据提供程序编译失败，请检查 Visual Studio 生成工具。' }
}
New-Item -ItemType Directory -Force (Join-Path $stage 'cp') | Out-Null
Copy-Item -LiteralPath $dll -Destination (Join-Path $stage 'cp\FaceUnlockCP.dll') -Force
Write-Host '已暂存 cp\FaceUnlockCP.dll'

# ---- 3. Python 运行时（自包含：基础解释器 + 站点包 → runtime） ----------
Write-Host '构建自包含运行时（基础 Python + 站点包，稍等）…'

# 从 .venv\pyvenv.cfg 读取基础解释器目录，避免写死构建机盘符
$pyvenvCfg = Join-Path $Venv 'pyvenv.cfg'
$basePython = ''
if (Test-Path -LiteralPath $pyvenvCfg) {
    $homeLine = Get-Content -LiteralPath $pyvenvCfg | Where-Object { $_ -match '^home\s*=' } | Select-Object -First 1
    if ($homeLine) { $basePython = ($homeLine -split '=', 2)[1].Trim() }
}
if (-not $basePython -or -not (Test-Path -LiteralPath (Join-Path $basePython 'python.exe'))) {
    throw "无法从 $pyvenvCfg 确定基础 Python（home=$basePython）"
}
Write-Host "基础解释器: $basePython"

# 复制完整基础 Python（不含它自己的 site-packages，避免混入无关包）
$rc = Start-Process -FilePath 'robocopy.exe' -Wait -PassThru -NoNewWindow -ArgumentList @(
    "`"$basePython`"", "`"$stage\runtime`"", '/E',
    '/XD', '__pycache__', 'Include', 'share', 'Doc', 'Lib\site-packages',
    '/XF', '*.pyc', '*.pdb',
    '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
if ($rc.ExitCode -ge 8) { throw "复制基础 Python 失败，退出码 $($rc.ExitCode)" }

# 再把 .venv 的站点包覆盖进 runtime\Lib\site-packages
$sitePkgs = Join-Path $Venv 'Lib\site-packages'
$rc = Start-Process -FilePath 'robocopy.exe' -Wait -PassThru -NoNewWindow -ArgumentList @(
    "`"$sitePkgs`"", "`"$stage\runtime\Lib\site-packages`"", '/E',
    '/XD', '__pycache__',
    '/XF', '*.pyc', '*.pdb', '*.lib', '*.exp',
    '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
if ($rc.ExitCode -ge 8) { throw "复制站点包失败，退出码 $($rc.ExitCode)" }
Write-Host '已暂存 runtime（自包含，可在任意目录运行）'

# ---- 4. 图标 ------------------------------------------------------------
$py = Join-Path $Venv 'Scripts\python.exe'
$iconScript = Join-Path $Work 'make_icon.py'
$icoPath = Join-Path $Work 'face.ico'
@'
import sys
from PIL import Image, ImageDraw


def face(size):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    s = size / 64.0
    d.ellipse((4 * s, 4 * s, 60 * s, 60 * s), fill=(255, 203, 50, 255),
              outline=(224, 168, 20, 255), width=max(1, int(2 * s)))
    d.ellipse((19 * s, 23 * s, 27 * s, 34 * s), fill=(70, 50, 10, 255))
    d.ellipse((37 * s, 23 * s, 45 * s, 34 * s), fill=(70, 50, 10, 255))
    d.arc((17 * s, 28 * s, 47 * s, 52 * s), start=15, end=165,
          fill=(70, 50, 10, 255), width=max(1, int(4 * s)))
    d.ellipse((12 * s, 10 * s, 22 * s, 18 * s), fill=(255, 245, 200, 170))
    return img


face(256).save(sys.argv[1], format="ICO",
               sizes=[(16, 16), (24, 24), (32, 32), (48, 48),
                      (64, 64), (128, 128), (256, 256)])
'@ | Set-Content -LiteralPath $iconScript -Encoding utf8
& $py $iconScript $icoPath
if (-not (Test-Path -LiteralPath $icoPath)) { throw '图标生成失败' }
Copy-Item -LiteralPath $icoPath -Destination (Join-Path $stage 'face.ico') -Force
Write-Host '已暂存 face.ico'

$size = (Get-ChildItem -LiteralPath $stage -Recurse -File | Measure-Object Length -Sum).Sum
Write-Host ("暂存体积 : {0:N1} MB" -f ($size / 1MB))

# ---- 5. 编译安装包 ------------------------------------------------------
$env:FACEUNLOCK_STAGE = $stage
$env:FACEUNLOCK_WORK = $Work
Write-Host '编译安装包…'
& $Iscc (Join-Path $Work 'FaceUnlock.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC 编译失败，退出码 $LASTEXITCODE" }

Write-Host ''
Write-Host "输出目录 : $out" -ForegroundColor Green
Get-ChildItem -LiteralPath $out -Filter '*.exe' | ForEach-Object {
    Write-Host ("安装包   : {0} ({1:N1} MB)" -f $_.FullName, ($_.Length / 1MB)) -ForegroundColor Green
}
