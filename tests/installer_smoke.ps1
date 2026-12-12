# Run only on a disposable GitHub-hosted Windows runner: tests register a
# temporary app install and its shortcuts, then invoke its own uninstaller.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This smoke test is intended for a disposable GitHub Actions runner.' }
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$fixture = Join-Path $repo ('.build\installer-smoke-' + [guid]::NewGuid().ToString('N'))
$app = Join-Path $fixture 'App with spaces'
$game = Join-Path $fixture 'WoW Č test\_forever_'
$addon = Join-Path $game 'Interface\AddOns\ForeverAH'
New-Item -ItemType Directory -Path $game -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $game 'Wow.exe'), 'Disposable installer path fixture; not executable.')
$installers = @(Get-ChildItem -LiteralPath (Join-Path $repo 'dist') -Filter 'Forever-AH-Setup-*.exe')
if ($installers.Count -ne 1) { throw 'Expected exactly one built installer.' }
$version = (Get-Content -LiteralPath (Join-Path $repo 'installer\build-config.json') -Raw | ConvertFrom-Json).app_version

function Invoke-TestInstall {
    $args = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/TASKS=',
        ('/FAHAPPROVEDVERSION=' + $version),
        ('/DIR="' + $app + '"'), ('/WOWPATH="' + $game + '"'))
    $process = Start-Process -FilePath $installers[0].FullName -ArgumentList $args -WindowStyle Hidden -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Installer exit $($process.ExitCode)" }
}

Invoke-TestInstall
$destination = Get-Content -LiteralPath (Join-Path $app 'addon.json') -Raw | ConvertFrom-Json
if ($destination.addon_dir -ne $addon) { throw 'Wrong persisted addon destination.' }
$config = Join-Path $app 'config.json'
$history = Join-Path $app 'data\keep.txt'
$dataFile = Join-Path $addon 'Data.lua'
New-Item -ItemType Directory -Path (Split-Path -Parent $history) -Force | Out-Null
[System.IO.File]::WriteAllText($config, '{"test":"not real credentials"}')
[System.IO.File]::WriteAllText($history, 'Keep synthetic history')
[System.IO.File]::WriteAllText($dataFile, '-- Keep this synthetic exported data')
$preserve = @{}
foreach ($file in @($config, $history, $dataFile)) { $preserve[$file] = (Get-FileHash -LiteralPath $file).Hash }
$oldApp = Join-Path $app 'version.py'
$oldAddon = Join-Path $addon 'Tooltip.lua'
[IO.File]::WriteAllText($oldApp, 'APP_VERSION = "0.4.0"')
[IO.File]::WriteAllText($oldAddon, '-- existing addon')
$legacyArgs = @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-',
    ('/DIR="' + $app + '"'), ('/WOWPATH="' + (Split-Path -Parent $addon) + '"'),
    ('/MONITORDATADIR="' + (Split-Path -Parent $history) + '"'),
    ('/LOG="' + (Join-Path $fixture 'legacy.log') + '"'))
$legacy = Start-Process -FilePath $installers[0].FullName -ArgumentList $legacyArgs -WindowStyle Hidden -PassThru
$null = $legacy.Handle
if (-not $legacy.WaitForExit(120000)) { throw 'Unanswered legacy prompt did not time out.' }
if ($legacy.ExitCode -eq 0 -or
    -not (Select-String -LiteralPath (Join-Path $fixture 'legacy.log') -SimpleMatch 'explicit approval not received' -Quiet) -or
    [IO.File]::ReadAllText($oldApp) -ne 'APP_VERSION = "0.4.0"' -or
    [IO.File]::ReadAllText($oldAddon) -ne '-- existing addon') { throw 'Legacy update proceeded without approval.' }
Invoke-TestInstall
if ([IO.File]::ReadAllText($oldAddon) -eq '-- existing addon') { throw 'Approved upgrade did not replace addon code.' }
foreach ($file in $preserve.Keys) {
    if ((Get-FileHash -LiteralPath $file).Hash -ne $preserve[$file]) { throw 'Upgrade changed generated user data.' }
}
& (Join-Path $app 'runtime\python.exe') -X utf8 (Join-Path $app 'app.py') --help
if ($LASTEXITCODE -ne 0) { throw 'Installed runtime failed.' }

