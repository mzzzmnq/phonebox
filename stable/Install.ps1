#Requires -Version 5.1
# Windows x64 only. Publishing does not touch an existing installation.
[CmdletBinding()]
param(
    [string]$DownloadDir = 'E:\download',
    [switch]$DownloadSdk,
    [switch]$Activate,
    [switch]$Verify,
    [switch]$Motion,
    [switch]$PassThru
)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT' -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'Use 64-bit PowerShell on Windows x64.'
}
if (-not [IO.Path]::IsPathRooted($DownloadDir)) { throw 'Use an absolute download directory.' }
$DownloadDir = [IO.Path]::GetFullPath($DownloadDir)
$root = Split-Path -Parent $PSScriptRoot
$sdk = '10.0.405'
$tools = Join-Path $DownloadDir "dotnet-$sdk"
$dotnet = Join-Path $tools 'dotnet.exe'
if (!(Test-Path -LiteralPath $dotnet)) {
    if ($DownloadSdk) {
        $file = "dotnet-sdk-$sdk-win-x64.zip"
        $archive = Join-Path $DownloadDir $file
        [IO.Directory]::CreateDirectory($DownloadDir) | Out-Null
        if (!(Test-Path -LiteralPath $archive)) {
            Invoke-WebRequest -UseBasicParsing -Uri "https://builds.dotnet.microsoft.com/dotnet/Sdk/$sdk/$file" -OutFile $archive
        }
        $hash = '0f6f74b00a3a610520f722ae54ef00fdd5039df797eae23f42ed705a0d7d156759ca4aedbf888f5039d60d75e9a547e330e03e3f73a567a06c519fb09237c282'
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash -ne $hash) { throw 'SDK checksum mismatch.' }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $tools)
    } else {
        $dotnet = (Get-Command dotnet.exe -ErrorAction Stop).Source
    }
}
$build = Join-Path $DownloadDir 'phonebox-build'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$edition = if ($Motion) { 'Motion' } else { 'fixed' }
$out = Join-Path $DownloadDir "PhoneBox-$edition-0.10.20-$stamp"
if (Test-Path -LiteralPath $out) { throw 'Build directory exists.' }
$exe = Join-Path $out 'PhoneBoxAgent.exe'
# Scope build environment to the compiler. Do not give the Agent a different user profile.
$vars = @('DOTNET_ROOT','DOTNET_CLI_HOME','NUGET_PACKAGES','DOTNET_CLI_TELEMETRY_OPTOUT')
$before = @{}
foreach ($key in $vars) { $before[$key] = [Environment]::GetEnvironmentVariable($key) }
try {
    $env:DOTNET_ROOT = Split-Path $dotnet
    $env:DOTNET_CLI_HOME = $build
    $env:NUGET_PACKAGES = Join-Path $build 'nuget'
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    if ((& $dotnet --version) -notlike '10.*') { throw 'Run with -DownloadSdk to obtain the .NET 10 SDK.' }
    $motionBuild = if ($Motion) { 'true' } else { 'false' }
    & $dotnet publish (Join-Path $root 'agent\PhoneBox.Agent\PhoneBox.Agent.csproj') -c Release -f net10.0-windows10.0.19041.0 -r win-x64 --self-contained true -p:PublishSingleFile=true "-p:PhoneBoxMotion=$motionBuild" -o $out
    if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion -notlike '0.10.20+fixed.2*') {
        throw 'Fixed build not produced.'
    }
    if ($Motion -and (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion -notlike '0.10.20+fixed.2.motion*') { throw 'Missing Motion support.' }
} finally {
    foreach ($key in $vars) { [Environment]::SetEnvironmentVariable($key, $before[$key]) }
}
Write-Output "Published $exe"
if ($Verify) {
    $verifyArgs = @($exe)
    if ($Motion) { $verifyArgs += '--motion' }
    & python (Join-Path $PSScriptRoot 'verify.py') @verifyArgs
    if ($LASTEXITCODE -ne 0) { throw 'Verification failed. The old Agent is unchanged.' }
}
if ($PassThru) { Get-Item -LiteralPath $exe }
if (!$Activate) { return }

