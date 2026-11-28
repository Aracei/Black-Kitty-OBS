@echo off
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  echo Run Install_Tracker.bat first.
  pause
  exit /b 1
)
".venv\Scripts\python.exe" Face_Tracker.py --demo --fps 20
pause
