@echo off
rem 启动后台识别代理（计划任务）并打开状态面板
setlocal
set "ROOT=%~dp0.."
start "" "%ROOT%\runtime\pythonw.exe" "%ROOT%\app\agent.py"
start "" "%ROOT%\runtime\pythonw.exe" "%ROOT%\app\status_ui.py"
