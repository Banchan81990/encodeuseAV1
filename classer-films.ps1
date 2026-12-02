#Requires -Version 7.0

<#
.SYNOPSIS
    Lanceur sécurisé pour Classement_films.ps1.

.DESCRIPTION
    Résout la clé API TMDB (DPAPI > env > .env > paramètre), lance le script
    principal en mode Simulation ou Daily, et affiche une notification Windows
    en fin de traitement.

.PARAMETER Mode
    Mode d'exécution : Simulation (aucun déplacement) ou Daily (application
    réelle avec création de structure, fusion sagas et nettoyage).

.PARAMETER TmdbApiKey
    Clé API TMDB v3 explicite. Si omise, la clé est résolue depuis
    $env:TMDB_API_KEY, puis depuis le secret DPAPI local, puis depuis un
    fichier .env adjacent.

.PARAMETER ConfigureTmdbKey
    Demande interactivement une clé API TMDB et la chiffre via DPAPI pour le
    compte Windows courant. Aucun classement n'est lancé.

.PARAMETER LibraryRoot
    Racine de la médiathèque. Par défaut : Y:\Movies\films.

.PARAMETER ScanRoot
    Dossier à analyser. Par défaut : <LibraryRoot>\99_a_trier.

.PARAMETER MainScriptPath
    Chemin vers Classement_films.ps1.

.PARAMETER NoNotification
    Désactive les notifications ballon Windows.

.PARAMETER NoPause
    Ne demande pas d'appuyer sur une touche en fin de script.

.PARAMETER FullLibraryScan
    Force la reconstruction complète de l'index de bibliothèque. Sans ce
    paramètre, l'index est mis à jour de façon incrémentale.
#>

[CmdletBinding()]
param(
    [ValidateSet('Simulation', 'Daily')]
    [string]$Mode,

    [string]$TmdbApiKey = '',

    [switch]$ConfigureTmdbKey,

    [string]$LibraryRoot = 'Y:\Movies\films',

    [string]$ScanRoot = '',

    [string]$MainScriptPath = (
        Join-Path $PSScriptRoot 'Classement_films.ps1'
    ),

    [switch]$NoNotification,

    [switch]$NoPause,

    [switch]$FullLibraryScan,

    [ValidateRange(1, [int]::MaxValue)]
    [int]$MinSagaSize = 2,

    [ValidateRange(1, [int]::MaxValue)]
    [int]$MinDirectorSize = 8
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ────────────────────────────────────────────────────────────────
# Fonctions utilitaires
# ────────────────────────────────────────────────────────────────

function Show-ClassingNotification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter(Mandatory)]
        [string]$Message,

        [Parameter(Mandatory)]
        [ValidateSet('Info', 'Error')]
        [string]$Kind
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $notification = [System.Windows.Forms.NotifyIcon]::new()
    try {
        $notification.Icon = if ($Kind -eq 'Info') {
            [System.Drawing.SystemIcons]::Information
        }
        else {
            [System.Drawing.SystemIcons]::Error
        }
        $notification.BalloonTipTitle = $Title
        $notification.BalloonTipText = $Message
        $notification.Visible = $true
        $notification.ShowBalloonTip(5000)
        Start-Sleep -Seconds 6
    }
    finally {
        $notification.Dispose()
    }
}

