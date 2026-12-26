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
    $found = @([Diagnostics.Process]::GetProcessesByName('PhoneBoxAgent'))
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

# A task name can outlive several different runs. Keep the scheduler's handle to
# the individual run: stopping the registered task would stop *all* instances.
function Get-PhoneBoxRegistration {
    $registration = $taskFolder.GetTask($taskName)
    $actions = $registration.Definition.Actions
    if ($actions.Count -ne 1) { throw 'PhoneBox task changed.' }
    $action = $actions.Item(1)
    if (!$action.Path -or $action.Arguments -or
        [Environment]::ExpandEnvironmentVariables($action.Path.Trim('"')) -ne $target) {
        throw 'PhoneBox task action changed.'
    }
    return $registration
}

function Get-PhoneBoxRun([switch]$AllowPending) {
    if (!$taskFolder) { return }
    $registration = Get-PhoneBoxRegistration
    $runs = $registration.GetInstances(0)
    # Disabled/Ready with no runs is idle. A queued or inaccessible run is not.
    $state = [int]$registration.State
    if ($null -eq $runs) { throw 'Cannot inspect PhoneBox task instances.' }
    if ($runs.Count -eq 0 -and ($state -in 1,3 -or ($AllowPending -and $state -in 2,4))) { return }
    if ($runs.Count -ne 1 -or ($state -ne 4 -and !($AllowPending -and $state -eq 2))) {
        throw 'Cannot identify a single running PhoneBox task. Use -BuildOnly.'
    }
    $run = $runs.Item(1)
    if (!$run.InstanceGuid) { throw 'Missing PhoneBox task instance ID.' }
    return $run
}

function Get-PhoneBoxProcessKey($Process) {
    $created = $Process.StartTime
    if (!$created) {
        # An elevated task can hide Process.StartTime from a standard user.
        $created = (Get-CimInstance Win32_Process -Filter "ProcessId=$($Process.Id)").CreationDate
    }
    if (!$created) { throw 'Cannot verify PhoneBox process creation time.' }
    return "$($Process.Id)/$($created.ToUniversalTime().Ticks)"
}

function New-PhoneBoxInstance($Process, $Run) {
    if ($viaTask -and !$Run.InstanceGuid) { throw 'No PhoneBox task launch receipt.' }
    if (!$viaTask -and !$Process) { throw 'No PhoneBox process launch receipt.' }
    $key = if ($Process) { Get-PhoneBoxProcessKey $Process }
    return [pscustomobject]@{
        Process = $Process; Key = $key; Run = $Run; RunId = $Run.InstanceGuid; StopRequested = $false
    }
}

function Get-PhoneBoxInstanceProcess($Instance, [switch]$Starting) {
    $pending = $Starting -and $Instance.RunId -and !$Instance.Key
    $run = Get-PhoneBoxRun -AllowPending:$pending
    if ($pending -and !$run) { return } # Run() may return before the task becomes visible.
    if (!$Instance.Run -and $Instance.Process.HasExited) { throw 'PhoneBox process exited.' }
    if ($run.InstanceGuid -ne $Instance.RunId) { throw 'PhoneBox task instance changed or exited.' }
    $current = Get-PhoneBoxProcess
    if (!$current) {
        if ($Instance.Key) { throw 'PhoneBox process exited.' }
        return # The scheduler has accepted this run but the process is not visible yet.
    }
    $key = Get-PhoneBoxProcessKey $current
    if (($current.Path -and $current.Path -ne $target) -or ($Instance.Key -and $key -ne $Instance.Key)) {
        throw 'Unexpected PhoneBox process. Refusing to stop another instance.'
    }
    if (!$Instance.Key) {
        $Instance.Key = $key
        $Instance.Process = $current
    }
    return $current
}

function Assert-PhoneBoxIdle([switch]$WaitForExit) {
    # Scheduler state can lag the process exit. A missing process alone is insufficient.
    $tries = if ($WaitForExit) { 50 } else { 1 }
    for ($i = 0; $i -lt $tries; $i++) {
        if ($i) { Start-Sleep -Milliseconds 200 }
        if (Get-PhoneBoxProcess) { continue }
        if (!$taskFolder) { return }
        $registered = Get-PhoneBoxRegistration
        $runs = $registered.GetInstances(0)
        if ($null -ne $runs -and $runs.Count -eq 0 -and $registered.State -in 1,3) { return }
    }
    throw 'PhoneBox is still running or another instance appeared.'
}

function Stop-PhoneBoxAgent($Instance) {
    if (!$Instance) { throw 'No PhoneBox instance to stop.' }
    $null = Get-PhoneBoxInstanceProcess $Instance
    $Instance.StopRequested = $true
    if ($Instance.Run) { $Instance.Run.Stop() }
    else { Stop-Process -InputObject $Instance.Process }
    Assert-PhoneBoxIdle -WaitForExit
}

function Start-PhoneBoxAgent {
    Assert-PhoneBoxIdle
    if ($viaTask) {
        $run = (Get-PhoneBoxRegistration).Run($null)
        return New-PhoneBoxInstance $null $run
    }
    $process = Start-Process -FilePath $target -WorkingDirectory $dir -WindowStyle Hidden -PassThru
    return New-PhoneBoxInstance $process $null
}

