<#
.SYNOPSIS
    Automates the update process of RTK (Rust Token Killer) for Google Antigravity and OpenAI Codex on Windows.
.DESCRIPTION
    This script queries the official GitHub repository for the latest release of RTK, compares it with the currently installed version,
    and updates it if a newer version is available. It also handles backups, binary replacement, and hook re-initialization.
.PARAMETER Force
    Force update even if the local version is up-to-date.
.EXAMPLE
    .\update_rtk.ps1
.EXAMPLE
    .\update_rtk.ps1 -Force
#>

[CmdletBinding()]
param(
    [switch]$Force
)

Clear-Host

Write-Host "=========================================" -ForegroundColor Cyan
Write-Host "    RTK Automatic Update & Hook Setup    " -ForegroundColor Cyan
Write-Host "=========================================" -ForegroundColor Cyan
Write-Host ""

# 1. Locate current RTK binary
$rtkPath = $null
$rtkCommand = Get-Command rtk -ErrorAction SilentlyContinue
if ($rtkCommand) {
    $rtkPath = $rtkCommand.Source
} else {
    # Fallback to default expected path
    if (Test-Path "C:\ffmpeg\rtk.exe") {
        $rtkPath = "C:\ffmpeg\rtk.exe"
    }
}

if (-not $rtkPath) {
    Write-Error "Could not locate 'rtk.exe' on the system. Please ensure it is in your PATH or at C:\ffmpeg\rtk.exe."
    exit 1
}

Write-Host "[*] Found RTK at: $rtkPath" -ForegroundColor Gray

# 2. Get current version
$currentVersionStr = & $rtkPath --version 2>$null
$currentVersion = "0.0.0"
if ($currentVersionStr -match "rtk\s+([\d\.]+)") {
    $currentVersion = $Matches[1]
}

Write-Host "[*] Current local version: v$currentVersion" -ForegroundColor Yellow

# 3. Get latest release from GitHub
Write-Host "[*] Checking latest version on GitHub (rtk-ai/rtk)..." -ForegroundColor Gray
try {
    $latestRelease = Invoke-RestMethod -Uri "https://api.github.com/repos/rtk-ai/rtk/releases/latest" -Headers @{"User-Agent"="Mozilla/5.0"} -ErrorAction Stop
    $latestTag = $latestRelease.tag_name # e.g. "v0.42.0"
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
    Write-Host "[+] RTK is already up-to-date! (v$currentVersion)" -ForegroundColor Green
    Write-Host "[*] If you want to force re-install/update, run with the -Force switch." -ForegroundColor Gray
    exit 0
}

if ($Force) {
    Write-Host "[!] Force update requested." -ForegroundColor Magenta
} else {
    Write-Host "[+] A new version is available: v$latestVersion" -ForegroundColor Green
}

# 5. Determine target zip URL
# Default download asset name is usually rtk-x86_64-pc-windows-msvc.zip
$downloadUrl = "https://github.com/rtk-ai/rtk/releases/download/$latestTag/rtk-x86_64-pc-windows-msvc.zip"
if ($latestTag -eq "latest") {
    $downloadUrl = "https://github.com/rtk-ai/rtk/releases/latest/download/rtk-x86_64-pc-windows-msvc.zip"
}

$tempZip = Join-Path $PSScriptRoot "rtk_temp_download.zip"
$tempExtractDir = Join-Path $PSScriptRoot "rtk_temp_extract"

# 6. Download the zip
Write-Host "[*] Downloading update from: $downloadUrl ..." -ForegroundColor Cyan
try {
    Invoke-WebRequest -Uri $downloadUrl -OutFile $tempZip -ErrorAction Stop
    Write-Host "[+] Download completed successfully." -ForegroundColor Green
} catch {
    Write-Error "Failed to download update. Please check your internet connection or URL validity. Details: $_"
    exit 1
}

# 7. Backup existing binary
$backupPath = "$rtkPath.bak"
Write-Host "[*] Backing up current binary to: $backupPath" -ForegroundColor Gray
try {
    Copy-Item -Path $rtkPath -Destination $backupPath -Force -ErrorAction Stop
} catch {
    Write-Warning "Could not create backup of the existing binary: $_"
}

# 8. Extract and replace binary
Write-Host "[*] Extracting new binary..." -ForegroundColor Cyan
try {
    if (Test-Path $tempExtractDir) {
        Remove-Item -Path $tempExtractDir -Recurse -Force
    }
    Expand-Archive -Path $tempZip -DestinationPath $tempExtractDir -Force -ErrorAction Stop
    
    $extractedExe = Join-Path $tempExtractDir "rtk.exe"
    if (Test-Path $extractedExe) {
        Write-Host "[*] Replacing old binary..." -ForegroundColor Gray
        Copy-Item -Path $extractedExe -Destination $rtkPath -Force -ErrorAction Stop
        Write-Host "[+] Binary replaced successfully." -ForegroundColor Green
    } else {
        throw "rtk.exe not found in the extracted zip archive."
    }
} catch {
    Write-Error "Failed to extract or replace binary: $_"
    # Restore backup if available and failed
    if (Test-Path $backupPath) {
        Write-Host "[!] Restoring backup..." -ForegroundColor Yellow
        Copy-Item -Path $backupPath -Destination $rtkPath -Force
    }
    # Cleanup
    if (Test-Path $tempZip) { Remove-Item -Path $tempZip -Force }
    if (Test-Path $tempExtractDir) { Remove-Item -Path $tempExtractDir -Recurse -Force }
    exit 1
}

# 9. Verify new version
$newVersionStr = & $rtkPath --version 2>$null
Write-Host "[+] New installed version: $newVersionStr" -ForegroundColor Green

# 10. Re-initialize hooks for Google Antigravity and OpenAI Codex
Write-Host "[*] Re-initializing hooks for Google Antigravity & OpenAI Codex..." -ForegroundColor Cyan

# Antigravity
if (Test-Path (Join-Path $PSScriptRoot ".agents\rules")) {
    Write-Host "  -> Initializing Google Antigravity..." -ForegroundColor Gray
    & $rtkPath init --agent antigravity
} else {
    Write-Host "  -> Skipping Google Antigravity local hook (not inside a supported agent workspace root)." -ForegroundColor Yellow
}

# OpenAI Codex global & local
Write-Host "  -> Initializing OpenAI Codex..." -ForegroundColor Gray
& $rtkPath init -g --codex
& $rtkPath init --codex

Write-Host "[+] Hooks successfully re-initialized." -ForegroundColor Green

# 11. Cleanup
Write-Host "[*] Cleaning up temporary files..." -ForegroundColor Gray
if (Test-Path $tempZip) { Remove-Item -Path $tempZip -Force }
if (Test-Path $tempExtractDir) { Remove-Item -Path $tempExtractDir -Recurse -Force }

Write-Host ""
Write-Host "=========================================" -ForegroundColor Green
Write-Host "    RTK Updated & Configured!            " -ForegroundColor Green
Write-Host "=========================================" -ForegroundColor Green
Write-Host ""
