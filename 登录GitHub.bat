@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& 'C:\Program Files\GitHub CLI\gh.exe' auth login --hostname github.com --web --clipboard --git-protocol https"
echo.
echo 登录完成后，可以运行“备份到GitHub.bat”。
pause
