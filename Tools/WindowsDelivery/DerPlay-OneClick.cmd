@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update\DerPlay-OneClick.ps1"
set "rc=%ERRORLEVEL%"
if not "%rc%"=="0" powershell.exe -NoProfile -Command "Write-Host ([string]([char]25805)+[char]20316+[char]22833+[char]36133+[char]65292+[char]35831+[char]26597+[char]30475+[char]19978+[char]26041+[char]38169+[char]35823) -ForegroundColor Red"
pause
exit /b %rc%
