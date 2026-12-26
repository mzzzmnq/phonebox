#Requires -Version 5.1
# No Pester, SDK, network or real Agent. Like tools/test-windows-setup-phone.ps1,
# import only function definitions. Never dot-source or run the installer.
$ErrorActionPreference = 'Stop'
$tokens = $errors = $null
$source = Join-Path $PSScriptRoot 'Install-Motion.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in 'Get-PhoneBoxRegistration','Get-PhoneBoxRun','Get-PhoneBoxProcessKey',
    'New-PhoneBoxInstance','Get-PhoneBoxInstanceProcess','Assert-PhoneBoxIdle',
    'Stop-PhoneBoxAgent','Start-PhoneBoxAgent','Wait-PhoneBoxReady','Invoke-MotionSwitch') {
    $fn = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
    if (!$fn) { throw "Missing $name" }
    . ([scriptblock]::Create($fn.Extent.Text))
}

function Assert-Test([bool]$ok, [string]$message) {
    if (!$ok) { throw "FAIL $($sim.Case): $message" }
}
function New-FakeProcess($number) {
    [pscustomobject]@{ Id = $number; StartTime = [datetime]::new(2025,1,1).AddSeconds($number); Path = $sim.Target }
}
function Get-PhoneBoxProcess {
    if ($sim.Multiple) { throw 'Multiple PhoneBox Agents found.' }
    return $sim.Active
}
function Test-PhoneBoxListener($ProcessId) { return $sim.Active.Id -eq $ProcessId }
function Get-CimInstance { throw 'Unexpected CIM query' }
function Start-Sleep($Milliseconds) {
    if ($Milliseconds -ne 500) { return }
    $sim.Polls++
    if ($sim.Polls -gt 8) { throw 'mock readiness timeout' }
    if ($sim.Case -eq 'delayed') {
        if ($sim.Polls -eq 2) { $sim.Queued = $false; $sim.Run = $sim.Pending }
        if ($sim.Polls -eq 3) { $sim.Active = New-FakeProcess 22 }
    }
}
function Stop-ScheduledTask { throw 'Stopping a task by name is forbidden' }
function Start-ScheduledTask { throw 'Starting a task without an instance handle is forbidden' }
function Stop-Process($InputObject) {
    Assert-Test (!$sim.Scheduled -and $InputObject -eq $sim.Active) 'foreign process stop'
    Stop-FakeAgent
}
function Start-Process($FilePath, $WorkingDirectory, $WindowStyle, [switch]$PassThru) {
    Assert-Test (!$sim.Scheduled -and $FilePath -eq $sim.Target -and $PassThru) 'unexpected launch'
    Start-FakeAgent
}
function New-FakeRun($guid) {
    $run = [pscustomobject]@{ InstanceGuid = $guid }
    $run | Add-Member ScriptMethod Stop {
        if ($this.InstanceGuid -ne $sim.Run.InstanceGuid) { throw 'foreign run stop' }
        Stop-FakeAgent
    }
    return $run
}
function New-FakeFolder {
    $actions = [pscustomobject]@{ Count = 1 }
    $actions | Add-Member ScriptMethod Item {
        param($index)
        if ($index -ne 1) { throw 'Bad action index' }
        return [pscustomobject]@{ Path = $sim.Action; Arguments = '' }
    }
    $task = [pscustomobject]@{ Definition = @{Actions = $actions} }
    $task | Add-Member ScriptProperty State { if ($sim.Queued) { 2 } elseif ($sim.Run) { 4 } else { 3 } }
    $task | Add-Member ScriptMethod GetInstances {
        param($flags)
        $runs = [pscustomobject]@{ Count = [int][bool]$sim.Run }
        $runs | Add-Member ScriptMethod Item { param($index) if ($index -ne 1) { throw 'Bad run index' }; $sim.Run }
        return $runs
    }
    $task | Add-Member ScriptMethod Run { param($parameters) Start-FakeAgent }
    $folder = [pscustomobject]@{ Task = $task }
    $folder | Add-Member ScriptMethod GetTask { param($taskName) $this.Task }
    return $folder
}

