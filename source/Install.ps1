$ErrorActionPreference = 'Stop'
if (Get-Process | Where-Object ProcessName -in @('obs64', 'obs32', 'Black_Kitty_Tracker')) {
    throw 'Close OBS and Black Kitty Tracker, then run this installer again.'
}

$package = Split-Path $PSScriptRoot -Parent
$downloads = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
$existing = Join-Path $downloads 'Black_Kitty_OBS_0.7.1'
$files = @(
    @{ New = Join-Path $package 'Black_Kitty_OBS_0.7.4.html'; Live = Join-Path $downloads 'Black_Kitty_OBS_0.7.1_diag2.html' }
    @{ New = Join-Path $package 'Black_Kitty_Hotkeys.lua'; Live = Join-Path $downloads 'Black_Kitty_Hotkeys_fix2.lua' }
    @{ New = Join-Path $package 'Black_Kitty_Tracker.exe'; Live = Join-Path $existing 'Black_Kitty_Tracker.exe' }
)
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
foreach ($file in $files) {
    if (-not ((Test-Path -LiteralPath $file.New -PathType Leaf) -and (Test-Path -LiteralPath $file.Live -PathType Leaf))) {
        throw "Expected package or installed file missing: $($file.Live). Use the manual installation instructions."
    }
    $file.Backup = $file.Live + '.backup-' + $stamp
    $file.Stage = $file.Live + '.install-' + $stamp
}
$changed = [System.Collections.Generic.List[hashtable]]::new()
try {
    foreach ($file in $files) {
        Copy-Item -LiteralPath $file.New -Destination $file.Stage
    }
    if (Get-Process | Where-Object ProcessName -in @('obs64', 'obs32', 'Black_Kitty_Tracker')) {
        throw 'OBS or the tracker started during installation.'
    }
    foreach ($file in $files) {
        [IO.File]::Replace($file.Stage, $file.Live, $file.Backup)
        $changed.Add($file)
    }
}
catch {
    $failure = $_
    for ($i = $changed.Count - 1; $i -ge 0; $i--) {
        $file = $changed[$i]
        try {
            Copy-Item -LiteralPath $file.Backup -Destination $file.Stage
            [IO.File]::Replace($file.Stage, $file.Live, [System.Management.Automation.Language.NullString]::Value)
        }
        catch {
            Write-Error -ErrorAction Continue "Automatic rollback failed. Backup: $($file.Backup)"
        }
    }
    throw $failure
}
finally {
    foreach ($file in $files) {
        if (Test-Path -LiteralPath $file.Stage -PathType Leaf) { Remove-Item -LiteralPath $file.Stage }
    }
}
Write-Host 'Black Kitty OBS 0.7.4 installed. Open OBS and enable Face Capture in the avatar settings.'
Write-Host "The three previous files are saved with this suffix: .backup-$stamp"
