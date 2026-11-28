param(
    [string]$Python = 'python',
    [string]$BuildDirectory = (Join-Path $PSScriptRoot 'build'),
    [string]$OutputDirectory = (Split-Path $PSScriptRoot -Parent)
)
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'Face_Tracker.py'
$model = Join-Path $PSScriptRoot 'face_landmarker.task'
& $Python -m PyInstaller --noconfirm --onefile --console --noupx `
    --name Black_Kitty_Tracker --collect-all mediapipe --collect-submodules websockets `
    --collect-all cv2_enumerate_cameras --exclude-module pandas --exclude-module tkinter `
    --add-data ($model + ':.') --distpath $OutputDirectory `
    --workpath (Join-Path $BuildDirectory 'pyi') --specpath $BuildDirectory $source
if ($LASTEXITCODE -ne 0) { throw "PyInstaller exited with code $LASTEXITCODE." }
$exe = Join-Path $OutputDirectory 'Black_Kitty_Tracker.exe'
& $exe --self-test
if ($LASTEXITCODE -ne 0) { throw "Bundled self-test exited with code $LASTEXITCODE." }
$csc = Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$installer = Join-Path $OutputDirectory 'Setup_Black_Kitty.exe'
& $csc /nologo /target:winexe /platform:x64 /optimize+ /r:System.Windows.Forms.dll "/out:$installer" (Join-Path $PSScriptRoot 'SetupBlackKitty.cs')
if ($LASTEXITCODE -ne 0) { throw "Installer compiler exited with code $LASTEXITCODE." }
