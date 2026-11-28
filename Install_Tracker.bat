@echo off
setlocal
cd /d "%~dp0"
if exist ".venv\Scripts\python.exe" goto install
where py >nul 2>nul
if errorlevel 1 goto missing
py -3.11 -m venv .venv
if errorlevel 1 goto missing
:install
".venv\Scripts\python.exe" -m pip install -r requirements.txt
if errorlevel 1 goto failed
".venv\Scripts\python.exe" -m pip check
if errorlevel 1 goto failed
echo Installation complete. Run Start_Tracker.bat.
pause
exit /b 0
:missing
echo Install Python 3.11 64-bit from python.org with the Python Launcher, then retry.
pause
exit /b 1
:failed
echo Installation failed. See the error above. Retry when internet is available.
pause
exit /b 1
