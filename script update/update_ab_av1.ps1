<#
.SYNOPSIS
    Automates the update process of the ab-av1 video encoding helper tool on Windows.
.DESCRIPTION
    This script queries the official GitHub repository for the latest release of ab-av1, compares it with the currently installed version,
    and updates it if a newer version is available. It also handles backups and binary replacement.
.PARAMETER Force
    Force update even if the local version is up-to-date.
.EXAMPLE
    .\update_ab_av1.ps1
.EXAMPLE
    .\update_ab_av1.ps1 -Force
#>

[CmdletBinding()]
param(
    [switch]$Force
)

Clear-Host

Write-Host "=========================================" -ForegroundColor Cyan
Write-Host "    ab-av1 Automatic Update & Setup      " -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host ""

# 1. Locate current ab-av1 binary
$abAv1Path = $null
$abAv1Command = Get-Command ab-av1 -ErrorAction SilentlyContinue
if ($abAv1Command) {
    $abAv1Path = $abAv1Command.Source
} else {
    # Fallback to default expected path
    if (Test-Path "C:\ffmpeg\ab-av1.exe") {
        $abAv1Path = "C:\ffmpeg\ab-av1.exe"
    }
}

if (-not $abAv1Path) {
    Write-Error "Could not locate 'ab-av1.exe' on the system. Please ensure it is in your PATH or at C:\ffmpeg\ab-av1.exe."
    exit 1
}

Write-Host "[*] Found ab-av1 at: $abAv1Path" -ForegroundColor Gray

# 2. Get current version
$currentVersionStr = & $abAv1Path --version 2>$null
$currentVersion = "0.0.0"
if ($currentVersionStr -match "ab-av1\s+([\d\.]+)") {
    $currentVersion = $Matches[1]
}

Write-Host "[*] Current local version: v$currentVersion" -ForegroundColor Yellow

# 3. Get latest release from GitHub
Write-Host "[*] Checking latest version on GitHub (alexheretic/ab-av1)..." -ForegroundColor Gray
try {
    $latestRelease = Invoke-RestMethod -Uri "https://api.github.com/repos/alexheretic/ab-av1/releases/latest" -Headers @{"User-Agent"="Mozilla/5.0"} -ErrorAction Stop
    $latestTag = $latestRelease.tag_name # e.g. "v0.11.2"
    $latestVersion = $latestTag.TrimStart('v')
} catch {
    Write-Host "[-] Failed to fetch latest release from GitHub API. Error: $_" -ForegroundColor Red
    Write-Host "[-] Will attempt a direct update sequence..." -ForegroundColor Yellow
    $latestVersion = "Unknown"
    $latestTag = "latest"
}

Write-Host "[*] Latest GitHub version: v$latestVersion" -ForegroundColor Green

# 4. Compare versions
$needsUpdate = $false
if ($latestVersion -eq "Unknown") {
    $needsUpdate = $true
} else {
    $vLocal = [System.Version]$currentVersion
    $vLatest = [System.Version]$latestVersion
    if ($vLatest -gt $vLocal) {
        $needsUpdate = $true
    }
}

if (-not $needsUpdate -and -not $Force) {
    Write-Host "[+] ab-av1 is already up-to-date! (v$currentVersion)" -ForegroundColor Green
    Write-Host "[*] If you want to force re-install/update, run with the -Force switch." -ForegroundColor Gray
    exit 0
}

if ($Force) {
    Write-Host "[!] Force update requested." -ForegroundColor Magenta
} else {
    Write-Host "[+] A new version is available: v$latestVersion" -ForegroundColor Green
}

# 5. Determine download URL (direct binary file 'ab-av1.exe')
$downloadUrl = "https://github.com/alexheretic/ab-av1/releases/download/$latestTag/ab-av1.exe"
if ($latestTag -eq "latest") {
    $downloadUrl = "https://github.com/alexheretic/ab-av1/releases/latest/download/ab-av1.exe"
}

$tempExe = Join-Path $PSScriptRoot "ab-av1_temp_download.exe"

# 6. Download the binary
Write-Host "[*] Downloading update from: $downloadUrl ..." -ForegroundColor Cyan
try {
    Invoke-WebRequest -Uri $downloadUrl -OutFile $tempExe -ErrorAction Stop
    Write-Host "[+] Download completed successfully." -ForegroundColor Green
} catch {
    Write-Error "Failed to download update. Please check your internet connection or URL validity. Details: $_"
    exit 1
}

# 7. Close any running instances of ab-av1 to prevent file locks
$runningProcesses = Get-Process -Name "ab-av1" -ErrorAction SilentlyContinue
if ($runningProcesses) {
    Write-Host "[!] Found running ab-av1 processes. Stopping them to release file locks..." -ForegroundColor Yellow
    try {
        $runningProcesses | Stop-Process -Force
        Start-Sleep -Seconds 1
    } catch {
        Write-Warning "Failed to stop some ab-av1 processes: $_"
    }
}

# 8. Backup existing binary
$backupPath = "$abAv1Path.bak"
Write-Host "[*] Backing up current binary to: $backupPath" -ForegroundColor Gray
try {
    Copy-Item -Path $abAv1Path -Destination $backupPath -Force -ErrorAction Stop
} catch {
    Write-Warning "Could not create backup of the existing binary: $_"
}

# 9. Replace binary
Write-Host "[*] Replacing old binary..." -ForegroundColor Cyan
try {
    if (Test-Path $tempExe) {
        Copy-Item -Path $tempExe -Destination $abAv1Path -Force -ErrorAction Stop
        Write-Host "[+] Binary replaced successfully." -ForegroundColor Green
    } else {
        throw "Downloaded binary was not found."
    }
} catch {
    Write-Error "Failed to replace binary: $_"
    # Restore backup if available and failed
    if (Test-Path $backupPath) {
        Write-Host "[!] Restoring backup..." -ForegroundColor Yellow
        try {
            Copy-Item -Path $backupPath -Destination $abAv1Path -Force
        } catch {
            Write-Warning "Failed to restore backup: $_"
        }
    }
    # Cleanup
    if (Test-Path $tempExe) { Remove-Item -Path $tempExe -Force }
    exit 1
}

# 10. Verify new version
$newVersionStr = & $abAv1Path --version 2>$null
Write-Host "[+] New installed version: $newVersionStr" -ForegroundColor Green

# 11. Cleanup
Write-Host "[*] Cleaning up temporary files..." -ForegroundColor Gray
if (Test-Path $tempExe) { Remove-Item -Path $tempExe -Force }

Write-Host ""
Write-Host "=========================================" -ForegroundColor Green
Write-Host "    ab-av1 Updated successfully!          " -ForegroundColor Green
Write-Host "=========================================" -ForegroundColor Green
Write-Host ""
