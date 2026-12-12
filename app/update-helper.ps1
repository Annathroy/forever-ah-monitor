# Copied to a private temporary folder before the monitor exits. No API secrets
# are used here. Process-scoped execution policy is set by the trusted launcher.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$RequestPath, [switch]$ValidateOnly)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-PlainPath([string]$Path) {
    if (-not [IO.Path]::IsPathRooted($Path) -or $Path.Contains('"')) { throw 'Expected an absolute local path.' }
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked installation paths are not supported.' }
        }
        $parent = [IO.Path]::GetDirectoryName($current)
        if ($parent -eq $current) { break }
        $current = $parent
    }
}

function Write-AtomicBytes([string]$Path, [byte[]]$Bytes) {
    $temporary = Join-Path ([IO.Path]::GetDirectoryName($Path)) ([IO.Path]::GetRandomFileName())
    [IO.File]::WriteAllBytes($temporary, $Bytes)
    try {
        # Windows PowerShell 5 coerces $null to an empty string for this .NET
        # argument; NullString passes a real null backup path to File.Replace.
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temporary, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $Path) }
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Get-Sha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
    finally { $stream.Dispose(); $algorithm.Dispose() }
}

function Save-Result($Value) {
    $encoded = (New-Object Text.UTF8Encoding($false)).GetBytes(($Value | ConvertTo-Json -Compress))
    Write-AtomicBytes (Join-Path $app 'updates\result.json') $encoded
}

