param(
  [Parameter(Mandatory)][string]$Model,
  [Parameter(Mandatory)][string]$Output,
  [string]$Python = 'python'
)
$ErrorActionPreference = 'Stop'
$Model = (Resolve-Path -LiteralPath $Model).Path
& $Python -m PyInstaller --noconfirm --onedir --console --noupx `
  --name Black_Kitty_Tracker --collect-binaries mediapipe --exclude-module scipy --exclude-module mediapipe.tasks.python.test --collect-submodules websockets `
  --collect-all cv2_enumerate_cameras --exclude-module pandas --exclude-module tkinter `
  --exclude-module jax --exclude-module jaxlib --add-data "$Model;." `
  --distpath $Output --workpath "$Output/pyi" --specpath "$Output" `
  "$PSScriptRoot/Face_Tracker.py"
if ($LASTEXITCODE -ne 0) { throw 'Tracker build failed.' }

$tracker = Join-Path $Output 'Black_Kitty_Tracker'
$internal = Join-Path $tracker '_internal'
foreach ($dll in Get-ChildItem -LiteralPath $internal -File | Where-Object Name -Match '^(opencv_world3410|libopenblas64__)') {
  $nested = Get-ChildItem -LiteralPath $internal -Filter $dll.Name -File -Recurse |
    Where-Object DirectoryName -ne $internal | Select-Object -First 1
  if ($nested -and (Get-FileHash -LiteralPath $nested.FullName).Hash -eq (Get-FileHash -LiteralPath $dll.FullName).Hash) {
    Remove-Item -LiteralPath $dll.FullName
  }
}
& (Join-Path $tracker 'Black_Kitty_Tracker.exe') --self-test
if ($LASTEXITCODE -ne 0) { throw 'Bundled face model failed its self-test. See tracker.log.' }