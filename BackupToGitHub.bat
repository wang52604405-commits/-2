@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0backup-to-github.ps1"
echo.
echo Finished. Press any key to close.
pause >nul