# Replace the running default-profile Agent only. Keep older binaries for rollback.
$old = @(Get-Process -Name PhoneBoxAgent -ErrorAction SilentlyContinue)
if ($old.Count -ne 1) { throw 'For activation, start exactly one existing default PhoneBox Agent first.' }
$old = $old[0]
$previous = $old.Path
$profileDir = Join-Path $env:APPDATA 'PhoneBox'
$config = Join-Path $profileDir 'config.json'
$base = 'http://127.0.0.1:8765/api'
function Read-LocalPhoneBox([string]$Endpoint) {
    $client = New-Object Net.WebClient
    try {
        $client.Proxy = $null
        $client.Encoding = [Text.Encoding]::UTF8
        return ($client.DownloadString("$base/$Endpoint") | ConvertFrom-Json)
    } finally { $client.Dispose() }
}
$cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($old.Id)").CommandLine
if (!$previous -or !$cmd -or $cmd -match '--(config|port)\b' -or (Read-LocalPhoneBox 'info').configPath -ne $config) {
    throw 'Custom profile or port detected. Use a manual switch with the existing arguments.'
}
$backup = Join-Path $profileDir "before-fixed-$stamp"
New-Item -ItemType Directory -Path $backup | Out-Null
Copy-Item -LiteralPath $config -Destination $backup
Set-Content -LiteralPath (Join-Path $backup 'previous.txt') -Value $previous -Encoding UTF8
Write-Output "Backup $backup"
$wsh = New-Object -ComObject WScript.Shell
$links = @{}
foreach ($folder in @('Desktop','Startup','Programs')) {
    $path = Join-Path ([Environment]::GetFolderPath($folder)) 'PhoneBox.lnk'
    if (!(Test-Path -LiteralPath $path)) { continue }
    $link = $wsh.CreateShortcut($path)
    if ($link.TargetPath -ne $previous) { continue }
    $links[$path] = Join-Path $backup "$folder.lnk"
    Copy-Item -LiteralPath $path -Destination $links[$path]
}
if ($old.HasExited) { throw 'Agent changed during backup.' }
Stop-Process -InputObject $old
if (!$old.WaitForExit(10000)) { throw 'Agent did not exit.' }
$new = $null
try {
    $new = Start-Process -FilePath $exe -WorkingDirectory $out -WindowStyle Hidden -PassThru
    $ready = $false
    for ($i = 0; $i -lt 35; $i++) {
        if ($new.HasExited) { break }
        try {
            $report = Read-LocalPhoneBox 'update'
            if ($report.pinned -and !$report.auto -and (Read-LocalPhoneBox 'info').configPath -eq $config) {
                $ready = $true
                break
            }
        } catch { Start-Sleep -Milliseconds 500 }
    }
    if (!$ready -or $new.HasExited) { throw 'Agent did not report fixed mode.' }
    foreach ($path in $links.Keys) {
        $link = $wsh.CreateShortcut($path)
        $link.TargetPath = $exe
        $link.IconLocation = "$exe,0"
        $link.WorkingDirectory = $out
        $link.Save()
        if ($wsh.CreateShortcut($path).TargetPath -ne $exe) { throw 'Shortcut update failed.' }
    }
    Write-Output "Fixed Agent active. Updated $($links.Count) shortcuts."
} catch {
    if ($new -and !$new.HasExited) { Stop-Process -InputObject $new; $new.WaitForExit(10000) | Out-Null }
    foreach ($path in $links.Keys) { Copy-Item -LiteralPath $links[$path] -Destination $path -Force }
    Copy-Item -LiteralPath (Join-Path $backup 'config.json') -Destination $config -Force
    Start-Process -FilePath $previous -WorkingDirectory (Split-Path $previous) -WindowStyle Hidden
    throw
}