function Stop-FakeAgent {
    $sim.Stops += $sim.Active.Id
    $first = $sim.Active.Id -eq 11
    if ($sim.Case -eq 'stop-refused' -and !$first) { throw 'stop refused' }
    $sim.Active = $sim.Run = $null
    if ($first -and $sim.Case -eq 'swap-failed') { [IO.File]::Move($sim.Stage, "$($sim.Stage).moved") }
    if ($first -and $sim.Case -eq 'old-changed') { [IO.File]::WriteAllText($sim.Target,'other') }
    if ($first -and $sim.Case -eq 'old-stop-error') { throw 'reported failure after old exit' }
    if (!$first -and $sim.Case -eq 'new-stop-error') { throw 'reported failure after new exit' }
}
function Start-FakeAgent {
    $image = [IO.File]::ReadAllText($sim.Target)
    $sim.Starts += $image
    if ($image -eq 'old') {
        if ($sim.Case -eq 'restart-failed') { throw 'restart refused' }
        $sim.Active = New-FakeProcess 33
    } else {
        if ($sim.Case -eq 'empty-launch') { return }
        if ($sim.Case -eq 'launch-failed') { throw 'launch refused' }
        $sim.Active = New-FakeProcess 22
    }
    if ($sim.Scheduled) { $sim.Run = New-FakeRun "run-$image" }
    if ($image -eq 'new') {
        if ($sim.Case -eq 'launch-threw-live') { throw 'lost launch result' }
        if ($sim.Case -eq 'missing-receipt') { return }
        if ($sim.Case -eq 'delayed') {
            $sim.Pending = $sim.Run
            $sim.Active = $sim.Run = $null
            $sim.Queued = $true
            return $sim.Pending
        }
        if ($sim.Case -eq 'queued') { $sim.Run = $sim.Active = $null; $sim.Queued = $true; return }
    }
    if ($sim.Scheduled) { return $sim.Run }
    return $sim.Active
}
function Read-PhoneBoxApi($Endpoint) {
    switch ($Endpoint) {
        'info' { return @{configPath = $config; version = '0.10.20'} }
        'update' { return @{pinned = $true; auto = $false} }
        'config' {
            if ($sim.Case -eq 'changed-run') { $sim.Run = New-FakeRun 'foreign' }
            if ($sim.Case -eq 'pid-reuse') { $sim.Active.StartTime = $sim.Active.StartTime.AddSeconds(1) }
            if ($sim.Case -eq 'replaced-file') {
                [IO.File]::WriteAllText($sim.Target,'other')
                $sim.Active = $sim.Run = $null
                return @{config = @{wallpaperRev = 'wrong'}}
            }
            if ($sim.Case -eq 'multiple') { $sim.Multiple = $true }
            if ($sim.Case -eq 'exited') { $sim.Active = $sim.Run = $null }
            if ($sim.Case -in 'bad-panel','new-stop-error','stop-refused','restart-failed','first-install','inactive') {
                return @{config = @{wallpaperRev = 'wrong'}}
            }
            return @{config = @{wallpaperRev = '699299829804828391'}}
        }
        default { throw "Unexpected request $Endpoint" }
    }
}

