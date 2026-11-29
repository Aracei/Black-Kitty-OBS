param(
  [Parameter(Mandatory)][string]$Model,
  [Parameter(Mandatory)][string]$Output,
  [string]$Python = 'python'
)
$ErrorActionPreference = 'Stop'
$Model = (Resolve-Path -LiteralPath $Model).Path
& $Python -m PyInstaller --noconfirm --onedir --console --noupx `
  --name Black_Kitty_Tracker --collect-all mediapipe --collect-submodules websockets `
  --collect-all cv2_enumerate_cameras --exclude-module pandas --exclude-module tkinter `
  --exclude-module jax --exclude-module jaxlib --add-data "$Model;." `
  --distpath $Output --workpath "$Output/pyi" --specpath "$Output" `
  "$PSScriptRoot/Face_Tracker.py"
if ($LASTEXITCODE -ne 0) { throw 'Tracker build failed.' }
