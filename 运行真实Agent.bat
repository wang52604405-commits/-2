@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run-codex-agents.ps1"
echo.
echo 已结束。按任意键关闭窗口。
pause >nul