# Exercise the exact external helper used by a running monitor, including its
# installer checksum, custom data directory, app lock, and restart-free result.
$cache = Join-Path $app ('updates\' + $version)
New-Item -ItemType Directory -Path $cache -Force | Out-Null
$stagedInstaller = Join-Path $cache $installers[0].Name
Copy-Item -LiteralPath $installers[0].FullName -Destination $stagedInstaller
$helper = Join-Path $fixture 'update-helper.ps1'
Copy-Item -LiteralPath (Join-Path $app 'update-helper.ps1') -Destination $helper
$requestPath = Join-Path $fixture 'request.json'
$customData = Join-Path $fixture 'Custom data Č'
New-Item -ItemType Directory -Path $customData | Out-Null
# An invalid default snapshot proves that the helper forwards the custom path.
$defaultSnapshot = Join-Path $app 'data\latest.json'
[IO.File]::WriteAllText($defaultSnapshot, 'Default data must not be used by this custom-data update.')
$request = @{schema=1; app_dir=$app; installer_path=$stagedInstaller;
    expected_sha256=(Get-FileHash -LiteralPath $stagedInstaller -Algorithm SHA256).Hash;
    addons_root=(Split-Path -Parent $addon); parent_pid=2147483647;
    version=$version; approved_version=$version; restart=$false; data_dir=$customData}
[IO.File]::WriteAllText($requestPath, ($request | ConvertTo-Json))
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$handoffScript = Join-Path $fixture 'handoff_test.py'
$handoffCode = @'
import json
from pathlib import Path
import sys
r = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8-sig"))
sys.path.insert(0, r["app_dir"])
from app import InstanceLock
from updater import UpdateInfo
from update_handoff import handoff, UPDATE_EXIT
with InstanceLock(r["app_dir"]), InstanceLock(r["data_dir"]):
    update = UpdateInfo(r["version"], Path(r["installer_path"]), r["expected_sha256"], "fixture", r["approved_version"])
    handoff(Path(r["app_dir"]), update, Path(r["addons_root"]) / "ForeverAH", Path(r["data_dir"]), restart=False)
raise SystemExit(UPDATE_EXIT)
'@
[IO.File]::WriteAllText($handoffScript, $handoffCode)
& (Join-Path $app 'runtime\python.exe') -X utf8 $handoffScript $requestPath
if ($LASTEXITCODE -ne 42) { throw 'Monitor did not complete the safe update handoff.' }
$resultPath = Join-Path $app 'updates\result.json'
$deadline = [DateTime]::UtcNow.AddSeconds(120)
while (-not (Test-Path -LiteralPath $resultPath) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 500 }
if (-not (Test-Path -LiteralPath $resultPath)) { throw 'Update helper did not finish in time.' }
$result = Get-Content -LiteralPath (Join-Path $app 'updates\result.json') -Raw | ConvertFrom-Json
if ($result.status -ne 'success' -or $result.restart_started) {
    Get-Content -LiteralPath $resultPath
    throw 'Wrong helper result.'
}
foreach ($file in $preserve.Keys) {
    if ((Get-FileHash -LiteralPath $file).Hash -ne $preserve[$file]) { throw 'Automatic update changed user data.' }
}

# Force addon setup to fail after copying app code. The helper must restore
# previous app/addon files and leave user data alone, reporting a failed update.
$oldVersionSource = 'APP_VERSION = "0.0.1" # rollback fixture'
[IO.File]::WriteAllText((Join-Path $app 'version.py'), $oldVersionSource)
[IO.File]::WriteAllText((Join-Path $customData 'latest.json'), 'Invalid synthetic snapshot forces addon setup failure.')
$oldTooltip = '-- synthetic previous addon code'
[IO.File]::WriteAllText((Join-Path $addon 'Tooltip.lua'), $oldTooltip)
& $powershell -NoProfile -ExecutionPolicy Bypass -File $helper -RequestPath $requestPath
if ($LASTEXITCODE -ne 1) {
    Get-Content -LiteralPath (Join-Path $app 'updates\result.json')
    Get-Content -LiteralPath (Join-Path $fixture 'install.log') -Tail 40
    throw 'Expected helper failure for invalid addon snapshot.'
}
$failedResult = Get-Content -LiteralPath (Join-Path $app 'updates\result.json') -Raw | ConvertFrom-Json
if ($failedResult.status -ne 'failed') { throw 'Failed installation was not reported.' }
if ([IO.File]::ReadAllText((Join-Path $app 'version.py')) -ne $oldVersionSource -or
    [IO.File]::ReadAllText((Join-Path $addon 'Tooltip.lua')) -ne $oldTooltip) { throw 'App/addon rollback failed.' }
foreach ($file in $preserve.Keys) {
    if ((Get-FileHash -LiteralPath $file).Hash -ne $preserve[$file]) { throw 'Failed update changed preserved data.' }
}
$uninstaller = (Resolve-Path -LiteralPath (Join-Path $app 'unins000.exe')).Path
if (-not $uninstaller.StartsWith($fixture + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Uninstall path escaped fixture.' }
$uninstall = Start-Process -FilePath $uninstaller -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART') -WindowStyle Hidden -Wait -PassThru
if ($uninstall.ExitCode -ne 0) { throw 'Uninstall failed.' }
if (Test-Path -LiteralPath (Join-Path $app 'app.py')) { throw 'Uninstall left packaged app code.' }
foreach ($file in $preserve.Keys) {
    if ((Get-FileHash -LiteralPath $file).Hash -ne $preserve[$file]) { throw 'Uninstall changed preserved data.' }
}
Write-Output 'Installer smoke passed: Unicode paths, automatic update, custom data, failed-update recovery, and uninstall preservation.'
# The intentional helper failure above leaves LASTEXITCODE=1. All assertions
# have now passed; do not propagate that expected failure to the CI wrapper.
exit 0
