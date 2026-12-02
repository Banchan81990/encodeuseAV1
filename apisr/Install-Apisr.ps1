#Requires -Version 7.0
<#
.SYNOPSIS
    Script d'installation automatique et reproductible de l'environnement APISR x2 RRDB.

.DESCRIPTION
    1. Cree le dossier cible (defaut: C:\Tools\APISR).
    2. Cree un environnement virtuel Python isole (venv) sans toucher au Python global.
    3. Met a niveau pip et installe PyTorch avec build CUDA adaptee (cu128, compatible Blackwell sm_120).
    4. Installe numpy et pillow.
    5. Telecharge le modele officiel '2x_APISR_RRDB_GAN_generator.pth' et valide son empreinte SHA-256.
    6. Execute le preflight GPU/CUDA reel de validation.

.PARAMETER InstallDir
    Dossier racine pour APISR. Defaut : C:\Tools\APISR.

.PARAMETER PythonLauncher
    Executable Python de base utilise pour creer le venv. Defaut : 'python.exe' trouve dans le PATH.

.PARAMETER SkipPreflight
    Si present, n'execute pas le preflight apres l'installation.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = 'C:\Tools\APISR',
    [string]$PythonLauncher = '',
    [switch]$SkipPreflight
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "     Installation APISR x2 RRDB - PyTorch / CUDA (Blackwell)     " -ForegroundColor Cyan
Write-Host "=================================================================" -ForegroundColor Cyan

# 1. Verification de Python de base
if ([string]::IsNullOrWhiteSpace($PythonLauncher)) {
    $pyCmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if (-not $pyCmd) {
        $pyCmd = Get-Command py.exe -ErrorAction SilentlyContinue
    }
    if (-not $pyCmd) {
        throw "Python 3.10+ introuvable dans le PATH. Veuillez installer Python 64 bits et relancer."
    }
    $PythonLauncher = $pyCmd.Source
}

Write-Host "Python hote : $PythonLauncher" -ForegroundColor DarkGray
$pyVer = & $PythonLauncher --version 2>&1
Write-Host "Version     : $pyVer" -ForegroundColor DarkGray

# 2. Structure des dossiers
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
$venvDir = Join-Path $InstallDir 'venv'
$weightsDir = Join-Path $InstallDir 'weights'
New-Item -ItemType Directory -Path $weightsDir -Force | Out-Null

$venvPython = Join-Path $venvDir 'Scripts\python.exe'
if (-not (Test-Path -LiteralPath $venvPython -PathType Leaf)) {
    Write-Host "Creation du venv isole dans $venvDir..." -ForegroundColor Cyan
    & $PythonLauncher -m venv $venvDir
    if ($LASTEXITCODE -ne 0) { throw "Echec de creation du venv Python dans $venvDir" }
} else {
    Write-Host "Venv deja present dans $venvDir." -ForegroundColor Green
}

# 3. Mise a niveau pip & dependances
Write-Host "Mise a jour de pip..." -ForegroundColor DarkGray
& $venvPython -m pip install --upgrade pip 2>&1 | Out-Null

Write-Host "Installation de PyTorch (CUDA 12.8 / compatible Blackwell sm_120)..." -ForegroundColor Cyan
& $venvPython -m pip install torch --index-url https://download.pytorch.org/whl/cu128
if ($LASTEXITCODE -ne 0) { throw "Echec installation PyTorch CUDA." }

Write-Host "Installation des dependances complementaires (numpy, pillow)..." -ForegroundColor Cyan
& $venvPython -m pip install numpy pillow
if ($LASTEXITCODE -ne 0) { throw "Echec installation numpy/pillow." }

# 4. Telechargement des poids 2x_APISR_RRDB_GAN_generator.pth
$modelFile = Join-Path $weightsDir '2x_APISR_RRDB_GAN_generator.pth'
$expectedSha256 = '3B0D2B3A3C0461AC17D00F4F32240666FB832B738EA5A48449B1ACF07FBB07E5'
$modelUrl = 'https://github.com/Kiteretsu77/APISR/releases/download/v0.1.0/2x_APISR_RRDB_GAN_generator.pth'

$downloadNeeded = $true
if (Test-Path -LiteralPath $modelFile -PathType Leaf) {
    $currentSha = (Get-FileHash -LiteralPath $modelFile -Algorithm SHA256).Hash
    if ($currentSha -eq $expectedSha256) {
        Write-Host "Modele APISR x2 deja present et verifie : $modelFile" -ForegroundColor Green
        $downloadNeeded = $false
    } else {
        Write-Host "Modele present mais hash different ($currentSha != $expectedSha256). Nouveau telechargement..." -ForegroundColor Yellow
    }
}

if ($downloadNeeded) {
    Write-Host "Telechargement de $modelUrl..." -ForegroundColor Cyan
    curl.exe -L --fail -o $modelFile $modelUrl
    if ($LASTEXITCODE -ne 0) { throw "Echec du telechargement du modele APISR." }
    $downloadedSha = (Get-FileHash -LiteralPath $modelFile -Algorithm SHA256).Hash
    if ($downloadedSha -ne $expectedSha256) {
        throw "Empreinte SHA-256 invalide apres telechargement : $downloadedSha (attendu: $expectedSha256)"
    }
    Write-Host "Modele valide (SHA256: $downloadedSha)" -ForegroundColor Green
}

# 5. Preflight verification
if (-not $SkipPreflight) {
    $runnerPath = Join-Path $PSScriptRoot 'apisr_runner.py'
    if (Test-Path -LiteralPath $runnerPath -PathType Leaf) {
        Write-Host "Execution du preflight GPU/CUDA..." -ForegroundColor Cyan
        & $venvPython $runnerPath --preflight --weights $modelFile --gpu 0 --precision auto
        if ($LASTEXITCODE -ne 0) {
            Write-Host "ATTENTION : Le preflight a retourne le code $LASTEXITCODE." -ForegroundColor Yellow
        } else {
            Write-Host "Preflight valide avec succes !" -ForegroundColor Green
        }
    }
}

Write-Host "=================================================================" -ForegroundColor Green
Write-Host "  Installation terminee avec succes dans : $InstallDir" -ForegroundColor Green
Write-Host "  Python isole : $venvPython" -ForegroundColor Green
Write-Host "  Poids modele : $modelFile" -ForegroundColor Green
Write-Host "=================================================================" -ForegroundColor Green
