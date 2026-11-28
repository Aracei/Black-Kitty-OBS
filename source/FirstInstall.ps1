param(
    [string]$ObsRoot = (Join-Path $env:ProgramFiles 'obs-studio'),
    [string]$ConfigRoot = (Join-Path $env:APPDATA 'obs-studio'),
    [string]$InstallRoot = (Join-Path $env:LOCALAPPDATA 'Black Kitty OBS'),
    [switch]$NoLaunch
)
$ErrorActionPreference = 'Stop'
$obs = Join-Path $ObsRoot 'bin\64bit\obs64.exe'
if (-not (Test-Path -LiteralPath $obs -PathType Leaf)) {
    throw 'Установи OBS Studio для Windows x64 и снова запусти установщик Black Kitty.'
}
$normalConfig = Join-Path $env:APPDATA 'obs-studio'
if (([IO.Path]::GetFullPath($ConfigRoot) -ieq [IO.Path]::GetFullPath($normalConfig)) -and
    (Get-Process | Where-Object ProcessName -in @('obs64', 'obs32', 'Black_Kitty_Tracker'))) {
    throw 'Закрой OBS и снова запусти установщик Black Kitty.'
}
$package = Split-Path $PSScriptRoot -Parent
$scriptPath = (Join-Path $InstallRoot 'Black_Kitty_Hotkeys.lua').Replace('\', '/')
$htmlPath = (Join-Path $InstallRoot 'Black_Kitty_OBS_0.7.4.html').Replace('\', '/')
$sceneFolder = Join-Path $ConfigRoot 'basic\scenes'
$scenePath = Join-Path $sceneFolder 'Black_Kitty_OBS.json'
if (Test-Path -LiteralPath $scenePath) {
    $existing = Get-Content -LiteralPath $scenePath -Raw | ConvertFrom-Json
    $oldScripts = @($existing.modules.'scripts-tool')
    if ($scriptPath -notin $oldScripts.path) {
        throw 'Коллекция Black Kitty OBS уже существует. Переименуй её в OBS перед первой установкой.'
    }
}

$wsPath = Join-Path $ConfigRoot 'plugin_config\obs-websocket\config.json'
$ws = @{}
if (Test-Path -LiteralPath $wsPath) {
    $settings = Get-Content -LiteralPath $wsPath -Raw | ConvertFrom-Json
    foreach ($property in $settings.PSObject.Properties) {
        $ws[$property.Name] = $property.Value
    }
}
if (-not $ws.server_enabled -or -not $ws.ContainsKey('auth_required')) {
    $ws.auth_required = $true
}
if ($ws.server_port -notin 1..65535) { $ws.server_port = 4455 }
if ($ws.auth_required -and -not $ws.server_password) {
    $ws.server_password = [Guid]::NewGuid().ToString('N')
}
$ws.server_enabled = $true
$setup = @{
    host = '127.0.0.1'
    port = $ws.server_port
    password = $(if ($ws.auth_required) { $ws.server_password } else { '' })
    source = 'Black Kitty Microphone'
    auto = $true
    clean = $true
}
$json = ($setup | ConvertTo-Json -Compress).Replace('<', '\u003c').Replace('>', '\u003e').Replace('&', '\u0026')
$bootstrap = '<script>try{const k="black-kitty-obs-v2";if(!localStorage.getItem(k))localStorage.setItem(k,JSON.stringify(' + $json + '))}catch{}</script>'
$template = [IO.File]::ReadAllText((Join-Path $package 'Black_Kitty_OBS_0.7.4.html'))
if (-not $template.Contains('<head>')) { throw 'HTML повреждён. Распакуй архив заново.' }

function Write-TextFile([string]$Path, [string]$Text) {
    $stage = $Path + '.install-' + [Guid]::NewGuid().ToString('N')
    try {
        [IO.File]::WriteAllText($stage, $Text, [Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $Path) {
            [IO.File]::Replace($stage, $Path, [System.Management.Automation.Language.NullString]::Value)
        } else {
            [IO.File]::Move($stage, $Path)
        }
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage }
    }
}
function New-ObsSource([string]$Name, [string]$Id, [hashtable]$Settings) {
    return @{
        name = $Name
        uuid = [Guid]::NewGuid().ToString()
        id = $Id
        versioned_id = $Id
        settings = $Settings
        enabled = $true
        muted = $false
        volume = 1.0
        balance = 0.5
        mixers = 255
        hotkeys = @{}
    }
}
function New-ObsSceneItem($Source, [int]$Id) {
    return @{
        name = $Source.name
        source_uuid = $Source.uuid
        id = $Id
        visible = $true
        locked = $false
        align = 5
        pos = @{x=0.0; y=0.0}
        scale = @{x=1.0; y=1.0}
        bounds_type = 0
    }
}
$null = New-Item -ItemType Directory -Force -Path $sceneFolder, $InstallRoot, (Split-Path $wsPath -Parent)
foreach ($file in @('Black_Kitty_Tracker.exe', 'Black_Kitty_Hotkeys.lua')) {
    Copy-Item -LiteralPath (Join-Path $package $file) -Destination (Join-Path $InstallRoot $file) -Force
}
Write-TextFile $htmlPath ($template.Replace('<head>', '<head>' + $bootstrap))
Write-TextFile $wsPath ($ws | ConvertTo-Json -Depth 16)
if (-not (Test-Path -LiteralPath $scenePath)) {
    $browser = New-ObsSource 'Black Kitty' 'browser_source' @{
        is_local_file=$true; local_file=$htmlPath; width=1920; height=1080
        shutdown=$false; restart_when_active=$false
    }
    $mic = New-ObsSource 'Black Kitty Microphone' 'wasapi_input_capture' @{device_id='default'}
    $hotkeys = New-ObsSource 'Black Kitty Control v1' 'text_gdiplus' @{text=''; read_from_file=$false}
    $lease = New-ObsSource 'Black Kitty Face Control v1' 'text_gdiplus' @{text='BKF1|off'; read_from_file=$false}
    $program = New-ObsSource 'Black Kitty' 'scene' @{
        id_counter=2; custom_size=$false
        items=@((New-ObsSceneItem $browser 1), (New-ObsSceneItem $mic 2))
    }
    # OBS source and scene names share a namespace.
    $program.name = 'Black Kitty Avatar'
    $internal = New-ObsSource 'Black Kitty Control (internal)' 'scene' @{
        id_counter=2; custom_size=$false
        items=@((New-ObsSceneItem $hotkeys 1), (New-ObsSceneItem $lease 2))
    }
    $collection = @{
        name = 'Black Kitty OBS'
        current_scene = $program.name
        current_program_scene = $program.name
        scene_order = @(@{name=$program.name}, @{name=$internal.name})
        sources = @($browser, $mic, $hotkeys, $lease, $program, $internal)
        groups = @()
        transitions = @()
        current_transition = 'Fade'
        transition_duration = 300
        modules = @{'scripts-tool'=@(@{path=$scriptPath; settings=@{}})}
    }
    Write-TextFile $scenePath ($collection | ConvertTo-Json -Depth 30)
}
if (-not $NoLaunch) {
    Start-Process -FilePath $obs -WorkingDirectory (Split-Path $obs -Parent) -WindowStyle Normal -ArgumentList '--collection', '"Black Kitty OBS"'
}
