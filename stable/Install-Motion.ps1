#Requires -Version 5.1
# Windows x64. Reuse the existing launcher and profile, never change startup or network policy.
[CmdletBinding()]
param([string]$DownloadDir, [switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
if (!$DownloadDir) {
    $DownloadDir = Join-Path $env:USERPROFILE 'Downloads'
    if ((Test-Path -LiteralPath 'E:\') -and ([IO.DriveInfo]::new('E:\').DriveType -eq 'Fixed')) {
        $DownloadDir = 'E:\Download'
    }
}

# Install.ps1 prefers its own cached SDK and checks the official archive before extracting it.
$needSdk = $true
$dotnet = Get-Command dotnet.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($dotnet) {
    try {
        $sdkVersion = & $dotnet.Source --version 2>$null | Select-Object -Last 1
        $needSdk = $LASTEXITCODE -ne 0 -or $sdkVersion -notlike '10.*'
    } catch { $needSdk = $true }
}
Write-Host "Building PhoneBox Motion in $DownloadDir ..."
$published = $null
& (Join-Path $PSScriptRoot 'Install.ps1') -DownloadDir $DownloadDir -Motion -PassThru -DownloadSdk:$needSdk |
    ForEach-Object { if ($_ -is [IO.FileInfo]) { $published = $_ } else { Write-Host $_ } }
if (!$published -or !$published.Exists -or $published.Name -ne 'PhoneBoxAgent.exe') { throw 'No Motion executable produced.' }
if ($BuildOnly) { return $published }

$settings = 'http://127.0.0.1:8765/'
$profileDir = Join-Path $env:APPDATA 'PhoneBox'
$config = Join-Path $profileDir 'config.json'
$default = Join-Path $env:LOCALAPPDATA 'PhoneBox\app\PhoneBoxAgent.exe'
$taskName = 'PhoneBox - Background at logon'
function Read-PhoneBoxApi([string]$Endpoint) {
    $req = [Net.HttpWebRequest]::Create($settings + 'api/' + $Endpoint)
    $req.Proxy = $null
    $req.AllowAutoRedirect = $false
    $req.Timeout = $req.ReadWriteTimeout = 3000
    $req.KeepAlive = $false
    if ($Endpoint -eq 'config') { $req.Headers.Add('X-PhoneBox-App', '0.10.20') }
    $response = $req.GetResponse()
    try {
        $reader = [IO.StreamReader]::new($response.GetResponseStream(), [Text.Encoding]::UTF8)
        try { $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
    } finally { $response.Dispose() }
}
function Get-PhoneBoxProcess {
    $found = @(Get-Process -Name PhoneBoxAgent -ErrorAction SilentlyContinue)
    if ($found.Count -gt 1) { throw 'Multiple PhoneBox Agents found. Close extra instances first.' }
    if ($found.Count) { return $found[0] }
}
function Test-PhoneBoxListener([int]$ProcessId) {
    $listener = Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue
    return ($listener -and $listener.OwningProcess -eq $ProcessId)
}
function Find-PhoneBoxShortcut {
    $shell = New-Object -ComObject WScript.Shell
    foreach ($folder in 'Startup','Programs','Desktop') {
        $dir = [Environment]::GetFolderPath($folder)
        if (!$dir) { continue }
        $path = Join-Path $dir 'PhoneBox.lnk'
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $link = $shell.CreateShortcut($path)
        if ($link.TargetPath -notlike '*\PhoneBoxAgent.exe' -or !(Test-Path -LiteralPath $link.TargetPath -PathType Leaf)) { continue }
        if ($link.Arguments -match '--(config|port)\b') { throw 'Custom shortcut profile or port. Use -BuildOnly.' }
        return $link.TargetPath
    }
}

# The task can run elevated, hiding the process path and command line from a standard shell.
$task = Get-ScheduledTask | Where-Object { $_.TaskPath -eq '\' -and $_.TaskName -eq $taskName }
$viaTask = $task -and $task.State -eq 'Running'
$old = Get-PhoneBoxProcess
$target = $null
if ($task) {
    $action = @($task.Actions)
    if ($action.Count -ne 1 -or $action[0].Arguments -or !$action[0].Execute) { throw 'Custom PhoneBox task. Use -BuildOnly.' }
    $target = [Environment]::ExpandEnvironmentVariables($action[0].Execute.Trim('"'))
    if ($target -notlike '*\PhoneBoxAgent.exe') { throw 'Unexpected task executable. Use -BuildOnly.' }
}
if ($old) {
    $record = Get-CimInstance Win32_Process -Filter "ProcessId=$($old.Id)" -ErrorAction SilentlyContinue
    $running = $record.ExecutablePath
    if (!$running) { $running = $old.Path }
    if (($running -and $target -and $running -ne $target) -or (!$viaTask -and (!$running -or !$record.CommandLine)) -or
        $record.CommandLine -match '--(config|port)\b' -or !(Test-PhoneBoxListener $old.Id) -or
        (Read-PhoneBoxApi 'info').configPath -ne $config) {
        throw 'Agent, startup path or default profile could not be confirmed. Use -BuildOnly.'
    }
    if ($running) { $target = $running }
} elseif ($viaTask -or [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port -contains 8765) {
    throw 'Agent starting or port 8765 in use. Try again after it settles.'
}
if (!$target) { $target = Find-PhoneBoxShortcut }
if (!$target) { $target = $default }
if ($target -notmatch '^[A-Za-z]:\\(.*\\)?PhoneBoxAgent\.exe$') { throw 'Use a local, absolute PhoneBoxAgent.exe path.' }
$target = [IO.Path]::GetFullPath($target)
$dir = Split-Path -Parent $target
$exists = Test-Path -LiteralPath $target -PathType Leaf
if (!$exists -and ($old -or $target -ne $default)) { throw "Cannot find existing Agent at $target" }
if ($exists -and (Get-Item -LiteralPath $target).VersionInfo.ProductName -ne 'PhoneBox') { throw "Unrecognized program at $target" }

function Stop-PhoneBoxAgent($Process) {
    if ($viaTask) { Stop-ScheduledTask -TaskName $taskName -TaskPath '\' }
    elseif ($Process -and !$Process.HasExited) { Stop-Process -InputObject $Process }
    for ($i = 0; $i -lt 50; $i++) {
        if (!(Get-PhoneBoxProcess) -and (!$viaTask -or (Get-ScheduledTask -TaskName $taskName -TaskPath '\').State -ne 'Running')) { return }
        Start-Sleep -Milliseconds 200
    }
    throw 'PhoneBox did not stop. No files will be replaced while it is running.'
}
function Start-PhoneBoxAgent {
    if ($viaTask) { Start-ScheduledTask -TaskName $taskName -TaskPath '\' }
    else { Start-Process -FilePath $target -WorkingDirectory $dir -WindowStyle Hidden -PassThru }
}

# Keep private files in the user's own profile. Stage on the same volume for an atomic executable swap.
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$backup = Join-Path $profileDir "before-motion-$stamp"
$previous = "$target.before-motion-$stamp.bak"
$stage = "$target.motion-$stamp.tmp"
[IO.Directory]::CreateDirectory($dir) | Out-Null
New-Item -ItemType Directory -Path $backup | Out-Null
foreach ($name in 'config.json','config.json.bak','lan-cert.pfx') {
    $file = Join-Path $profileDir $name
    if (Test-Path -LiteralPath $file -PathType Leaf) { Copy-Item -LiteralPath $file -Destination $backup }
}
Write-Host "Profile backup: $backup"
if ($exists) {
    Set-Content -LiteralPath (Join-Path $backup 'previous.txt') -Value $previous -Encoding UTF8
    Write-Host "Previous binary will be kept at $previous"
}
$swapped = $false
$started = $false
$new = $null
try {
    [IO.File]::Copy($published.FullName, $stage)
    if ($old) { Stop-PhoneBoxAgent $old }
    if (Get-PhoneBoxProcess) { throw 'Agent changed during backup.' }
    if ($exists) { [IO.File]::Replace($stage, $target, $previous) }
    else { [IO.File]::Move($stage, $target) }
    $swapped = $true
    $new = Start-PhoneBoxAgent
    $started = $true
    $ready = $false
    $deadline = [DateTime]::UtcNow.AddSeconds(40)
    do {
        Start-Sleep -Milliseconds 500
        if ($new -and $new.HasExited) { break }
        $current = Get-PhoneBoxProcess
        if (!$current -or !(Test-PhoneBoxListener $current.Id)) { continue }
        if (($new -and $current.Id -ne $new.Id) -or ($current.Path -and $current.Path -ne $target)) { throw 'Unexpected Agent process.' }
        try {
            $info = Read-PhoneBoxApi 'info'
            $update = Read-PhoneBoxApi 'update'
            $panel = Read-PhoneBoxApi 'config'
        } catch { continue }
        $ready = $info.version -eq '0.10.20' -and $info.configPath -eq $config -and
            $update.pinned -eq $true -and $update.auto -eq $false -and
            [string]$panel.config.wallpaperRev -eq '699299829804828391'
        break
    } while ([DateTime]::UtcNow -lt $deadline)
    if (!$ready) { throw 'PhoneBox Motion failed the local profile, pinned update or wallpaper check.' }
    Write-Host "PhoneBox Motion is running: $target"
    Write-Host "Settings and pairing: $settings"
} catch {
    $failure = $_
    Write-Warning "Installation failed. Restoring the previous state. Profile backup: $backup"
    if ($started) { Stop-PhoneBoxAgent $new }
    if ($swapped) {
        if ($exists) { [IO.File]::Replace($previous, $target, "$target.failed-$stamp.bak") }
        else { [IO.File]::Move($target, "$target.failed-$stamp.bak") }
    }
    if ($old -and !(Get-PhoneBoxProcess)) { Start-PhoneBoxAgent | Out-Null }
    throw $failure
} finally {
    if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
}
