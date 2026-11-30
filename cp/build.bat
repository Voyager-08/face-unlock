@echo off
rem 编译凭据提供程序 DLL。必须在本目录下执行，产物留在本目录。
rem 需要：Visual Studio 生成工具（MSVC x64）+ Windows SDK。
setlocal
set "HERE=%~dp0"
set "VCVARS="

if defined VCVARS64_BAT if exist "%VCVARS64_BAT%" set "VCVARS=%VCVARS64_BAT%"

if not defined VCVARS (
    set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
    if exist "%VSWHERE%" for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do (
        if exist "%%i\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%%i\VC\Auxiliary\Build\vcvars64.bat"
    )
)

if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS if exist "D:\software\VisualStudio\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=D:\software\VisualStudio\VC\Auxiliary\Build\vcvars64.bat"

if not defined VCVARS (
    echo [error] 找不到 vcvars64.bat，请安装 Visual Studio C++ 生成工具，
    echo         或设置 VCVARS64_BAT 环境变量指向它。
    exit /b 1
)

echo [info] 使用 %VCVARS%
call "%VCVARS%" >nul
if errorlevel 1 (
    echo [error] vcvars64 初始化失败
    exit /b 1
)

cd /d "%HERE%"
cl /nologo /LD /MT /O2 /EHsc /utf-8 /DUNICODE /D_UNICODE FaceUnlockCP.cpp ^
   /link /DEF:FaceUnlockCP.def /OUT:FaceUnlockCP.dll ^
   ole32.lib oleaut32.lib uuid.lib shlwapi.lib crypt32.lib secur32.lib advapi32.lib user32.lib gdi32.lib
if errorlevel 1 (
    echo [error] 编译失败（若提示 DLL 被占用，先运行 scripts\stop_agent.ps1 并注销再试）
    exit /b 1
)

del /q *.obj *.exp *.lib *.ilk 2>nul
echo [ok] %HERE%FaceUnlockCP.dll
endlocal
