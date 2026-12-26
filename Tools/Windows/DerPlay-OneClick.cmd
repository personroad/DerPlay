@echo off
setlocal
chcp 65001 >nul
set PYTHONUTF8=1
set PYTHONUNBUFFERED=1
cd /d "%~dp0"
where py >nul 2>nul
if not errorlevel 1 (
  py -3 "%~dp0Windows\derplay_deploy.py" --root "%~dp0." %*
) else (
  python "%~dp0Windows\derplay_deploy.py" --root "%~dp0." %*
)
if errorlevel 1 pause
