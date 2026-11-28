$ErrorActionPreference = 'Stop'
$legacy = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
$legacyFiles = @(
    (Join-Path $legacy 'Black_Kitty_OBS_0.7.1_diag2.html'),
    (Join-Path $legacy 'Black_Kitty_Hotkeys_fix2.lua'),
    (Join-Path $legacy 'Black_Kitty_OBS_0.7.1\Black_Kitty_Tracker.exe')
)
if (@($legacyFiles | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }).Count -eq $legacyFiles.Count) {
    & (Join-Path $PSScriptRoot 'Install.ps1')
} else {
    & (Join-Path $PSScriptRoot 'FirstInstall.ps1')
}
