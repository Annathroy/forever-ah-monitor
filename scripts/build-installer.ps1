[CmdletBinding()]
param(
    [string]$Python = 'python',
    [string]$ISCC,
    [switch]$BootstrapCompiler,
    [string]$RuntimeArchive
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$buildConfig = Get-Content -LiteralPath (Join-Path $repoRoot 'installer\build-config.json') -Raw | ConvertFrom-Json

if ($env:OS -ne 'Windows_NT') {
    throw 'The Windows installer must be compiled on Windows.'
}

# Refuse redirected build directories. Nothing here recursively deletes files.
foreach ($relative in @('.build', '.build\cache', '.build\tools', '.build\tools\InnoSetup', 'dist')) {
    $buildPath = Join-Path $repoRoot $relative
    if (Test-Path -LiteralPath $buildPath) {
        $buildItem = Get-Item -LiteralPath $buildPath -Force
        if (($buildItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Linked build directories are not allowed: $buildPath"
        }
    }
}

$pythonCommand = Get-Command $Python -ErrorAction Stop
$stageArguments = @('-X', 'utf8', (Join-Path $PSScriptRoot 'stage_payload.py'))
if ($RuntimeArchive) {
    $stageArguments += @('--runtime-archive', (Resolve-Path -LiteralPath $RuntimeArchive).Path)
}
& $pythonCommand.Source @stageArguments
if ($LASTEXITCODE -ne 0) { throw 'Clean payload staging failed.' }

if (-not $ISCC -and -not $BootstrapCompiler) {
    $localCompiler = Join-Path $repoRoot '.build\tools\InnoSetup\ISCC.exe'
    $pathCompiler = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $localCompiler) {
        $ISCC = $localCompiler
    } elseif ($pathCompiler) {
        $ISCC = $pathCompiler.Source
    }
}

if (-not $ISCC -and $BootstrapCompiler) {
    $compilerCache = Join-Path $repoRoot ('.build\cache\' + $buildConfig.inno.archive)
    $compilerDirectory = Join-Path $repoRoot '.build\tools\InnoSetup'
    New-Item -ItemType Directory -Path (Split-Path -Parent $compilerCache) -Force | Out-Null
    if (-not (Test-Path -LiteralPath $compilerCache)) {
        $downloadPath = $compilerCache + '.download'
        if (Test-Path -LiteralPath $downloadPath) {
            throw "An earlier compiler download remains at $downloadPath; inspect or remove that file before retrying."
        }
        Invoke-WebRequest -Uri $buildConfig.inno.url -OutFile $downloadPath -UseBasicParsing
        $downloadHash = (Get-FileHash -LiteralPath $downloadPath -Algorithm SHA256).Hash
        if ($downloadHash -ne $buildConfig.inno.sha256) {
            throw 'Inno Setup download checksum does not match; the downloaded file has not been executed.'
        }
        Move-Item -LiteralPath $downloadPath -Destination $compilerCache
    }
    if ((Get-FileHash -LiteralPath $compilerCache -Algorithm SHA256).Hash -ne $buildConfig.inno.sha256) {
        throw 'Cached Inno Setup checksum does not match; nothing has been executed.'
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $compilerCache
    if ($signature.Status -ne 'Valid' -or
        $signature.SignerCertificate.Subject -notlike ('*' + $buildConfig.inno.authenticode_publisher + '*')) {
        throw 'Inno Setup publisher/signature verification failed; nothing has been executed.'
    }
    $compilerInstall = Start-Process -FilePath $compilerCache -ArgumentList @(
        '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/CURRENTUSER', '/NOICONS', '/TASKS=',
        ('/DIR="' + $compilerDirectory + '"')
    ) -WindowStyle Hidden -Wait -PassThru
    if ($compilerInstall.ExitCode -ne 0) { throw "Inno Setup installation failed: $($compilerInstall.ExitCode)" }
    $ISCC = Join-Path $compilerDirectory 'ISCC.exe'
}

if (-not $ISCC) {
    throw 'Supply -ISCC "path\ISCC.exe", add it to PATH, or use -BootstrapCompiler to download the verified compiler.'
}
$compilerPath = (Resolve-Path -LiteralPath $ISCC).Path
& $compilerPath ('/DAppVersion=' + $buildConfig.app_version) (Join-Path $repoRoot 'installer\ForeverAH.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup compilation failed: $LASTEXITCODE" }

$artifactName = 'Forever-AH-Setup-' + $buildConfig.app_version + '.exe'
$artifactPath = Join-Path $repoRoot ('dist\' + $artifactName)
$artifactHash = (Get-FileHash -LiteralPath $artifactPath -Algorithm SHA256).Hash.ToLowerInvariant()
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText(($artifactPath -replace '\.exe$', '.sha256'), $artifactHash + '  ' + $artifactName + "`n", $utf8NoBom)
Copy-Item -LiteralPath (Join-Path $repoRoot '.build\payload-manifest.json') -Destination (Join-Path $repoRoot 'dist\payload-manifest.json') -Force
Write-Output "Built: $artifactPath"
Write-Output "SHA-256: $artifactHash"
