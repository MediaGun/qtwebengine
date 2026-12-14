<#
.SYNOPSIS
    Makes the Windows runner's "Install Qt" step download Qt from one fixed mirror.

.DESCRIPTION
    aqtinstall asks download.qt.io, which redirects to a mirror near the machine; when that mirror
    fails (e.g. "Failure to connect to https://qt-mirror.dannhauer.de/...: SSLError"), the job fails.
    This script:
      1. writes an aqtinstall settings.ini whose baseurl is the given mirror (the rest is aqt's own
         default settings.ini, from the aqtinstall commit the workflow installs);
      2. checks that the mirror has Qt for Windows;
      3. sets AQT_CONFIG=<settings.ini> in the runner's .env, so every job gets it;
      4. restarts the runner service, which reads .env only when it starts.
    Checksums are still taken from download.qt.io (trusted_mirrors), so archives are verified,
    unless -SkipChecksums: for machines where download.qt.io itself can't be reached ("Failed to
    download checksum ... from mirrors '['https://download.qt.io']").

    Run in an administrator PowerShell:
      powershell -ExecutionPolicy Bypass -File .\set-windows-qt-mirror.ps1
      powershell -ExecutionPolicy Bypass -File .\set-windows-qt-mirror.ps1 -Mirror https://mirror.netcologne.de/qtproject
      powershell -ExecutionPolicy Bypass -File .\set-windows-qt-mirror.ps1 -SkipChecksums
#>
param(
    [string]$Mirror = 'https://ftp.fau.de/qtproject',
    [string]$RunnerDir = 'D:\actions-runner',
    [string]$ConfigPath = 'D:\aqt\settings.ini',
    # The aqtinstall commit the workflow installs (aqt_source in build.yaml).
    [string]$AqtCommit = '5a49f2b391ae8ee1d3c0dd87f8b33c1d49a4deb7',
    # Don't verify archives against download.qt.io's .sha256 files (only download.qt.io has them).
    [switch]$SkipChecksums
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$Mirror = $Mirror.TrimEnd('/')

if (-not (Test-Path (Join-Path $RunnerDir '.runner'))) { throw "No runner in $RunnerDir (no .runner file): pass -RunnerDir" }

# 1. settings.ini: aqt's defaults with our baseurl.
Write-Host "Downloading aqtinstall's default settings.ini ($AqtCommit)..."
$ini = (Invoke-WebRequest -UseBasicParsing "https://raw.githubusercontent.com/miurahr/aqtinstall/$AqtCommit/aqt/settings.ini").Content
if ($ini -notmatch '(?m)^baseurl : .*$') { throw 'baseurl not found in the default settings.ini' }
$ini = $ini -replace '(?m)^baseurl : .*$', "baseurl : $Mirror"
# Also keep the mirror that failed out of aqt's fallbacks.
$ini = $ini -replace '(?m)^(blacklist :\r?\n)', "`$1    https://qt-mirror.dannhauer.de`n"
if ($SkipChecksums) {
    if ($ini -notmatch '(?m)^INSECURE_NOT_FOR_PRODUCTION_ignore_hash : .*$') { throw 'ignore_hash not found in the default settings.ini' }
    $ini = $ini -replace '(?m)^INSECURE_NOT_FOR_PRODUCTION_ignore_hash : .*$', 'INSECURE_NOT_FOR_PRODUCTION_ignore_hash : True'
    Write-Warning 'Checksums off: Qt archives are not verified against download.qt.io.'
}
New-Item -ItemType Directory -Force (Split-Path $ConfigPath) | Out-Null
[IO.File]::WriteAllText($ConfigPath, $ini, (New-Object Text.UTF8Encoding $false))
Write-Host "Wrote $ConfigPath (baseurl : $Mirror)"

# 2. The mirror must have Qt for Windows.
$probe = "$Mirror/online/qtsdkrepository/windows_x86/desktop/"
try {
    $r = Invoke-WebRequest -UseBasicParsing $probe
    if ($r.Content -notmatch 'qt6_') { throw 'no qt6_ folders listed' }
    Write-Host "Mirror OK: $probe"
} catch {
    throw "Mirror check failed for ${probe}: $($_.Exception.Message). Try another -Mirror."
}

# 3. AQT_CONFIG in the runner's .env (KEY=VALUE lines, read by the runner service at start).
$envFile = Join-Path $RunnerDir '.env'
$lines = @()
if (Test-Path $envFile) { $lines = @(Get-Content $envFile | Where-Object { $_ -notmatch '^\s*AQT_CONFIG=' }) }
$lines += "AQT_CONFIG=$ConfigPath"
[IO.File]::WriteAllLines($envFile, [string[]]$lines, (New-Object Text.UTF8Encoding $false))
Write-Host "Set AQT_CONFIG=$ConfigPath in $envFile"

# 4. Restart the runner service of this folder.
$bin = Join-Path $RunnerDir 'bin\RunnerService.exe'
$svc = Get-CimInstance Win32_Service -Filter "Name LIKE 'actions.runner.%'" |
    Where-Object { $_.PathName -and $_.PathName.Trim('"', ' ') -like "$bin*" } | Select-Object -First 1
if ($svc) {
    Restart-Service $svc.Name -Force
    Write-Host "Restarted $($svc.Name)"
} else {
    Write-Warning "No runner service for ${RunnerDir}: restart the runner yourself (run.cmd) so it reads .env"
}
Write-Host 'Done. Re-run the failed jobs: gh run rerun 49288091399 --failed'
