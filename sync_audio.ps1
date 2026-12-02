#=============================================================================
# Script de Synchronisation Audio avec FFmpeg
#=============================================================================
# Ce script permet de decaler une piste audio (avancer ou reculer) par rapport
# a la video d'un fichier (principalement MKV/MP4) de maniere ultra-rapide et
# sans perte de qualite (stream copy sans re-encodage).
#=============================================================================

# Configuration de l'encodage de la console pour eviter les problemes d'affichage
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "       CORRECTEUR DE SYNCHRONISATION AUDIO (FFMPEG)" -ForegroundColor Cyan
Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Recherche de ffmpeg.exe
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrEmpty($scriptDir)) {
    $scriptDir = Get-Location
}
$ffmpegPath = Join-Path $scriptDir "ffmpeg.exe"

if (-not (Test-Path $ffmpegPath)) {
    # Recherche dans le PATH du systeme
    $ffmpegPath = Get-Command ffmpeg -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source
}

if (-not $ffmpegPath) {
    Write-Host "[ERREUR] ffmpeg.exe n'a pas ete trouve." -ForegroundColor Red
    Write-Host "Veuillez placer ffmpeg.exe dans le meme dossier que ce script ou l'ajouter au PATH systeme." -ForegroundColor Yellow
    Write-Host ""
    Read-Host "Appuyez sur Entree pour quitter..."
    Exit
}

Write-Host "[OK] FFmpeg detecte : $ffmpegPath" -ForegroundColor Green
Write-Host ""

# 2. Selection du fichier video
$filePath = ""
while ([string]::IsNullOrWhiteSpace($filePath)) {
    $draggedPath = Read-Host "--> Glissez-deposez le fichier video ici (ou appuyez sur Entree pour ouvrir l'explorateur)"
    $filePath = $draggedPath.Trim("'", '"', "`t", " ")

    if ([string]::IsNullOrWhiteSpace($filePath)) {
        Write-Host "Ouverture de l'explorateur de fichiers..." -ForegroundColor Gray
        Add-Type -AssemblyName System.Windows.Forms
        $FileBrowser = New-Object System.Windows.Forms.OpenFileDialog -Property @{
            InitialDirectory = [System.Environment]::GetFolderPath('Desktop')
            Filter = 'Fichiers Video (*.mkv;*.mp4;*.avi;*.mov;*.ts)|*.mkv;*.mp4;*.avi;*.mov;*.ts|Tous les fichiers (*.*)|*.*'
            Title = 'Selectionnez le fichier video a corriger'
        }
        $null = $FileBrowser.ShowDialog()
        $filePath = $FileBrowser.FileName
    }

    if ([string]::IsNullOrWhiteSpace($filePath)) {
        Write-Host "[INFO] Aucune selection effectuee." -ForegroundColor Yellow
        $retry = Read-Host "Voulez-vous reessayer ? (O/N)"
        if ($retry -notmatch "^[oO](y|es|ui)?$") {
            Write-Host "Annulation par l'utilisateur."
            Exit
        }
    } elseif (-not (Test-Path $filePath -PathType Leaf)) {
        Write-Host "[ERREUR] Le fichier specifie est introuvable : $filePath" -ForegroundColor Red
        $filePath = ""
    }
}

Write-Host ""
Write-Host "Fichier selectionne : $filePath" -ForegroundColor Green
Write-Host ""

# 3. Saisie du decalage
$offsetSeconds = 0.0
$validInput = $false
while (-not $validInput) {
    Write-Host "Exemples de valeurs :" -ForegroundColor Gray
    Write-Host "  1.5   ou 1.5s  -> Avancer le son de 1.5 seconde (le son jouera plus TOT)" -ForegroundColor Gray
    Write-Host " -1.5   ou -1.5s -> Retarder le son de 1.5 seconde (le son jouera plus TARD)" -ForegroundColor Gray
    $offsetInput = Read-Host "--> Entrez la valeur de decalage en secondes"
    
    # Nettoyer l'entree (enlever les espaces et le suffixe 's' ou 'S')
    $cleanInput = ($offsetInput.Trim() -replace '[sS]$', '')
    
    # Remplacer la virgule par un point pour la conversion double si necessaire
    $cleanInput = $cleanInput -replace ',', '.'

    if ([double]::TryParse($cleanInput, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$offsetSeconds)) {
        $validInput = $true
    } else {
        Write-Host "[ERREUR] Valeur incorrecte. Veuillez entrer un nombre valide (ex: 1.2 ou -0.85)." -ForegroundColor Red
        Write-Host ""
    }
}

Write-Host ""
if ($offsetSeconds -eq 0) {
    Write-Host "Le decalage est de 0. Aucune modification necessaire." -ForegroundColor Yellow
    Read-Host "Appuyez sur Entree pour quitter..."
    Exit
}