function Invoke-ClassingNotificationBestEffort {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter(Mandatory)]
        [string]$Message,

        [Parameter(Mandatory)]
        [ValidateSet('Info', 'Error')]
        [string]$Kind
    )

    try {
        Show-ClassingNotification `
            -Title $Title `
            -Message $Message `
            -Kind $Kind
    }
    catch {
        [Console]::Error.WriteLine(
            "Notification indisponible : $($_.Exception.Message)"
        )
    }
}

function Wait-ForWindowClose {
    param([switch]$NoPause)

    if (
        -not $NoPause -and
        [Environment]::UserInteractive -and
        -not [Console]::IsInputRedirected -and
        -not [Console]::IsOutputRedirected -and
        -not [Console]::IsErrorRedirected
    ) {
        Write-Host ''
        Write-Host 'Appuyez sur une touche pour fermer cette fenêtre...' -ForegroundColor Cyan
        try {
            [void][System.Console]::ReadKey($true)
        }
        catch {
            [void](Read-Host 'Appuyez sur Entrée pour fermer cette fenêtre...')
        }
    }
}

function Resolve-LauncherTmdbApiKey {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowEmptyString()]
        [string]$ExplicitKey,

        [AllowEmptyString()]
        [string]$ScriptRoot
    )

    # 1. Paramètre explicite
    if (-not [string]::IsNullOrWhiteSpace($ExplicitKey)) {
        return [pscustomobject]@{
            Key    = $ExplicitKey
            Source = 'paramètre -TmdbApiKey'
        }
    }

    # 2. Variable d'environnement
    if (-not [string]::IsNullOrWhiteSpace($env:TMDB_API_KEY)) {
        return [pscustomobject]@{
            Key    = $env:TMDB_API_KEY
            Source = 'variable $env:TMDB_API_KEY'
        }
    }

    # 3. Secret DPAPI (fichier chiffré par le compte Windows courant)
    $secretPath = Join-Path $env:LOCALAPPDATA 'ClassementFilms\tmdb-api-key.dat'
    if (Test-Path -LiteralPath $secretPath -PathType Leaf) {
        $encrypted = Get-Content -LiteralPath $secretPath -Raw -ErrorAction Stop
        $secure = $null
        $plainPointer = [IntPtr]::Zero
        try {
            $secure = ConvertTo-SecureString -String $encrypted -ErrorAction Stop
            $plainPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
            $plainKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($plainPointer)
            if (-not [string]::IsNullOrWhiteSpace($plainKey)) {
                return [pscustomobject]@{
                    Key    = $plainKey
                    Source = 'secret DPAPI'
                }
            }
        }
        catch {
            Write-Warning "Impossible de déchiffrer le secret DPAPI : $($_.Exception.Message)"
        }
        finally {
            if ($plainPointer -ne [IntPtr]::Zero) {
                [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($plainPointer)
            }
            if ($null -ne $secure) {
                $secure.Dispose()
            }
        }
    }

    # 4. Fichier .env adjacent au lanceur
    if (-not [string]::IsNullOrWhiteSpace($ScriptRoot)) {
        $envFilePath = Join-Path $ScriptRoot '.env'
        if (Test-Path -LiteralPath $envFilePath -PathType Leaf) {
            foreach ($line in Get-Content -LiteralPath $envFilePath -ErrorAction SilentlyContinue) {
                if ($line -match '^\s*TMDB_API_KEY\s*=\s*(.+)$') {
                    $envKey = $Matches[1].Trim().Trim('"', "'")
                    if (-not [string]::IsNullOrWhiteSpace($envKey)) {
                        return [pscustomobject]@{
                            Key    = $envKey
                            Source = "fichier .env"
                        }
                    }
                }
            }
        }
    }

    # Aucune clé trouvée
    return [pscustomobject]@{
        Key    = ''
        Source = 'aucune'
    }
}

function Invoke-TmdbKeyConfiguration {
    [CmdletBinding()]
    param()

    $secretDir = Join-Path $env:LOCALAPPDATA 'ClassementFilms'
    $secretPath = Join-Path $secretDir 'tmdb-api-key.dat'

    Write-Host ''
    Write-Host 'Configuration de la clé API TMDB (chiffrement DPAPI)' -ForegroundColor Cyan
    Write-Host "La clé sera chiffrée dans : $secretPath" -ForegroundColor DarkGray
    Write-Host ''

    $secureKey = Read-Host 'Clé API TMDB' -AsSecureString
    $plainPointer = [IntPtr]::Zero
    try {
        $plainPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureKey)
        $plainKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($plainPointer)
        if ([string]::IsNullOrWhiteSpace($plainKey)) {
            throw 'La clé API TMDB ne peut pas être vide.'
        }
    }
    finally {
        if ($plainPointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($plainPointer)
        }
    }

    if (-not (Test-Path -LiteralPath $secretDir -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($secretDir)
    }

    $encrypted = ConvertFrom-SecureString -SecureString $secureKey -ErrorAction Stop
    $temporaryPath = "$secretPath.tmp_$([guid]::NewGuid().ToString('N'))"
    try {
        [System.IO.File]::WriteAllText(
            $temporaryPath,
            $encrypted,
            [System.Text.UTF8Encoding]::new($false)
        )
        [System.IO.File]::Move($temporaryPath, $secretPath, $true)
        Write-Host 'Clé TMDB chiffrée enregistrée avec succès.' -ForegroundColor Green
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) {
            Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
        }
        $secureKey.Dispose()
    }
}

# ────────────────────────────────────────────────────────────────
# Point d'entrée
# ────────────────────────────────────────────────────────────────

try {
    if (
        $PSVersionTable.PSEdition -ne 'Core' -or
        $PSVersionTable.PSVersion.Major -lt 7
    ) {
        throw 'PowerShell 7 est obligatoire.'
    }

    # ── Configuration DPAPI interactive ──
    if ($ConfigureTmdbKey) {
        Invoke-TmdbKeyConfiguration
        Wait-ForWindowClose -NoPause:$NoPause
        exit 0
    }

    # ── Bannière ──
    Write-Host ''
    Write-Host '=====================================================' -ForegroundColor Cyan
    Write-Host '             CLASSEMENT DES FILMS                    ' -ForegroundColor Cyan
    Write-Host '=====================================================' -ForegroundColor Cyan
    Write-Host ''

    # ── Vérification des prérequis ──
    $trustedPwsh = Join-Path $PSHOME 'pwsh.exe'
    if (-not (
        Test-Path -LiteralPath $trustedPwsh -PathType Leaf
    )) {
        throw "Runtime PowerShell 7 introuvable : $trustedPwsh"
    }
    if (-not (
        Test-Path -LiteralPath $MainScriptPath -PathType Leaf
    )) {
        throw "Script principal introuvable : $MainScriptPath"
    }
    if (-not (
        Test-Path -LiteralPath $LibraryRoot -PathType Container
    )) {
        throw "Bibliothèque inaccessible : $LibraryRoot"
    }

    # ScanRoot par défaut dynamique
    if ([string]::IsNullOrWhiteSpace($ScanRoot)) {
        $ScanRoot = Join-Path $LibraryRoot '99_a_trier'
    }
    if (-not (
        Test-Path -LiteralPath $ScanRoot -PathType Container
    )) {
        throw "Dossier de scan inaccessible : $ScanRoot"
    }

    # ── Résolution de la clé TMDB ──
    $tmdbResolution = Resolve-LauncherTmdbApiKey `
        -ExplicitKey $TmdbApiKey `
        -ScriptRoot $PSScriptRoot
    if ([string]::IsNullOrWhiteSpace($tmdbResolution.Key)) {
        Write-Host '[ATTENTION] Aucune clé API TMDB trouvée.' -ForegroundColor Yellow
        Write-Host '  Le classement fonctionnera sans TMDB (précision réduite).' -ForegroundColor Yellow
        Write-Host '  Pour configurer la clé : .\classer-films.ps1 -ConfigureTmdbKey' -ForegroundColor Yellow
        Write-Host ''
    }
    else {
        Write-Host "[OK] Clé TMDB résolue via $($tmdbResolution.Source)." -ForegroundColor Green
    }

    Write-Host "Bibliothèque : $LibraryRoot" -ForegroundColor DarkGray
    Write-Host "Dossier scan : $ScanRoot" -ForegroundColor DarkGray
    Write-Host ''

    # ── Choix du mode ──
    if (-not $Mode) {
        $isInteractive = (
            [Environment]::UserInteractive -and
            -not [Console]::IsInputRedirected
        )
        if ($isInteractive) {
            Write-Host 'Mode d''exécution :'
            Write-Host '  [1] Simulation (par défaut) : analyse sans déplacer de fichiers'
            Write-Host '  [2] Daily : déplace réellement les fichiers'
            Write-Host ''
            do {
                $choice = Read-Host 'Choix [1/2]'
            } until ($choice -in @('1', '2'))
            $Mode = if ($choice -eq '1') {
                'Simulation'
            }
            else {
                'Daily'
            }
        }
        else {
            Write-Verbose "Session non-interactive détectée. Mode 'Simulation' appliqué par défaut."
            $Mode = 'Simulation'
        }
    }

    Write-Host ''
    Write-Host "Mode : $Mode" -ForegroundColor Cyan
    Write-Host ''

    # ── Préparation des rapports ──
    $logRoot = Join-Path $PSScriptRoot 'logs'
    if (-not (
        Test-Path -LiteralPath $logRoot -PathType Container
    )) {
        [void][System.IO.Directory]::CreateDirectory($logRoot)
    }

    $runId = [guid]::NewGuid().ToString('N')
    $reportPlanPath = Join-Path $logRoot (
        "classement_$runId.plan.csv"
    )
    $reportBaseName = [System.IO.Path]::GetFileNameWithoutExtension(
        $reportPlanPath
    )
    if (
        $reportBaseName.EndsWith(
            '.plan',
            [System.StringComparison]::OrdinalIgnoreCase
        )
    ) {
        $reportBaseName = $reportBaseName.Substring(
            0,
            $reportBaseName.Length - 5
        )
    }
    $executionReportPath = Join-Path $logRoot (
        "$reportBaseName.execution.csv"
    )
    $logPath = Join-Path $logRoot "$reportBaseName.log"

    foreach ($reportPath in @(
        $reportPlanPath,
        $executionReportPath,
        $logPath
    )) {
        if (Test-Path -LiteralPath $reportPath) {
            throw "Collision de rapport : $reportPath"
        }
    }

    # ── Construction des arguments ──
    $childArguments = @(
        '-NoProfile',
        '-File', $MainScriptPath,
        '-LibraryRoot', $LibraryRoot,
        '-ScanRoot', $ScanRoot,
        '-ReportPath', $reportPlanPath,
        '-MinSagaSize', [string]$MinSagaSize,
        '-MinDirectorSize', [string]$MinDirectorSize,
        '-NoPause'
    )

    if ($FullLibraryScan) {
        $childArguments += '-ForceLibraryIndexRebuild'
    }

    # Transmettre la clé TMDB si résolue
    if (-not [string]::IsNullOrWhiteSpace($tmdbResolution.Key)) {
        $childArguments += @('-TmdbApiKey', $tmdbResolution.Key)
    }

    if ($Mode -eq 'Daily') {
        $childArguments += @(
            '-CreateStructure',
            '-Apply',
            '-MergeSagaDuplicates',
            '-ConfirmEmptyFolderCleanup'
        )
    }
    else {
        $childArguments += '-Apply:$false'
    }

    Write-Host '(Le scan peut prendre de 30 secondes à plusieurs minutes selon la taille de la bibliothèque)' -ForegroundColor DarkGray
    Write-Host ''

    & $trustedPwsh @childArguments
    $childExitCode = $LASTEXITCODE

    if (-not $NoNotification) {
        if ($childExitCode -eq 0) {
            Invoke-ClassingNotificationBestEffort `
                -Title 'Classement Films' `
                -Message (
                    "Traitement terminé. Plan : $reportPlanPath"
                ) `
                -Kind Info
        }
        else {
            Invoke-ClassingNotificationBestEffort `
                -Title 'Classement Films' `
                -Message (
                    "Échec du traitement. Code : $childExitCode. " +
                    "Journal prévu : $logPath"
                ) `
                -Kind Error
        }
    }

    Write-Host ''
    if ($childExitCode -eq 0) {
        Write-Host "Terminé avec succès (Code : 0)" -ForegroundColor Green
    }
    else {
        Write-Host "Terminé avec des erreurs (Code : $childExitCode)" -ForegroundColor Red
    }

    Wait-ForWindowClose -NoPause:$NoPause
    exit $childExitCode
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    if (-not $NoNotification) {
        Invoke-ClassingNotificationBestEffort `
            -Title 'Classement Films' `
            -Message $_.Exception.Message `
            -Kind Error
    }
    Wait-ForWindowClose -NoPause:$NoPause
    exit 10
}