# Validate the complete request before writing into any installation.
Assert-PlainPath $RequestPath
if ((Get-Item -LiteralPath $RequestPath).Length -gt 16384) { throw 'Update request is too large.' }
$request = Get-Content -LiteralPath $RequestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($request.schema -ne 1 -or $request.version -notmatch '^(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})$' -or
    $request.PSObject.Properties.Name -notcontains 'approved_version' -or
    $request.approved_version -isnot [string] -or $request.approved_version -cne $request.version -or
    $request.expected_sha256 -notmatch '^[a-fA-F0-9]{64}$' -or $request.restart -isnot [bool] -or
    $request.parent_pid -isnot [int] -or $request.parent_pid -le 0 -or $request.parent_pid -eq $PID) {
    throw 'Invalid update request.'
}
$app = [IO.Path]::GetFullPath($request.app_dir).TrimEnd('\')
$addons = [IO.Path]::GetFullPath($request.addons_root).TrimEnd('\')
$addon = Join-Path $addons 'ForeverAH'
$data = [IO.Path]::GetFullPath($request.data_dir).TrimEnd('\')
$installer = Join-Path $app ('updates\' + $request.version + '\Forever-AH-Setup-' + $request.version + '.exe')
$python = Join-Path $app 'runtime\python.exe'
$helperDirectory = Split-Path -Parent $PSCommandPath
foreach ($path in @($app, $addon, $data, $installer, $python, (Join-Path $app 'updates\result.json'))) { Assert-PlainPath $path }
if ([IO.Path]::GetFullPath($request.installer_path) -ne $installer -or
    $helperDirectory.StartsWith($app + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid installer or helper location.' }
if (-not (Test-Path -LiteralPath (Join-Path $app '.forever-ah-app') -PathType Leaf) -or
    -not (Test-Path -LiteralPath (Join-Path $addon '.forever-ah-monitor') -PathType Leaf) -or
    -not (Test-Path -LiteralPath $python -PathType Leaf) -or
    (Test-Path -LiteralPath (Join-Path $app '.git')) -or
    (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $app) '.git'))) { throw 'Not an installed Forever AH app and addon.' }
$game = Split-Path -Parent (Split-Path -Parent $addons)
if ((Split-Path -Leaf $addons) -ne 'AddOns' -or
    (Split-Path -Leaf (Split-Path -Parent $addons)) -ne 'Interface' -or
    (Split-Path -Leaf $game) -ne '_forever_' -or
    -not (Test-Path -LiteralPath (Join-Path $game 'Wow.exe') -PathType Leaf)) { throw 'Invalid saved WoW Forever path.' }
if ((Get-Sha256 $installer) -ne $request.expected_sha256) { throw 'Installer checksum verification failed.' }
if ($ValidateOnly) { Write-Output 'Update request and installer checksum verified.'; exit 0 }
[IO.File]::WriteAllText((Join-Path $helperDirectory 'ready'), 'Validated; waiting for monitor exit.')

$guard = $null
$backups = @()
$canRestart = $false
$installerRunning = $false
$result = @{status='failed'; version=$request.version; finished_at=0; restart_started=$false}
try {
    # Never kill the monitor. Let the active auction check and its file writes end.
    $parent = Get-Process -Id $request.parent_pid -ErrorAction SilentlyContinue
    if ($parent -and -not $parent.WaitForExit(60000)) { throw 'The monitor did not exit within 60 seconds; update cancelled.' }
    # All normal monitor instances hold this app-wide lock, even with custom data.
    $guardPath = Join-Path $app 'monitor.lock'
    Assert-PlainPath $guardPath
    $guard = [IO.File]::Open($guardPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $canRestart = $true
    # Back up code/runtime plus owned addon files. Credentials/history are excluded
    # from both the installer and this backup. No unrelated WoW files are touched.
    $backupRoot = Join-Path $helperDirectory ('backup-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $backupRoot | Out-Null
    $sources = @(Get-ChildItem -LiteralPath $app -File -Force | Where-Object { $_.Extension -in @('.py','.cmd','.txt','.ps1') })
    foreach ($directory in @((Join-Path $app 'runtime'), (Join-Path $app 'addon\ForeverAH'))) {
        Assert-PlainPath $directory
        # Inspect directories before recursing so no junction is followed.
        $directories = [Collections.Generic.Queue[string]]::new()
        $directories.Enqueue($directory)
        while ($directories.Count) {
            $next = $directories.Dequeue()
            foreach ($entry in Get-ChildItem -LiteralPath $next -Force) {
                Assert-PlainPath $entry.FullName
                if ($entry.PSIsContainer) { $directories.Enqueue($entry.FullName) }
                else { $sources += $entry }
            }
        }
    }
    foreach ($name in @('.forever-ah-monitor','ForeverAH.toc','Tooltip.lua','Data.lua')) {
        $file = Join-Path $addon $name
        if (Test-Path -LiteralPath $file -PathType Leaf) { $sources += Get-Item -LiteralPath $file -Force }
    }
    foreach ($source in $sources) {
        Assert-PlainPath $source.FullName
        $copy = Join-Path $backupRoot ($backups.Count.ToString() + '.bak')
        [IO.File]::Copy($source.FullName, $copy)
        $backups += @{source=$source.FullName; backup=$copy}
    }
    # Recheck immediately before execution, after waiting and making backups.
    if ((Get-Sha256 $installer) -ne $request.expected_sha256) { throw 'Installer checksum changed before execution.' }
    $arguments = @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-',
        ('/FAHAPPROVEDVERSION=' + $request.approved_version),
        ('/DIR="' + $app + '"'), ('/WOWPATH="' + $addons + '"'),
        ('/MONITORDATADIR="' + $data + '"'), ('/LOG="' + (Join-Path $helperDirectory 'install.log') + '"'))
    $process = Start-Process -FilePath $installer -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $null = $process.Handle
    $installerRunning = $true
    if (-not $process.WaitForExit(600000)) { throw 'Installer is still running; see the temporary update install.log before restarting.' }
    $installerRunning = $false
    if ($process.ExitCode -ne 0) { throw "Installer failed with exit code $($process.ExitCode)." }
    $version = & $python -X utf8 (Join-Path $app 'app.py') --version
    if ($LASTEXITCODE -ne 0 -or $version -ne $request.version) { throw 'Installed app version verification failed.' }
    foreach ($name in @('ForeverAH.toc', 'Tooltip.lua')) {
        # install_addon reads universal newlines and writes LF, so compare the
        # same normalized text instead of rejecting a CRLF-packaged TOC file.
        $packagedCode = [IO.File]::ReadAllText((Join-Path $app ('addon\ForeverAH\' + $name))).Replace("`r`n", "`n")
        $installedCode = [IO.File]::ReadAllText((Join-Path $addon $name)).Replace("`r`n", "`n")
        if ($packagedCode -cne $installedCode) {
            throw 'Installed addon code verification failed.'
        }
    }
    $result.status = 'success'
} catch {
    $result.error = $_.Exception.Message
    if (-not $installerRunning) {
        foreach ($entry in $backups) {
            try {
                Assert-PlainPath $entry.source
                Write-AtomicBytes $entry.source ([IO.File]::ReadAllBytes($entry.backup))
            } catch { $result.error += ' A code backup could not be restored; reinstall the app manually.'; break }
        }
    } else { $canRestart = $false }
} finally {
    if ($guard) { $guard.Dispose() }
    $result.finished_at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    Save-Result $result
}

if ($request.restart -and $canRestart) {
    try {
        # This is the interactive CMD app the user asked to keep open.
        $restartArgs = @('-X','utf8',('"' + (Join-Path $app 'app.py') + '"'),'--data-dir',('"' + $data + '"'))
        $null = Start-Process -FilePath $python -ArgumentList $restartArgs -WorkingDirectory $app -WindowStyle Normal -PassThru
        $result.restart_started = $true
        # Preserve a concurrently written notification receipt from the new app.
        $saved = Get-Content -LiteralPath (Join-Path $app 'updates\result.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($saved.PSObject.Properties.Name -contains 'notified') { $result.notified = $saved.notified }
        Save-Result $result
    } catch { $result.error = 'Could not restart the monitor. Open start.cmd manually.'; Save-Result $result }
}
if ($result.status -eq 'success') { exit 0 }
exit 1
