@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  py -3.12 -m venv .venv
  if errorlevel 1 goto failed
)
if not exist ".venv\bk-deps-ok" (
  ".venv\Scripts\python.exe" -m pip install -r requirements.txt
  if errorlevel 1 goto failed
  type nul > ".venv\bk-deps-ok"
)
".venv\Scripts\python.exe" Face_Tracker.py --fps 20 --managed
if errorlevel 1 goto failed
exit /b 0
:failed
echo Tracker setup or launch failed. Check Python 3.12 x64, internet, and the camera.
pause
exit /b 1
