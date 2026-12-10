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

function Invoke-TestInstall {
    $args = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/TASKS=',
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
Invoke-TestInstall
foreach ($file in $preserve.Keys) {
    if ((Get-FileHash -LiteralPath $file).Hash -ne $preserve[$file]) { throw 'Upgrade changed generated user data.' }
}
& (Join-Path $app 'runtime\python.exe') -X utf8 (Join-Path $app 'app.py') --help
if ($LASTEXITCODE -ne 0) { throw 'Installed runtime failed.' }
$uninstaller = (Resolve-Path -LiteralPath (Join-Path $app 'unins000.exe')).Path
if (-not $uninstaller.StartsWith($fixture + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Uninstall path escaped fixture.' }
$uninstall = Start-Process -FilePath $uninstaller -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART') -WindowStyle Hidden -Wait -PassThru
if ($uninstall.ExitCode -ne 0) { throw 'Uninstall failed.' }
if (Test-Path -LiteralPath (Join-Path $app 'app.py')) { throw 'Uninstall left packaged app code.' }
foreach ($file in $preserve.Keys) {
    if ((Get-FileHash -LiteralPath $file).Hash -ne $preserve[$file]) { throw 'Uninstall changed preserved data.' }
}
Write-Output 'Installer smoke passed: custom Unicode paths, upgrade preservation, bundled runtime, and uninstall preservation.'
