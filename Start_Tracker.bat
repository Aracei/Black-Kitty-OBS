@echo off
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  echo Run Install_Tracker.bat first.
  pause
  exit /b 1
)
rem Change --camera 0 to --camera 1 or 2 if needed. Add --preview for a local camera window.
".venv\Scripts\python.exe" Face_Tracker.py --camera 0 --fps 20 %*
pause
