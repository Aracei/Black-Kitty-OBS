@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0update_source\Setup.ps1"
if errorlevel 1 (
  echo Setup failed. See the error above. No automatic changes were made to OBS.
  pause
  exit /b 1
)
echo Update complete. You do not need to run this BAT again.
pause