function Test-Switch([string]$Case, [bool]$Scheduled, $ExpectedImage, $Starts, $Stops, $ExpectedError) {
    $dir = Join-Path $root "$Case-$Scheduled"
    $null = [IO.Directory]::CreateDirectory($dir)
    $target = Join-Path $dir 'test-agent.txt'
    $previous = "$target.previous"
    $backup = $dir
    $stamp = 'test'
    $stage = "$target.tmp"
    $config = Join-Path $dir 'mock.json'
    $published = [IO.FileInfo]::new((Join-Path $dir 'published.txt'))
    [IO.File]::WriteAllText($published.FullName,'new')
    $exists = $Case -ne 'first-install'
    if ($exists) { [IO.File]::WriteAllText($target,'old') }
    $taskName = 'mock'
    $viaTask = $Scheduled
    $script:sim = @{Case=$Case; Target=$target; Action=$target; Scheduled=$Scheduled; Stage=$stage; Stops=@(); Starts=@(); Polls=0}
    $taskFolder = $null
    if ($viaTask) { $taskFolder = New-FakeFolder; $sim.Run = New-FakeRun 'initial' }
    $oldInstance = $null
    if ($exists -and $Case -ne 'inactive') {
        $sim.Active = New-FakeProcess 11
        $oldInstance = New-PhoneBoxInstance $sim.Active (Get-PhoneBoxRun)
    }
    if ($Case -eq 'changed-before-stop') { $sim.Active = New-FakeProcess 44 }
    if ($Case -eq 'action-changed') { $sim.Action = "$target.different" }
    if ($Case -eq 'stage-collision') { [IO.File]::WriteAllText($stage,'other') }
    $problem = ''
    try { Invoke-MotionSwitch } catch { $problem = $_.Exception.Message }
    $actual = if ([IO.File]::Exists($target)) { [IO.File]::ReadAllText($target) } else { 'absent' }
    Assert-Test ($actual -eq $ExpectedImage) "wrong target: $actual ($problem)"
    Assert-Test (($sim.Starts -join ',') -eq $Starts) "unexpected starts: $($sim.Starts) ($problem)"
    Assert-Test (($sim.Stops -join ',') -eq $Stops) "unexpected stops: $($sim.Stops) ($problem)"
    Assert-Test ($problem -match $ExpectedError) "unexpected error: $problem"
    if ($Case -eq 'stage-collision') {
        Assert-Test ([IO.File]::ReadAllText($stage) -eq 'other') 'removed another staging file'
    } else { Assert-Test (![IO.File]::Exists($stage)) 'staging file left' }
    if ($ExpectedImage -eq 'new' -or $Case -eq 'replaced-file') { Assert-Test ([IO.File]::ReadAllText($previous) -eq 'old') 'missing backup' }
    if ($Starts -match '^new' -and $ExpectedImage -in 'old','absent') {
        Assert-Test ([IO.File]::ReadAllText("$target.failed-$stamp.bak") -eq 'new') 'lost rejected binary'
    }
    Write-Output "PASS $Case (task=$Scheduled)"
}

$root = Join-Path ([IO.Path]::GetTempPath()) ('phonebox-motion-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($root)
try {
    foreach ($mode in $false,$true) {
        Test-Switch success              $mode new 'new'     '11'    '^$'
        Test-Switch bad-panel            $mode old 'new,old' '11,22' 'wallpaper check'
        Test-Switch swap-failed          $mode old 'old'     '11'    '.+'
        Test-Switch old-changed          $mode other ''      '11'    'Original executable changed.*Rollback incomplete'
        Test-Switch empty-launch         $mode old 'new,old' '11'    'launch receipt'
        Test-Switch launch-failed        $mode old 'new,old' '11'    'launch refused'
        Test-Switch launch-threw-live    $mode new 'new'     '11'    'lost launch result.*Rollback incomplete'
        Test-Switch missing-receipt      $mode new 'new'     '11'    'launch receipt.*Rollback incomplete'
        Test-Switch exited               $mode old 'new,old' '11'    'changed or exited|process exited'
        Test-Switch pid-reuse            $mode new 'new'     '11'    'Unexpected PhoneBox process.*Rollback incomplete'
        Test-Switch multiple             $mode new 'new'     '11'    'Multiple PhoneBox.*Rollback incomplete'
        Test-Switch changed-before-stop  $mode old ''        ''      'Unexpected PhoneBox process'
        Test-Switch old-stop-error       $mode old 'old'     '11'    'reported failure after old exit'
        Test-Switch new-stop-error       $mode old 'new,old' '11,22' 'wallpaper check'
        Test-Switch stop-refused         $mode new 'new'     '11,22' 'wallpaper check.*Rollback incomplete'
        Test-Switch restart-failed       $mode old 'new,old' '11,22' 'wallpaper check.*restart refused'
    }
    Test-Switch delayed        $true  new    'new' '11' '^$'
    Test-Switch stage-collision $false old    ''    ''   '.+'
    Test-Switch replaced-file  $false other  'new' '11' 'wallpaper check.*Target executable changed'
    Test-Switch first-install  $false absent 'new' '22' 'wallpaper check'
    Test-Switch inactive       $false old    'new' '22' 'wallpaper check'
    Test-Switch changed-run    $true  new    'new' '11' 'task instance changed.*Rollback incomplete'
    Test-Switch action-changed $true  old    ''    ''   'task action changed'
    Test-Switch queued         $true  new    'new' '11' 'launch receipt.*Rollback incomplete'
} finally {
    if ((Resolve-Path -LiteralPath $root).Path -eq $root -and
        (Split-Path -Parent $root) -eq [IO.Path]::GetTempPath().TrimEnd('\')) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
