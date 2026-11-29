@echo off
setlocal
set "PLUGIN=com.aracei.blackkitty.sdPlugin"
set "DEST=%APPDATA%\Elgato\StreamDeck\Plugins"
if not exist "%~dp0%PLUGIN%\manifest.json" (
  echo Extract the full ZIP first. Plugin folder not found.
  pause
  exit /b 1
)
tasklist /FI "IMAGENAME eq StreamDeck.exe" /NH | find /I "StreamDeck.exe" >nul
if not errorlevel 1 (
  echo Quit Stream Deck from the system tray and run this again.
  pause
  exit /b 1
)
if not exist "%APPDATA%\Elgato\StreamDeck" (
  echo Install and start Elgato Stream Deck once first.
  pause
  exit /b 1
)
if not exist "%DEST%" mkdir "%DEST%"
xcopy "%~dp0%PLUGIN%\*" "%DEST%\%PLUGIN%\" /E /I /Y /Q >nul
if errorlevel 1 (
  echo Copy failed. Install manually using STREAM_DECK.md.
  pause
  exit /b 1
)
echo Plugin files copied. Start Stream Deck, add Black Kitty actions, configure OBS port and password.
pause
