@echo off
rem 启动后台识别代理（计划任务）并打开状态面板
setlocal
set "ROOT=%~dp0.."
schtasks /run /tn FaceUnlockAgent >nul 2>&1
start "" "%ROOT%\runtime\Scripts\pythonw.exe" "%ROOT%\app\status_ui.py"