function Wait-PhoneBoxReady($Instance, [switch]$Motion) {
    $deadline = [DateTime]::UtcNow.AddSeconds(40)
    do {
        Start-Sleep -Milliseconds 500
        $current = Get-PhoneBoxInstanceProcess $Instance -Starting
        if (!$current -or !(Test-PhoneBoxListener $current.Id)) { continue }
        try {
            $info = Read-PhoneBoxApi 'info'
            if ($Motion) {
                $update = Read-PhoneBoxApi 'update'
                $panel = Read-PhoneBoxApi 'config'
            }
        } catch { continue }
        if ($info.configPath -ne $config) { throw 'Unexpected PhoneBox profile.' }
        if ($Motion -and !($info.version -eq '0.10.20' -and $update.pinned -eq $true -and
            $update.auto -eq $false -and [string]$panel.config.wallpaperRev -eq '699299829804828391')) {
            throw 'PhoneBox Motion failed the version, pinned update or wallpaper check.'
        }
        # The listener may have changed while the three HTTP requests were in flight.
        $current = Get-PhoneBoxInstanceProcess $Instance
        if ($current -and (Test-PhoneBoxListener $current.Id)) { return }
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'PhoneBox did not become ready in time.'
}

function Invoke-MotionSwitch {
    $staged = $false
    $swapped = $false
    $new = $null
    $originalHash = if ($exists) { (Get-FileHash -LiteralPath $target).Hash }
    try {
        [IO.File]::Copy($published.FullName, $stage)
        $staged = $true
        $motionHash = (Get-FileHash -LiteralPath $stage).Hash
        if ($oldInstance) { Stop-PhoneBoxAgent $oldInstance }
        if ($exists -and (Get-FileHash -LiteralPath $target).Hash -ne $originalHash) {
            throw 'Original executable changed before replacement.'
        }
        Assert-PhoneBoxIdle
        if ($exists) { [IO.File]::Replace($stage, $target, $previous) }
        else { [IO.File]::Move($stage, $target) }
        $swapped = $true
        $new = Start-PhoneBoxAgent
        Wait-PhoneBoxReady $new -Motion
    } catch {
        $failure = $_
        if ($new) {
            try { Stop-PhoneBoxAgent $new }
            catch { Write-Warning "Could not stop the new instance: $($_.Exception.Message)" }
        }
        # A stop can fail after exiting; a start can fail after launching. Check
        # independently, even if there was no launch receipt. Never adopt a PID here.
        if ($swapped -or $oldInstance.StopRequested) {
            try {
                Assert-PhoneBoxIdle -WaitForExit
                if ($swapped) {
                    # A different installer may have taken over while we waited.
                    if ($exists -and (Get-FileHash -LiteralPath $previous).Hash -ne $originalHash) {
                        throw 'Backup executable changed during installation.'
                    }
                    if ((Get-FileHash -LiteralPath $target).Hash -ne $motionHash) {
                        throw 'Target executable changed during installation.'
                    }
                    Assert-PhoneBoxIdle
                    if ($exists) { [IO.File]::Replace($previous, $target, "$target.failed-$stamp.bak") }
                    else { [IO.File]::Move($target, "$target.failed-$stamp.bak") }
                }
                if ($oldInstance.StopRequested) {
                    if ((Get-FileHash -LiteralPath $target).Hash -ne $originalHash) {
                        throw 'Cannot verify original executable for restart.'
                    }
                    $restored = Start-PhoneBoxAgent
                    Wait-PhoneBoxReady $restored
                }
            } catch {
                throw "Install failed: $($failure.Exception.Message) Rollback incomplete: $($_.Exception.Message) Check $target and $previous. Profile backup: $backup"
            }
        }
        throw $failure
    } finally {
        try { if ($staged -and !$swapped) { [IO.File]::Delete($stage) } }
        catch { Write-Warning "Could not remove staging file $stage. $($_.Exception.Message)" }
    }
}

# The task can run elevated, hiding the process path and command line from a standard shell.
$task = Get-ScheduledTask | Where-Object { $_.TaskPath -eq '\' -and $_.TaskName -eq $taskName }
$viaTask = $task -and $task.State -eq 'Running'
$target = $null
if ($task) {
    $action = @($task.Actions)
    if ($action.Count -ne 1 -or $action[0].Arguments -or !$action[0].Execute) { throw 'Custom PhoneBox task. Use -BuildOnly.' }
    $target = [Environment]::ExpandEnvironmentVariables($action[0].Execute.Trim('"'))
    if ($target -notlike '*\PhoneBoxAgent.exe') { throw 'Unexpected task executable. Use -BuildOnly.' }
}
# Save the original identities before staging anything. An elevated task may
# be visible by name but not expose its running instance to this user.
$taskFolder = $null
if ($task) {
    $scheduler = New-Object -ComObject Schedule.Service
    $scheduler.Connect()
    $taskFolder = $scheduler.GetFolder('\')
}
$oldRun = Get-PhoneBoxRun
if ([bool]$oldRun -ne $viaTask) { throw 'PhoneBox task changed before backup.' }
$old = Get-PhoneBoxProcess
$oldInstance = if ($old) { New-PhoneBoxInstance $old $oldRun }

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
Invoke-MotionSwitch
Write-Host "PhoneBox Motion is running: $target"
Write-Host "Settings and pairing: $settings"
