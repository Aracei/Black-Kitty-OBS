$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path -Parent $PSScriptRoot
# If extracted beside the existing installation, update it directly.
$existing = Join-Path (Split-Path -Parent $root) 'Black_Kitty_OBS_0.7.1'
if ((Split-Path -Leaf $root) -ne 'Black_Kitty_OBS_0.7.1' -and (Test-Path -LiteralPath (Join-Path $existing 'Black_Kitty_Tracker.exe') -PathType Leaf)) { $root = $existing }
$destination = Join-Path $root 'Black_Kitty_Tracker.exe'
if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) { throw 'Existing tracker not found. Extract this update into Black_Kitty_OBS_0.7.1 (the folder containing the EXE) and run again.' }
Write-Host "Updating: $destination"
if (-not [Environment]::Is64BitOperatingSystem -or [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE') -eq 'ARM64') { throw 'Windows x64 (Intel/AMD) is required.' }
if (Get-Process Black_Kitty_Tracker -ErrorAction SilentlyContinue) { throw 'Close OBS and all Black Kitty tracker processes before updating.' }
$work = Join-Path ([IO.Path]::GetTempPath()) ('BlackKittyBuild-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
function Invoke-Checked([string]$exe,[string[]]$params) {
    & $exe @params
    if ($LASTEXITCODE -ne 0) { throw "Command failed ($LASTEXITCODE): $exe $($params -join ' ')" }
}
try {
    Write-Host '[1/5] Downloading private Python 3.11 x64 (no system installation)...'
    $package = Join-Path $work 'python.zip'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://api.nuget.org/v3-flatcontainer/python/3.11.9/python.3.11.9.nupkg' -OutFile $package
    $pythonDir = Join-Path $work 'python'
    Expand-Archive -LiteralPath $package -DestinationPath $pythonDir
    $python = Join-Path $pythonDir 'tools\python.exe'
    if (-not (Test-Path -LiteralPath $python)) { throw 'Python package is invalid.' }
    & $python -m pip --version
    if ($LASTEXITCODE -ne 0) { Invoke-Checked $python @('-m','ensurepip','--upgrade') }
    Write-Host '[2/5] Installing local build dependencies (internet required)...'
    Invoke-Checked $python @('-m','pip','install','--disable-pip-version-check','--no-cache-dir','--only-binary=:all:','--index-url','https://pypi.org/simple','-r',(Join-Path $PSScriptRoot 'requirements.txt'))
    Invoke-Checked $python @('-m','pip','check')
    Write-Host '[3/5] Downloading official face model...'
    $source = Join-Path $work 'Face_Tracker.py'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Face_Tracker.py') -Destination $source
    $model = Join-Path $work 'face_landmarker.task'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task' -OutFile $model
    Invoke-Checked $python @($source,'--self-test')
    Write-Host '[4/5] Building standalone Windows EXE...'
    $dist=Join-Path $work 'dist'
    Push-Location $work
    try {
        Invoke-Checked $python @('-m','PyInstaller','--noconfirm','--clean','--onefile','--console','--noupx','--name','Black_Kitty_Tracker','--collect-all','mediapipe','--collect-submodules','websockets','--add-data',($model+':.'),'--distpath',$dist,'--workpath',(Join-Path $work 'pyi-work'),'--specpath',$work,$source)
    } finally { Pop-Location }
    $exe = Join-Path $dist 'Black_Kitty_Tracker.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw 'Build did not produce an EXE.' }
    Write-Host '[5/5] Testing frozen EXE without camera...'
    Invoke-Checked $exe @('--self-test')
    $log = Join-Path $dist 'tracker.log'
    if (-not (Test-Path -LiteralPath $log) -or -not ((Get-Content -LiteralPath $log -Raw).Contains('SELF-TEST OK'))) { throw 'Frozen self-test did not complete.' }
    if (Get-Process Black_Kitty_Tracker -ErrorAction SilentlyContinue) { throw 'Tracker is running. Close OBS and retry.' }
    $pending = $destination + '.new'
    Copy-Item -LiteralPath $exe -Destination $pending -Force
    if (Test-Path -LiteralPath $destination) {
        $backup = $destination + '.backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        [IO.File]::Replace($pending,$destination,$backup)
        Write-Host "Previous EXE saved: $backup"
    } else { Move-Item -LiteralPath $pending -Destination $destination }
    Write-Host 'SUCCESS. Tracker 0.7.3 installed. Keep the existing Lua and HTML.'
    Remove-Item -LiteralPath $work -Recurse -Force
} catch {
    Write-Host "BUILD FAILED: $_" -ForegroundColor Red
    Write-Host "Build files retained for diagnostics: $work"
    throw
}