# 4. Preparation des chemins de sortie
$directory = Split-Path -Parent $filePath
$filename = [System.IO.Path]::GetFileNameWithoutExtension($filePath)
$extension = [System.IO.Path]::GetExtension($filePath)

# Formater l'offset pour le nom de fichier (toujours avec un point, sans decimales superflues)
$offsetLabel = $offsetSeconds.ToString("G", [System.Globalization.CultureInfo]::InvariantCulture)
$suffix = ""
if ($offsetSeconds -gt 0) {
    $suffix = "_avance_${offsetLabel}s"
} else {
    $absLabel = [Math]::Abs($offsetSeconds).ToString("G", [System.Globalization.CultureInfo]::InvariantCulture)
    $suffix = "_retard_${absLabel}s"
}

$outputPath = Join-Path $directory "${filename}${suffix}${extension}"

# Eviter d'ecraser un fichier existant
$counter = 1
while (Test-Path $outputPath) {
    $outputPath = Join-Path $directory "${filename}${suffix}_$counter${extension}"
    $counter++
}

Write-Host "Fichier de sortie : $outputPath" -ForegroundColor Cyan
Write-Host ""

# 5. Construction et execution de la commande FFmpeg
# Note sur la logique :
# - Si offset > 0 (avancer le son) : On applique l'offset (retard) a la VIDEO.
#   ffmpeg -itsoffset [offset] -i "input" -i "input" -map 0:v -map 1:a -c copy "output"
# - Si offset < 0 (retarder le son) : On applique l'offset (retard) au SON.
#   ffmpeg -i "input" -itsoffset [abs_offset] -i "input" -map 0:v -map 1:a -c copy "output"

$ffmpegArgs = @()

if ($offsetSeconds -gt 0) {
    # Formater le decalage en chaine avec un point comme separateur decimal
    $offsetStr = $offsetSeconds.ToString("F3", [System.Globalization.CultureInfo]::InvariantCulture)
    Write-Host "[INFO] Action : Avancement de l'audio de $offsetStr secondes (retard applique a la video)." -ForegroundColor Yellow
    
    $ffmpegArgs = @(
        "-y",
        "-itsoffset", $offsetStr,
        "-i", $filePath,
        "-i", $filePath,
        "-map", "0:v?",     # Video de l'entree 0 (retardee)
        "-map", "1:a",      # Audio de l'entree 1 (non retardee = avance par rapport a la video)
        "-map", "0:s?",     # Sous-titres de l'entree 0 (gardes synchronises avec la video)
        "-map", "0:t?",     # Polices / pieces jointes de l'entree 0
        "-map", "0:d?",     # Donnees de l'entree 0
        "-c", "copy"        # Copie directe sans re-encodage
    )
} else {
    $absSeconds = [Math]::Abs($offsetSeconds)
    $offsetStr = $absSeconds.ToString("F3", [System.Globalization.CultureInfo]::InvariantCulture)
    Write-Host "[INFO] Action : Retardement de l'audio de $offsetStr secondes (retard applique a l'audio)." -ForegroundColor Yellow
    
    $ffmpegArgs = @(
        "-y",
        "-i", $filePath,
        "-itsoffset", $offsetStr,
        "-i", $filePath,
        "-map", "0:v?",     # Video de l'entree 0 (non retardee)
        "-map", "1:a",      # Audio de l'entree 1 (retardee)
        "-map", "0:s?",     # Sous-titres de l'entree 0 (gardes synchronises avec la video)
        "-map", "0:t?",     # Polices / pieces jointes de l'entree 0
        "-map", "0:d?",     # Donnees de l'entree 0
        "-c", "copy"        # Copie directe sans re-encodage
    )
}

# Ajouter le chemin de sortie aux arguments
$ffmpegArgs += $outputPath

Write-Host "Execution de la commande FFmpeg..." -ForegroundColor Gray
Write-Host "& `"$ffmpegPath`" $($ffmpegArgs -join ' ')" -ForegroundColor DarkGray
Write-Host ""

try {
    # Execution de ffmpeg
    & $ffmpegPath @ffmpegArgs
    $exitCode = $LASTEXITCODE
    
    if ($exitCode -eq 0) {
        Write-Host ""
        Write-Host "=================================================================" -ForegroundColor Green
        Write-Host "     SUCCES : Le fichier a ete traite avec succes !" -ForegroundColor Green
        Write-Host "=================================================================" -ForegroundColor Green
        Write-Host "Fichier cree : $outputPath" -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "[ERREUR] FFmpeg a retourne un code d'erreur : $exitCode" -ForegroundColor Red
    }
} catch {
    Write-Host ""
    Write-Host "[ERREUR] Impossible de lancer FFmpeg : $_" -ForegroundColor Red
}

Write-Host ""
Read-Host "Appuyez sur Entree pour fermer..."
