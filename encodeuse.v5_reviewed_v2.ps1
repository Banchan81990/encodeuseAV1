#requires -Version 7.0
<#
.SYNOPSIS
    [EXPERIMENTAL] Encodage AV1 via ab-av1 avec pipeline VapourSynth GPU KNLMeansCL optionnel.
    Base : encodeuse.v3.ps1 (hash 541D808E78CC85D662D4004F92C337480DC6C2AF6C036F0293C27596C7043A25)
.DESCRIPTION
    - Fichier unique ou dossier recursif.
    - Assistant console interactif avec modes SVT VMAF, NVENC VMAF et NVENC CQ fixe.
    - Loudnorm 2-pass avec downmix stereo oriente dialogues.
    - Downscale >1080p avec dimensions exactes calculees, sans padding implicite.
    - Politique HDR explicite : Preserve, Reject ou ConvertToSdr via libplacebo.
    - Selection audio anti-commentaire / audio-description.
    - Politique sous-titres configurable.
    - Logs par fichier : versions, probes JSON, commandes, loudnorm, synthese.
    - Rapport CSV optionnel, validation des sorties existantes avant reprise, nettoyage des temporaires apres succes, ratio de compression.
    - Staging local automatique si la source ou la sortie est sur lecteur reseau : copie locale, encodage local, publication finale apres succes.
    - Synchronisation audio explicite : preservation de l'offset source, correction manuelle possible, validation duree audio/video.
    - GOP automatique selon FPS/duree source, injecte via ffmpeg -g par ab-av1 --enc.
    - Mode qualite fixe : CRF fixe pour SVT ou CQ fixe pour NVENC, sans recherche VMAF.
    - SVT-AV1 : l'encodage final utilise un CRF >= 24, y compris apres une recherche VMAF.
    - Nettoyage prudent des artefacts de publication orphelins __abav1_publish_*.part / __abav1_backup_*.bak.
.TESTED TARGET
    PowerShell 7.6.1+
.REQUIREMENTS
    ffmpeg, ffprobe, ab-av1 dans le PATH.
#>
[CmdletBinding()]
param(
    [Alias('InputPath','Source')][string]$InputFile = '',
    [Alias('OutputPath','Destination')][string]$OutputFile = '',
    [string]$VideoEncoder    = 'libsvtav1',
    [string]$Preset          = '5',
    [double]$MinVmaf,
    [int]$MinCrf             = 20,
    [int]$MaxCrf             = 45,
    [Alias('Crf')][double]$FixedCrf = 0,
    # Compensation VMAF du grain argentique, activee sur demande explicite.
    # Minore la cible VMAF si une mesure de grain est disponible.
    [switch]$EnableGrainVmafCompensation = $false,
    # Avec -EnableGrainVmafCompensation, 'Auto' mesure le grain en mode non
    # interactif pour adapter la cible VMAF, sans appliquer de debruitage.
    [ValidateSet('Auto','Off')][string]$GrainVmafAnalysis = 'Off',
    # Cache d'echantillons d'ab-av1 (sled, verrou exclusif mono-processus).
    # 'Auto' : actif en execution sequentielle, desactive des que deux processus
    # ab-av1 peuvent tourner en meme temps. 'On'/'Off' forcent le comportement.
    [ValidateSet('Auto','On','Off')][string]$AbAv1SampleCache = 'Auto',
    [string]$PixFormat       = 'yuv420p10le',
    [ValidateRange(0,6)][int]$SvtLevelOfParallelism = 0,
    [string[]]$SvtParams      = @(),
    [ValidateSet('Auto','Manual')][string]$SvtParallelismMode = 'Auto',
    [ValidateSet('Auto','Off','On')][string]$SvtNvdecInput = 'Auto',
    [ValidateRange(1,63)][int]$NvencCq = 30,
    [ValidateSet('FixedCq','VmafSearch')][string]$NvencQualityMode = 'FixedCq',
    [ValidateRange(1,63)][int]$NvencMinCq = 20,
    [ValidateRange(1,63)][int]$NvencMaxCq = 38,
    [ValidateRange(1,63)][int]$NvencCqIncrement = 1,
    [ValidateSet('hq','uhq','ll','ull','lossless')][string]$NvencTune = 'hq',
    [ValidateSet('disabled','qres','fullres')][string]$NvencMultipass = 'qres',
    [ValidateRange(0,120)][int]$NvencRcLookahead = 16,
    [switch]$NvencSpatialAq = $true,
    [switch]$NvencTemporalAq = $true,
    [ValidateRange(1,15)][int]$NvencAqStrength = 8,
    [ValidateRange(0,64)][int]$NvencSurfaces = 0,
    [ValidateRange(0,16)][int]$NvencBframes = 3,
    [ValidateSet('disabled','each','middle')][string]$NvencBRefMode = 'middle',
    [ValidateSet('vbr','constqp')][string]$NvencRcMode = 'vbr',
    [ValidateSet('Auto','Off')][string]$GopMode = 'Auto',
    [ValidateSet('Preserve','Limit30')][string]$FrameRatePolicy = 'Preserve',
    [int]$GopFrames          = 0,
    [int]$GopMinFrames       = 48,
    [int]$GopMaxFrames       = 300,
    [int]$Samples            = 0,
    [string]$SampleEvery     = '',
    [int]$MinSamples         = 8,
    [string]$SampleDuration  = '12s',
    [switch]$ValidateFinalVmaf,
    [string[]]$VideoExtensions = @('.mkv','.mp4','.m4v','.mov','.avi','.ts','.m2ts','.mts','.webm','.wmv'),
    [ValidateNotNullOrEmpty()][string]$OutputSuffix    = '_av1',
    [string]$VideoFilter     = '',
    [switch]$Overwrite,
    # Conserve pour compatibilite ; la validation des sorties existantes est maintenant systematique.
    [switch]$ValidateExisting,
    [switch]$DryRun,
    [int]$MaxFailures        = 0,
    [string]$AudioLang       = '',
    [int]$AudioBitrate       = 96,
    [double]$LoudnormI       = -23.0,
    [double]$LoudnormLRA     = 7.0,
    [double]$LoudnormTP      = -2.0,
    [long]$MinFileSizeBytes  = 65536,
    [string]$LocalWorkRoot    = '',
    [double]$LocalWorkCleanupMaxAgeHours = 24.0,
    [double]$PublishArtifactMaxAgeHours = 1.0,
    [switch]$ForceLocalStaging,
    [string]$OutputReport    = '',
    [string]$LogRoot         = '',
    [ValidateSet('Preserve','Reject','ConvertToSdr')][string]$HdrPolicy = 'Preserve',
    [ValidateSet('FrenchAndForced','FrenchOnly','ForcedOnly','None','All')][string]$SubtitlePolicy = 'FrenchAndForced',
    [ValidateSet('PreserveSourceOffset','NormalizeToZero','Strict')][string]$AudioSyncPolicy = 'PreserveSourceOffset',
    [double]$SyncToleranceSeconds = 1.0,
    [double]$MaxAllowedSourceAvOffsetSeconds = 2.0,
    [int]$AudioDelayMs = 0,
    [ValidateRange(0,2)][int]$VmafRetryAttempts = 1,
    [ValidateRange(1,63)][int]$VmafRetryMinCrf = 16,
    [ValidateRange(1,63)][int]$NvencVmafRetryMinCq = 16,
    [string]$VmafQuarantineReport = '',
    [string]$MinAbAv1Version = '0.7.7',
    [switch]$ProcessBySubfolder,
    [string]$SubfolderName = '',
    # Parametre conserve pour compatibilite ascendante.
    # Le downscale 1080p est maintenant SYSTEMATIQUE pour toute source > 1080p.
    [switch]$AutoScale1080p,
    [ValidateRange(2,8192)][int]$MaxOutputWidth = 1920,
    [ValidateRange(2,8192)][int]$MaxOutputHeight = 1080,
    [ValidateRange(1,2)][int]$Jobs = 2,
    [ValidateSet('Off','Auto')][string]$SeriesQualityReuse = 'Off',
    [ValidateRange(2,200)][int]$SeriesMinEpisodes = 6,
    [ValidateRange(0.01,1.0)][double]$SeriesDurationToleranceRatio = 0.10,
    [ValidateRange(0.01,2.0)][double]$SeriesSizeToleranceRatio = 0.35,
    [ValidateSet('Single','Adaptive','Fixed')][string]$SeriesPilotStrategy = 'Adaptive',
    [ValidateRange(1,5)][int]$SeriesPilotCount = 2,
    [ValidateRange(1,5)][int]$SeriesPilotMaxCount = 3,
    [ValidateRange(0.1,5.0)][double]$SeriesPilotConsensusTolerance = 1.0,
    [ValidateRange(0.1,10.0)][double]$SeriesPilotAbortSpread = 2.0,
    [ValidateRange(0.50,0.99)][double]$SeriesHardPilotPercentile = 0.85,
    [ValidateRange(0.01,0.49)][double]$SeriesArbitrationPilotPercentile = 0.25,
    [ValidateRange(0.01,2.0)][double]$SeriesVideoBitrateToleranceRatio = 0.35,
    [ValidateSet('Dashboard','Classic','Off')][string]$ProgressDisplay = 'Dashboard',
    [ValidateRange(100,10000)][int]$ProgressRefreshMs = 500,
    [ValidateRange(15,720)][int]$AbAv1InactivityTimeoutMinutes = 90,
    [ValidateSet('Auto','Gui','Console')][string]$PathPicker = 'Auto',
    # ── Parametres VapourSynth / KNLMeansCL (EXPERIMENTAL) ──────────────
    [ValidateSet('Off','KNLMeansCL','SMDegrain')][string]$VapourSynthFilter = 'Off',
    [double]$KnlMeansH            = 1.2,
    [ValidateRange(0,10)][int]$KnlMeansD = 1,
    [ValidateRange(0,16)][int]$KnlMeansA = 2,
    [ValidateSet('gpu','cpu')][string]$KnlMeansDeviceType = 'gpu',
    [ValidateRange(0,15)][int]$KnlMeansDeviceId = 0,
    # ── Parametres SMDegrain (EXPERIMENTAL) ──────────────────────
    [ValidateRange(1,6)][int]$SmDegrainTr = 2,
    [ValidateRange(50,1500)][int]$SmDegrainThSAD = 300,
    [switch]$SmDegrainRefineMotion,
    [ValidateSet('Auto','Off')][string]$SmDegrainAutoTune = 'Auto',
    [ValidateSet('lsmas','ffms2')][string]$VapourSynthSource = 'lsmas',
    # ── Parametres de Desentrelacement (EXPERIMENTAL) ──────────────────
    [ValidateSet('off', 'bwdif', 'yadif', 'qtgmc')][string]$DeinterlaceFilter = 'off',
    [switch]$ForceDeinterlace,
    [ValidateSet('placebo', 'very slow', 'slower', 'slow', 'medium', 'fast', 'faster', 'very fast', 'super fast', 'ultra fast')][string]$QtgmcPreset = 'fast',
    [switch]$QtgmcUltra,
    # ── Parametres internes parallelisme (ne pas specifier manuellement) ──
    [string]$_ParallelJobTag = '',
    [string]$_ParallelResultFile = '',
    [string]$_ProgressStateFile = '',
    [string]$_ProgressConsoleLog = '',
    [string[]]$_InteractiveVideoFilters = @(),
    [AllowNull()][object]$_SourceProbeJson = $null,
    [AllowNull()][Nullable[double]]$_SeriesValidationMinVmaf = $null
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($SeriesPilotCount -gt $SeriesPilotMaxCount) {
    throw 'SeriesPilotCount doit etre inferieur ou egal a SeriesPilotMaxCount.'
}
if ($SeriesPilotConsensusTolerance -gt $SeriesPilotAbortSpread) {
    throw 'SeriesPilotConsensusTolerance doit etre inferieur ou egal a SeriesPilotAbortSpread.'
}
if ($SeriesPilotStrategy -eq 'Fixed' -and $SeriesPilotCount -gt $SeriesMinEpisodes) {
    throw 'En mode Fixed, SeriesPilotCount ne peut pas depasser SeriesMinEpisodes.'
}

if ($ProgressDisplay -eq 'Off') {
    Write-Warning "ProgressDisplay=Off est desactive : bascule en Dashboard pour conserver la barre ETA."
    $ProgressDisplay = 'Dashboard'
}

# ── ETAT PARALLELISME ────────────────────────────────────────
$script:_IsParallelChild = (-not [string]::IsNullOrWhiteSpace($_ParallelJobTag))
$script:AbAv1SampleCacheReadFailed = $false
$script:_ParallelTag = if ($script:_IsParallelChild) { $_ParallelJobTag } else { '' }
$script:_ParallelResultFilePath = if (-not [string]::IsNullOrWhiteSpace($_ParallelResultFile)) { $_ParallelResultFile } else { '' }
$script:_ProgressStateFilePath = if (-not [string]::IsNullOrWhiteSpace($_ProgressStateFile)) { $_ProgressStateFile } else { '' }
$script:_ProgressConsoleLogPath = if (-not [string]::IsNullOrWhiteSpace($_ProgressConsoleLog)) { $_ProgressConsoleLog } else { '' }
$script:_InitialSourceProbeJson = $_SourceProbeJson
$script:_InitialSourceProbePath = if (-not [string]::IsNullOrWhiteSpace($InputFile)) { $InputFile } else { '' }

if ($script:_IsParallelChild) {
    function Write-Host {
        [CmdletBinding()]
        param(
            [Parameter(Position=0, ValueFromRemainingArguments)]
            [object[]]$Object,
            [System.ConsoleColor]$ForegroundColor,
            [System.ConsoleColor]$BackgroundColor,
            [switch]$NoNewline,
            [string]$Separator = ' '
        )
        $text = if ($null -eq $Object -or $Object.Count -eq 0) { '' } else { $Object -join $Separator }
        $tagged = "[$script:_ParallelTag] $text"
        if ($ProgressDisplay -eq 'Dashboard' -and -not [string]::IsNullOrWhiteSpace($script:_ProgressConsoleLogPath)) {
            Add-Content -LiteralPath $script:_ProgressConsoleLogPath -Value $tagged -Encoding UTF8 -ErrorAction SilentlyContinue
            return
        }
        $wp = @{ Object = $tagged }
        if ($PSBoundParameters.ContainsKey('ForegroundColor')) { $wp.ForegroundColor = $ForegroundColor }
        if ($PSBoundParameters.ContainsKey('BackgroundColor')) { $wp.BackgroundColor = $BackgroundColor }
        if ($PSBoundParameters.ContainsKey('NoNewline'))       { $wp.NoNewline = $NoNewline }
        Microsoft.PowerShell.Utility\Write-Host @wp
    }
    function Write-Warning {
        [CmdletBinding()]
        param([Parameter(Position=0, Mandatory)][string]$Message)
        if ($ProgressDisplay -eq 'Dashboard' -and -not [string]::IsNullOrWhiteSpace($script:_ProgressConsoleLogPath)) {
            Add-Content -LiteralPath $script:_ProgressConsoleLogPath -Value "WARNING: [$script:_ParallelTag] $Message" -Encoding UTF8 -ErrorAction SilentlyContinue
            return
        }
        Microsoft.PowerShell.Utility\Write-Warning "[$script:_ParallelTag] $Message"
    }
    function Write-Progress {
        [CmdletBinding()]
        param([string]$Activity, [string]$Status, [int]$Id=0, [int]$PercentComplete=-1,
              [int]$ParentId=-1, [switch]$Completed, [int]$SourceId,
              [string]$CurrentOperation, [int]$SecondsRemaining=-1)
        # Supprime en mode enfant parallele — la progression est affichee via Write-Host.
    }
}

$script:ScriptStartTime = Get-Date
$script:ExitCode = 0
$script:Results = [System.Collections.Generic.List[object]]::new()
$script:Failures = [System.Collections.Generic.List[object]]::new()
$script:VmafQuarantineRows = [System.Collections.Generic.List[object]]::new()
$script:VmafQuarantineReportPath = ''
$script:FatalErrorRecord = $null
$script:Jobs = [int]$Jobs
$script:InitialBoundParameterNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($boundName in $PSBoundParameters.Keys) {
    [void]$script:InitialBoundParameterNames.Add([string]$boundName)
}
function ConvertTo-EvenDimension {
    param(
        [Parameter(Mandatory)][int]$Value,
        [Parameter(Mandatory)][string]$Name
    )
    if (($Value % 2) -ne 0) {
        $normalized = $Value - 1
        Write-Warning "$Name=$Value est impair. Valeur normalisee automatiquement a $normalized."
        return $normalized
    }
    return $Value
}
$script:MaxOutputWidth  = ConvertTo-EvenDimension -Value $MaxOutputWidth  -Name 'MaxOutputWidth'
$script:MaxOutputHeight = ConvertTo-EvenDimension -Value $MaxOutputHeight -Name 'MaxOutputHeight'
$allowedPixFormats = @('yuv420p','yuv420p10le','yuv420p12le','yuv422p','yuv422p10le','yuv444p','yuv444p10le','nv12','p010le','nv21','gray','gray10le','gbrp')
if ($PixFormat -notin $allowedPixFormats) {
    throw "Format pixel '$PixFormat' non autorise. Formats valides : $($allowedPixFormats -join ', ')"
}
$script:InteractiveStartupUsed = $false
$script:GrainAnalysisRequested = $false
$script:GrainAnalysisContentType = 'LiveAction'
$script:GrainAnalysisCompleted = $false
$script:GrainAnalysisCache = @{}
$script:GrainAnalysisSettingsBySource = [System.Collections.Generic.Dictionary[string,object]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
# Mode "cible VMAF uniquement" : le grain est mesure pour minorer la cible VMAF,
# mais aucune recommandation de debruitage n'est appliquee a l'encodage.
$script:GrainAnalysisVmafOnly = $false
$script:EnableGrainVmafCompensation = [bool]$EnableGrainVmafCompensation
# Score et etiquette du film en cours d'analyse ; recopies par source dans
# GrainAnalysisSettingsBySource pour rester valides en traitement par lot.
$script:CurrentGrainScore = 0.0
$script:CurrentGrainClassification = ''
$script:LogRunId = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmssfff'),$PID
$script:InteractiveSelectedFilters = $null
if ($_InteractiveVideoFilters.Count -gt 0) {
    $script:InteractiveSelectedFilters = [System.Collections.Generic.List[string]]::new()
    $script:InteractiveSelectedFilters.AddRange([string[]]$_InteractiveVideoFilters)
}
$script:VapourSynthFilter = $VapourSynthFilter
$script:SmDegrainTr = $SmDegrainTr
$script:SmDegrainThSAD = $SmDegrainThSAD
$script:SmDegrainRefineMotion = $SmDegrainRefineMotion
$script:SmDegrainAutoTune = $SmDegrainAutoTune
$script:DeinterlaceFilter = $DeinterlaceFilter
$script:ForceDeinterlace = $ForceDeinterlace
$script:QtgmcPreset = $QtgmcPreset
$script:QtgmcUltra = $QtgmcUltra
$results = $script:Results
$failures = $script:Failures

function Show-FinalReport {
    param(
        [AllowNull()][object[]]$Results = @(),
        [AllowNull()][object[]]$Failures = @(),
        [Parameter(Mandatory)][datetime]$StartTime,
        [Parameter(Mandatory)][int]$ExitCode,
        [AllowEmptyString()][string]$OutputReport = '',
        [AllowNull()][object]$FatalErrorRecord = $null
    )

    $getValue = {
        param([AllowNull()]$Object,[Parameter(Mandatory)][string]$Name,[AllowNull()]$Default = '')
        if ($null -eq $Object) { return $Default }
        $prop = $Object.PSObject.Properties | Where-Object { $_.Name -ieq $Name } | Select-Object -First 1
        if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
        return $prop.Value
    }

    $safeResults = @(if ($null -eq $Results) { @() } else { @($Results | Where-Object { $null -ne $_ }) })
    $safeFailures = @(if ($null -eq $Failures) { @() } else { @($Failures | Where-Object { $null -ne $_ }) })
    $endTime = Get-Date
    $elapsed = $endTime - $StartTime

    $successStatuses = @('Encoded')
    $failedStatuses = @('Failed')
    $skippedStatuses = @('Skipped','SkippedNoSizeGain')
    $validatedStatuses = @('SkippedValidated')
    $dryRunStatuses = @('DryRun')
    $knownStatuses = @($successStatuses + $failedStatuses + $skippedStatuses + $validatedStatuses + $dryRunStatuses)

    $successCount = @($safeResults | Where-Object { $successStatuses -contains [string](& $getValue $_ 'Status' '') }).Count
    $failedResultCount = @($safeResults | Where-Object { $failedStatuses -contains [string](& $getValue $_ 'Status' '') }).Count
    $skippedCount = @($safeResults | Where-Object { $skippedStatuses -contains [string](& $getValue $_ 'Status' '') }).Count
    $validatedCount = @($safeResults | Where-Object { $validatedStatuses -contains [string](& $getValue $_ 'Status' '') }).Count
    $dryRunCount = @($safeResults | Where-Object { $dryRunStatuses -contains [string](& $getValue $_ 'Status' '') }).Count
    $otherCount = @($safeResults | Where-Object {
        $status = [string](& $getValue $_ 'Status' '')
        [string]::IsNullOrWhiteSpace($status) -or ($knownStatuses -notcontains $status)
    }).Count
    $fatalCount = if ($null -ne $FatalErrorRecord) { 1 } else { 0 }
    $errorCount = [Math]::Max($failedResultCount, $safeFailures.Count) + $fatalCount

    Write-Host ''
    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host ' RAPPORT FINAL DE TRAITEMENT' -ForegroundColor Cyan
    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host ('Début        : {0}' -f $StartTime.ToString('dd/MM/yyyy HH:mm:ss')) -ForegroundColor Cyan
    Write-Host ('Fin          : {0}' -f $endTime.ToString('dd/MM/yyyy HH:mm:ss')) -ForegroundColor Cyan
    Write-Host ('Durée        : {0:hh\:mm\:ss}' -f $elapsed) -ForegroundColor Cyan
    Write-Host ''
    Write-Host ('Total        : {0}' -f $safeResults.Count) -ForegroundColor Cyan
    Write-Host ('Réussis      : {0}' -f $successCount) -ForegroundColor Green
    Write-Host ('Ignorés      : {0}' -f $skippedCount) -ForegroundColor Yellow
    Write-Host ('Déjà valides : {0}' -f $validatedCount) -ForegroundColor Green
    Write-Host ('DryRun       : {0}' -f $dryRunCount) -ForegroundColor Yellow
    Write-Host ('Erreurs      : {0}' -f $errorCount) -ForegroundColor $(if ($errorCount -gt 0) { 'Red' } else { 'Green' })
    Write-Host ('Autres       : {0}' -f $otherCount) -ForegroundColor Cyan
    Write-Host ('Code sortie  : {0}' -f $ExitCode) -ForegroundColor $(if ($ExitCode -eq 0) { 'Green' } else { 'Red' })
    $safeOutputReport = if ([string]::IsNullOrWhiteSpace($OutputReport)) { '<non genere>' } else { $OutputReport }
    Write-Host ('Rapport CSV  : {0}' -f $safeOutputReport) -ForegroundColor Cyan

    $errorDetails = @(if ($safeFailures.Count -gt 0) {
        @($safeFailures)
    } else {
        @($safeResults | Where-Object { $failedStatuses -contains [string](& $getValue $_ 'Status' '') })
    })

    if ($errorDetails.Count -gt 0 -or $null -ne $FatalErrorRecord) {
        Write-Host ''
        Write-Host 'Détails des erreurs :' -ForegroundColor Red
        foreach ($item in $errorDetails) {
            Write-Host ('  Source : {0}' -f (& $getValue $item 'Source' 'N/A')) -ForegroundColor Red
            Write-Host ('  Cible  : {0}' -f (& $getValue $item 'Target' 'N/A')) -ForegroundColor Red
            Write-Host ('  Logs   : {0}' -f (& $getValue $item 'LogDir' 'N/A')) -ForegroundColor Red
            Write-Host ('  Statut : {0}' -f (& $getValue $item 'Status' 'N/A')) -ForegroundColor Red
            Write-Host ('  Erreur : {0}' -f (& $getValue $item 'Error' 'N/A')) -ForegroundColor Red
            Write-Host '' -ForegroundColor Red
        }

        if ($null -ne $FatalErrorRecord) {
            $fatalMessage = & $getValue $FatalErrorRecord 'Exception' $null
            if ($null -ne $fatalMessage) { $fatalMessage = $fatalMessage.Message }
            if ([string]::IsNullOrWhiteSpace([string]$fatalMessage)) { $fatalMessage = [string]$FatalErrorRecord }
            Write-Host '  ERREUR FATALE :' -ForegroundColor Red
            Write-Host ('  {0}' -f $fatalMessage) -ForegroundColor Red
        }
    }

    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Cyan
}

function Wait-BeforeScriptExit {
    if (-not [Environment]::UserInteractive) { return }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return }
    if ($script:_IsParallelChild) { return }
    Write-Host ''
    Write-Host 'Traitement terminé. La fenêtre reste ouverte pour consultation.' -ForegroundColor Cyan
    Write-Host 'Appuyez sur Entrée pour fermer cette fenêtre...' -ForegroundColor Cyan
    [void](Read-Host)
}

function Test-InitialParameterBound {
    param([Parameter(Mandatory)][string]$Name)
    return $script:InitialBoundParameterNames.Contains($Name)
}

function Read-ConsoleRequiredText {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [AllowEmptyString()][string]$Default = ''
    )

    do {
        $effectivePrompt = if ([string]::IsNullOrWhiteSpace($Default)) { $Prompt } else { "$Prompt [$Default]" }
        $raw = Read-Host $effectivePrompt
        $value = if ([string]::IsNullOrWhiteSpace($raw) -and -not [string]::IsNullOrWhiteSpace($Default)) { $Default } else { $raw }
        if (-not [string]::IsNullOrWhiteSpace($value)) { return $value.Trim() }
        Write-Warning 'Valeur obligatoire.'
    } until ($false)
}

function ConvertFrom-PathPickerRawPath {
    param([AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $clean = [Environment]::ExpandEnvironmentVariables($Path.Trim())
    if ($clean.Length -ge 2) {
        if (($clean.StartsWith('"') -and $clean.EndsWith('"')) -or ($clean.StartsWith("'") -and $clean.EndsWith("'"))) {
            $clean = $clean.Substring(1, $clean.Length - 2)
        }
    }
    return $clean.Trim()
}

function Get-PathPickerInitialDirectory {
    param([AllowEmptyString()][string]$Path)

    $clean = ConvertFrom-PathPickerRawPath -Path $Path
    if (-not [string]::IsNullOrWhiteSpace($clean)) {
        try {
            if (Test-Path -LiteralPath $clean -PathType Container) {
                return (Get-Item -LiteralPath $clean -ErrorAction Stop).FullName
            }
            if (Test-Path -LiteralPath $clean -PathType Leaf) {
                return (Get-Item -LiteralPath $clean -ErrorAction Stop).DirectoryName
            }
            $parent = [System.IO.Path]::GetDirectoryName($clean)
            if (-not [string]::IsNullOrWhiteSpace($parent) -and (Test-Path -LiteralPath $parent -PathType Container)) {
                return (Get-Item -LiteralPath $parent -ErrorAction Stop).FullName
            }
        } catch {}
    }

    $downloads = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
    if (Test-Path -LiteralPath $downloads -PathType Container) { return $downloads }
    return [Environment]::GetFolderPath('Desktop')
}

function Get-PathPickerVideoFilter {
    $patterns = @($VideoExtensions | ForEach-Object {
        $ext = [string]$_
        if (-not [string]::IsNullOrWhiteSpace($ext)) {
            if (-not $ext.StartsWith('.')) { $ext = ".$ext" }
            "*$ext"
        }
    } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    if ($patterns.Count -eq 0) { $patterns = @('*.mkv','*.mp4','*.m4v','*.mov','*.avi') }
    return ('Fichiers video ({0})|{0}|Tous les fichiers (*.*)|*.*' -f ($patterns -join ';'))
}

function Initialize-PathPickerGui {
    if ($PathPicker -eq 'Console') { return $false }
    try {
        if (-not [Environment]::UserInteractive) { throw 'Session non interactive.' }
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        [System.Windows.Forms.Application]::EnableVisualStyles()
        return $true
    } catch {
        Write-Warning "Selection graphique indisponible, retour saisie console : $($_.Exception.Message)"
        return $false
    }
}

function Invoke-PathPickerModalDialog {
    param([Parameter(Mandatory)]$Dialog)

    $owner = [System.Windows.Forms.Form]::new()
    try {
        $owner.Text = 'Encodeuse Path Picker'
        $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $owner.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedToolWindow
        $owner.ShowInTaskbar = $false
        $owner.TopMost = $true
        $owner.Opacity = 0
        $owner.Size = [System.Drawing.Size]::new(1, 1)
        $owner.Show()
        $owner.Activate()
        return $Dialog.ShowDialog($owner)
    } finally {
        try { $owner.Close() } catch {}
        $owner.Dispose()
    }
}

function Show-PathPickerChoiceDialog {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Message,
        [Parameter(Mandatory)][string]$FirstLabel,
        [Parameter(Mandatory)][string]$FirstValue,
        [Parameter(Mandatory)][string]$SecondLabel,
        [Parameter(Mandatory)][string]$SecondValue
    )

    $form = [System.Windows.Forms.Form]::new()
    try {
        $form.Text = $Title
        $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.ShowInTaskbar = $true
        $form.TopMost = $true
        $form.ClientSize = [System.Drawing.Size]::new(420, 135)
        $form.Tag = ''

        $label = [System.Windows.Forms.Label]::new()
        $label.Text = $Message
        $label.AutoSize = $false
        $label.Location = [System.Drawing.Point]::new(12, 14)
        $label.Size = [System.Drawing.Size]::new(396, 46)
        $form.Controls.Add($label)

        $firstButton = [System.Windows.Forms.Button]::new()
        $firstButton.Text = $FirstLabel
        $firstButton.Location = [System.Drawing.Point]::new(70, 76)
        $firstButton.Size = [System.Drawing.Size]::new(130, 32)
        $firstButton.Add_Click({
            $form.Tag = $FirstValue
            $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $form.Close()
        }.GetNewClosure())
        $form.Controls.Add($firstButton)

        $secondButton = [System.Windows.Forms.Button]::new()
        $secondButton.Text = $SecondLabel
        $secondButton.Location = [System.Drawing.Point]::new(220, 76)
        $secondButton.Size = [System.Drawing.Size]::new(130, 32)
        $secondButton.Add_Click({
            $form.Tag = $SecondValue
            $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $form.Close()
        }.GetNewClosure())
        $form.Controls.Add($secondButton)

        $form.AcceptButton = $firstButton
        $result = Invoke-PathPickerModalDialog -Dialog $form
        if ($result -eq [System.Windows.Forms.DialogResult]::OK) { return [string]$form.Tag }
        return ''
    } finally {
        $form.Dispose()
    }
}

function Show-PathPickerOpenFileDialog {
    param([AllowEmptyString()][string]$InitialPath)

    $dialog = [System.Windows.Forms.OpenFileDialog]::new()
    try {
        $dialog.Title = 'Choisir le fichier source'
        $dialog.Filter = Get-PathPickerVideoFilter
        $dialog.CheckFileExists = $true
        $dialog.CheckPathExists = $true
        $dialog.Multiselect = $false
        $dialog.InitialDirectory = Get-PathPickerInitialDirectory -Path $InitialPath
        if ((Invoke-PathPickerModalDialog -Dialog $dialog) -eq [System.Windows.Forms.DialogResult]::OK) { return [string]$dialog.FileName }
        return ''
    } finally {
        $dialog.Dispose()
    }
}

function Show-PathPickerFolderDialog {
    param(
        [Parameter(Mandatory)][string]$Description,
        [AllowEmptyString()][string]$InitialPath = '',
        [bool]$AllowNewFolder = $true
    )

    $dialog = [System.Windows.Forms.FolderBrowserDialog]::new()
    try {
        $dialog.Description = $Description
        $dialog.ShowNewFolderButton = $AllowNewFolder
        try { $dialog.UseDescriptionForTitle = $true } catch {}
        $initialDirectory = Get-PathPickerInitialDirectory -Path $InitialPath
        if (-not [string]::IsNullOrWhiteSpace($initialDirectory)) { $dialog.SelectedPath = $initialDirectory }
        if ((Invoke-PathPickerModalDialog -Dialog $dialog) -eq [System.Windows.Forms.DialogResult]::OK) { return [string]$dialog.SelectedPath }
        return ''
    } finally {
        $dialog.Dispose()
    }
}

function Show-PathPickerSaveFileDialog {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [AllowEmptyString()][string]$InitialPath = ''
    )

    $dialog = [System.Windows.Forms.SaveFileDialog]::new()
    try {
        $sourceName = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
        if ([string]::IsNullOrWhiteSpace($sourceName)) { $sourceName = 'sortie' }
        $dialog.Title = 'Choisir le fichier de sortie MKV'
        $dialog.Filter = 'Matroska video (*.mkv)|*.mkv|Tous les fichiers (*.*)|*.*'
        $dialog.DefaultExt = 'mkv'
        $dialog.AddExtension = $true
        $dialog.OverwritePrompt = $true
        $initialForDialog = if ([string]::IsNullOrWhiteSpace($InitialPath)) { $SourcePath } else { $InitialPath }
        $dialog.InitialDirectory = Get-PathPickerInitialDirectory -Path $initialForDialog
        $dialog.FileName = "$sourceName$OutputSuffix.mkv"
        if ((Invoke-PathPickerModalDialog -Dialog $dialog) -eq [System.Windows.Forms.DialogResult]::OK) { return [string]$dialog.FileName }
        return ''
    } finally {
        $dialog.Dispose()
    }
}

function Invoke-GuiInteractivePathPicker {
    param(
        [AllowEmptyString()][string]$InitialInput = '',
        [AllowEmptyString()][string]$InitialOutput = ''
    )

    if (-not (Initialize-PathPickerGui)) { return $null }

    try {
        $selectedInput = ConvertFrom-PathPickerRawPath -Path $InitialInput
        $selectedOutput = ConvertFrom-PathPickerRawPath -Path $InitialOutput

        if ([string]::IsNullOrWhiteSpace($selectedInput)) {
            $sourceKind = Show-PathPickerChoiceDialog -Title 'Source encodeuse' -Message 'Choisir le type de source a encoder.' -FirstLabel 'Fichier video' -FirstValue 'File' -SecondLabel 'Dossier' -SecondValue 'Folder'
            if ([string]::IsNullOrWhiteSpace($sourceKind)) { throw 'Selection source annulee.' }
            if ($sourceKind -eq 'File') {
                $selectedInput = Show-PathPickerOpenFileDialog -InitialPath $InitialInput
            } else {
                $selectedInput = Show-PathPickerFolderDialog -Description 'Choisir le dossier source a encoder.' -InitialPath $InitialInput -AllowNewFolder:$false
            }
            if ([string]::IsNullOrWhiteSpace($selectedInput)) { throw 'Selection source annulee.' }
        }

        if ([string]::IsNullOrWhiteSpace($selectedOutput)) {
            $inputIsDirectory = Test-Path -LiteralPath $selectedInput -PathType Container
            $inputIsFile = Test-Path -LiteralPath $selectedInput -PathType Leaf
            if ($inputIsDirectory) {
                $selectedOutput = Show-PathPickerFolderDialog -Description 'Choisir le dossier de sortie.' -InitialPath $selectedInput -AllowNewFolder:$true
            } elseif ($inputIsFile) {
                $outputKind = Show-PathPickerChoiceDialog -Title 'Sortie encodeuse' -Message 'Choisir le type de destination pour ce fichier source.' -FirstLabel 'Fichier MKV' -FirstValue 'File' -SecondLabel 'Dossier' -SecondValue 'Folder'
                if ([string]::IsNullOrWhiteSpace($outputKind)) { throw 'Selection sortie annulee.' }
                if ($outputKind -eq 'File') {
                    $selectedOutput = Show-PathPickerSaveFileDialog -SourcePath $selectedInput -InitialPath $InitialOutput
                } else {
                    $selectedOutput = Show-PathPickerFolderDialog -Description 'Choisir le dossier de sortie.' -InitialPath $selectedInput -AllowNewFolder:$true
                }
            } else {
                throw "Type de source indeterminable avant validation : $selectedInput"
            }
            if ([string]::IsNullOrWhiteSpace($selectedOutput)) { throw 'Selection sortie annulee.' }
        }

        return [pscustomobject]@{
            InputFile = $selectedInput
            OutputFile = $selectedOutput
        }
    } catch {
        Write-Warning "Selection graphique annulee ou indisponible, retour saisie console : $($_.Exception.Message)"
        return $null
    }
}

function Read-ConsoleChoice {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [Parameter(Mandatory)][string[]]$AllowedValues,
        [Parameter(Mandatory)][string]$Default
    )

    do {
        $raw = (Read-Host "$Prompt [Entree=$Default]").Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { $raw = $Default }
        if ($AllowedValues -contains $raw) { return $raw }
        Write-Warning ("Choix invalide. Valeurs attendues : {0}" -f ($AllowedValues -join ', '))
    } until ($false)
}

function Resolve-InteractiveDeinterlacePlan {
    param(
        [Parameter(Mandatory)][ValidateSet('1','2','3','4')][string]$DeinterlaceChoice,
        [ValidateSet('1','2','3')][string]$QtgmcChoice = '1'
    )

    $plan = [ordered]@{
        Filter      = 'off'
        Force       = $false
        QtgmcPreset = 'slow'
        QtgmcUltra  = $false
    }

    switch ($DeinterlaceChoice) {
        '2' { $plan.Filter = 'bwdif' }
        '3' { $plan.Filter = 'yadif' }
        '4' {
            $plan.Filter = 'qtgmc'
            $plan.Force = $true
            if ($QtgmcChoice -eq '2') {
                $plan.QtgmcUltra = $true
            } elseif ($QtgmcChoice -eq '3') {
                $plan.QtgmcPreset = 'fast'
            }
        }
    }

    return [pscustomobject]$plan
}

function Read-ConsoleYesNo {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [bool]$Default = $false
    )

    $defaultText = if ($Default) { 'O' } else { 'N' }
    do {
        $raw = (Read-Host "$Prompt [o/N, Entree=$defaultText]").Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
        switch -Regex ($raw) {
            '^(?i:o|oui|y|yes)$' { return $true }
            '^(?i:n|non|no)$' { return $false }
            default { Write-Warning 'Choix invalide. Repondre o/oui ou n/non.' }
        }
    } until ($false)
}

function Read-ConsoleVmafTarget {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [double]$Default = 93.0
    )

    $defaultText = $Default.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
    do {
        $raw = (Read-Host "$Prompt [$defaultText]").Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
        $normalized = $raw.Replace(',', '.')
        $value = 0.0
        $ok = [double]::TryParse(
            $normalized,
            [System.Globalization.NumberStyles]::Float,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [ref]$value
        )
        if ($ok -and $value -ge 60.0 -and $value -le 99.0) { return $value }
        Write-Warning 'Valeur VMAF invalide. Entrez un nombre entre 60 et 99.'
    } until ($false)
}

function Read-ConsoleBoundedInteger {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [int]$Default,
        [int]$Min = 1,
        [int]$Max = 63
    )

    do {
        $raw = (Read-Host "$Prompt [$Default]").Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }

        $value = 0
        $ok = [int]::TryParse($raw, [ref]$value)
        if ($ok -and $value -ge $Min -and $value -le $Max) { return $value }

        Write-Warning ("Valeur invalide. Entrez un entier entre {0} et {1}." -f $Min,$Max)
    } until ($false)
}

function Resolve-GrainRecommendation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][double]$GrainScore,
        [Parameter(Mandatory)][double]$SpatialScore,
        [Parameter(Mandatory)][double]$TemporalScore,
        [AllowNull()][Nullable[double]]$CompressionScore,
        [Parameter(Mandatory)][ValidateRange(0.0,1.0)][double]$Confidence,
        [Parameter(Mandatory)][ValidateSet('LiveAction','Anime')][string]$ContentType
    )

    # La visibilite du grain est separee du premier seuil de filtrage.
    # Sur le corpus Live-action relu, 0.7852 est propre/tres leger et 0.9247
    # montre deja un grain argentique fin : 0.85 est leur frontiere calibree.
    # Anime conserve la politique V1 conservative tant qu un corpus annote ne
    # justifie pas un seuil plus bas pour les aplats et contours dessines.
    $policy = [ordered]@{
        LiveActionVisibleGrain = 0.85
        AnimeVisibleGrain      = 2.5
        Light                  = 4.5
        Moderate               = 7.0
        Heavy                  = 11.0
        LowConfidence          = 0.60
        HighConfidence         = 0.80
        ThresholdMargin        = 0.35
        DominanceRatio         = 1.35
        DominanceDelta         = 1.50
    }

    # CompressionScore est volontairement ignore en V1 : aucune mesure fiable
    # de macroblocs/ringing n'est introduite dans cette version conservative.
    $visibleGrainThreshold = if ($ContentType -eq 'Anime') {
        [double]$policy.AnimeVisibleGrain
    } else {
        [double]$policy.LiveActionVisibleGrain
    }
    $baseClassification = if ($GrainScore -lt $visibleGrainThreshold) {
        'Clean'
    } elseif ($GrainScore -lt $policy.Light) {
        'VeryLightGrain'
    } elseif ($GrainScore -lt $policy.Moderate) {
        'LightGrain'
    } elseif ($GrainScore -lt $policy.Heavy) {
        'ModerateFilmGrain'
    } else {
        'HeavyGrain'
    }

    $temporalDominant = (
        $TemporalScore -ge $policy.Light -and
        $TemporalScore -ge ($SpatialScore * $policy.DominanceRatio) -and
        ($TemporalScore - $SpatialScore) -ge $policy.DominanceDelta
    )
    $spatialDominant = (
        $SpatialScore -ge $policy.Light -and
        $SpatialScore -ge ($TemporalScore * $policy.DominanceRatio) -and
        ($SpatialScore - $TemporalScore) -ge $policy.DominanceDelta
    )

    $classification = if ($baseClassification -eq 'HeavyGrain') {
        'HeavyGrain'
    } elseif ($GrainScore -ge $policy.Light -and $temporalDominant) {
        'TemporalGrain'
    } elseif ($GrainScore -ge $policy.Light -and $spatialDominant) {
        'SpatialNoise'
    } else {
        $baseClassification
    }

    $nearThreshold = @(
        # La marge pilote uniquement les changements de traitement. Le seuil
        # de visibilite change l etiquette, jamais le filtre automatique.
        @($policy.Light,$policy.Moderate,$policy.Heavy) |
            Where-Object { [Math]::Abs($GrainScore - [double]$_) -le $policy.ThresholdMargin }
    ).Count -gt 0

    $filter = 'None'
    $hqdn3d = ''
    $thSAD = $null
    $tr = $null
    $reason = ''

    if ($ContentType -eq 'LiveAction' -and $classification -eq 'VeryLightGrain') {
        if ($Confidence -lt $policy.LowConfidence) {
            $reason = 'Grain très léger possible, mesure incertaine.'
        } else {
            $filter = 'hqdn3d'
            $hqdn3d = 'hqdn3d=0.8:0.4:2.0:1.0'
            $reason = 'Grain argentique tres leger detecte ; reduction ultra-legere avec preservation de la texture.'
        }
    } elseif ($Confidence -lt $policy.LowConfidence -or $nearThreshold) {
        if ($GrainScore -ge $policy.Light) {
            $filter = 'hqdn3d'
            $hqdn3d = if ($ContentType -eq 'Anime') {
                'hqdn3d=0.8:0.6:1.5:1.2'
            } else {
                'hqdn3d=2:1.5:3:2.25'
            }
        }
        $reason = 'Confiance faible ou score proche d un seuil : traitement prudent.'
    } elseif ($ContentType -eq 'Anime') {
        if ($GrainScore -lt $policy.Light) {
            $reason = 'Source Anime propre ou grain tres leger.'
        } elseif ($temporalDominant -and $TemporalScore -ge 11.0 -and $Confidence -ge $policy.HighConfidence) {
            $filter = 'SMDegrain'
            $thSAD = 250
            $tr = 2
            $reason = 'Bruit temporel Anime fort, dominant et coherent.'
        } elseif ($temporalDominant -and $TemporalScore -ge 7.0 -and $Confidence -ge $policy.HighConfidence) {
            $filter = 'SMDegrain'
            $thSAD = 225
            $tr = 1
            $reason = 'Bruit temporel Anime confirme ; SMDegrain leger uniquement.'
        } elseif ($spatialDominant) {
            $filter = 'hqdn3d'
            $hqdn3d = 'hqdn3d=1.5:1.5:3:3'
            $reason = 'Composante spatiale dominante ; profil Anime compression.'
        } else {
            $filter = 'hqdn3d'
            $hqdn3d = 'hqdn3d=0.8:0.6:1.5:1.2'
            $reason = 'Politique Anime conservative : preservation des contours et aplats.'
        }
    } else {
        if ($GrainScore -lt $policy.Light) {
            $reason = if ($classification -eq 'VeryLightGrain') {
                'Grain argentique tres leger detecte ; texture preservee sans filtrage.'
            } else {
                'Source Live-action propre.'
            }
        } elseif ($GrainScore -ge 14.0 -and $temporalDominant -and $Confidence -ge $policy.HighConfidence) {
            $filter = 'SMDegrain'
            $thSAD = 500
            $tr = 3
            $reason = 'Grain temporel tres fort, dominant et coherent.'
        } elseif ($GrainScore -ge $policy.Heavy) {
            $filter = 'SMDegrain'
            $thSAD = 400
            $tr = 2
            $reason = 'Grain Live-action fort avec confiance suffisante.'
        } elseif ($GrainScore -ge $policy.Moderate) {
            $filter = 'SMDegrain'
            $thSAD = 300
            $tr = 2
            $reason = 'Grain Live-action modere avec confiance suffisante.'
        } elseif ($spatialDominant) {
            $filter = 'KNLMeansCL'
            $reason = 'Bruit spatial nettement dominant.'
        } else {
            $filter = 'hqdn3d'
            $hqdn3d = if ($SpatialScore -ge 6.0 -and $TemporalScore -ge 6.0) {
                'hqdn3d=2.5:2:5:3.5'
            } else {
                'hqdn3d=2:1.5:3:2.25'
            }
            $reason = 'Grain Live-action leger ; hqdn3d avant un filtre VapourSynth.'
        }
    }

    return [pscustomobject]@{
        Classification    = $classification
        RecommendedFilter = $filter
        RecommendedHqdn3d = $hqdn3d
        RecommendedThSAD  = $thSAD
        RecommendedTr     = $tr
        Reason            = $reason
    }
}

function Get-GrainCompensatedTargetVmaf {
    <#
    .SYNOPSIS
        Adapte la cible VMAF pour les sources presentant du grain argentique naturel.
    .DESCRIPTION
        La minoration selon le score de grain est une heuristique de compression.
        Elle peut abaisser la cible nominale et ne garantit pas une qualite
        visuelle identique. EnableGrainVmafCompensation permet de l'activer.

        Seuils calibres sur le corpus reel (74 sources analysees,
        grain-calibration/20260809-114151) : mediane 0.65, p90 0.84, maximum 1.82.
        Les bandes de Resolve-GrainRecommendation (Light=4.5, Moderate=7.0,
        Heavy=11.0) ne sont jamais atteintes sur ce corpus : la decision repose
        donc sur le score, les etiquettes ne servant que de garde-fou.

        La bande [0.85, 1.15[ est une RAMPE LINEAIRE de 0 a 3.5 et non un palier.
        Le p90 du corpus (0.84) tombe exactement sur le seuil de visibilite : un
        palier y ferait basculer deux sources quasi identiques (0.84 et 0.86) de
        0 a 3.0 points de cible. La rampe rend la compensation continue en 0.85
        comme en 1.15, ou elle rejoint exactement le palier suivant.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][double]$TargetVmaf,
        [double]$GrainScore = 0.0,
        [AllowEmptyString()][string]$Classification = ''
    )

    # Bornes de la rampe de transition.
    $rampStart      = 0.85   # seuil de visibilite du grain (Resolve-GrainRecommendation)
    $rampEnd        = 1.15   # debut du premier palier
    $rampMaxOffset  = 3.5    # valeur du palier atteint en $rampEnd : continuite garantie

    # Etiquettes impliquant un grain marque (score >= 4.5 cote Resolve-GrainRecommendation).
    # VeryLightGrain n'y figure pas : cette bande est entierement decrite par la
    # rampe, qui vaut 0 sous le seuil de visibilite.
    $strongGrainLabels = @('LightGrain','ModerateFilmGrain','HeavyGrain','TemporalGrain','SpatialNoise')

    if ($GrainScore -lt $rampStart -and $Classification -notin $strongGrainLabels) {
        return [pscustomobject]@{
            EffectiveTargetVmaf = [double]$TargetVmaf
            GrainOffset         = 0.0
            Reason              = 'Source sans grain notable, cible VMAF nominale conservee'
        }
    }

    $ramped = $false
    $offset = 0.0
    if ($GrainScore -ge 2.5 -or $Classification -in @('HeavyGrain','ModerateFilmGrain')) {
        $offset = 6.0
    } elseif ($GrainScore -ge 1.5 -or $Classification -in @('LightGrain','TemporalGrain','SpatialNoise')) {
        $offset = 4.5
    } elseif ($GrainScore -ge $rampEnd) {
        $offset = $rampMaxOffset
    } else {
        # Rampe lineaire : 0 en $rampStart, $rampMaxOffset en $rampEnd.
        $ramped = $true
        $offset = [Math]::Round(
            $rampMaxOffset * (([double]$GrainScore - $rampStart) / ($rampEnd - $rampStart)), 2)
        $offset = [Math]::Max(0.0, [Math]::Min($rampMaxOffset, $offset))
    }

    # Limiter la compensation a 82 sans relever une cible utilisateur deja inferieure.
    $effectiveTarget = [Math]::Min([double]$TargetVmaf, [Math]::Max(82.0, [double]$TargetVmaf - $offset))
    $offset = [double]$TargetVmaf - $effectiveTarget
    $reason = if ($ramped) {
        ("Grain argentique leger (score={0:0.###}, {1}) : rampe [{2}-{3}], cible VMAF {4:0.##} -> {5:0.##} (-{6:0.##})" -f `
            $GrainScore, $Classification, $rampStart, $rampEnd, $TargetVmaf, $effectiveTarget, $offset)
    } else {
        ("Grain argentique detecte (score={0:0.##}, {1}) : cible VMAF {2:0.##} -> {3:0.##} pour eviter le surdebit" -f `
            $GrainScore, $Classification, $TargetVmaf, $effectiveTarget)
    }
    return [pscustomobject]@{
        EffectiveTargetVmaf = [double]$effectiveTarget
        GrainOffset         = [double]$offset
        Reason              = $reason
    }
}

function Set-NvencVmafProfileDefaults {
    if ($script:VideoEncoder -ne 'av1_nvenc' -or $script:NvencQualityMode -ne 'VmafSearch') { return }
    # Profil mesure sur huit extraits SDR : cible renforcee, sans minoration pour le grain.
    $defaults = [ordered]@{
        Preset = 'p7'; MinVmaf = 94.0; NvencTune = 'hq'
        NvencMultipass = 'fullres'; NvencRcLookahead = 32
        NvencSpatialAq = $false; NvencTemporalAq = $true; NvencAqStrength = 8
        NvencBframes = 3; NvencBRefMode = 'middle'; NvencRcMode = 'vbr'
        NvencMinCq = 20; NvencMaxCq = 38; NvencCqIncrement = 1
        Samples = 0; MinSamples = 8; SampleDuration = '12s'
        EnableGrainVmafCompensation = $false; GrainVmafAnalysis = 'Off'
        ValidateFinalVmaf = $true
    }
    foreach ($name in $defaults.Keys) {
        if ($name -eq 'Samples' -and (Test-InitialParameterBound -Name 'SampleEvery')) { continue }
        if (-not (Test-InitialParameterBound -Name $name)) {
            Set-Variable -Name $name -Value $defaults[$name] -Scope Script
        }
    }
}

function Invoke-InteractiveConsoleStartup {
    $script:InteractiveStartupUsed = $true

    Write-Host ''
    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host ' ASSISTANT INTERACTIF ENCODEUSE' -ForegroundColor Cyan
    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host 'Lancement sans InputFile/OutputFile complet : selection graphique si disponible, console en secours.' -ForegroundColor Cyan

    $pickedPaths = $null
    if ($PathPicker -ne 'Console') {
        $pickedPaths = Invoke-GuiInteractivePathPicker -InitialInput $script:InputFile -InitialOutput $script:OutputFile
    }
    if ($null -ne $pickedPaths) {
        $script:InputFile = [string]$pickedPaths.InputFile
        $script:OutputFile = [string]$pickedPaths.OutputFile
        Write-Host ("Source retenue : {0}" -f $script:InputFile) -ForegroundColor Green
        Write-Host ("Sortie retenue : {0}" -f $script:OutputFile) -ForegroundColor Green
    } else {
        $script:InputFile = Read-ConsoleRequiredText -Prompt 'Chemin source' -Default $script:InputFile
        $script:OutputFile = Read-ConsoleRequiredText -Prompt 'Chemin sortie' -Default $script:OutputFile
    }

    Write-Host ''
    Write-Host 'Mode video :' -ForegroundColor Cyan
    Write-Host '  1. SVT-AV1 VMAF CPU'
    Write-Host '  2. NVENC AV1 VMAF (recommande)'
    Write-Host '  3. NVENC AV1 CQ fixe'
    Write-Host '  4. SVT-AV1 CRF fixe CPU (sans recherche VMAF)'
    $modeChoice = Read-ConsoleChoice -Prompt 'Choix mode video [1-4]' -AllowedValues @('1','2','3','4') -Default '2'

    switch ($modeChoice) {
        '1' {
            $script:VideoEncoder = 'libsvtav1'
            $script:NvencQualityMode = 'FixedCq'
            $script:FixedCrf = 0
            if (-not (Test-InitialParameterBound -Name 'MinVmaf')) {
                Write-Host ''
                Write-Host 'Cible VMAF SVT-AV1 :' -ForegroundColor Cyan
                Write-Host '  1. VMAF 93 recommande'
                Write-Host '  2. VMAF personnalise'
                $vmafChoice = Read-ConsoleChoice -Prompt 'Choix VMAF SVT [1-2]' -AllowedValues @('1','2') -Default '1'
                $script:MinVmaf = if ($vmafChoice -eq '2') {
                    Read-ConsoleVmafTarget -Prompt 'Valeur VMAF SVT personnalisee (60-99)' -Default 93.0
                } else {
                    93.0
                }
            }
            $vmafText = ([double]$script:MinVmaf).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
            Write-Host "  → Mode interactif : SVT-AV1 VMAF $vmafText CPU." -ForegroundColor Green
        }
        '2' {
            $script:VideoEncoder = 'av1_nvenc'
            $script:NvencQualityMode = 'VmafSearch'
            Set-NvencVmafProfileDefaults
            if (-not (Test-InitialParameterBound -Name 'MinVmaf')) {
                Write-Host ''
                Write-Host 'Cible VMAF NVENC AV1 :' -ForegroundColor Cyan
                Write-Host '  1. VMAF 94 recommande'
                Write-Host '  2. VMAF personnalise'
                $vmafChoice = Read-ConsoleChoice -Prompt 'Choix VMAF NVENC [1-2]' -AllowedValues @('1','2') -Default '1'
                $script:MinVmaf = if ($vmafChoice -eq '2') {
                    Read-ConsoleVmafTarget -Prompt 'Valeur VMAF NVENC personnalisee (60-99)' -Default 94.0
                } else {
                    94.0
                }
            }
            $vmafText = ([double]$script:MinVmaf).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
            Write-Host "  → Mode interactif : NVENC AV1 VMAF $vmafText, preset $($script:Preset), double passe $($script:NvencMultipass)." -ForegroundColor Green
        }
        '3' {
            $script:VideoEncoder = 'av1_nvenc'
            $script:NvencQualityMode = 'FixedCq'
            if (-not (Test-InitialParameterBound -Name 'NvencCq')) {
                $script:NvencCq = Read-ConsoleBoundedInteger -Prompt 'Valeur CQ fixe NVENC AV1 (1-63, plus bas = meilleure qualite / plus gros fichier)' -Default 28 -Min 1 -Max 63
            }
            if (-not (Test-InitialParameterBound -Name 'Preset')) { $script:Preset = 'p6' }
            if (-not (Test-InitialParameterBound -Name 'NvencMultipass')) { $script:NvencMultipass = 'fullres' }
            if (-not (Test-InitialParameterBound -Name 'NvencRcLookahead')) { $script:NvencRcLookahead = 32 }
            if (-not (Test-InitialParameterBound -Name 'NvencAqStrength')) { $script:NvencAqStrength = 8 }
            if (-not (Test-InitialParameterBound -Name 'NvencSpatialAq')) { $script:NvencSpatialAq = $true }
            if (-not (Test-InitialParameterBound -Name 'NvencTemporalAq')) { $script:NvencTemporalAq = $true }
            if (-not (Test-InitialParameterBound -Name 'NvencBframes')) { $script:NvencBframes = 3 }
            if (-not (Test-InitialParameterBound -Name 'NvencBRefMode')) { $script:NvencBRefMode = 'middle' }
            if (-not (Test-InitialParameterBound -Name 'NvencRcMode')) { $script:NvencRcMode = 'vbr' }
            Write-Host "  → Mode interactif : NVENC AV1 CQ fixe $($script:NvencCq), preset p6, double passe fullres." -ForegroundColor Green
        }
        '4' {
            $script:VideoEncoder = 'libsvtav1'
            $script:NvencQualityMode = 'FixedCq'
            if (-not (Test-InitialParameterBound -Name 'FixedCrf')) {
                $ok = $false
                do {
                $raw = Read-Host 'Valeur CRF fixe SVT-AV1 (1-63, plus bas = meilleure qualite / plus gros fichier)'
                $parsedCrf = 0
                $ok = [int]::TryParse($raw, [ref]$parsedCrf)
                if (-not $ok -or $parsedCrf -lt 1 -or $parsedCrf -gt 63) {
                    Write-Warning 'Valeur invalide. Entrez un entier entre 1 et 63.'
                    $ok = $false
                } else {
                    $script:FixedCrf = [double]$parsedCrf
                }
            } until ($ok)
            }
            Write-Host "  → Mode interactif : SVT-AV1 CRF fixe $($script:FixedCrf), pas de recherche VMAF." -ForegroundColor Green
        }
    }

    if (-not (Test-InitialParameterBound -Name 'ValidateFinalVmaf')) {
        $script:ValidateFinalVmaf = Read-ConsoleYesNo -Prompt 'Mesurer le VMAF final complet apres encodage ?' -Default ($modeChoice -eq '2')
    }
    if ($ValidateFinalVmaf) {
        Write-Host '  → Validation VMAF finale complete : activee.' -ForegroundColor Green
    } else {
        Write-Host '  → Validation VMAF finale complete : desactivee.' -ForegroundColor DarkYellow
    }

    if (-not (Test-InitialParameterBound -Name 'MaxOutputHeight') -and -not (Test-InitialParameterBound -Name 'MaxOutputWidth')) {
        Write-Host ''
        Write-Host 'Resolution de sortie maximale :' -ForegroundColor Cyan
        Write-Host '  1. 1080p (1920x1080) [defaut]'
        Write-Host '  2. 720p  (1280x720)  — plus compact, ideal petit ecran'
        $resChoice = Read-ConsoleChoice -Prompt 'Choix [1-2]' -AllowedValues @('1','2') -Default '1'
        switch ($resChoice) {
            '2' {
                $script:MaxOutputWidth  = 1280
                $script:MaxOutputHeight = 720
                Write-Host '  → Resolution max : 1280x720 (720p).' -ForegroundColor Green
            }
            default {
                Write-Host '  → Resolution max : 1920x1080 (1080p).' -ForegroundColor Green
            }
        }
    }

    if (-not (Test-InitialParameterBound -Name 'FrameRatePolicy')) {
        Write-Host ''
        Write-Host 'Cadence de sortie :' -ForegroundColor Cyan
        Write-Host '  1. Conserver la cadence source [defaut]'
        Write-Host '  2. Limiter a 30 i/s les sources au-dessus de 30 i/s'
        $frameRateChoice = Read-ConsoleChoice -Prompt 'Choix cadence [1-2]' -AllowedValues @('1','2') -Default '1'
        $script:FrameRatePolicy = if ($frameRateChoice -eq '2') { 'Limit30' } else { 'Preserve' }
    }
    Write-Host ("  → Cadence : {0}." -f $script:FrameRatePolicy) -ForegroundColor Green

    if (-not (Test-InitialParameterBound -Name 'Jobs')) {
        Write-Host ''
        Write-Host 'Parallelisme (nombre de jobs simultanes) :' -ForegroundColor Cyan
        Write-Host '  1. 1 job (fonctionnement precedent, sequentiel direct)'
        Write-Host '  2. 2 jobs (parallele, plus rapide) [defaut]'
        $jobsChoice = Read-ConsoleChoice -Prompt 'Choix [1-2]' -AllowedValues @('1','2') -Default '2'
        $script:Jobs = [int]$jobsChoice
    }
    if ($script:Jobs -eq 2) {
        Write-Host '  → Mode 2 jobs paralleles active.' -ForegroundColor Green
    } else {
        Write-Host '  → Mode 1 job sequentiel classique active.' -ForegroundColor Green
    }

    if (-not (Test-InitialParameterBound -Name 'SeriesQualityReuse')) {
        Write-Host ''
        $enableSeriesReuse = Read-ConsoleYesNo -Prompt 'Activer la reutilisation CRF/CQ par saison animee ?' -Default $false
        $script:SeriesQualityReuse = if ($enableSeriesReuse) { 'Auto' } else { 'Off' }
    }
    if ($script:SeriesQualityReuse -eq 'Auto') {
        Write-Host '  → Reutilisation CRF/CQ par saison animee : activee.' -ForegroundColor Green
    } else {
        Write-Host '  → Reutilisation CRF/CQ par saison animee : desactivee.' -ForegroundColor DarkYellow
    }

    if (-not (Test-InitialParameterBound -Name 'VideoFilter')) {
        $selectedFilters = [System.Collections.Generic.List[string]]::new()
        $script:InteractiveSelectedFilters = $selectedFilters
        
        Write-Host ''
        Write-Host 'Filtre de debruitage / nettoyage grain :' -ForegroundColor Cyan
        Write-Host '  1. Aucun [defaut]'
        Write-Host '  2. Auto - analyser la source et recommander'
        Write-Host '  3. hqdn3d (sous-menu presets + personnalise)'
        Write-Host '  4. Nettoyage grain pellicule GPU VapourSynth KNLMeansCL (qualitatif lent, live-action anciennes)'
        Write-Host '  5. SMDegrain temporel + DFTTest2 CUDA (compensation mouvement, optimal grain pellicule series TV)'
        $denoiseChoice = Read-ConsoleChoice -Prompt 'Choix debruitage [1-5]' -AllowedValues @('1','2','3','4','5') -Default '1'
        switch ($denoiseChoice) {
            '2' {
                Write-Host ''
                Write-Host 'Type de contenu :' -ForegroundColor Cyan
                Write-Host '  1. Live-action / film / serie [defaut]'
                Write-Host '  2. Anime / animation 2D'
                $contentTypeChoice = Read-ConsoleChoice -Prompt 'Type de contenu [1-2]' -AllowedValues @('1','2') -Default '1'
                $script:GrainAnalysisContentType = switch ($contentTypeChoice) {
                    '2' { 'Anime' }
                    default { 'LiveAction' }
                }
                $script:GrainAnalysisRequested = $true
            }
            '3' {
                Write-Host ''
                Write-Host '  -- Profil hqdn3d (luma_spatial:chroma_spatial:luma_tmp:chroma_tmp) --' -ForegroundColor DarkGray
                Write-Host '  1. Anime leger          (0.8:0.6:1.5:1.2)'
                Write-Host '     Preserve les traits et les aplats, adapte aux anciens animes.'
                Write-Host '  2. Anime/compression    (1.5:1.5:3:3)'
                Write-Host '     Anime encode a bas bitrate ou comportant des artefacts legers.'
                Write-Host '  3. Live-action equilibre (2.5:2:5:3.5)'
                Write-Host '     Series TV live-action, traitement temporal-first. Profil recommande.'
                Write-Host '  4. Grain pellicule doux  (2:1.5:3:2.25)'
                Write-Host '     Attenuation subtile tout en conservant une partie du grain film.'
                Write-Host '  5. Nettoyage agressif    (4:3:6:4.5)'
                Write-Host '     Macroblocs importants, source streaming degradee ou lecture tablette.'
                Write-Host '  6. Personnalise'
                Write-Host '     Saisie manuelle des quatre parametres.'
                $hqdn3dChoice = Read-ConsoleChoice -Prompt 'Choix profil hqdn3d [1-6]' -AllowedValues @('1','2','3','4','5','6') -Default '3'
                switch ($hqdn3dChoice) {
                    '1' { [void]$selectedFilters.Add('hqdn3d=0.8:0.6:1.5:1.2') }
                    '2' { [void]$selectedFilters.Add('hqdn3d=1.5:1.5:3:3') }
                    '3' { [void]$selectedFilters.Add('hqdn3d=2.5:2:5:3.5') }
                    '4' { [void]$selectedFilters.Add('hqdn3d=2:1.5:3:2.25') }
                    '5' { [void]$selectedFilters.Add('hqdn3d=4:3:6:4.5') }
                    '6' {
                        Write-Host ''
                        Write-Host '  Saisie manuelle hqdn3d (format: luma_spatial:chroma_spatial:luma_tmp:chroma_tmp)' -ForegroundColor Cyan
                        Write-Host '  Plage : 0 a 50. FFmpeg peut remplacer un zero par une valeur par defaut. Pour desactiver le debruitage, choisir Aucun.' -ForegroundColor DarkGray
                        $validHqdn3d = $false
                        while (-not $validHqdn3d) {
                            $hqdn3dRaw = Read-ConsoleRequiredText -Prompt '  Valeurs hqdn3d (ex: 3:2:4:3)' -Default '2.5:2:5:3.5'
                            $hqdn3dParts = $hqdn3dRaw.Replace(',', '.').Split(':')
                            if ($hqdn3dParts.Count -eq 4) {
                                $allValid = $true
                                $parsedValues = @()
                                foreach ($part in $hqdn3dParts) {
                                    $val = 0.0
                                    $ok = [double]::TryParse(
                                        $part.Trim(),
                                        [System.Globalization.NumberStyles]::Float,
                                        [System.Globalization.CultureInfo]::InvariantCulture,
                                        [ref]$val
                                    )
                                    if (-not $ok -or $val -lt 0 -or $val -gt 50) {
                                        $allValid = $false
                                        break
                                    }
                                    $parsedValues += $val.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)
                                }
                                if ($allValid) {
                                    $validHqdn3d = $true
                                    [void]$selectedFilters.Add("hqdn3d=$($parsedValues -join ':')")
                                } else {
                                    Write-Warning 'Valeur invalide. Chaque parametre doit etre un nombre entre 0 et 50.'
                                }
                            } else {
                                Write-Warning 'Format invalide. Entrez exactement 4 valeurs separees par ":" (ex: 3:2:4:3).'
                            }
                        }
                    }
                }
            }
            '4' {
                if (Test-InitialParameterBound -Name 'VapourSynthFilter') {
                    Write-Warning "Choix debruitage=4 ignore : -VapourSynthFilter a ete fourni explicitement ($script:VapourSynthFilter)."
                } else {
                    $script:VapourSynthFilter = 'KNLMeansCL'
                }
            }
            '5' {
                if (Test-InitialParameterBound -Name 'VapourSynthFilter') {
                    Write-Warning "Choix debruitage=5 ignore : -VapourSynthFilter a ete fourni explicitement ($script:VapourSynthFilter)."
                } else {
                    $script:VapourSynthFilter = 'SMDegrain'
                }
            }
        }

        Write-Host ''
        Write-Host 'Amelioration des couleurs (raviver les couleurs ternes de l''epoque DBZ) :' -ForegroundColor Cyan
        Write-Host '  1. Aucune [defaut]'
        Write-Host '  2. Boost intelligent (vibrance=intensity=0.35) - ravive sans saturer excessivement les visages'
        Write-Host '  3. Boost chaleureux et colore (vibrance=intensity=0.3,hue=s=1.12)'
        $colorChoice = Read-ConsoleChoice -Prompt 'Choix amelioration couleurs [1-3]' -AllowedValues @('1','2','3') -Default '1'
        switch ($colorChoice) {
            '2' { [void]$selectedFilters.Add('vibrance=intensity=0.35') }
            '3' { [void]$selectedFilters.Add('vibrance=intensity=0.3,hue=s=1.12') }
        }

        Write-Host ''
        Write-Host 'Filtre de nettete (sharpen) pour anime :' -ForegroundColor Cyan
        Write-Host '  1. Aucun [defaut]'
        Write-Host '  2. Filtre CAS (Contrast Adaptive Sharpen - nettete douce DBZ/anime, sans halos) [recommande]'
        Write-Host '  3. Filtre Unsharp classique (nettete plus agressive)'
        $sharpChoice = Read-ConsoleChoice -Prompt 'Choix filtre nettete [1-3]' -AllowedValues @('1','2','3') -Default '1'
        switch ($sharpChoice) {
            '2' { [void]$selectedFilters.Add('cas=strength=0.30') }
            '3' { [void]$selectedFilters.Add('unsharp=5:5:0.4:5:5:0.4') }
        }

        if ($selectedFilters.Count -gt 0) {
            $script:VideoFilter = ($selectedFilters -join ',')
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($script:VideoFilter)) {
        Write-Host "  → Filtre video actif : $($script:VideoFilter)." -ForegroundColor Green
    } else {
        Write-Host '  → Aucun filtre video personnalise actif.' -ForegroundColor DarkYellow
    }

    # ── Menu Desentrelacement ─────────────────────────────────────────
    if (-not (Test-InitialParameterBound -Name 'DeinterlaceFilter')) {
        Write-Host ''
        Write-Host 'Filtre de desentrelacement :' -ForegroundColor Cyan
        Write-Host '  1. Desactive [defaut]'
        Write-Host '  2. bwdif (FFmpeg - auto-detection rapide)'
        Write-Host '  3. yadif (FFmpeg - auto-detection classique)'
        Write-Host '  4. qtgmc (VapourSynth - haute qualite, lent)'
        $deintChoice = Read-ConsoleChoice -Prompt 'Choix desentrelacement [1-4]' -AllowedValues @('1','2','3','4') -Default '1'
        $qtgmcChoice = '1'
        if ($deintChoice -eq '4') {
            Write-Host ''
            Write-Host '  ── Profil QTGMC ─────────────────────────────────────────────' -ForegroundColor DarkGray
            Write-Host '  1. QTGMC Standard (Slow) [defaut]'
            Write-Host '  2. QTGMC Ultra (Slow + SourceMatch/Lossless - tres lent)'
            Write-Host '  3. QTGMC Rapide (Fast)'
            $qtgmcChoice = Read-ConsoleChoice -Prompt 'Choix profil QTGMC [1-3]' -AllowedValues @('1','2','3') -Default '1'
        }

        $deintPlan = Resolve-InteractiveDeinterlacePlan -DeinterlaceChoice $deintChoice -QtgmcChoice $qtgmcChoice
        $script:DeinterlaceFilter = $deintPlan.Filter
        $script:ForceDeinterlace = [bool]$deintPlan.Force
        $script:QtgmcPreset = $deintPlan.QtgmcPreset
        $script:QtgmcUltra = [bool]$deintPlan.QtgmcUltra
    }
    if ($script:DeinterlaceFilter -ne 'off') {
        $deintLabel = ''
        if ($script:DeinterlaceFilter -eq 'qtgmc') {
            $ultraSuffix = if ($script:QtgmcUltra) { '+ultra' } else { '' }
            $deintLabel = "qtgmc ($($script:QtgmcPreset)$ultraSuffix)"
        } else {
            $deintLabel = $script:DeinterlaceFilter
        }
        $deintModeLabel = if ($script:ForceDeinterlace) { 'force' } else { 'auto-detection' }
        Write-Host "  → Desentrelacement actif : $deintLabel ($deintModeLabel)." -ForegroundColor Green
    } else {
        Write-Host '  → Desentrelacement : desactive.' -ForegroundColor DarkGray
    }

    # ── Menu VapourSynth / KNLMeansCL ─────────────────────────
    # ── Menu VapourSynth ──────────────────────────────────────
    if (-not $script:GrainAnalysisRequested -and
        -not (Test-InitialParameterBound -Name 'VapourSynthFilter') -and
        $script:VapourSynthFilter -notin @('KNLMeansCL','SMDegrain')) {
        Write-Host ''
        Write-Host 'Nettoyage grain pellicule GPU VapourSynth :' -ForegroundColor Cyan
        Write-Host '  Note : prefiltre le video-only local (intermediaire FFV1 tres volumineux).'
        Write-Host '  1. Aucun [defaut]'
        Write-Host '  2. KNLMeansCL (spatial GPU)'
        Write-Host '  3. SMDegrain + DFTTest2 CUDA (temporel compensation mouvement GPU)'
        $vsChoice = Read-ConsoleChoice -Prompt 'Choix VapourSynth [1-3]' -AllowedValues @('1','2','3') -Default '1'
        switch ($vsChoice) {
            '2' { $script:VapourSynthFilter = 'KNLMeansCL' }
            '3' { $script:VapourSynthFilter = 'SMDegrain' }
            default { $script:VapourSynthFilter = 'Off' }
        }
    }

    if ($script:VapourSynthFilter -eq 'SMDegrain' -and 
        -not (Test-InitialParameterBound -Name 'SmDegrainThSAD') -and 
        -not (Test-InitialParameterBound -Name 'SmDegrainTr') -and 
        -not (Test-InitialParameterBound -Name 'SmDegrainRefineMotion') -and 
        -not (Test-InitialParameterBound -Name 'SmDegrainAutoTune')) {
        Write-Host ''
        Write-Host '  ── Profil SMDegrain ─────────────────────────────────────────────' -ForegroundColor DarkGray
        Write-Host '  1. Auto-calibrage intelligent [recommande] — analyse la source et ajuste automatiquement'
        Write-Host '  2. Tres leger   (thSAD=150, tr=1)   — DVD/Blu-ray recent avec grain subtil'
        Write-Host '  3. Leger        (thSAD=200, tr=1)   — source numerique peu bruitee, captation TV moderne'
        Write-Host '  4. Modere       (thSAD=300, tr=2)   — grain pellicule classique, series TV annees 90'
        Write-Host '  5. Fort         (thSAD=400, tr=2)   — grain pellicule marque, series/films annees 80'
        Write-Host '  6. Tres fort    (thSAD=500, tr=3)   — La Petite Maison dans la Prairie, series annees 70'
        Write-Host '  7. Extreme      (thSAD=700, tr=3, RefineMotion) — VHS, copies tres usees, bruit lourd'
        Write-Host '  8. Personnalise — saisie manuelle de thSAD et tr'
        $smChoice = Read-ConsoleChoice -Prompt 'Choix profil SMDegrain [1-8]' -AllowedValues @('1','2','3','4','5','6','7','8') -Default '1'
        switch ($smChoice) {
            '1' {
                $script:SmDegrainAutoTune = 'Auto'
            }
            '2' {
                $script:SmDegrainAutoTune = 'Off'
                $script:SmDegrainThSAD = 150
                $script:SmDegrainTr = 1
                $script:SmDegrainRefineMotion = $false
            }
            '3' {
                $script:SmDegrainAutoTune = 'Off'
                $script:SmDegrainThSAD = 200
                $script:SmDegrainTr = 1
                $script:SmDegrainRefineMotion = $false
            }
            '4' {
                $script:SmDegrainAutoTune = 'Off'
                $script:SmDegrainThSAD = 300
                $script:SmDegrainTr = 2
                $script:SmDegrainRefineMotion = $false
            }
            '5' {
                $script:SmDegrainAutoTune = 'Off'
                $script:SmDegrainThSAD = 400
                $script:SmDegrainTr = 2
                $script:SmDegrainRefineMotion = $false
            }
            '6' {
                $script:SmDegrainAutoTune = 'Off'
                $script:SmDegrainThSAD = 500
                $script:SmDegrainTr = 3
                $script:SmDegrainRefineMotion = $false
            }
            '7' {
                $script:SmDegrainAutoTune = 'Off'
                $script:SmDegrainThSAD = 700
                $script:SmDegrainTr = 3
                $script:SmDegrainRefineMotion = $true
            }
            '8' {
                $script:SmDegrainAutoTune = 'Off'
                Write-Host ''
                Write-Host 'Saisie manuelle des parametres SMDegrain :' -ForegroundColor Cyan
                $validThSAD = $false
                $thVal = 0
                while (-not $validThSAD) {
                    $thValStr = Read-ConsoleRequiredText -Prompt 'Seuil thSAD (50-1500) [defaut 300]' -Default '300'
                    if ([int]::TryParse($thValStr, [ref]$thVal) -and $thVal -ge 50 -and $thVal -le 1500) {
                        $script:SmDegrainThSAD = $thVal
                        $validThSAD = $true
                    } else {
                        Write-Warning "Veuillez entrer un nombre valide entre 50 et 1500."
                    }
                }
                $validTr = $false
                $trVal = 0
                while (-not $validTr) {
                    $trValStr = Read-ConsoleRequiredText -Prompt 'Rayon temporel tr (1-6) [defaut 2]' -Default '2'
                    if ([int]::TryParse($trValStr, [ref]$trVal) -and $trVal -ge 1 -and $trVal -le 6) {
                        $script:SmDegrainTr = $trVal
                        $validTr = $true
                    } else {
                        Write-Warning "Veuillez entrer un nombre valide entre 1 et 6."
                    }
                }
                $refineChoice = Read-ConsoleYesNo -Prompt 'Activer l''affinage des mouvements (RefineMotion) ? [o/N]' -Default $false
                $script:SmDegrainRefineMotion = $refineChoice
            }
        }
    }

    # ── Compensation VMAF du grain argentique ─────────────────
    # La compensation reste INERTE sans score de grain, et ce score n'est mesure
    # que si l'utilisateur choisit "2. Auto" dans le menu de debruitage. Sur une
    # source argentique encodee sans debruitage, la cible VMAF ne serait donc
    # jamais minoree. On propose ici l'analyse pour elle-meme, sans filtre.
    $vmafSearchActive = (([double]$script:MinVmaf) -gt 0.0) -and (([double]$script:FixedCrf) -le 0.0)
    if (-not $script:GrainAnalysisRequested -and $vmafSearchActive -and $script:EnableGrainVmafCompensation) {
        Write-Host ''
        Write-Host 'Compensation VMAF du grain argentique :' -ForegroundColor Cyan
        Write-Host '  VMAF penalise le grain pellicule et pousse le debit inutilement haut.'
        Write-Host '  L''analyse mesure le grain de la source et minore la cible VMAF de 3 a 6 points'
        Write-Host '  (plancher 82). Aucun filtre de debruitage n''est applique.'
        Write-Host '  Necessite VapourSynth + python ; en cas d''echec l''encodage continue sans compensation.'
        if (Read-ConsoleYesNo -Prompt 'Analyser le grain pour adapter la cible VMAF ? [o/N]' -Default $false) {
            $script:GrainAnalysisRequested = $true
            $script:GrainAnalysisVmafOnly = $true
            $script:GrainAnalysisContentType = 'LiveAction'
            Write-Host '  → Analyse de grain planifiee (cible VMAF uniquement).' -ForegroundColor Green
        } else {
            Write-Host '  → Cible VMAF nominale conservee, sans compensation du grain.' -ForegroundColor DarkGray
        }
    }

    if ($script:GrainAnalysisRequested) {
        $grainPlanLabel = if ($script:GrainAnalysisVmafOnly) { 'cible VMAF uniquement' } else { $script:GrainAnalysisContentType }
        Write-Host ("  → Analyse automatique du grain planifiee ({0})." -f $grainPlanLabel) -ForegroundColor Yellow
    } elseif ($script:VapourSynthFilter -eq 'KNLMeansCL') {
        Write-Host ("  → VapourSynth KNLMeansCL actif : d={0}, a={1}, h={2}, device_type={3}, device_id={4}." -f $KnlMeansD,$KnlMeansA,$KnlMeansH,$KnlMeansDeviceType,$KnlMeansDeviceId) -ForegroundColor Green
    } elseif ($script:VapourSynthFilter -eq 'SMDegrain') {
        $autoTuneStr = if ($script:SmDegrainAutoTune -eq 'Auto') { 'Auto-calibrage' } else { "thSAD=$script:SmDegrainThSAD, tr=$script:SmDegrainTr" }
        $refineStr = if ($script:SmDegrainRefineMotion) { ', RefineMotion=On' } else { '' }
        Write-Host "  → VapourSynth SMDegrain actif : $autoTuneStr$refineStr (prefiltre DFTTest2 CUDA)." -ForegroundColor Green
    } else {
        Write-Host '  → VapourSynth (KNLMeansCL/SMDegrain) : desactive.' -ForegroundColor DarkGray
    }

    Write-Host ''
}

try {

# ── ASSISTANT INTERACTIF DE LANCEMENT ─────────────────────────
if ([string]::IsNullOrWhiteSpace($InputFile) -or [string]::IsNullOrWhiteSpace($OutputFile)) {
    Invoke-InteractiveConsoleStartup
}

if (-not $script:InteractiveStartupUsed) { Set-NvencVmafProfileDefaults }

# ── MENU INTERACTIF QUALITE VIDEO ────────────────────────────
# - Mode VMAF : ab-av1 cherche une valeur qualite cible.
# - Mode fixe : ab-av1 encode directement avec le CRF CPU ou CQ NVENC fourni.
if (-not $PSBoundParameters.ContainsKey('MinVmaf') -and [double]$MinVmaf -le 0.0 -and $FixedCrf -le 0 -and -not [string]::Equals($VideoEncoder, 'av1_nvenc', [System.StringComparison]::OrdinalIgnoreCase)) {
    $presets = [ordered]@{
        '1' = @{ Label='Archive    — VMAF 97  (tres haute qualite)'; Value=97.0; Mode='VMAF' }
        '2' = @{ Label='Premium    — VMAF 93  [defaut]';             Value=93.0; Mode='VMAF' }
        '3' = @{ Label='Equilibre  — VMAF 92  (compromis taille)';   Value=92.0; Mode='VMAF' }
        '4' = @{ Label='Compact    — VMAF 88  (compression forte)';  Value=88.0; Mode='VMAF' }
        '5' = @{ Label='VMAF personnalise...';                       Value=$null; Mode='VMAF' }
        '6' = @{ Label='CRF fixe personnalise — pas de recherche VMAF'; Value=$null; Mode='CRF' }
    }
    Write-Host ''
    Write-Host '╔══════════════════════════════════════════════╗' -ForegroundColor Cyan
    Write-Host '║     Qualite video cible                      ║' -ForegroundColor Cyan
    Write-Host '╚══════════════════════════════════════════════╝' -ForegroundColor Cyan
    foreach ($k in $presets.Keys) {
        $mark = if ($k -eq '2') { '»' } else { ' ' }
        Write-Host "  $mark $k. $($presets[$k].Label)"
    }
    Write-Host ''
    $choice = (Read-Host 'Choix [1-6, Entree=2]').Trim()
    if ([string]::IsNullOrEmpty($choice)) { $choice = '2' }

    if ($presets.Contains($choice)) {
        if ($presets[$choice].Mode -eq 'CRF') {
            $ok = $false
            do {
                $raw = Read-Host 'Valeur CRF fixe (1-63, plus bas = meilleure qualite / plus gros fichier)'
                $parsedCrf = 0
                $ok = [int]::TryParse($raw,[ref]$parsedCrf)
                if (-not $ok -or $parsedCrf -lt 1 -or $parsedCrf -gt 63) {
                    Write-Warning 'Valeur invalide. Entrez un entier entre 1 et 63.'
                    $ok = $false
                } else {
                    $FixedCrf = [double]$parsedCrf
                }
            } until ($ok)
        } elseif ($null -eq $presets[$choice].Value) {
            $MinVmaf = Read-ConsoleVmafTarget -Prompt 'Valeur VMAF (60-99)' -Default 93.0
        } else {
            $MinVmaf = $presets[$choice].Value
        }
    } else {
        Write-Warning 'Choix invalide, utilisation du defaut VMAF 93.'
        $MinVmaf = 93.0
    }

    if ($FixedCrf -gt 0) {
        Write-Host "  → Mode CRF fixe : $FixedCrf (recherche VMAF desactivee)" -ForegroundColor Green
    } else {
        Write-Host "  → MinVmaf : $MinVmaf" -ForegroundColor Green
    }
    Write-Host ''
}

function Test-AbAv1DurationText {
    param([AllowEmptyString()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    return ($Value.Trim() -match '^[1-9][0-9]*(ms|s|m|h)$')
}

function ConvertFrom-AbAv1DurationText {
    param([AllowEmptyString()][string]$Value)

    if (-not (Test-AbAv1DurationText -Value $Value)) { return $null }
    $m = [regex]::Match($Value.Trim(), '^(?<Number>[1-9][0-9]*)(?<Unit>ms|s|m|h)$')
    if (-not $m.Success) { return $null }

    $number = [double]::Parse($m.Groups['Number'].Value, [System.Globalization.CultureInfo]::InvariantCulture)
    switch ($m.Groups['Unit'].Value) {
        'ms' { return ($number / 1000.0) }
        's'  { return $number }
        'm'  { return ($number * 60.0) }
        'h'  { return ($number * 3600.0) }
    }
    return $null
}

# ── VALIDATION PARAMETRES ────────────────────────────────────
if ($FixedCrf -lt 0 -or $FixedCrf -gt 63) { throw "FixedCrf doit etre 0 ou une valeur entre 1 et 63 (0 = mode VMAF). Recu : $FixedCrf" }
$script:IsLibSvtAv1 = [string]::Equals($VideoEncoder, 'libsvtav1', [System.StringComparison]::OrdinalIgnoreCase)
$script:SvtMinEncodeCrf = 24
if ($script:IsLibSvtAv1 -and $FixedCrf -gt 0 -and $FixedCrf -lt $script:SvtMinEncodeCrf) {
    Write-Warning ("SVT-AV1 : CRF fixe {0} releve a {1}." -f $FixedCrf,$script:SvtMinEncodeCrf)
    $FixedCrf = [double]$script:SvtMinEncodeCrf
}
$fixedCrfInput = $FixedCrf
$script:IsAv1Nvenc  = [string]::Equals($VideoEncoder, 'av1_nvenc', [System.StringComparison]::OrdinalIgnoreCase)
$NvencQualityMode = $NvencQualityMode.ToLowerInvariant()
$script:UseNvencVmafSearch = $script:IsAv1Nvenc -and [string]::Equals($NvencQualityMode, 'vmafsearch', [System.StringComparison]::OrdinalIgnoreCase)
$script:UseNvencCq  = $script:IsAv1Nvenc -and [string]::Equals($NvencQualityMode, 'fixedcq', [System.StringComparison]::OrdinalIgnoreCase)
$script:UseFixedCrf = if ($script:IsAv1Nvenc) { $script:UseNvencCq } else { ($fixedCrfInput -gt 0) }
$script:FixedCrf    = if ($script:UseNvencCq) { $NvencCq } else { $fixedCrfInput }
$script:SvtParamsClean = [System.Collections.Generic.List[string]]::new()
$script:SvtParamsHasLp = $false
$script:SampleEveryExplicit = $PSBoundParameters.ContainsKey('SampleEvery')

if ($SvtLevelOfParallelism -lt 0 -or $SvtLevelOfParallelism -gt 6) {
    throw "SvtLevelOfParallelism doit etre un entier entre 0 et 6 (0 = auto SVT-AV1). Recu : $SvtLevelOfParallelism"
}

foreach ($svtParam in @($SvtParams)) {
    $svtText = [string]$svtParam
    if ([string]::IsNullOrWhiteSpace($svtText)) {
        throw "SvtParams contient une entree vide. Format attendu : cle=valeur, exemple : tune=0"
    }
    $svtText = $svtText.Trim()
    if ($svtText -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]*=.+$') {
        throw "SvtParams invalide : '$svtText'. Format attendu : cle=valeur, exemple : tune=0"
    }
    if ($script:IsLibSvtAv1) {
        # FFmpeg applique les options SVT apres -crf, y compris dans une liste cle=valeur separee par des deux-points.
        $svtOptions = $svtText -split '(?<!\\):(?=\s*[A-Za-z0-9][A-Za-z0-9_-]*\s*=)'
        $svtTextWithoutQuality = ($svtOptions -notmatch '^\s*(?:crf|qp)\s*=') -join ':'
        if ($svtTextWithoutQuality -ne $svtText) {
            Write-Warning 'Options crf=/qp= ignorees dans SvtParams. Utiliser FixedCrf ou la recherche VMAF pour choisir le CRF SVT-AV1.'
            if ($svtTextWithoutQuality.Length -eq 0) { continue }
            $svtText = $svtTextWithoutQuality
        }
    }
    if ($SvtLevelOfParallelism -gt 0 -and $svtText -match '^(?i:lp)=') {
        throw "SvtParams contient deja lp= alors que SvtLevelOfParallelism=$SvtLevelOfParallelism. Utiliser un seul reglage de parallelisme SVT."
    }
    if ($svtText -match '^(?i:lp)=') {
        $script:SvtParamsHasLp = $true
    }
    [void]$script:SvtParamsClean.Add($svtText)
}

if (-not $script:IsLibSvtAv1) {
    if ($SvtLevelOfParallelism -gt 0) {
        throw "SvtLevelOfParallelism est supporte uniquement avec VideoEncoder=libsvtav1. Encodeur actuel : $VideoEncoder"
    }
    if ($script:SvtParamsClean.Count -gt 0) {
        throw "SvtParams est supporte uniquement avec VideoEncoder=libsvtav1. Encodeur actuel : $VideoEncoder"
    }
}

if ($script:IsAv1Nvenc) {
    $NvencTune = $NvencTune.ToLowerInvariant()
    $NvencMultipass = $NvencMultipass.ToLowerInvariant()
    if ($fixedCrfInput -gt 0) {
        throw "VideoEncoder=av1_nvenc utilise -NvencCq ou la recherche CQ NVENC. Ne pas fournir -FixedCrf/-Crf pour eviter de confondre CRF SVT et CQ NVENC."
    }
    if ($script:UseNvencCq) {
        foreach ($paramName in @('MinVmaf','MinCrf','MaxCrf','Samples','SampleEvery','MinSamples','SampleDuration','NvencMinCq','NvencMaxCq','NvencCqIncrement')) {
            if ($PSBoundParameters.ContainsKey($paramName)) {
                Write-Warning "VideoEncoder=av1_nvenc avec NvencQualityMode=FixedCq : $paramName sera ignore. La qualite utilisee sera exactement NvencCq=$NvencCq."
            }
        }
    } elseif ($script:UseNvencVmafSearch) {
        if (-not $PSBoundParameters.ContainsKey('MinVmaf') -and [double]$MinVmaf -le 0.0) {
            $MinVmaf = 93.0
        }
        if ($PSBoundParameters.ContainsKey('NvencCq')) {
            Write-Warning "VideoEncoder=av1_nvenc avec NvencQualityMode=VmafSearch : NvencCq=$NvencCq sera ignore. La recherche utilisera NvencMinCq/NvencMaxCq."
        }
        foreach ($paramName in @('MinCrf','MaxCrf')) {
            if ($PSBoundParameters.ContainsKey($paramName)) {
                Write-Warning "VideoEncoder=av1_nvenc avec NvencQualityMode=VmafSearch : $paramName est ignore. Utiliser NvencMinCq/NvencMaxCq pour la plage CQ NVENC."
            }
        }
    }
} elseif (-not $script:IsAv1Nvenc) {
    foreach ($paramName in @('NvencCq','NvencQualityMode','NvencMinCq','NvencMaxCq','NvencCqIncrement','NvencTune','NvencMultipass','NvencRcLookahead','NvencSpatialAq','NvencAqStrength','NvencSurfaces','NvencTemporalAq','NvencBframes','NvencBRefMode','NvencRcMode')) {
        if ($PSBoundParameters.ContainsKey($paramName)) {
            Write-Warning "$paramName est ignore car VideoEncoder=$VideoEncoder n'est pas av1_nvenc."
        }
    }
}

if ($script:UseFixedCrf) {
    $qualityParamText = if ($script:UseNvencCq) { "NvencCq=$NvencCq" } else { "FixedCrf=$FixedCrf" }
    $qualityModeText = if ($script:UseNvencCq) { 'Mode CQ NVENC' } else { 'Mode CRF fixe' }
    if ($PSBoundParameters.ContainsKey('MinVmaf')) {
        Write-Warning "$qualityParamText fourni : MinVmaf=$MinVmaf sera ignore, aucun test VMAF ne sera lance."
    }
    if ($PSBoundParameters.ContainsKey('MinCrf') -or $PSBoundParameters.ContainsKey('MaxCrf')) {
        Write-Warning "$qualityModeText : MinCrf/MaxCrf sont ignores. La qualite utilisee sera exactement $qualityParamText."
    }
    if ($Samples -gt 0 -or $script:SampleEveryExplicit -or $PSBoundParameters.ContainsKey('MinSamples') -or $PSBoundParameters.ContainsKey('SampleDuration')) {
        Write-Warning "$qualityModeText : Samples/SampleEvery/MinSamples/SampleDuration sont ignores, car il n'y a pas de recherche VMAF."
    }
} else {
    if ($MinVmaf -lt 60 -or $MinVmaf -gt 99) { throw "MinVmaf hors plage [60-99] : $MinVmaf" }
    if ($script:UseNvencVmafSearch) {
        if ($NvencMinCq -lt 1 -or $NvencMinCq -gt 63) { throw "NvencMinCq hors plage [1-63] : $NvencMinCq" }
        if ($NvencMaxCq -lt 1 -or $NvencMaxCq -gt 63) { throw "NvencMaxCq hors plage [1-63] : $NvencMaxCq" }
        if ($NvencMinCq -gt $NvencMaxCq) { throw "NvencMinCq ($NvencMinCq) doit etre <= NvencMaxCq ($NvencMaxCq)" }
        if ($NvencCqIncrement -lt 1 -or $NvencCqIncrement -gt 63) { throw "NvencCqIncrement hors plage [1-63] : $NvencCqIncrement" }
    } else {
        if ($MinCrf -lt 1  -or $MinCrf -gt 63)   { throw "MinCrf hors plage [1-63] : $MinCrf" }
        if ($MaxCrf -lt 1  -or $MaxCrf -gt 63)   { throw "MaxCrf hors plage [1-63] : $MaxCrf" }
        if ($MinCrf -ge $MaxCrf)                 { throw "MinCrf ($MinCrf) doit etre < MaxCrf ($MaxCrf)" }
    }
    if ($Samples -lt 0)                       { throw "Samples doit etre >= 0 (0 = utiliser SampleEvery). Recu : $Samples" }
    if ($MinSamples -lt 1)                    { throw "MinSamples doit etre >= 1. Recu : $MinSamples" }
    if ($Samples -gt 0 -and $script:SampleEveryExplicit) {
        Write-Warning "Samples=$Samples fourni : SampleEvery='$SampleEvery' sera ignore car Samples est prioritaire."
    }
    if ($Samples -eq 0 -and $script:SampleEveryExplicit) {
        if (-not (Test-AbAv1DurationText -Value $SampleEvery)) {
            throw "SampleEvery invalide : '$SampleEvery'. Format attendu : entier positif suivi de ms, s, m ou h. Exemples : 30s, 6m, 1h."
        }
        $SampleEvery = $SampleEvery.Trim()
    }
    if (-not (Test-AbAv1DurationText -Value $SampleDuration)) {
        throw "SampleDuration invalide : '$SampleDuration'. Format attendu : entier positif suivi de ms, s, m ou h. Exemples : 20s, 1m."
    }
    $SampleDuration = $SampleDuration.Trim()
}
if ($script:IsAv1Nvenc -and -not $script:UseNvencVmafSearch -and -not $PSBoundParameters.ContainsKey('Preset') -and -not $script:InteractiveStartupUsed) {
    $Preset = 'p6'
}
if ($script:IsAv1Nvenc) {
    if ($Preset -notmatch '^(?i:p[1-7]|slow|medium|fast|default)$') {
        throw "Preset doit etre p1..p7, slow, medium, fast ou default pour av1_nvenc (recu: '$Preset')"
    }
    $Preset = $Preset.ToLowerInvariant()
} else {
    $_p = 0
    if (-not [int]::TryParse($Preset,[ref]$_p) -or $_p -lt 0 -or $_p -gt 13) {
        throw "Preset doit etre un entier 0-13 pour SVT-AV1 ou encodeur compatible ab-av1 (recu: '$Preset')"
    }
}
if ($GopFrames -lt 0) { throw "GopFrames doit etre >= 0 (0 = automatique). Recu : $GopFrames" }
if ($GopMinFrames -lt 1) { throw "GopMinFrames doit etre >= 1. Recu : $GopMinFrames" }
if ($GopMaxFrames -lt $GopMinFrames) { throw "GopMaxFrames ($GopMaxFrames) doit etre >= GopMinFrames ($GopMinFrames)." }
if ($AudioBitrate -lt 8 -or $AudioBitrate -gt 512) { throw "AudioBitrate hors plage [8-512] kbps : $AudioBitrate" }
if ($LoudnormTP -ge 0) { throw "LoudnormTP doit etre negatif (recu: $LoudnormTP)" }
if ($SyncToleranceSeconds -lt 0.05 -or $SyncToleranceSeconds -gt 10.0) { throw "SyncToleranceSeconds doit etre entre 0.05 et 10.0 secondes (recu: $SyncToleranceSeconds)" }
if ($MaxAllowedSourceAvOffsetSeconds -lt 0.0 -or $MaxAllowedSourceAvOffsetSeconds -gt 60.0) { throw "MaxAllowedSourceAvOffsetSeconds doit etre entre 0 et 60 secondes (recu: $MaxAllowedSourceAvOffsetSeconds)" }
if ($LocalWorkCleanupMaxAgeHours -lt 0.0 -or $LocalWorkCleanupMaxAgeHours -gt 168.0) { throw "LocalWorkCleanupMaxAgeHours doit etre entre 0 et 168 heures (0 = purge stale desactivee). Recu : $LocalWorkCleanupMaxAgeHours" }
if ($PublishArtifactMaxAgeHours -lt 0.0 -or $PublishArtifactMaxAgeHours -gt 168.0) { throw "PublishArtifactMaxAgeHours doit etre entre 0 et 168 heures (recu: $PublishArtifactMaxAgeHours)" }
if (-not $script:UseFixedCrf -and -not $script:UseNvencVmafSearch -and $VmafRetryAttempts -gt 0 -and $VmafRetryMinCrf -ge $MaxCrf) { throw "VmafRetryMinCrf ($VmafRetryMinCrf) doit etre < MaxCrf ($MaxCrf)." }
if (-not $script:UseFixedCrf -and $script:UseNvencVmafSearch -and $VmafRetryAttempts -gt 0 -and $NvencVmafRetryMinCq -ge $NvencMaxCq) { throw "NvencVmafRetryMinCq ($NvencVmafRetryMinCq) doit etre < NvencMaxCq ($NvencMaxCq)." }
if ($SeriesMinEpisodes -lt 2) { throw "SeriesMinEpisodes doit etre >= 2. Recu : $SeriesMinEpisodes" }
if ($SeriesDurationToleranceRatio -le 0.0 -or $SeriesDurationToleranceRatio -gt 1.0) { throw "SeriesDurationToleranceRatio doit etre dans ]0,1]. Recu : $SeriesDurationToleranceRatio" }
if ($SeriesSizeToleranceRatio -le 0.0 -or $SeriesSizeToleranceRatio -gt 2.0) { throw "SeriesSizeToleranceRatio doit etre dans ]0,2]. Recu : $SeriesSizeToleranceRatio" }
if ($SeriesQualityReuse -eq 'Auto' -and $script:UseFixedCrf) {
    Write-Warning "SeriesQualityReuse=Auto ignore : la qualite est deja fixe pour ce lancement."
    $SeriesQualityReuse = 'Off'
}
if ($SeriesQualityReuse -eq 'Auto' -and -not ($script:IsLibSvtAv1 -or $script:IsAv1Nvenc)) {
    Write-Warning "SeriesQualityReuse=Auto ignore : seuls libsvtav1 et av1_nvenc sont supportes."
    $SeriesQualityReuse = 'Off'
}


# ── FONCTIONS UTILITAIRES ────────────────────────────────────
function Normalize-UserPath { param([Parameter(Mandatory)][string]$Path)
    $p = $Path.Trim()
    if ($p.Length -ge 2 -and (($p[0] -eq '"' -and $p[-1] -eq '"') -or ($p[0] -eq "'" -and $p[-1] -eq "'"))) {
        $p = $p.Substring(1,$p.Length-2)
    }
    return $p
}

function Get-FullPathSafe { param([Parameter(Mandatory)][string]$Path)
    return [System.IO.Path]::GetFullPath($Path)
}

function Test-SamePath { param([Parameter(Mandatory)][string]$A,[Parameter(Mandatory)][string]$B,[switch]$CompareParents)
    if ([string]::Equals((Get-FullPathSafe $A),(Get-FullPathSafe $B),[System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    if (-not [IO.File]::Exists($A) -or -not [IO.File]::Exists($B)) {
        if (-not $CompareParents) { return $false }
        # Deux rapports encore absents peuvent partager un parent via une jonction ou un lecteur mappe.
        while (-not ([IO.Directory]::Exists($A) -and [IO.Directory]::Exists($B))) {
            $name = [IO.Path]::GetFileName($A)
            if (-not $name -or $name -ine [IO.Path]::GetFileName($B)) { return $false }
            $A = [IO.Path]::GetDirectoryName($A)
            $B = [IO.Path]::GetDirectoryName($B)
        }
    }
    # Un lecteur mappe, une jonction ou un lien physique peuvent designer le
    # meme media sous deux noms differents. Comparer l'identite Windows.
    if ($null -eq ('Encodeuse.NativeFileIdentity' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace Encodeuse {
    public static class NativeFileIdentity {
        [StructLayout(LayoutKind.Sequential)]
        public struct Info {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Info info);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, FileShare share,
            IntPtr security, FileMode mode, uint flags, IntPtr template);
        public static string Read(string path) {
            const uint backupSemantics = 0x02000000; // autorise aussi l'ouverture des dossiers
            using (var handle = CreateFileW(path, 0, FileShare.ReadWrite | FileShare.Delete,
                    IntPtr.Zero, FileMode.Open, backupSemantics, IntPtr.Zero)) {
                if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                Info info;
                if (!GetFileInformationByHandle(handle, out info)) throw new Win32Exception(Marshal.GetLastWin32Error());
                return info.Volume.ToString("X8") + ":" + info.IndexHigh.ToString("X8") + info.IndexLow.ToString("X8");
            }
        }
    }
}
'@ -ErrorAction Stop
    }
    try { return [Encodeuse.NativeFileIdentity]::Read($A) -eq [Encodeuse.NativeFileIdentity]::Read($B) }
    catch { throw "Comparaison de l'identite des fichiers impossible ($A ; $B) : $($_.Exception.Message)" }
}

function Test-IsSubPath { param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Root)
    $fp = (Get-FullPathSafe $Path).TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar)
    $fr = (Get-FullPathSafe $Root).TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar)
    if ([string]::Equals($fp,$fr,[System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $fp.StartsWith($fr + [System.IO.Path]::DirectorySeparatorChar,[System.StringComparison]::OrdinalIgnoreCase)
}

function Test-IsAbAv1InternalPath {
    param([Parameter(Mandatory)][string]$Path)

    $fullPath = Get-FullPathSafe $Path
    $parts = $fullPath -split '[\\/]'
    foreach ($part in $parts) {
        if ($part -like '__abav1_job_*') { return $true }
        if ($part -like '__abav1_publish_*') { return $true }
        if ($part -like '__abav1_backup_*') { return $true }
        if ($part -ieq '_abav1_logs') { return $true }
    }
    return $false
}

function Get-ParentDirectorySafe { param([Parameter(Mandatory)][string]$Path)
    $parent = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($Path))
    if ([string]::IsNullOrWhiteSpace($parent)) { throw "Impossible de determiner le dossier parent de : $Path" }
    return $parent
}

function Get-EncodeUseProgramDataRoot {
    $programData = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
    if ([string]::IsNullOrWhiteSpace($programData)) { $programData = 'C:\ProgramData' }
    return (Join-Path $programData 'EncodeUse')
}

function Get-DefaultProgramDataLogRoot {
    return (Join-Path (Get-EncodeUseProgramDataRoot) 'logs')
}

function Get-DefaultProgramDataReportPath {
    return (Join-Path (Join-Path (Get-EncodeUseProgramDataRoot) 'reports') 'batch-report.csv')
}

function Get-EffectiveLocalWorkRoot {
    if (-not [string]::IsNullOrWhiteSpace($script:LocalWorkRoot)) {
        return (Get-FullPathSafe $script:LocalWorkRoot)
    }
    return 'C:\TMP'
}

function Get-LocalStageMarkerPath {
    param([Parameter(Mandatory)][string]$StageDir)
    return (Join-Path $StageDir '.encodeuse-local-stage')
}

function Get-SafeFileNamePart {
    param([Parameter(Mandatory)][string]$Name)

    $invalid = [System.IO.Path]::GetInvalidFileNameChars()
    $chars = foreach ($c in $Name.ToCharArray()) {
        if ($invalid -contains $c) { '_' } else { $c }
    }
    $safe = (-join $chars).Trim().TrimEnd('.')
    if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'item' }
    if ($safe.Length -gt 120) {
        $safe = $safe.Substring(0,120).Trim().TrimEnd('.')
        if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'item' }
    }
    return $safe
}

function Get-MatroskaAttachmentMimeType {
    param(
        [AllowEmptyString()][string]$FileName,
        [AllowEmptyString()][string]$SourceMimeType
    )

    if (-not [string]::IsNullOrWhiteSpace($SourceMimeType)) {
        return $SourceMimeType
    }

    switch ([System.IO.Path]::GetExtension($FileName).ToLowerInvariant()) {
        '.ttf' { return 'font/ttf' }
        '.otf' { return 'font/otf' }
        '.ttc' { return 'font/collection' }
        default { return 'application/octet-stream' }
    }
}

function Export-MatroskaAttachmentsForMux {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [AllowNull()][object[]]$AttachmentStreams,
        [Parameter(Mandatory)][string]$JobTempDir,
        [AllowEmptyString()][string]$LogDir
    )

    $safeAttachmentStreams = @($AttachmentStreams | Where-Object { $null -ne $_ })
    $prepared = [System.Collections.Generic.List[object]]::new()

    if ($safeAttachmentStreams.Count -eq 0) {
        Write-JobTextLog -LogDir $LogDir -FileName 'prepared-attachments.json' -Content '[]'
        return @()
    }

    $attachmentDir = Join-Path $JobTempDir 'attachments'
    New-Item -ItemType Directory -Path $attachmentDir -Force | Out-Null

    $dumpArgs = [System.Collections.Generic.List[string]]::new()
    [void]$dumpArgs.Add('-hide_banner')
    [void]$dumpArgs.Add('-y')

    foreach ($attachment in $safeAttachmentStreams) {
        $sourceIndex = [int](Get-ObjectPropertyValue $attachment 'index' -1)
        if ($sourceIndex -lt 0) {
            throw "Attachment MKV sans index exploitable dans : $SourcePath"
        }

        $tags = Get-ObjectPropertyValue $attachment 'tags' $null
        $rawFileName = [string](Get-ObjectPropertyValue $tags 'filename' '')
        $fileName = [System.IO.Path]::GetFileName($rawFileName)
        if ([string]::IsNullOrWhiteSpace($fileName)) {
            $fileName = "attachment_$sourceIndex.bin"
        }

        $safeFileName = Get-SafeFileNamePart $fileName
        $extractPath = Join-Path $attachmentDir ("stream_{0}_{1}" -f $sourceIndex,$safeFileName)
        $mimeType = Get-MatroskaAttachmentMimeType -FileName $fileName -SourceMimeType ([string](Get-ObjectPropertyValue $tags 'mimetype' ''))

        [void]$dumpArgs.Add(("-dump_attachment:{0}" -f $sourceIndex))
        [void]$dumpArgs.Add($extractPath)

        [void]$prepared.Add([pscustomobject]@{
            SourceIndex = $sourceIndex
            OriginalFileName = $fileName
            MimeType = $mimeType
            ExtractedPath = $extractPath
        })
    }

    [void]$dumpArgs.Add('-i')
    [void]$dumpArgs.Add($SourcePath)
    [void]$dumpArgs.Add('-map')
    [void]$dumpArgs.Add('0:t?')
    [void]$dumpArgs.Add('-c')
    [void]$dumpArgs.Add('copy')
    [void]$dumpArgs.Add('-f')
    [void]$dumpArgs.Add('null')
    [void]$dumpArgs.Add('NUL')

    $dumpArgArray = $dumpArgs.ToArray()
    Write-CommandLog -LogDir $LogDir -FileName 'command-ffmpeg-dump-attachments.txt' -Command 'ffmpeg' -ArgumentList $dumpArgArray
    $dumpOutput = & ffmpeg @dumpArgArray 2>&1 | ForEach-Object { $_.ToString() }
    Write-JobTextLog -LogDir $LogDir -FileName 'ffmpeg-dump-attachments.txt' -Content ($dumpOutput -join [Environment]::NewLine)

    if ($LASTEXITCODE -ne 0) {
        throw "Extraction groupee des attachments MKV echouee (code $LASTEXITCODE)."
    }

    $manifest = @($prepared)
    foreach ($entry in $manifest) {
        $extractPath = [string]$entry.ExtractedPath
        $sourceIndex = [int]$entry.SourceIndex
        if (-not (Test-Path -LiteralPath $extractPath -PathType Leaf)) {
            throw "Extraction attachment MKV stream #$sourceIndex echouee : fichier extrait introuvable : $extractPath"
        }
        if ((Get-Item -LiteralPath $extractPath).Length -le 0) {
            throw "Extraction attachment MKV stream #$sourceIndex echouee : fichier extrait vide : $extractPath"
        }
    }

    Write-JobJsonLog -LogDir $LogDir -FileName 'prepared-attachments.json' -Object $manifest
    return $manifest
}

function Get-DefaultLogDirectory {
    param(
        [Parameter(Mandatory)][string]$TargetPath,
        [AllowEmptyString()][string]$RunId = $script:LogRunId
    )

    $base = if (-not [string]::IsNullOrWhiteSpace($script:LogRoot)) {
        Get-FullPathSafe $script:LogRoot
    } elseif (Test-IsNetworkPath $TargetPath) {
        Get-DefaultProgramDataLogRoot
    } else {
        Join-Path (Get-ParentDirectorySafe $TargetPath) '_abav1_logs'
    }

    $stem = [System.IO.Path]::GetFileNameWithoutExtension($TargetPath)
    $safeStem = Get-SafeFileNamePart $stem
    $targetIdentity = (Get-FullPathSafe $TargetPath).ToUpperInvariant()
    $targetHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($targetIdentity))).Substring(0,16)
    $targetLogRoot = Join-Path $base ("${safeStem}_$targetHash")
    if ([string]::IsNullOrWhiteSpace($RunId)) { return $targetLogRoot }
    return (Join-Path $targetLogRoot (Get-SafeFileNamePart $RunId))
}

function Write-JobTextLog {
    param(
        [AllowEmptyString()][string]$LogDir,
        [Parameter(Mandatory)][string]$FileName,
        [AllowNull()][object]$Content
    )
    if ([string]::IsNullOrWhiteSpace($LogDir)) { return }
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    $path = Join-Path $LogDir $FileName
    ([string]$Content) | Set-Content -LiteralPath $path -Encoding UTF8 -Force
}

function Write-JobJsonLog {
    param(
        [AllowEmptyString()][string]$LogDir,
        [Parameter(Mandatory)][string]$FileName,
        [AllowNull()][object]$Object,
        [int]$Depth = 100
    )
    if ([string]::IsNullOrWhiteSpace($LogDir)) { return }
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    $path = Join-Path $LogDir $FileName
    $Object | ConvertTo-Json -Depth $Depth | Set-Content -LiteralPath $path -Encoding UTF8 -Force
}

function Write-CommandLog {
    param(
        [AllowEmptyString()][string]$LogDir,
        [Parameter(Mandatory)][string]$FileName,
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string[]]$ArgumentList
    )
    if ([string]::IsNullOrWhiteSpace($LogDir)) { return }
    Write-JobTextLog -LogDir $LogDir -FileName $FileName -Content (Format-CommandLineForDisplay $Command $ArgumentList)
}

function Test-ProgressDashboardSupported {
    if ($ProgressDisplay -ne 'Dashboard') { return $false }
    if ([Console]::IsOutputRedirected) { return $false }
    try {
        $null = [Console]::CursorTop
        $null = [Console]::WindowWidth
        return $true
    } catch {
        return $false
    }
}

function Format-ProgressText {
    param(
        [AllowNull()]$Value,
        [int]$MaxLength = 40
    )

    $text = if ($null -eq $Value) { '' } else { [string]$Value }
    $text = $text -replace '\s+', ' '
    if ($text.Length -le $MaxLength) { return $text }
    if ($MaxLength -le 1) { return $text.Substring(0, $MaxLength) }
    return ($text.Substring(0, $MaxLength - 1) + '…')
}

function Format-ProgressDuration {
    param([AllowNull()][object]$Value)

    if ($null -eq $Value) { return '--:--' }
    $duration = if ($Value -is [timespan]) {
        [timespan]$Value
    } else {
        try { [timespan]::FromSeconds([double]$Value) } catch { [timespan]::Zero }
    }
    if ($duration.TotalSeconds -lt 0.0) { return '--:--' }
    if ($duration.TotalHours -ge 1.0) {
        return ('{0}:{1:00}:{2:00}' -f [math]::Floor($duration.TotalHours),$duration.Minutes,$duration.Seconds)
    }
    return $duration.ToString('mm\:ss')
}

function Get-ProgressStateElapsedText {
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)][string]$Key
    )

    try {
        $raw = [string]$State[$Key]
        if ([string]::IsNullOrWhiteSpace($raw)) { return '--:--' }
        $started = [datetime]::Parse($raw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        return (Format-ProgressDuration ((Get-Date) - $started))
    } catch {
        return '--:--'
    }
}

function Format-ProgressMetric {
    param(
        [AllowNull()]$Value,
        [string]$Fallback = '--'
    )

    $text = if ($null -eq $Value) { '' } else { [string]$Value }
    if ([string]::IsNullOrWhiteSpace($text)) { return $Fallback }
    return $text
}

function Write-ProgressStateFile {
    param(
        [AllowEmptyString()][string]$Path,
        [Parameter(Mandatory)][hashtable]$State
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    try {
        $dir = Get-ParentDirectorySafe $Path
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $tmp = "$Path.tmp"
        $State.UpdatedAt = (Get-Date).ToString('o')
        $State | ConvertTo-Json -Depth 8 -Compress | Set-Content -LiteralPath $tmp -Encoding UTF8 -Force
        Move-Item -LiteralPath $tmp -Destination $Path -Force
    } catch {
        Write-Verbose ("Ecriture progression ignoree : {0}" -f $_.Exception.Message)
    }
}

function Update-ProgressState {
    [CmdletBinding()]
    param(
        [string]$Phase = '',
        [int]$Percent = -1,
        [string]$Fps = '',
        [string]$Eta = '',
        [string]$Quality = '',
        [string]$Vmaf = '',
        [string]$Sample = '',
        [string]$Status = 'Running',
        [string]$Message = ''
    )

    if ($ProgressDisplay -eq 'Off') {
        return
    }

    $now = Get-Date

    if (
        -not (
            Get-Variable `
                -Scope Script `
                -Name 'CurrentProgressState' `
                -ErrorAction SilentlyContinue
        )
    ) {
        $script:CurrentProgressState = @{
            JobTag         = $script:_ParallelTag
            SourceName     = ''
            Phase          = ''
            Percent        = -1
            PhasePercent   = -1
            Fps            = ''
            Eta            = ''
            PhaseEta       = ''
            Quality        = ''
            Vmaf           = ''
            Sample         = ''
            Status         = 'Running'
            Message        = ''
            StartedAt      = $now.ToString('o')
            PhaseStartedAt = $now.ToString('o')
            UpdatedAt      = ''
        }
    }

    $oldPhase = [string]$script:CurrentProgressState['Phase']

    $phaseChanged = (
        -not [string]::IsNullOrWhiteSpace($Phase) -and
        -not [string]::Equals(
            $Phase,
            $oldPhase,
            [System.StringComparison]::OrdinalIgnoreCase
        )
    )

    if ($phaseChanged) {
        $script:CurrentProgressState['Phase'] = $Phase

        # Métriques de progression de l'ancienne phase
        $script:CurrentProgressState['Percent'] = -1
        $script:CurrentProgressState['PhasePercent'] = -1
        $script:CurrentProgressState['Fps'] = ''
        $script:CurrentProgressState['Eta'] = ''
        $script:CurrentProgressState['PhaseEta'] = ''

        # Métadonnées contextuelles de l'ancienne phase
        $script:CurrentProgressState['Quality'] = ''
        $script:CurrentProgressState['Vmaf'] = ''
        $script:CurrentProgressState['Sample'] = ''
        $script:CurrentProgressState['Message'] = ''

        $script:CurrentProgressState['PhaseStartedAt'] = $now.ToString('o')
    }
    elseif (-not [string]::IsNullOrWhiteSpace($Phase)) {
        $script:CurrentProgressState['Phase'] = $Phase
    }

    if ($Percent -ge 0) {
        $safePercent = [Math]::Min(100, [Math]::Max(0, $Percent))
        $script:CurrentProgressState['Percent'] = $safePercent
        $script:CurrentProgressState['PhasePercent'] = $safePercent
    }

    if (-not [string]::IsNullOrWhiteSpace($Fps)) {
        $script:CurrentProgressState['Fps'] = $Fps
    }

    if (-not [string]::IsNullOrWhiteSpace($Eta)) {
        $script:CurrentProgressState['Eta'] = $Eta
        $script:CurrentProgressState['PhaseEta'] = $Eta
    }

    foreach ($entry in @{
        Quality = $Quality
        Vmaf    = $Vmaf
        Sample  = $Sample
        Status  = $Status
        Message = $Message
    }.GetEnumerator()) {
        if (
            -not [string]::IsNullOrWhiteSpace(
                [string]$entry.Value
            )
        ) {
            $script:CurrentProgressState[$entry.Key] = [string]$entry.Value
        }
    }

    Write-ProgressStateFile `
        -Path $script:_ProgressStateFilePath `
        -State $script:CurrentProgressState

    Render-LocalProgressState `
        -State $script:CurrentProgressState
}

function Set-ProgressSourceName {
    param([Parameter(Mandatory)][string]$SourcePath)

    if ($ProgressDisplay -eq 'Off') { return }
    if (-not (Get-Variable -Scope Script -Name 'CurrentProgressState' -ErrorAction SilentlyContinue)) {
        Update-ProgressState -Status 'Running'
    }
    $now = Get-Date
    $script:CurrentProgressState['SourceName'] = [System.IO.Path]::GetFileName($SourcePath)
    $script:CurrentProgressState['Phase'] = ''
    $script:CurrentProgressState['Percent'] = -1
    $script:CurrentProgressState['PhasePercent'] = -1
    $script:CurrentProgressState['Fps'] = ''
    $script:CurrentProgressState['Eta'] = ''
    $script:CurrentProgressState['PhaseEta'] = ''
    $script:CurrentProgressState['Quality'] = ''
    $script:CurrentProgressState['Vmaf'] = ''
    $script:CurrentProgressState['Sample'] = ''
    $script:CurrentProgressState['Status'] = 'Running'
    $script:CurrentProgressState['Message'] = ''
    $script:CurrentProgressState['StartedAt'] = $now.ToString('o')
    $script:CurrentProgressState['PhaseStartedAt'] = $now.ToString('o')
    Write-ProgressStateFile -Path $script:_ProgressStateFilePath -State $script:CurrentProgressState
    Render-LocalProgressState -State $script:CurrentProgressState
}

function Read-ProgressStateFile {
    param([AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function New-ProgressDashboard {
    param(
        [Parameter(Mandatory)][int]$TotalJobs,
        [Parameter(Mandatory)][int]$MaxSlots
    )

    $enabled = Test-ProgressDashboardSupported
    $lineCount = [Math]::Max(4, $MaxSlots + 2)
    $dashboard = [pscustomobject]@{
        Enabled = $enabled
        StartTop = -1
        LineCount = $lineCount
        TotalJobs = $TotalJobs
        LastRender = [datetime]::MinValue
        ReanchorAttempted = $false
    }

    if ($enabled) {
        [void](Set-ProgressDashboardAnchor -Dashboard $dashboard -Reserve)
    }
    return $dashboard
}

function Get-DashboardConsoleWidth {
    try {
        $windowWidth = [Console]::WindowWidth
        $bufferWidth = [Console]::BufferWidth
        return [Math]::Max(40, [Math]::Min($windowWidth, $bufferWidth) - 1)
    } catch {
        return 120
    }
}

function Set-ProgressDashboardAnchor {
    param(
        [Parameter(Mandatory)]$Dashboard,
        [switch]$Reserve
    )

    try {
        if ([Console]::IsOutputRedirected) {
            $Dashboard.Enabled = $false
            return $false
        }

        $lineCount = [Math]::Max(1, [int](Get-ObjectPropertyValue $Dashboard 'LineCount' 1))
        if ($Reserve) {
            for ($i = 0; $i -lt $lineCount; $i++) { [Console]::WriteLine('') }
        }

        $bufferHeight = [Math]::Max($lineCount + 1, [Console]::BufferHeight)
        $maxTop = [Math]::Max(0, $bufferHeight - $lineCount - 1)
        $candidateTop = if ($Reserve) {
            [int][Console]::CursorTop - $lineCount
        } else {
            [int](Get-ObjectPropertyValue $Dashboard 'StartTop' -1)
        }

        if ($candidateTop -lt 0) { $candidateTop = [int][Console]::CursorTop }
        if ($candidateTop -lt 0) { $candidateTop = 0 }
        if ($candidateTop -gt $maxTop) { $candidateTop = $maxTop }
        $Dashboard.StartTop = [int]$candidateTop
        return $true
    } catch {
        try { $Dashboard.Enabled = $false } catch {}
        return $false
    }
}

function Move-ConsoleAfterDashboard {
    param([Parameter(Mandatory)]$Dashboard)

    if (-not [bool](Get-ObjectPropertyValue $Dashboard 'Enabled' $true)) { return }
    try {
        $lineCount = [Math]::Max(1, [int](Get-ObjectPropertyValue $Dashboard 'LineCount' 1))
        $targetTop = [Math]::Min(([Console]::BufferHeight - 1), ([int]$Dashboard.StartTop + $lineCount))
        if ($targetTop -ge 0) {
            [Console]::SetCursorPosition(0, $targetTop)
        }
    } catch {}
}

function Try-WriteDashboardLine {
    param(
        [Parameter(Mandatory)]$Dashboard,
        [Parameter(Mandatory)][int]$LineOffset,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [ConsoleColor]$Color = [ConsoleColor]::Cyan
    )

    try {
        if ([Console]::IsOutputRedirected) { return $false }
        if (-not [bool](Get-ObjectPropertyValue $Dashboard 'Enabled' $true)) { return $false }

        $lineCount = [Math]::Max(1, [int](Get-ObjectPropertyValue $Dashboard 'LineCount' 1))
        if ($LineOffset -lt 0 -or $LineOffset -ge $lineCount) { return $false }

        $targetTop = [int](Get-ObjectPropertyValue $Dashboard 'StartTop' -1) + $LineOffset
        if ($targetTop -lt 0 -or $targetTop -ge [Console]::BufferHeight) { return $false }

        $width = Get-DashboardConsoleWidth
        $lineText = Format-ProgressText -Value $Text -MaxLength $width
        if ($lineText.Length -lt $width) {
            $lineText = $lineText.PadRight($width)
        } elseif ($lineText.Length -gt $width) {
            $lineText = $lineText.Substring(0, $width)
        }

        $oldColor = [Console]::ForegroundColor
        try {
            [Console]::SetCursorPosition(0, $targetTop)
            [Console]::ForegroundColor = $Color
            [Console]::Write($lineText)
        } finally {
            [Console]::ForegroundColor = $oldColor
        }
        return $true
    } catch {
        return $false
    }
}

function Write-DashboardLine {
    param(
        [Parameter(Mandatory)][int]$LineOffset,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [ConsoleColor]$Color = [ConsoleColor]::Cyan
    )

    if (-not (Get-Variable -Scope Script -Name 'ProgressDashboard' -ErrorAction SilentlyContinue)) { return }
    $dashboard = $script:ProgressDashboard
    if (Try-WriteDashboardLine -Dashboard $dashboard -LineOffset $LineOffset -Text $Text -Color $Color) { return }

    if (-not [bool](Get-ObjectPropertyValue $dashboard 'ReanchorAttempted' $false)) {
        Set-ObjectNoteProperty -InputObject $dashboard -Name 'ReanchorAttempted' -Value $true
        if ((Set-ProgressDashboardAnchor -Dashboard $dashboard -Reserve) -and
            (Try-WriteDashboardLine -Dashboard $dashboard -LineOffset $LineOffset -Text $Text -Color $Color)) {
            return
        }
    }

    try { $dashboard.Enabled = $false } catch {}
}

function Format-ProgressRate {
    [CmdletBinding()]
    param(
        [AllowNull()]
        $Value,

        [string]$Phase = ''
    )

    $raw = if ($null -eq $Value) {
        ''
    }
    else {
        ([string]$Value).Trim()
    }

    if ([string]::IsNullOrWhiteSpace($raw)) {
        return '--'
    }

    if (
        $raw.StartsWith(
            'speed ',
            [System.StringComparison]::OrdinalIgnoreCase
        )
    ) {
        return $raw
    }

    if (
        $Phase -eq 'audio opus/loudnorm' -or
        $raw.EndsWith(
            'x',
            [System.StringComparison]::OrdinalIgnoreCase
        )
    ) {
        return "speed $raw"
    }

    if (
        $raw.EndsWith(
            'fps',
            [System.StringComparison]::OrdinalIgnoreCase
        )
    ) {
        return $raw
    }

    $estimated = $raw.StartsWith(
        '~',
        [System.StringComparison]::Ordinal
    )

    $numericText = if ($estimated) {
        $raw.Substring(1)
    }
    else {
        $raw
    }

    $numericValue = ConvertTo-NullableDoubleInvariant `
        $numericText

    if (
        $null -ne $numericValue -and
        [double]::IsFinite([double]$numericValue) -and
        $numericValue -gt 0.0
    ) {
        $formatted = ([double]$numericValue).ToString(
            '0.##',
            [System.Globalization.CultureInfo]::InvariantCulture
        )

        if ($estimated) {
            return "~$formatted fps"
        }

        return "$formatted fps"
    }

    return $raw
}

function Get-ProgressStateCalculation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $State,

        [double]$JobElapsedSeconds = 0.0
    )

    $phase = [string](Get-ObjectPropertyValue $State 'Phase' '')

    $legacyPercent = Get-ObjectPropertyValue $State 'Percent' $null
    $phasePercentRaw = Get-ObjectPropertyValue $State 'PhasePercent' $legacyPercent
    $phasePercent = ConvertTo-NullableDoubleInvariant $phasePercentRaw

    $legacyEta = [string](Get-ObjectPropertyValue $State 'Eta' '')
    $phaseEta = [string](Get-ObjectPropertyValue $State 'PhaseEta' $legacyEta)

    $fps = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $State 'Fps' $null)
    $status = [string](Get-ObjectPropertyValue $State 'Status' '')

    $completed = (
        $status -eq 'Completed' -or
        $phase -eq 'termine'
    )

    if ($completed) {
        return [pscustomobject]@{
            PhasePercent   = 100.0
            PhaseEta       = '00:00'
            Fps            = $fps
            OverallPercent = 100.0
            JobEta         = '00:00'
            JobEtaSeconds  = 0.0
            EtaConfidence  = 'Completed'
        }
    }

    $validPhasePercent = if (
        $null -ne $phasePercent -and
        [double]::IsFinite([double]$phasePercent) -and
        $phasePercent -ge 0.0
    ) {
        [Math]::Min(100.0, [Math]::Max(0.0, [double]$phasePercent))
    }
    else {
        $null
    }

    return [pscustomobject]@{
        PhasePercent   = $validPhasePercent
        PhaseEta       = $phaseEta
        Fps            = $fps
        OverallPercent = $null
        JobEta         = ''
        JobEtaSeconds  = $null
        EtaConfidence  = 'Unavailable'
    }
}


function Render-ProgressDashboard {
    param(
        [Parameter(Mandatory)]$Dashboard,
        [Parameter(Mandatory)][hashtable]$ActiveSlots,
        [Parameter(Mandatory)][int]$CompletedCount,
        [Parameter(Mandatory)][int]$FailureCount,
        [Parameter(Mandatory)][datetime]$StartTime,
        [switch]$Force
    )

    if (-not [bool]$Dashboard.Enabled) { return }
    $now = Get-Date
    if (-not $Force -and (($now - $Dashboard.LastRender).TotalMilliseconds -lt $ProgressRefreshMs)) { return }
    $Dashboard.LastRender = $now
    $script:ProgressDashboard = $Dashboard

    $elapsed = $now - $StartTime
    $activeCount = $ActiveSlots.Count
    $totalJobs = [Math]::Max(0, [int]$Dashboard.TotalJobs)
    $safeCompletedCount = [Math]::Min($totalJobs, [Math]::Max(0, $CompletedCount))
    $remainingCount = [Math]::Max(0, $totalJobs - $safeCompletedCount)

    Write-DashboardLine -LineOffset 0 -Text ('Fichiers {0}/{1} | restants {2} | actifs {3} | erreurs {4} | ETA -- | {5:hh\:mm\:ss}' -f $safeCompletedCount,$totalJobs,$remainingCount,$activeCount,$FailureCount,$elapsed) -Color Cyan

    $line = 1
    foreach ($slot in @($ActiveSlots.Keys | Sort-Object)) {
        $info = $ActiveSlots[$slot]
        $state = Read-ProgressStateFile -Path ([string]$info.ProgressFile)
        $job = $info.Job
        $sourceName = if ($null -ne $state -and -not [string]::IsNullOrWhiteSpace([string](Get-ObjectPropertyValue $state 'SourceName' ''))) {
            [string](Get-ObjectPropertyValue $state 'SourceName' '')
        } else {
            Split-Path ([string]$job.Source) -Leaf
        }
        $phase = if ($null -ne $state) { [string](Get-ObjectPropertyValue $state 'Phase' 'demarrage') } else { 'demarrage' }

        $slotStartTime = Get-ObjectPropertyValue $info 'StartTime' $null
        $jobElapsed = if ($null -ne $slotStartTime) {
            Format-ProgressDuration ($now - [datetime]$slotStartTime)
        }
        elseif ($null -ne $state) {
            $stateHash = @{}
            foreach ($prop in $state.PSObject.Properties) { $stateHash[$prop.Name] = $prop.Value }
            Get-ProgressStateElapsedText -State $stateHash -Key 'StartedAt'
        }
        else {
            '--:--'
        }

        $quality = if ($null -ne $state) { [string](Get-ObjectPropertyValue $state 'Quality' '') } else { '' }
        $vmaf = if ($null -ne $state) { [string](Get-ObjectPropertyValue $state 'Vmaf' '') } else { '' }
        $sample = if ($null -ne $state) { [string](Get-ObjectPropertyValue $state 'Sample' '') } else { '' }
        $stateDict = @{}
        if ($null -ne $state) {
            foreach ($prop in $state.PSObject.Properties) { $stateDict[$prop.Name] = $prop.Value }
        }
        $calc = Get-ProgressStateCalculation -State $stateDict

        $phPercentText = if ($null -ne $calc.PhasePercent -and $calc.PhasePercent -ge 0) {
            'ph. {0}%' -f [math]::Round([double]$calc.PhasePercent)
        } else {
            'ph. --'
        }

        $fpsRaw = Get-ObjectPropertyValue $state 'Fps' $null
        $fpsText = Format-ProgressRate -Value $fpsRaw -Phase $phase

        $phEtaRaw = [string](Get-ObjectPropertyValue $state 'PhaseEta' (Get-ObjectPropertyValue $state 'Eta' ''))
        $phEtaText = if (-not [string]::IsNullOrWhiteSpace($phEtaRaw)) {
            'ETA ph. {0}' -f $phEtaRaw
        } else {
            'ETA ph. --'
        }

        $consoleWidth = Get-DashboardConsoleWidth
        $sourceMaxLength = if ($consoleWidth -lt 110) { 18 } elseif ($consoleWidth -lt 140) { 24 } else { 32 }
        $phaseMaxLength = if ($consoleWidth -lt 110) { 18 } else { 24 }

        $srcFormatted = Format-ProgressText -Value $sourceName -MaxLength $sourceMaxLength
        $phaseFormatted = Format-ProgressText -Value $phase -MaxLength $phaseMaxLength

        $tail = @(@($quality,$sample,$vmaf) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $tailText = if ($tail.Count -gt 0) { ' | ' + ($tail -join ' | ') } else { '' }

        $baseLine = ('{0}: {1} | {2} | {3} | {4} | {5} | t {6}' -f $info.JobTag,$srcFormatted,$phaseFormatted,$phPercentText,$fpsText,$phEtaText,$jobElapsed)
        $lineText = $baseLine + $tailText

        Write-DashboardLine -LineOffset $line -Text $lineText -Color Green
        $line++
    }

    while ($line -lt $Dashboard.LineCount) {
        Write-DashboardLine -LineOffset $line -Text ''
        $line++
    }
    Move-ConsoleAfterDashboard -Dashboard $Dashboard
}

function Complete-ProgressDashboard {
    param([Parameter(Mandatory)]$Dashboard)

    if (-not [bool]$Dashboard.Enabled) { return }
    Move-ConsoleAfterDashboard -Dashboard $Dashboard
}

function Render-LocalProgressState {
    param([Parameter(Mandatory)][hashtable]$State)

    if ($script:_IsParallelChild -or -not (Test-ProgressDashboardSupported)) { return }
    if (-not (Get-Variable -Scope Script -Name 'LocalProgressDashboard' -ErrorAction SilentlyContinue)) {
        $script:LocalProgressDashboard = [pscustomobject]@{
            Enabled = $true
            StartTop = -1
            LineCount = 5
            LastRender = [datetime]::MinValue
            ReanchorAttempted = $false
        }
        [void](Set-ProgressDashboardAnchor -Dashboard $script:LocalProgressDashboard -Reserve)
    }

    $now = Get-Date
    if (($now - $script:LocalProgressDashboard.LastRender).TotalMilliseconds -lt $ProgressRefreshMs) { return }
    $script:LocalProgressDashboard.LastRender = $now

    $oldDashboard = if (Get-Variable -Scope Script -Name 'ProgressDashboard' -ErrorAction SilentlyContinue) { $script:ProgressDashboard } else { $null }
    $script:ProgressDashboard = $script:LocalProgressDashboard
    $sourceName = Format-ProgressText -Value $State['SourceName'] -MaxLength 56
    $elapsedText = Get-ProgressStateElapsedText -State $State -Key 'StartedAt'
    $phaseElapsedText = Get-ProgressStateElapsedText -State $State -Key 'PhaseStartedAt'
    $statusText = Format-ProgressMetric $State['Status']
    $tail = @(@([string]$State['Quality'],[string]$State['Sample'],[string]$State['Vmaf']) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $tailText = if ($tail.Count -gt 0) { ' | ' + ($tail -join ' | ') } else { '' }
    $calc = Get-ProgressStateCalculation -State $State
    $phPercentText = if ($null -ne $calc.PhasePercent -and $calc.PhasePercent -ge 0) { 'ph. {0}%' -f [math]::Round([double]$calc.PhasePercent) } else { 'ph. --' }
    $fpsRaw = Get-ObjectPropertyValue $State 'Fps' $null
    $rateText = Format-ProgressRate -Value $fpsRaw -Phase ([string]$State['Phase'])
    $phEtaText = if (-not [string]::IsNullOrWhiteSpace($calc.PhaseEta)) { 'ETA ph. {0}' -f $calc.PhaseEta } else { 'ETA ph. --' }
    $globText = if ($calc.EtaConfidence -eq 'Completed') { 'glob. 100% | ETA job 00:00' } else { 'glob. -- | ETA job --' }

    Write-DashboardLine -LineOffset 0 -Text ('Progression : {0}' -f $sourceName) -Color Cyan
    Write-DashboardLine -LineOffset 1 -Text ('Phase : {0} | statut {1} | phase {2} | total {3}' -f $State['Phase'],$statusText,$phaseElapsedText,$elapsedText) -Color Green
    Write-DashboardLine -LineOffset 2 -Text ('Avancement : {0} | {1} | {2} | {3}{4}' -f $phPercentText,$rateText,$phEtaText,$globText,$tailText) -Color Green
    Write-DashboardLine -LineOffset 3 -Text ('Detail : {0}' -f [string]$State['Message']) -Color DarkCyan
    Write-DashboardLine -LineOffset 4 -Text ('Maj : {0:HH:mm:ss} | redraw min {1} ms' -f (Get-Date),$ProgressRefreshMs) -Color DarkGray
    if ($null -ne $oldDashboard) { $script:ProgressDashboard = $oldDashboard }
}

function Complete-LocalProgressDashboard {
    if (-not (Get-Variable -Scope Script -Name 'LocalProgressDashboard' -ErrorAction SilentlyContinue)) { return }
    Move-ConsoleAfterDashboard -Dashboard $script:LocalProgressDashboard
}

function Get-QualifiedPathDriveName {
    param([AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }

    try {
        $trimmed = $Path.Trim()
        if ($trimmed -match '^[A-Za-z]:') {
            return $trimmed.Substring(0,1).ToUpperInvariant()
        }

        $root = [System.IO.Path]::GetPathRoot($trimmed)
        if ($root -match '^[A-Za-z]:') {
            return $root.Substring(0,1).ToUpperInvariant()
        }
    } catch {
        return ''
    }

    return ''
}

function Assert-QualifiedDriveVisible {
    param(
        [AllowEmptyString()][string]$Path,
        [Parameter(Mandatory)][string]$Role
    )

    $driveName = Get-QualifiedPathDriveName -Path $Path
    if ([string]::IsNullOrWhiteSpace($driveName)) { return }

    $drive = Get-PSDrive -Name $driveName -ErrorAction SilentlyContinue
    if ($null -eq $drive -or $drive.Provider.Name -ne 'FileSystem') {
        throw "Le lecteur reseau $driveName`: n'est pas accessible dans cette session pour le chemin $Role : $Path. Utiliser le chemin UNC correspondant ou remapper le lecteur dans ce contexte d'execution."
    }
}

function Get-MappedDriveDisplayRoot {
    param([AllowEmptyString()][string]$Path)

    $driveName = Get-QualifiedPathDriveName -Path $Path
    if ([string]::IsNullOrWhiteSpace($driveName)) { return '' }

    $drive = Get-PSDrive -Name $driveName -ErrorAction SilentlyContinue
    if ($null -eq $drive -or $drive.Provider.Name -ne 'FileSystem') { return '' }

    if ($null -ne $drive.DisplayRoot -and $drive.DisplayRoot -match '^[\\/]{2}') {
        return [string]$drive.DisplayRoot
    }

    return ''
}

function Test-IsNetworkPath {
    param([AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }

    try {
        if ($Path -match '^[\\/]{2}') { return $true }

        $full = Get-FullPathSafe $Path
        $root = [System.IO.Path]::GetPathRoot($full)
        if ([string]::IsNullOrWhiteSpace($root)) { return $false }

        # UNC : \\serveur\partage\...
        if ($root -match '^[\\/]{2}') { return $true }

        # Lecteur mappe Windows : Z:\...
        try {
            $driveInfo = [System.IO.DriveInfo]::new($root)
            if ($driveInfo.DriveType -eq [System.IO.DriveType]::Network) { return $true }
        } catch {
            Write-Verbose ("Detection lecteur reseau via DriveInfo indisponible pour '{0}' : {1}" -f $root,$_.Exception.Message)
        }

        $driveName = $root.TrimEnd('\','/').TrimEnd(':')
        if (-not [string]::IsNullOrWhiteSpace($driveName)) {
            $psDrive = Get-PSDrive -Name $driveName -ErrorAction SilentlyContinue
            if ($null -ne $psDrive -and $psDrive.Provider.Name -eq 'FileSystem') {
                if ($null -ne $psDrive.DisplayRoot -and $psDrive.DisplayRoot -match '^[\\/]{2}') { return $true }
                if ($psDrive.Root -match '^[\\/]{2}') { return $true }
            }
        }
    } catch {
        return $false
    }

    return $false
}

function Invoke-RobocopyFile {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DestinationPath,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowEmptyString()][string]$Label = 'file-copy'
    )

    Assert-NativeCommand 'robocopy'

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        throw "Robocopy source introuvable : $SourcePath"
    }

    $sourceItem = Get-Item -LiteralPath $SourcePath -ErrorAction Stop
    $sourceDir = $sourceItem.DirectoryName
    if ([string]::IsNullOrWhiteSpace($sourceDir)) {
        throw "Robocopy impossible : dossier source indetermine pour $SourcePath"
    }

    $destinationFull = Get-FullPathSafe $DestinationPath
    $destinationDir = Get-ParentDirectorySafe $destinationFull
    $destinationName = [System.IO.Path]::GetFileName($destinationFull)
    if ([string]::IsNullOrWhiteSpace($destinationName)) {
        throw "Robocopy impossible : nom de fichier destination indetermine pour $DestinationPath"
    }

    New-Item -ItemType Directory -Path $destinationDir -Force | Out-Null

    $sourceName = $sourceItem.Name
    $robocopyDestinationDir = $destinationDir
    $tempCopyDir = ''
    if (-not [string]::Equals($sourceName, $destinationName, [System.StringComparison]::OrdinalIgnoreCase)) {
        $tempCopyDir = Join-Path $destinationDir ('__robocopy_file_{0}.tmp' -f ([guid]::NewGuid().ToString('N')))
        New-Item -ItemType Directory -Path $tempCopyDir -Force | Out-Null
        $robocopyDestinationDir = $tempCopyDir
    }

    $arguments = @($sourceDir, $robocopyDestinationDir, $sourceName, '/R:3', '/W:5', '/NP', '/NFL', '/NDL')
    $logPrefix = 'robocopy-{0}-{1}' -f (Get-SafeFileNamePart $Label), ([guid]::NewGuid().ToString('N').Substring(0,8))

    try {
        Write-Host "  copie robocopy bufferisee /R:3 /W:5 : $SourcePath -> $destinationFull" -ForegroundColor DarkYellow
        Write-CommandLog -LogDir $LogDir -FileName "$logPrefix.command.txt" -Command 'robocopy' -ArgumentList $arguments
        $result = Invoke-NativeCommandCaptured -FilePath 'robocopy' -ArgumentList $arguments -LogDir $LogDir -StdOutFileName "$logPrefix.stdout.txt" -StdErrFileName "$logPrefix.stderr.txt"

        if ($result.ExitCode -ge 8) {
            $tail = Get-NativeFailureTail -StdErr $result.StdErr -StdOut $result.StdOut -Label 'robocopy'
            $nativeErrors = @(("$($result.StdOut)`n$($result.StdErr)" -split '\r?\n') | Where-Object { $_ -match '\(0x[0-9A-Fa-f]{8}\)' } | Select-Object -Last 1)
            $errorDetails = if ($nativeErrors.Count -gt 0) { [Environment]::NewLine + 'Erreur native robocopy : ' + $nativeErrors[0] } else { '' }
            throw "Robocopy failed with exit code $($result.ExitCode) : $SourcePath -> $destinationFull$errorDetails$tail"
        }

        $copiedPath = Join-Path $robocopyDestinationDir $sourceName
        if (-not (Test-Path -LiteralPath $copiedPath -PathType Leaf)) {
            throw "Robocopy termine avec code $($result.ExitCode), mais le fichier copie est introuvable : $copiedPath"
        }

        if (-not [string]::Equals($copiedPath, $destinationFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            if (Test-Path -LiteralPath $destinationFull -PathType Leaf) {
                Remove-Item -LiteralPath $destinationFull -Force -ErrorAction Stop
            }
            Move-Item -LiteralPath $copiedPath -Destination $destinationFull -Force -ErrorAction Stop
        }

        if (-not (Test-Path -LiteralPath $destinationFull -PathType Leaf)) {
            throw "Robocopy termine avec code $($result.ExitCode), mais la destination finale est introuvable : $destinationFull"
        }

        $destinationItem = Get-Item -LiteralPath $destinationFull -ErrorAction Stop
        if ($sourceItem.Length -ne $destinationItem.Length) {
            throw "Robocopy taille incoherente : source=$($sourceItem.Length) octets, destination=$($destinationItem.Length) octets, fichier=$destinationName"
        }

        $summary = "Robocopy OK : code=$($result.ExitCode) ; source=$SourcePath ; destination=$destinationFull ; tailleSource=$($sourceItem.Length) ; tailleDestination=$($destinationItem.Length)"
        Write-JobTextLog -LogDir $LogDir -FileName "$logPrefix.summary.txt" -Content $summary
        Write-Host "  robocopy OK : code=$($result.ExitCode), taille=$($destinationItem.Length) octets" -ForegroundColor DarkGreen
        return $destinationFull
    } finally {
        if (-not [string]::IsNullOrWhiteSpace($tempCopyDir) -and (Test-Path -LiteralPath $tempCopyDir -PathType Container)) {
            Remove-Item -LiteralPath $tempCopyDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}


function Test-SameLocalVolume {
    param(
        [Parameter(Mandatory)][string]$PathA,
        [Parameter(Mandatory)][string]$PathB
    )

    try {
        if (Test-IsNetworkPath $PathA) { return $false }
        if (Test-IsNetworkPath $PathB) { return $false }

        $fullA = Get-FullPathSafe $PathA
        $fullB = Get-FullPathSafe $PathB
        $rootA = [System.IO.Path]::GetPathRoot($fullA)
        $rootB = [System.IO.Path]::GetPathRoot($fullB)

        if ([string]::IsNullOrWhiteSpace($rootA) -or [string]::IsNullOrWhiteSpace($rootB)) {
            return $false
        }

        return [string]::Equals($rootA, $rootB, [System.StringComparison]::OrdinalIgnoreCase)
    } catch {
        return $false
    }
}


function Get-PublishBackupTargetPath {
    param(
        [Parameter(Mandatory)][System.IO.FileInfo]$BackupFile
    )

    # Format attendu :
    # __abav1_backup_<32 hex>_<targetName>.bak
    $name = $BackupFile.Name
    $m = [regex]::Match($name, '^__abav1_backup_[0-9a-fA-F]{32}_(.+)\.bak$')
    if (-not $m.Success) { return $null }

    $targetName = $m.Groups[1].Value
    if ([string]::IsNullOrWhiteSpace($targetName)) { return $null }

    return (Join-Path $BackupFile.DirectoryName $targetName)
}

function Remove-OrphanedPublishArtifacts {
    param(
        [Parameter(Mandatory)][string]$Directory,
        [double]$MaxAgeHours = $PublishArtifactMaxAgeHours
    )

    if ($DryRun) { return }

    if ([string]::IsNullOrWhiteSpace($Directory)) { return }
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return }

    $now = Get-Date
    $removed = 0
    $keptBackups = 0

    $publishParts = @(Get-ChildItem -LiteralPath $Directory -Filter '__abav1_publish_*.part' -File -ErrorAction SilentlyContinue)
    foreach ($f in $publishParts) {
        $orphanLease = $null
        try {
            $age = $now - $f.LastWriteTime
            if ($age.TotalHours -ge $MaxAgeHours) {
                if ($f.Name -match '^__abav1_publish_([0-9a-f]{32})_') {
                    $leasePath = Join-Path $Directory ("__abav1_publish_$($Matches[1]).lock")
                    if (Test-Path -LiteralPath $leasePath -PathType Leaf) {
                        # Une copie peut conserver la date ancienne du media source.
                        # Le verrou ouvert identifie la transaction encore active.
                        try { $orphanLease = [IO.File]::Open($leasePath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
                        catch { continue }
                    }
                }
                Write-Warning ("Suppression fichier .part orphelin age={0:F1}h : {1}" -f $age.TotalHours, $f.FullName)
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $removed++
            }
        } catch {
            Write-Warning "Impossible de supprimer l'artefact .part orphelin : $($f.FullName) | $($_.Exception.Message)"
        } finally {
            if ($null -ne $orphanLease) { $orphanLease.Dispose() }
        }
    }

    $backupFiles = @(Get-ChildItem -LiteralPath $Directory -Filter '__abav1_backup_*.bak' -File -ErrorAction SilentlyContinue)
    foreach ($f in $backupFiles) {
        try {
            $age = $now - $f.LastWriteTime
            if ($age.TotalHours -lt $MaxAgeHours) { continue }

            $matchingTarget = Get-PublishBackupTargetPath -BackupFile $f

            # L'existence de la cible ne prouve pas sa validation : elle peut
            # appartenir a une transaction encore active ou interrompue.
            # Seule la transaction proprietaire supprime son backup apres succes.
            $keptBackups++
            Write-Warning ("Backup conserve pour restauration/controle (cible={0}, age={1:F1}h) : {2}" -f $matchingTarget,$age.TotalHours,$f.FullName)
        } catch {
            Write-Warning "Impossible de traiter le backup orphelin : $($f.FullName) | $($_.Exception.Message)"
        }
    }

    if ($removed -gt 0) {
        Write-Host "  nettoyage publication : $removed artefact(s) orphelin(s) supprime(s) dans $Directory" -ForegroundColor DarkYellow
    }
    if ($keptBackups -gt 0) {
        Write-Warning "Nettoyage publication : $keptBackups backup(s) ancien(s) conserve(s) pour eviter une perte de donnees."
    }
}

function Test-IsSafeAbAv1JobDirectory {
    param(
        [Parameter(Mandatory)][string]$JobDir,
        [Parameter(Mandatory)][string]$Root
    )

    $fullRoot = (Get-FullPathSafe $Root).TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar)
    $fullJob = (Get-FullPathSafe $JobDir).TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar)
    $leafName = [System.IO.Path]::GetFileName($fullJob)
    $parent = [System.IO.Directory]::GetParent($fullJob)
    if ($null -eq $parent) { return $false }

    return (
        $leafName -like '__abav1_job_*' -and
        [string]::Equals($parent.FullName.TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar), $fullRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
        (Test-IsSubPath -Path $fullJob -Root $fullRoot)
    )
}

function Get-ActiveAbAv1ProcessCommandLines {
    $processes = Get-CimInstance Win32_Process -Filter "name = 'pwsh.exe' or name = 'ffmpeg.exe' or name = 'vspipe.exe' or name = 'ab-av1.exe' or name = 'ffprobe.exe'" -ErrorAction Stop
    foreach ($process in $processes) {
        if ([string]::IsNullOrWhiteSpace($process.CommandLine)) {
            throw "Ligne de commande inaccessible pour $($process.Name) (PID $($process.ProcessId))."
        }
        [string]$process.CommandLine
    }
}

function Test-DirectoryReferencedByActiveMediaProcess {
    param(
        [Parameter(Mandatory)][string]$JobDir,
        [AllowNull()][string[]]$CommandLines = $null
    )

    $fullJob = Get-FullPathSafe $JobDir
    $altJob = $fullJob -replace '\\','/'
    foreach ($cmdLine in @($CommandLines)) {
        if ([string]::IsNullOrWhiteSpace($cmdLine)) { continue }
        if ($cmdLine.IndexOf($fullJob, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        if ($cmdLine.IndexOf($altJob, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

function Get-DirectorySizeBestEffort {
    param([Parameter(Mandatory)][string]$Path)

    try {
        $sum = (Get-ChildItem -LiteralPath $Path -Force -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return 0L }
        return [int64]$sum
    } catch {
        return 0L
    }
}

function Remove-StaleAbAv1JobDirectories {
    param(
        [Parameter(Mandatory)][string]$Directory,
        [double]$MaxAgeHours = $PublishArtifactMaxAgeHours
    )

    if ($DryRun) { return }

    if ($MaxAgeHours -le 0.0) { return }
    if ([string]::IsNullOrWhiteSpace($Directory)) { return }
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return }

    $root = Get-FullPathSafe $Directory
    $cutoff = (Get-Date).AddHours(-1.0 * $MaxAgeHours)
    $jobDirs = @(Get-ChildItem -LiteralPath $root -Directory -Force -Filter '__abav1_job_*' -ErrorAction SilentlyContinue)
    if ($jobDirs.Count -eq 0) { return }
    try { $activeCommandLines = @(Get-ActiveAbAv1ProcessCommandLines) }
    catch {
        Write-Warning "Purge jobs ab-av1 suspendue pour '$root' : $($_.Exception.Message)"
        return
    }

    $removed = 0
    $keptActive = 0
    $keptRecent = 0
    $skippedUnsafe = 0
    $removedBytes = [int64]0

    foreach ($jobDir in $jobDirs) {
        try {
            if (-not (Test-IsSafeAbAv1JobDirectory -JobDir $jobDir.FullName -Root $root)) {
                $skippedUnsafe++
                Write-Warning "Purge job ab-av1 refusee : chemin non direct ou nom invalide : $($jobDir.FullName)"
                continue
            }

            if (Test-DirectoryReferencedByActiveMediaProcess -JobDir $jobDir.FullName -CommandLines $activeCommandLines) {
                $keptActive++
                Write-Host "  purge job ab-av1 : actif conserve $($jobDir.FullName)" -ForegroundColor DarkYellow
                continue
            }

            $latestWrite = Get-DirectoryLatestWriteTime -Path $jobDir.FullName
            if ($latestWrite -ge $cutoff) {
                $keptRecent++
                continue
            }

            $recoverableVideo = @(Get-ChildItem -LiteralPath $jobDir.FullName -File -Filter 'encoded-video-*.mkv' -ErrorAction SilentlyContinue)
            $recoverableMux = @(Get-ChildItem -LiteralPath $jobDir.FullName -File -Filter 'mux-final-*.mkv' -ErrorAction SilentlyContinue)
            if ($recoverableVideo.Count -gt 0 -or $recoverableMux.Count -gt 0) {
                Write-Warning "Dossier job ancien avec sortie recuperable conserve pour diagnostic : $($jobDir.FullName)"
                continue
            }

            $dirBytes = Get-DirectorySizeBestEffort -Path $jobDir.FullName
            Remove-Item -LiteralPath $jobDir.FullName -Recurse -Force -ErrorAction Stop
            $removed++
            $removedBytes += $dirBytes
            Write-Host ("  purge job ab-av1 OK age>{0}h taille={1} : {2}" -f $MaxAgeHours,(Format-FileSize $dirBytes),$jobDir.FullName) -ForegroundColor DarkGreen
        } catch {
            Write-Warning "Purge job ab-av1 impossible : $($jobDir.FullName) | $($_.Exception.Message)"
        }
    }

    if (($removed + $keptActive + $keptRecent + $skippedUnsafe) -gt 0) {
        Write-Host ("  purge jobs ab-av1 : detectes={0} supprimes={1} actifs={2} recents={3} refuses={4} espace libere={5}" -f `
            $jobDirs.Count,$removed,$keptActive,$keptRecent,$skippedUnsafe,(Format-FileSize $removedBytes)) -ForegroundColor DarkGreen
    }
}

function New-LocalStageDirectory {
    $root = Get-EffectiveLocalWorkRoot
    New-Item -ItemType Directory -Path $root -Force | Out-Null

    $stageDir = Join-Path $root ('job-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
    $ownerProcess = Get-Process -Id $PID -ErrorAction Stop
    $marker = [pscustomobject]@{
        SchemaVersion = 1
        OwnerProcessId = $PID
        OwnerProcessStartUtcTicks = $ownerProcess.StartTime.ToUniversalTime().Ticks
        CreatedUtc = [DateTime]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    Set-Content -LiteralPath (Get-LocalStageMarkerPath -StageDir $stageDir) -Value ($marker | ConvertTo-Json -Compress) -Encoding UTF8 -Force
    return $stageDir
}

function Get-LocalStagingRequiredFreeBytes {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][bool]$MustStageSource,
        [Parameter(Mandatory)][bool]$MustStageTarget
    )

    $sourceSize = if (Test-Path -LiteralPath $SourcePath -PathType Leaf) {
        [long](Get-Item -LiteralPath $SourcePath -ErrorAction Stop).Length
    } else {
        0L
    }
    $requiredBytes = [long]1GB
    if ($MustStageSource) { $requiredBytes += $sourceSize }
    if ($MustStageTarget) { $requiredBytes += [long][Math]::Max([double]1GB, [double]$sourceSize) }
    return $requiredBytes
}

function Test-IsSafeLocalStageDirectory {
    param(
        [Parameter(Mandatory)][string]$StageDir,
        [Parameter(Mandatory)][string]$Root
    )

    $fullRoot = Get-FullPathSafe $Root
    $fullStage = Get-FullPathSafe $StageDir
    $leafName = [System.IO.Path]::GetFileName($fullStage.TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar))
    if ($leafName -notlike 'job-*') { return $false }
    if (-not (Test-IsSubPath -Path $fullStage -Root $fullRoot)) { return $false }
    return (Test-Path -LiteralPath (Get-LocalStageMarkerPath -StageDir $fullStage) -PathType Leaf)
}

function Get-DirectoryLatestWriteTime {
    param([Parameter(Mandatory)][string]$Path)

    $latest = (Get-Item -LiteralPath $Path -ErrorAction Stop).LastWriteTime
    foreach ($child in Get-ChildItem -LiteralPath $Path -Force -Recurse -ErrorAction SilentlyContinue) {
        if ($child.LastWriteTime -gt $latest) { $latest = $child.LastWriteTime }
    }
    return $latest
}

function Test-LocalStageOwnerProcessActive {
    param([Parameter(Mandatory)][string]$StageDir)

    $markerPath = Get-LocalStageMarkerPath -StageDir $StageDir
    try {
        $marker = Get-Content -LiteralPath $markerPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $ownerProcessId = [int](Get-ObjectPropertyValue $marker 'OwnerProcessId' 0)
        $ownerStartTicks = [long](Get-ObjectPropertyValue $marker 'OwnerProcessStartUtcTicks' 0)
        if ($ownerProcessId -le 0 -or $ownerStartTicks -le 0) { return $false }

        $ownerProcess = Get-Process -Id $ownerProcessId -ErrorAction Stop
        return ($ownerProcess.StartTime.ToUniversalTime().Ticks -eq $ownerStartTicks)
    } catch {
        return $false
    }
}

function Remove-EmptyLocalWorkRoot {
    param([Parameter(Mandatory)][string]$Root)

    if ($DryRun) { return }

    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return }
    $remaining = @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop | Select-Object -First 1)
    if ($remaining.Count -gt 0) { return }
    if (Test-SamePath -A $Root -B 'C:\TMP') { return }

    try {
        Remove-Item -LiteralPath $Root -Force -ErrorAction Stop
        Write-Host "  purge staging local : racine vide supprimee $Root" -ForegroundColor DarkGreen
    } catch {
        Write-Warning "Racine staging vide non supprimee : $Root"
        Write-Warning $_.Exception.Message
    }
}

function Remove-LocalStageDirectory {
    param(
        [Parameter(Mandatory)][string]$StageDir,
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Reason
    )

    if ($DryRun) { return $false }

    if (-not (Test-Path -LiteralPath $StageDir -PathType Container)) { return $true }
    if (-not (Test-IsSafeLocalStageDirectory -StageDir $StageDir -Root $Root)) {
        throw "Refus de purge staging : chemin hors racine ou nom invalide. StageDir=$StageDir ; Root=$Root"
    }

    try {
        Remove-Item -LiteralPath $StageDir -Recurse -Force -ErrorAction Stop
        Write-Host "  purge staging local OK ($Reason) : $StageDir" -ForegroundColor DarkGreen
        Remove-EmptyLocalWorkRoot -Root $Root
        return $true
    } catch {
        Write-Warning "Purge staging local impossible ($Reason) : $StageDir"
        Write-Warning $_.Exception.Message
        return $false
    }
}

function Remove-StaleLocalWorkDirectories {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][double]$MaxAgeHours
    )

    if ($DryRun -or $script:_IsParallelChild) { return }

    if ($MaxAgeHours -le 0.0) { return }
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return }

    $cutoff = (Get-Date).AddHours(-1.0 * $MaxAgeHours)
    $staleCount = 0
    $removedCount = 0
    $activeCount = 0
    try {
        $jobDirs = @(Get-ChildItem -LiteralPath $Root -Directory -Force -Filter 'job-*' -ErrorAction Stop)
    } catch {
        Write-Warning "Purge staging stale ignoree : enumeration impossible de '$Root' ($($_.Exception.Message))"
        return
    }
    if ($jobDirs.Count -eq 0) { return }
    try { $activeCommandLines = @(Get-ActiveAbAv1ProcessCommandLines) }
    catch {
        Write-Warning "Purge staging suspendue pour '$Root' : $($_.Exception.Message)"
        return
    }
    foreach ($jobDir in $jobDirs) {
        try {
        if (-not (Test-IsSafeLocalStageDirectory -StageDir $jobDir.FullName -Root $Root)) { continue }
        $latestWrite = Get-DirectoryLatestWriteTime -Path $jobDir.FullName
        if ($latestWrite -ge $cutoff) { continue }

        $staleCount++
        if ((Test-LocalStageOwnerProcessActive -StageDir $jobDir.FullName) -or
            (Test-DirectoryReferencedByActiveMediaProcess -JobDir $jobDir.FullName -CommandLines $activeCommandLines)) {
            $activeCount++
            Write-Host "  purge staging local : actif conserve $($jobDir.FullName)" -ForegroundColor DarkYellow
            continue
        }
        $recoverableOutput = Join-Path $jobDir.FullName 'encoded.mkv'
        if (Test-Path -LiteralPath $recoverableOutput -PathType Leaf) {
            Write-Warning "Staging ancien avec sortie encodee conserve pour reprise de publication ou diagnostic : $recoverableOutput"
            continue
        }
        if (Remove-LocalStageDirectory -StageDir $jobDir.FullName -Root $Root -Reason ("stale > {0}h, dernier write {1}" -f $MaxAgeHours,$latestWrite.ToString('dd/MM/yyyy HH:mm:ss'))) {
            $removedCount++
        }
        } catch {
            # Un autre processus peut retirer le candidat entre les deux controles.
            # Le refus de securite reste strict ; ce nettoyage auxiliaire est ignore.
            Write-Warning "Purge staging stale ignoree pour '$($jobDir.FullName)' : $($_.Exception.Message)"
        }
    }

    if ($staleCount -gt 0) {
        Write-Host "  purge staging local stale : detectes=$staleCount supprimes=$removedCount actifs=$activeCount" -ForegroundColor DarkGreen
    }
}

function Copy-SourceToLocalStage {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$StageDir,
        [AllowEmptyString()][string]$LogDir = ''
    )

    $ext = [System.IO.Path]::GetExtension($SourcePath)
    if ([string]::IsNullOrWhiteSpace($ext)) { $ext = '.source' }

    $localSource = Join-Path $StageDir ('source' + $ext)
    Write-Host "  staging source reseau -> local : $localSource" -ForegroundColor DarkYellow
    if ((Test-IsNetworkPath $SourcePath) -or (Test-IsNetworkPath $localSource)) {
        [void](Invoke-RobocopyFile -SourcePath $SourcePath -DestinationPath $localSource -LogDir $LogDir -Label 'source-to-local-stage')
    } else {
        Write-Host "  copie Copy-Item : $SourcePath -> $localSource" -ForegroundColor DarkYellow
        Copy-Item -LiteralPath $SourcePath -Destination $localSource -Force -ErrorAction Stop
    }

    $srcSize = (Get-Item -LiteralPath $SourcePath -ErrorAction Stop).Length
    $locSize = (Get-Item -LiteralPath $localSource -ErrorAction Stop).Length
    if ($srcSize -ne $locSize) {
        throw "Copie locale source incomplete : source=$srcSize octets, local=$locSize octets"
    }

    return $localSource
}

function Assert-SourceReadableBeforeLocalStaging {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [AllowEmptyString()][string]$LogDir = ''
    )

    Write-Host "  verification source originale avant staging..." -ForegroundColor DarkGray
    try {
        $probe = Get-FFprobeJsonCached -Path $SourcePath
        Write-JobJsonLog -LogDir $LogDir -FileName 'probe-source-original.json' -Object $probe

        $streams = @(Get-ObjectPropertyValue $probe 'streams' @())
        $videoStreams = @($streams | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' })
        if ($videoStreams.Count -eq 0) {
            throw "aucun stream video detecte"
        }
    } catch {
        $message = "Source originale illisible avant staging local : $SourcePath`n$($_.Exception.Message)"
        Write-JobTextLog -LogDir $LogDir -FileName 'probe-source-original-error.txt' -Content $message
        throw $message
    }
}

function Assert-LocalStagedSourceReadable {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$LocalSourcePath,
        [AllowEmptyString()][string]$LogDir = ''
    )

    Write-Host "  verification copie staging local..." -ForegroundColor DarkGray
    try {
        $probe = Get-FFprobeJsonCached -Path $LocalSourcePath
        Write-JobJsonLog -LogDir $LogDir -FileName 'probe-source-staged.json' -Object $probe
    } catch {
        $message = "Copie locale source illisible apres staging : source=$SourcePath ; local=$LocalSourcePath`n$($_.Exception.Message)"
        Write-JobTextLog -LogDir $LogDir -FileName 'probe-source-staged-error.txt' -Content $message
        throw $message
    }
}

function Publish-LocalFileToTarget {
    param(
        [Parameter(Mandatory)][string]$LocalPath,
        [Parameter(Mandatory)][string]$TargetPath,
        [switch]$ValidateFinal,
        [switch]$AllowReplaceExisting,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowNull()][object]$AudioSyncPlan = $null,
        [AllowNull()][object]$ExpectedHdr = $null,
        [AllowNull()][object]$FrameRatePlan = $null
    )

    if (-not (Test-Path -LiteralPath $LocalPath -PathType Leaf)) {
        throw "Fichier local a publier introuvable : $LocalPath"
    }

    $targetDir = Get-ParentDirectorySafe $TargetPath
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    Remove-StaleAbAv1JobDirectories -Directory $targetDir
    Remove-OrphanedPublishArtifacts -Directory $targetDir

    $validateExisting = {
        param([switch]$AllowInvalid)
        try {
            $size = (Get-Item -LiteralPath $TargetPath -ErrorAction Stop).Length
            $null = Assert-EncodedOutputValid -Path $TargetPath -AudioExpected $true -ExpectedMaxWidth $script:MaxOutputWidth -ExpectedMaxHeight $script:MaxOutputHeight -LogDir $LogDir -AudioSyncPlan $AudioSyncPlan -ExpectedHdr $ExpectedHdr -FrameRatePlan $FrameRatePlan
        } catch {
            if ($AllowInvalid) { return $null }
            throw "Sortie apparue pendant l'encodage et invalide, remplacement interdit : $TargetPath.`n$($_.Exception.Message)"
        }
        Write-Host "  SKIP valide : sortie publiee entre-temps : $TargetPath" -ForegroundColor DarkGreen
        return [pscustomobject]@{ Reused = $true; Probe = $null; Size = $size }
    }

    $targetName = [System.IO.Path]::GetFileName($TargetPath)

    # Nom volontairement non cache : certains NAS/Samba/antivirus/redirecteurs WebDAV
    # gerent mal les fichiers commencant par "." ou retardent leur visibilite.
    $publishId = [guid]::NewGuid().ToString('N')
    $publishPartName = ('__abav1_publish_{0}_{1}.part' -f $publishId, $targetName)
    $publishPart = Join-Path $targetDir $publishPartName
    $publicationLeasePath = Join-Path $targetDir ("__abav1_publish_${publishId}.lock")
    $publicationLease = $null
    $targetLease = $null
    $targetLockHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($targetName.ToUpperInvariant())))
    $targetLeasePath = Join-Path $targetDir ("__abav1_target_${targetLockHash}.lock")

    $backupPath = $null
    $localSize = (Get-Item -LiteralPath $LocalPath -ErrorAction Stop).Length

    # Optimisation importante : si la destination est locale ET sur le meme volume que le
    # fichier mux temporaire, une publication par Move-Item est un simple rename atomique.
    # Cela evite une copie byte-a-byte inutile de plusieurs Go et ne double pas l'espace disque.
    # Pour une cible reseau ou un autre volume, on conserve la strategie .part par copie,
    # car un rename atomique n'est pas garanti dans ces cas.
    $useAtomicLocalPublish = (Test-SameLocalVolume -PathA $LocalPath -PathB $TargetPath)

    try {
        # Exclure aussi deux publications autorisees a remplacer la meme cible.
        # DeleteOnClose libere le marqueur apres succes, echec ou arret du processus.
        for ($attempt = 1; $null -eq $targetLease; $attempt++) {
            try {
                $targetLease = [IO.FileStream]::new($targetLeasePath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
            } catch {
                $win32Error = $_.Exception.GetBaseException().HResult -band 0xffff
                if ($win32Error -notin 32,33 -or $attempt -ge 21) {
                    throw "Publication concurrente ou verrou inaccessible pour $TargetPath : $($_.Exception.Message)"
                }
                Start-Sleep -Milliseconds 250
            }
        }
        if (-not $Overwrite -and (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
            $existing = & $validateExisting -AllowInvalid:$AllowReplaceExisting
            if ($null -ne $existing) { return $existing }
        }
        $publicationLease = [IO.File]::Open($publicationLeasePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
        Write-Host "  publication finale locale -> destination : $TargetPath" -ForegroundColor Yellow

        if ($useAtomicLocalPublish) {
            Write-Host "  publication locale optimisee : rename atomique vers fichier .part" -ForegroundColor DarkYellow
            Move-Item -LiteralPath $LocalPath -Destination $publishPart -Force -ErrorAction Stop
        } else {
            Write-Host "  copie temporaire de publication : $publishPart" -ForegroundColor DarkYellow

            if ((Test-IsNetworkPath $LocalPath) -or (Test-IsNetworkPath $publishPart)) {
                [void](Invoke-RobocopyFile -SourcePath $LocalPath -DestinationPath $publishPart -LogDir $LogDir -Label 'publish-local-to-target')
            } else {
                # Copy-Item peut etre ambigu sur certains lecteurs reseau mappes. File.Copy force
                # une copie fichier-a-fichier sans interpretation provider/wildcards.
                [System.IO.File]::Copy($LocalPath, $publishPart, $true)
            }
        }

        # Sur certains partages reseau, la visibilite metadata peut etre legerement retardee.
        # Sur un disque local, cette boucle sort immediatement.
        $partItem = $null
        for ($attempt = 1; $attempt -le 40; $attempt++) {
            if (Test-Path -LiteralPath $publishPart -PathType Leaf) {
                $partItem = Get-Item -LiteralPath $publishPart -ErrorAction Stop
                break
            }
            Start-Sleep -Milliseconds 250
        }

        if ($null -eq $partItem) {
            throw "Fichier temporaire de publication introuvable apres ecriture : $publishPart"
        }

        $partSize = $partItem.Length
        if ($localSize -ne $partSize) {
            throw "Publication temporaire incomplete : local=$localSize octets, destination_temp=$partSize octets"
        }

        if (Test-Path -LiteralPath $TargetPath -PathType Leaf) {
            if (-not $Overwrite) {
                $existing = & $validateExisting -AllowInvalid:$AllowReplaceExisting
                if ($null -ne $existing) { return $existing }
            }
            $backupPath = Join-Path $targetDir ('__abav1_backup_{0}_{1}.bak' -f ([guid]::NewGuid().ToString('N')), $targetName)
            Move-Item -LiteralPath $TargetPath -Destination $backupPath -Force -ErrorAction Stop
        }

        $validationProbe = $null
        $publishedTargetOwned = $false
        try {
            # Refuser atomiquement une cible apparue depuis le dernier controle.
            try {
                [System.IO.File]::Move($publishPart, $TargetPath, $false)
            } catch {
                $win32Error = $_.Exception.GetBaseException().HResult -band 0xffff
                if (-not $Overwrite -and $win32Error -in 80,183 -and (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
                    return (& $validateExisting)
                }
                throw
            }
            $publishedTargetOwned = $true

            $finalSize = (Get-Item -LiteralPath $TargetPath -ErrorAction Stop).Length
            if ($finalSize -ne $localSize) {
                throw "Publication finale incoherente : local=$localSize octets, final=$finalSize octets"
            }

            if ($ValidateFinal) {
                $validationProbe = Assert-EncodedOutputValid -Path $TargetPath -AudioExpected $true -ExpectedMaxWidth $script:MaxOutputWidth -ExpectedMaxHeight $script:MaxOutputHeight -LogDir $LogDir -AudioSyncPlan $AudioSyncPlan -ExpectedHdr $ExpectedHdr -FrameRatePlan $FrameRatePlan
            }

            if ($null -ne $backupPath -and (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
                if ($AllowReplaceExisting -and -not $Overwrite) {
                    Write-Warning "Ancienne sortie invalide conservee pour diagnostic : $backupPath"
                } else {
                    Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
                }
            }

            return [pscustomobject]@{ Reused = $false; Probe = $validationProbe; Size = $finalSize }
        } catch {
            # Transaction stricte : si un ancien fichier a ete sauvegarde, on ne le perd jamais.
            # Si le nouveau fichier existe mais echoue la validation, on essaye d'abord de le
            # remettre dans $LocalPath pour diagnostic, puis on restaure le backup.
            if ($publishedTargetOwned -and (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
                if ($useAtomicLocalPublish -and -not (Test-Path -LiteralPath $LocalPath -PathType Leaf)) {
                    Move-Item -LiteralPath $TargetPath -Destination $LocalPath -Force -ErrorAction SilentlyContinue
                } else {
                    Remove-Item -LiteralPath $TargetPath -Force -ErrorAction SilentlyContinue
                }
            }

            if ($null -ne $backupPath -and (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
                try {
                    [System.IO.File]::Move($backupPath, $TargetPath, $false)
                } catch {
                    Write-Warning "Rollback du backup echoue : $($_.Exception.Message). Backup conserve : $backupPath"
                }
            }
            throw
        }
    } finally {
        # Si le .part existe encore, remettre le mux local dans le dossier de job.
        # Le dossier est ensuite conserve en cas d'echec ou nettoye si la cible est valide.
        if (Test-Path -LiteralPath $publishPart -PathType Leaf) {
            if ($useAtomicLocalPublish -and -not (Test-Path -LiteralPath $LocalPath -PathType Leaf)) {
                Move-Item -LiteralPath $publishPart -Destination $LocalPath -Force -ErrorAction SilentlyContinue
            } else {
                Remove-Item -LiteralPath $publishPart -Force -ErrorAction SilentlyContinue
            }
        }
        if ($null -ne $publicationLease) {
            $publicationLease.Dispose()
            Remove-Item -LiteralPath $publicationLeasePath -Force -ErrorAction SilentlyContinue
        }
        if ($null -ne $targetLease) { $targetLease.Dispose() }
    }
}

function Assert-NativeCommand { param([Parameter(Mandatory)][string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) { throw "Commande introuvable dans le PATH : $Name" }
}

function Assert-AbAv1MinimumVersion {
    param(
        [Parameter(Mandatory)]
        [string]$Minimum
    )

    $versionLines = @(& ab-av1 --version 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "Impossible d'executer ab-av1 --version. Sortie : $($versionLines -join ' ')"
    }

    $raw = ($versionLines -join "`n").Trim()
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw "Sortie vide pour ab-av1 --version."
    }

    $m = [regex]::Match($raw, '(\d+\.\d+\.\d+)')
    if (-not $m.Success) {
        throw "Version ab-av1 introuvable dans la sortie : $raw"
    }

    $currentVersion = [version]$m.Groups[1].Value
    $minimumVersion = [version]$Minimum

    if ($currentVersion -lt $minimumVersion) {
        throw "ab-av1 >= $Minimum requis. Version detectee : $currentVersion"
    }

    # Garder les anciennes versions compatibles : n'ajouter que l'option exposee.
    $script:AbAv1FailFastSupported = $true
    foreach ($command in @('encode','auto-encode')) {
        $helpLines = @(& ab-av1 $command --help 2>&1)
        if ($LASTEXITCODE -ne 0) {
            throw "Impossible de verifier ab-av1 $command --help (code $LASTEXITCODE) : $($helpLines -join ' ')"
        }
        if (($helpLines -join "`n") -notmatch '(?m)^\s+--fail-fast(?:\s|$)') {
            $script:AbAv1FailFastSupported = $false
        }
    }
    Write-Host "  ab-av1 : $currentVersion OK" -ForegroundColor DarkGreen
}

function Get-FFmpegEncoderLines {
    if (-not (Get-Variable -Scope Script -Name 'FFmpegEncoderLinesCache' -ErrorAction SilentlyContinue)) {
    $raw = & ffmpeg -hide_banner -encoders 2>&1 | ForEach-Object { $_.ToString() }
    if ($LASTEXITCODE -ne 0) {
        throw "ffmpeg -encoders a echoue (code $LASTEXITCODE)."
    }
        $script:FFmpegEncoderLinesCache = @($raw)
    }

    return @($script:FFmpegEncoderLinesCache)
}

function Test-FFmpegEncoderAvailable {
    param([Parameter(Mandatory)][string]$EncoderName)

    if (-not (Get-Variable -Scope Script -Name 'FFmpegEncoderAvailabilityCache' -ErrorAction SilentlyContinue)) {
        $script:FFmpegEncoderAvailabilityCache = @{}
    }
    if ($script:FFmpegEncoderAvailabilityCache.ContainsKey($EncoderName)) {
        return [bool]$script:FFmpegEncoderAvailabilityCache[$EncoderName]
    }

    $found = $false
    $encoderPattern = '(^|\s)' + [regex]::Escape($EncoderName) + '(\s|$)'
    foreach ($line in (Get-FFmpegEncoderLines)) {
        if ($line -match $encoderPattern) { $found = $true; break }
    }

    $script:FFmpegEncoderAvailabilityCache[$EncoderName] = $found
    return $found
}

function Get-FFmpegHwaccelLines {
    if (-not (Get-Variable -Scope Script -Name 'FFmpegHwaccelLinesCache' -ErrorAction SilentlyContinue)) {
        $raw = & ffmpeg -hide_banner -hwaccels 2>&1 | ForEach-Object { $_.ToString() }
        if ($LASTEXITCODE -ne 0) {
            throw "ffmpeg -hwaccels a echoue (code $LASTEXITCODE)."
        }
        $script:FFmpegHwaccelLinesCache = @($raw)
    }

    return @($script:FFmpegHwaccelLinesCache)
}

function Test-FFmpegHwaccelAvailable {
    param([Parameter(Mandatory)][string]$HwaccelName)

    if (-not (Get-Variable -Scope Script -Name 'FFmpegHwaccelAvailabilityCache' -ErrorAction SilentlyContinue)) {
        $script:FFmpegHwaccelAvailabilityCache = @{}
    }
    if ($script:FFmpegHwaccelAvailabilityCache.ContainsKey($HwaccelName)) {
        return [bool]$script:FFmpegHwaccelAvailabilityCache[$HwaccelName]
    }

    $found = $false
    foreach ($line in (Get-FFmpegHwaccelLines)) {
        if ([string]::Equals($line.Trim(), $HwaccelName, [System.StringComparison]::OrdinalIgnoreCase)) {
            $found = $true
            break
        }
    }

    $script:FFmpegHwaccelAvailabilityCache[$HwaccelName] = $found
    return $found
}

function Get-FFmpegDecoderLines {
    if (-not (Get-Variable -Scope Script -Name 'FFmpegDecoderLinesCache' -ErrorAction SilentlyContinue)) {
        $raw = & ffmpeg -hide_banner -decoders 2>&1 | ForEach-Object { $_.ToString() }
        if ($LASTEXITCODE -ne 0) {
            throw "ffmpeg -decoders a echoue (code $LASTEXITCODE)."
        }
        $script:FFmpegDecoderLinesCache = @($raw)
    }

    return @($script:FFmpegDecoderLinesCache)
}

function Test-FFmpegDecoderAvailable {
    param([Parameter(Mandatory)][string]$DecoderName)

    if (-not (Get-Variable -Scope Script -Name 'FFmpegDecoderAvailabilityCache' -ErrorAction SilentlyContinue)) {
        $script:FFmpegDecoderAvailabilityCache = @{}
    }
    if ($script:FFmpegDecoderAvailabilityCache.ContainsKey($DecoderName)) {
        return [bool]$script:FFmpegDecoderAvailabilityCache[$DecoderName]
    }

    $found = $false
    $decoderPattern = '(^|\s)' + [regex]::Escape($DecoderName) + '(\s|$)'
    foreach ($line in (Get-FFmpegDecoderLines)) {
        if ($line -match $decoderPattern) {
            $found = $true
            break
        }
    }

    $script:FFmpegDecoderAvailabilityCache[$DecoderName] = $found
    return $found
}

function Assert-NvencRuntimeAvailable {
    if (-not (Test-FFmpegEncoderAvailable -EncoderName 'av1_nvenc')) {
        throw "FFmpeg ne declare pas l'encodeur av1_nvenc. Installer une build FFmpeg avec NVENC AV1 avant d'utiliser -VideoEncoder av1_nvenc."
    }

    $nvencSpatialAqValue = if ([bool]$NvencSpatialAq) { '1' } else { '0' }
    $nvencTemporalAqValue = if ([bool]$NvencTemporalAq) { '1' } else { '0' }
    if (-not (Get-Variable -Scope Script -Name 'NvencRuntimePreflightCache' -ErrorAction SilentlyContinue)) {
        $script:NvencRuntimePreflightCache = [System.Collections.Generic.Dictionary[string,bool]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }
    $preflightKey = @(
        'av1_nvenc',
        ('preset={0}' -f $Preset),
        ('rc={0}' -f $NvencRcMode),
        ('cq={0}' -f $NvencCq),
        ('tune={0}' -f $NvencTune),
        ('spatial-aq={0}' -f $nvencSpatialAqValue),
        ('temporal-aq={0}' -f $nvencTemporalAqValue),
        ('aq-strength={0}' -f $NvencAqStrength),
        ('bframes={0}' -f $NvencBframes),
        ('b_ref_mode={0}' -f $NvencBRefMode),
        ('multipass={0}' -f $NvencMultipass),
        ('rc-lookahead={0}' -f $NvencRcLookahead),
        ('surfaces={0}' -f $NvencSurfaces)
    ) -join '|'
    if ($script:NvencRuntimePreflightCache.ContainsKey($preflightKey) -and [bool]$script:NvencRuntimePreflightCache[$preflightKey]) {
        Write-Host "  av1_nvenc : preflight runtime OK (cache)" -ForegroundColor DarkGreen
        return
    }

    $testArgs = [System.Collections.Generic.List[string]]::new()
    $testArgs.AddRange([string[]]@(
        '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi',
        # NVENC AV1 rejects very small frames on current NVIDIA drivers; keep the test cheap but above the encoder minimum.
        '-i', 'testsrc2=size=256x144:rate=1:duration=1',
        '-frames:v', '1',
        '-c:v', 'av1_nvenc',
        '-preset', $Preset,
        '-rc', $NvencRcMode,
        '-cq', ([string]$NvencCq),
        '-tune', $NvencTune,
        '-spatial-aq', $nvencSpatialAqValue,
        '-temporal-aq', $nvencTemporalAqValue,
        '-b_ref_mode', $NvencBRefMode
    ))
    if ($NvencBframes -gt 0) {
        $testArgs.AddRange([string[]]@('-bf', ([string]$NvencBframes)))
    }
    if ($NvencMultipass -ne 'disabled') {
        $testArgs.AddRange([string[]]@('-multipass', $NvencMultipass))
    }
    if ([bool]$NvencSpatialAq) {
        $testArgs.AddRange([string[]]@('-aq-strength', ([string]$NvencAqStrength)))
    }
    if ($NvencRcLookahead -gt 0) {
        $testArgs.AddRange([string[]]@('-rc-lookahead', ([string]$NvencRcLookahead)))
    }
    if ($NvencSurfaces -gt 0) {
        $testArgs.AddRange([string[]]@('-surfaces', ([string]$NvencSurfaces)))
    }
    $testArgs.AddRange([string[]]@('-f', 'null', 'NUL'))

    $result = Invoke-NativeCommandCaptured -FilePath 'ffmpeg' -ArgumentList ($testArgs.ToArray()) -LogDir '' -StdOutFileName 'nvenc-preflight-stdout.txt' -StdErrFileName 'nvenc-preflight-stderr.txt'
    if ($result.ExitCode -eq 0) {
        $script:NvencRuntimePreflightCache[$preflightKey] = $true
        Write-Host "  av1_nvenc : preflight runtime OK" -ForegroundColor DarkGreen
        return
    }

    $detail = ((@([string]$result.StdErr, [string]$result.StdOut) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join [Environment]::NewLine).Trim()
    $shortDetail = (($detail -split '\r?\n') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 12) -join [Environment]::NewLine
    if ($detail -match '(?i)nvcuda|cuda|nvenc|driver|no capable|OpenEncodeSession|Cannot load|no device') {
        throw "NVIDIA/NVENC indisponible : carte RTX ou driver NVIDIA non installe, non charge ou non accessible. Preflight av1_nvenc echoue (code $($result.ExitCode)).`n$shortDetail"
    }

    throw "Preflight runtime av1_nvenc echoue (code $($result.ExitCode)). Verifier les options NVENC, FFmpeg et le driver NVIDIA.`n$shortDetail"
}

function Get-FFmpegFilterLines {
    if (-not (Get-Variable -Scope Script -Name 'FFmpegFilterLinesCache' -ErrorAction SilentlyContinue)) {
    $raw = & ffmpeg -hide_banner -filters 2>&1 | ForEach-Object { $_.ToString() }
    if ($LASTEXITCODE -ne 0) {
        throw "ffmpeg -filters a echoue (code $LASTEXITCODE)."
    }
        $script:FFmpegFilterLinesCache = @($raw)
    }

    return @($script:FFmpegFilterLinesCache)
}

function Test-FFmpegFilterAvailable {
    param([Parameter(Mandatory)][string]$FilterName)

    if (-not (Get-Variable -Scope Script -Name 'FFmpegFilterAvailabilityCache' -ErrorAction SilentlyContinue)) {
        $script:FFmpegFilterAvailabilityCache = @{}
    }
    if ($script:FFmpegFilterAvailabilityCache.ContainsKey($FilterName)) {
        return [bool]$script:FFmpegFilterAvailabilityCache[$FilterName]
    }

    $found = $false
    foreach ($line in (Get-FFmpegFilterLines)) {
        if ($line -match ('^\s*[\.A-Z|]+\s+' + [regex]::Escape($FilterName) + '\s+')) {
            $found = $true
            break
        }
    }

    $script:FFmpegFilterAvailabilityCache[$FilterName] = $found
    return $found
}

function Test-FFmpegVideoFilterRuntime {
    param([Parameter(Mandatory)][string]$FilterGraph)

    if (-not (Get-Variable -Scope Script -Name 'FFmpegVideoFilterRuntimeCache' -ErrorAction SilentlyContinue)) {
        $script:FFmpegVideoFilterRuntimeCache = @{}
    }
    if ($script:FFmpegVideoFilterRuntimeCache.ContainsKey($FilterGraph)) {
        return [bool]$script:FFmpegVideoFilterRuntimeCache[$FilterGraph]
    }

    $nullSink = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { 'NUL' } else { '/dev/null' }
    $ffTestArgs = @(
        '-hide_banner',
        '-loglevel', 'error',
        '-f', 'lavfi',
        '-i', 'testsrc2=s=256x144:r=1:d=0.1',
        '-vf', $FilterGraph,
        '-frames:v', '1',
        '-f', 'null',
        $nullSink
    )

    $raw = & ffmpeg @ffTestArgs 2>&1 | ForEach-Object { $_.ToString() }
    $ok = ($LASTEXITCODE -eq 0)

    if (-not $ok) {
        Write-Warning ("Test runtime filtre video echoue pour '{0}'. Detail: {1}" -f $FilterGraph, ($raw -join ' '))
    }

    $script:FFmpegVideoFilterRuntimeCache[$FilterGraph] = $ok
    return $ok
}

function Get-EvenFloor {
    param([Parameter(Mandatory)][double]$Value)

    $v = [int][Math]::Floor($Value + 0.000001)
    if ($v -lt 2) { $v = 2 }
    if (($v % 2) -ne 0) { $v-- }
    if ($v -lt 2) { $v = 2 }
    return $v
}

# Parse les formats ffprobe usuels de ratios (ex: 16:9, 1/1, 1.777).
function ConvertFrom-AspectRatioText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'N/A') { return $null }

    $m = [regex]::Match($text, '^(?<num>\d+(?:\.\d+)?)[/:](?<den>\d+(?:\.\d+)?)$')
    if ($m.Success) {
        $num = [double]::Parse($m.Groups['num'].Value, [System.Globalization.CultureInfo]::InvariantCulture)
        $den = [double]::Parse($m.Groups['den'].Value, [System.Globalization.CultureInfo]::InvariantCulture)
        if ($num -gt 0 -and $den -gt 0) { return ($num / $den) }
        return $null
    }

    $direct = ConvertTo-NullableDoubleInvariant $text
    if ($null -ne $direct -and [double]$direct -gt 0) { return [double]$direct }
    return $null
}

function Format-NumberInvariant {
    param([Parameter(Mandatory)][double]$Value)

    return $Value.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
}

# Calcule la geometrie d'affichage reelle sans supposer que les pixels sont carres.
function Get-VideoDisplayGeometry {
    param(
        [Parameter(Mandatory)][int]$Width,
        [Parameter(Mandatory)][int]$Height,
        [AllowEmptyString()][string]$SampleAspectRatio = '1:1',
        [AllowEmptyString()][string]$DisplayAspectRatio = ''
    )

    if ($Width -le 0 -or $Height -le 0) {
        return [pscustomobject]@{
            IsValid = $false
            SourceWidth = $Width
            SourceHeight = $Height
            SampleAspectRatio = $SampleAspectRatio
            SampleAspectRatioValue = 1.0
            DisplayAspectRatio = $DisplayAspectRatio
            DisplayAspectRatioValue = 0.0
            DisplayAspectRatioSource = 'invalid'
            DisplayWidth = [double]$Width
            DisplayHeight = [double]$Height
        }
    }

    $sarValue = ConvertFrom-AspectRatioText $SampleAspectRatio
    if ($null -eq $sarValue) { $sarValue = 1.0 }

    $darFromSar = ([double]$Width * [double]$sarValue) / [double]$Height
    $darValue = ConvertFrom-AspectRatioText $DisplayAspectRatio
    $darSource = 'display_aspect_ratio'
    if ($null -eq $darValue) {
        $darValue = $darFromSar
        $darSource = 'sample_aspect_ratio'
    }

    # SAR/DAR ffprobe decrivent un etirement horizontal ; la hauteur codee reste la base stable.
    $displayHeight = [double]$Height
    $displayWidth = [double]$Height * [double]$darValue

    return [pscustomobject]@{
        IsValid = $true
        SourceWidth = $Width
        SourceHeight = $Height
        SampleAspectRatio = $(if ([string]::IsNullOrWhiteSpace($SampleAspectRatio)) { '1:1' } else { $SampleAspectRatio })
        SampleAspectRatioValue = [double]$sarValue
        DisplayAspectRatio = $(if ([string]::IsNullOrWhiteSpace($DisplayAspectRatio)) { '' } else { $DisplayAspectRatio })
        DisplayAspectRatioValue = [double]$darValue
        DisplayAspectRatioSource = $darSource
        DisplayWidth = [Math]::Round($displayWidth, 6)
        DisplayHeight = [Math]::Round($displayHeight, 6)
    }
}

function Get-DownscaleTargetDimensions {
    param(
        [Parameter(Mandatory)][int]$Width,
        [Parameter(Mandatory)][int]$Height,
        [AllowEmptyString()][string]$SampleAspectRatio = '1:1',
        [AllowEmptyString()][string]$DisplayAspectRatio = ''
    )

    $geometry = Get-VideoDisplayGeometry -Width $Width -Height $Height -SampleAspectRatio $SampleAspectRatio -DisplayAspectRatio $DisplayAspectRatio

    if ($Width -le 0 -or $Height -le 0) {
        return [pscustomobject]@{ Resize=$false; Width=$Width; Height=$Height; Scale=1.0; SarNormalized=$false; OutputSar='preserve'; Reason='dimensions source invalides'; Geometry=$geometry }
    }

    $displayW = [double]$geometry.DisplayWidth
    $displayH = [double]$geometry.DisplayHeight
    $dar = [double]$geometry.DisplayAspectRatioValue

    # Decision de resize : l'affichage pilote le DAR, mais la sortie codee doit rester <= enveloppe max.
    $displayExceedsLimit = ($displayW -gt ([double]$script:MaxOutputWidth) -or $displayH -gt ([double]$script:MaxOutputHeight))
    $codedExceedsLimit = ($Width -gt $script:MaxOutputWidth -or $Height -gt $script:MaxOutputHeight)

    if (-not $displayExceedsLimit -and -not $codedExceedsLimit) {
        return [pscustomobject]@{ Resize=$false; Width=$Width; Height=$Height; Scale=1.0; SarNormalized=$false; OutputSar='preserve'; Reason=('affichage source <= {0}x{1}' -f $script:MaxOutputWidth,$script:MaxOutputHeight); Geometry=$geometry }
    }

    $scaleW = ([double]$script:MaxOutputWidth) / $displayW
    $scaleH = ([double]$script:MaxOutputHeight) / $displayH
    $scale = if ($displayExceedsLimit) { [Math]::Min($scaleW, $scaleH) } else { 1.0 }

    $maxDar = ([double]$script:MaxOutputWidth) / ([double]$script:MaxOutputHeight)
    if ($displayExceedsLimit) {
        # La cible est en pixels carres : les dimensions encodees representent directement le DAR.
        if ($dar -ge $maxDar) {
            $outW = $script:MaxOutputWidth
            $outH = Get-EvenFloor (([double]$script:MaxOutputWidth) / $dar)
        } else {
            $outH = $script:MaxOutputHeight
            $outW = Get-EvenFloor (([double]$script:MaxOutputHeight) * $dar)
        }
    } else {
        # Cas anamorphique code au-dessus de l'enveloppe : convertir en pixels carres sans upscale.
        $outW = Get-EvenFloor $displayW
        $outH = Get-EvenFloor $displayH
    }

    if ($outW -gt $script:MaxOutputWidth) { $outW = $script:MaxOutputWidth }
    if ($outH -gt $script:MaxOutputHeight) { $outH = $script:MaxOutputHeight }
    if (($outW % 2) -ne 0) { $outW-- }
    if (($outH % 2) -ne 0) { $outH-- }
    if ($outW -lt 2) { $outW = 2 }
    if ($outH -lt 2) { $outH = 2 }

    $resizeReasons = [System.Collections.Generic.List[string]]::new()
    if ($displayExceedsLimit) { [void]$resizeReasons.Add(('affichage source > {0}x{1}' -f $script:MaxOutputWidth,$script:MaxOutputHeight)) }
    if ($codedExceedsLimit) { [void]$resizeReasons.Add(('resolution codee source > {0}x{1}' -f $script:MaxOutputWidth,$script:MaxOutputHeight)) }
    $resizeReason = $resizeReasons.ToArray() -join ' ; '

    return [pscustomobject]@{ Resize=$true; Width=$outW; Height=$outH; Scale=$scale; SarNormalized=$true; OutputSar='1:1'; Reason=$resizeReason; Geometry=$geometry }
}

function Get-VideoDynamicRangeInfo {
    param([Parameter(Mandatory)][object]$VideoStream)

    $transfer = ConvertTo-LowerText (Get-ObjectPropertyValue $VideoStream 'color_transfer' '')
    $primaries = ConvertTo-LowerText (Get-ObjectPropertyValue $VideoStream 'color_primaries' '')
    $colorspace = ConvertTo-LowerText (Get-ObjectPropertyValue $VideoStream 'color_space' '')
    $range = ConvertTo-LowerText (Get-ObjectPropertyValue $VideoStream 'color_range' '')
    $sideData = @(Get-ObjectPropertyValue $VideoStream 'side_data_list' @())

    $hasMastering = $false
    $hasContentLight = $false
    foreach ($sd in $sideData) {
        $type = ConvertTo-LowerText (Get-ObjectPropertyValue $sd 'side_data_type' '')
        if ($type -match 'mastering display') { $hasMastering = $true }
        if ($type -match 'content light') { $hasContentLight = $true }
    }

    $isHdr = ($transfer -match 'smpte2084|arib-std-b67|pq|hlg') -or
             ($primaries -match 'bt2020') -or
             ($colorspace -match 'bt2020') -or
             $hasMastering -or $hasContentLight

    return [pscustomobject]@{
        IsHdr = [bool]$isHdr
        Transfer = $transfer
        Primaries = $primaries
        ColorSpace = $colorspace
        Range = $range
        HasMasteringMetadata = [bool]$hasMastering
        HasContentLightMetadata = [bool]$hasContentLight
    }
}

function Get-KnownFFmpegColorTag {
    param([AllowNull()]$Value)

    $text = ConvertTo-LowerText $Value
    if ([string]::IsNullOrWhiteSpace($text)) { return '' }
    if ($text -eq 'unknown' -or $text -eq 'unspecified' -or $text -eq 'reserved' -or $text -eq 'n/a') { return '' }
    return $text
}

function Test-KnownFFmpegColorTag {
    param([AllowNull()]$Value)

    return -not [string]::IsNullOrWhiteSpace((Get-KnownFFmpegColorTag $Value))
}

function New-HdrSetParamsFilter {
    param([Parameter(Mandatory)][object]$HdrInfo)

    $parts = [System.Collections.Generic.List[string]]::new()
    $primaries = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'Primaries' '')
    $transfer = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'Transfer' '')
    $colorspace = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'ColorSpace' '')
    $range = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'Range' '')

    if (-not [string]::IsNullOrWhiteSpace($primaries)) { [void]$parts.Add("color_primaries=$primaries") }
    if (-not [string]::IsNullOrWhiteSpace($transfer)) { [void]$parts.Add("color_trc=$transfer") }
    if (-not [string]::IsNullOrWhiteSpace($colorspace)) { [void]$parts.Add("colorspace=$colorspace") }
    if (-not [string]::IsNullOrWhiteSpace($range)) { [void]$parts.Add("range=$range") }

    if ($parts.Count -lt 1) { return '' }
    return ('setparams={0}' -f ($parts.ToArray() -join ':'))
}

function New-ExpectedHdrValidation {
    param([Parameter(Mandatory)][object]$HdrInfo)

    $transfer = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'Transfer' '')
    $primaries = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'Primaries' '')
    return [pscustomobject]@{
        Enabled = $true
        Transfer = $transfer
        Primaries = $primaries
        ColorSpace = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'ColorSpace' '')
        Range = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $HdrInfo 'Range' '')
        RequireTransfer = -not [string]::IsNullOrWhiteSpace($transfer)
        RequirePrimaries = -not [string]::IsNullOrWhiteSpace($primaries)
    }
}

function Get-VideoFilterPlan {
    param(
        [Parameter(Mandatory)][int]$Width,
        [Parameter(Mandatory)][int]$Height,
        [AllowEmptyString()][string]$SampleAspectRatio = '1:1',
        [AllowEmptyString()][string]$DisplayAspectRatio = '',
        [Parameter(Mandatory)][object]$HdrInfo
    )

    $target = Get-DownscaleTargetDimensions -Width $Width -Height $Height -SampleAspectRatio $SampleAspectRatio -DisplayAspectRatio $DisplayAspectRatio
    $needsResize = [bool]$target.Resize
    $needsSdr = ([bool]$HdrInfo.IsHdr -and $script:HdrPolicy -eq 'ConvertToSdr')
    $preserveHdr = ([bool]$HdrInfo.IsHdr -and $script:HdrPolicy -eq 'Preserve')
    $geometry = Get-ObjectPropertyValue $target 'Geometry' $null

    if ([bool]$HdrInfo.IsHdr) {
        $hdrText = "transfer=$($HdrInfo.Transfer), primaries=$($HdrInfo.Primaries), colorspace=$($HdrInfo.ColorSpace), mastering=$($HdrInfo.HasMasteringMetadata), cll=$($HdrInfo.HasContentLightMetadata)"
        switch ($script:HdrPolicy) {
            'Reject' {
                throw "Source HDR refusee par HdrPolicy=Reject ($hdrText)."
            }
            'ConvertToSdr' {
                Write-Warning "Source HDR detectee. Conversion HDR->SDR demandee via libplacebo ($hdrText)."
                if (-not $script:UseFixedCrf) {
                    Write-Warning "HdrPolicy=ConvertToSdr avec VMAF auto : verifier que ab-av1 applique le vfilter a la reference VMAF. CRF fixe recommande si le resultat VMAF ou visuel est incoherent."
                }
            }
            default {
                Write-Warning "Source HDR detectee. HdrPolicy=Preserve : pas de tonemapping SDR ($hdrText)."
            }
        }
    }

    if (-not $needsResize -and -not $needsSdr) {
        return [pscustomobject]@{
            FilterGraph = ''
            Method = 'none'
            Resize = $false
            Width = $Width
            Height = $Height
            OutputSar = [string](Get-ObjectPropertyValue $target 'OutputSar' 'preserve')
            SarNormalized = [bool](Get-ObjectPropertyValue $target 'SarNormalized' $false)
            ResizeReason = [string](Get-ObjectPropertyValue $target 'Reason' '')
            SourceWidth = $Width
            SourceHeight = $Height
            SampleAspectRatio = $SampleAspectRatio
            DisplayAspectRatio = $DisplayAspectRatio
            DisplayAspectRatioValue = Get-ObjectPropertyValue $geometry 'DisplayAspectRatioValue' $null
            DisplayAspectRatioSource = Get-ObjectPropertyValue $geometry 'DisplayAspectRatioSource' ''
            DisplayWidth = Get-ObjectPropertyValue $geometry 'DisplayWidth' $null
            DisplayHeight = Get-ObjectPropertyValue $geometry 'DisplayHeight' $null
            HdrAction = $script:HdrPolicy
            HdrSetParamsFilter = ''
        }
    }

    $outW = if ($needsResize) { [int]$target.Width } else { [int]$Width }
    $outH = if ($needsResize) { [int]$target.Height } else { [int]$Height }

    $setSdrParams = 'setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709:range=tv'
    $setHdrParams = if ($preserveHdr -and $needsResize) { New-HdrSetParamsFilter -HdrInfo $HdrInfo } else { '' }
    if ($preserveHdr -and $needsResize -and [string]::IsNullOrWhiteSpace($setHdrParams)) {
        Write-Warning "HdrPolicy=Preserve avec resize : aucun setparams HDR ajoute car les tags colorimetriques source sont absents ou unknown. La validation finale exigera au minimum color_transfer et color_primaries en sortie."
    }
    # Normaliser SAR uniquement quand le resize a deja compense l'anamorphose.
    $setSar = if ($needsResize -and [bool](Get-ObjectPropertyValue $target 'SarNormalized' $false)) { 'setsar=1' } else { '' }

    $filterParts = [System.Collections.Generic.List[string]]::new()
    $methodParts = [System.Collections.Generic.List[string]]::new()

    if ($needsSdr) {
        $libplaceboTonemap = 'libplacebo=colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv'
        $libplaceboFilter = "$libplaceboTonemap,$setSdrParams,format=$PixFormat"
        $libplaceboUsable = $false
        try {
            $libplaceboUsable = (Test-FFmpegFilterAvailable -FilterName 'libplacebo') -and
                                 (Test-FFmpegVideoFilterRuntime -FilterGraph $libplaceboFilter)
        } catch {
            Write-Warning ("Detection/test libplacebo impossible: {0}" -f $_.Exception.Message)
            $libplaceboUsable = $false
        }
        if (-not $libplaceboUsable) {
            throw "HdrPolicy=ConvertToSdr requiert libplacebo fonctionnel. Conversion SDR refusee pour eviter une sortie colorimetrique non maitrisee."
        }
        [void]$filterParts.Add($libplaceboTonemap)
        [void]$filterParts.Add($setSdrParams)
        [void]$methodParts.Add('libplacebo/tonemap')
    }

    if ($needsResize) {
        $zscaleFilter = "zscale=w=${outW}:h=${outH}:filter=spline36:dither=error_diffusion"
        $zscaleRuntimeFilterParts = [System.Collections.Generic.List[string]]::new()
        [void]$zscaleRuntimeFilterParts.Add($zscaleFilter)
        if (-not [string]::IsNullOrWhiteSpace($setHdrParams)) { [void]$zscaleRuntimeFilterParts.Add($setHdrParams) }
        if (-not [string]::IsNullOrWhiteSpace($setSar)) { [void]$zscaleRuntimeFilterParts.Add($setSar) }
        [void]$zscaleRuntimeFilterParts.Add("format=$PixFormat")
        $zscaleRuntimeFilter = ($zscaleRuntimeFilterParts.ToArray() -join ',')

        $zscaleUsable = $false
        try {
            $zscaleUsable = (Test-FFmpegFilterAvailable -FilterName 'zscale') -and
                            (Test-FFmpegVideoFilterRuntime -FilterGraph $zscaleRuntimeFilter)
        } catch {
            Write-Warning ("Detection/test zscale impossible: {0}" -f $_.Exception.Message)
            $zscaleUsable = $false
        }
        if (-not $zscaleUsable) {
            throw "Downscale requis mais zscale/spline36 est indisponible ou echoue au test runtime. Aucun fallback scale/lanczos n'est autorise."
        }

        [void]$filterParts.Add($zscaleFilter)
        if (-not [string]::IsNullOrWhiteSpace($setHdrParams)) { [void]$filterParts.Add($setHdrParams) }
        if (-not [string]::IsNullOrWhiteSpace($setSar)) { [void]$filterParts.Add($setSar) }
        [void]$methodParts.Add('zscale/spline36')
        if (-not [string]::IsNullOrWhiteSpace($setHdrParams)) { [void]$methodParts.Add('setparams/hdr') }
    }

    [void]$filterParts.Add("format=$PixFormat")
    $videoFilter = ($filterParts.ToArray() -join ',')
    $method = ($methodParts.ToArray() -join '+')

    return [pscustomobject]@{
        FilterGraph = $videoFilter
        Method = $method
        Resize = $needsResize
        Width = $outW
        Height = $outH
        OutputSar = [string](Get-ObjectPropertyValue $target 'OutputSar' 'preserve')
        SarNormalized = [bool](Get-ObjectPropertyValue $target 'SarNormalized' $false)
        ResizeReason = [string](Get-ObjectPropertyValue $target 'Reason' '')
        SourceWidth = $Width
        SourceHeight = $Height
        SampleAspectRatio = $SampleAspectRatio
        DisplayAspectRatio = $DisplayAspectRatio
        DisplayAspectRatioValue = Get-ObjectPropertyValue $geometry 'DisplayAspectRatioValue' $null
        DisplayAspectRatioSource = Get-ObjectPropertyValue $geometry 'DisplayAspectRatioSource' ''
        DisplayWidth = Get-ObjectPropertyValue $geometry 'DisplayWidth' $null
        DisplayHeight = Get-ObjectPropertyValue $geometry 'DisplayHeight' $null
        HdrAction = $script:HdrPolicy
        HdrSetParamsFilter = $setHdrParams
    }
}

function Get-MenuVideoFilterLayout {
    param(
        [AllowEmptyString()][string]$VideoFilter,
        [AllowNull()][object]$InteractiveFilters = $null
    )

    if ([string]::IsNullOrWhiteSpace($VideoFilter) -or ($InteractiveFilters -join ',') -cne $VideoFilter) { return }
    $denoise = [System.Collections.Generic.List[string]]::new()
    $color = [System.Collections.Generic.List[string]]::new()
    $sharpen = [System.Collections.Generic.List[string]]::new()
    foreach ($filter in $InteractiveFilters) {
        if ($filter -match '^hqdn3d=[0-9.:]+$') { [void]$denoise.Add($filter) }
        elseif ($filter -match '^vibrance=intensity=0\.(?:3|35)(?:,hue=s=1\.12)?$') { [void]$color.Add($filter) }
        elseif ($filter -match '^(?:cas=strength=0\.30|unsharp=5:5:0\.4:5:5:0\.4)$') { [void]$sharpen.Add($filter) }
        else { return }
    }
    return [pscustomobject]@{ Denoise=$denoise; Color=$color; Sharpen=$sharpen }
}

function Get-FilteredVideoGeometry {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$StreamMap,
        [Parameter(Mandatory)][string]$FilterGraph,
        [string]$LogDir = ''
    )

    $arguments = @('-hide_banner','-nostdin','-v','error','-i',$Path,'-map',$StreamMap,
        '-vf',$FilterGraph,'-frames:v','1','-c:v','wrapped_avframe','-f','framecrc','pipe:1')
    $run = Invoke-NativeCommandCaptured -FilePath 'ffmpeg' -ArgumentList $arguments -LogDir $LogDir `
        -StdOutFileName 'filter-geometry-framecrc.txt' -StdErrFileName 'filter-geometry-stderr.txt'
    if ($run.ExitCode -ne 0) {
        throw "Mesure de geometrie apres -VideoFilter en echec (FFmpeg $($run.ExitCode)) : $($run.StdErr)"
    }
    $dimensions = [regex]::Match($run.StdOut, '(?m)^#dimensions 0:\s*(\d+)x(\d+)\s*$')
    $sar = [regex]::Match($run.StdOut, '(?m)^#sar 0:\s*(\d+)/(\d+)\s*$')
    if (-not $dimensions.Success -or -not $sar.Success -or $run.StdOut -notmatch '(?m)^0,\s*[-\d]+,') {
        throw "Aucune image de geometrie mesurable apres -VideoFilter sur '$Path' (piste $StreamMap)."
    }
    return @{
        Width = [int]$dimensions.Groups[1].Value
        Height = [int]$dimensions.Groups[2].Value
        SampleAspectRatio = '{0}:{1}' -f $sar.Groups[1].Value,$sar.Groups[2].Value
    }
}

function Get-JobVideoFilterPlan {
    param(
        [Parameter(Mandatory)][object]$VideoStream,
        [Parameter(Mandatory)][object]$HdrInfo,
        [Parameter(Mandatory)][object]$FrameRatePlan,
        [string]$InputMatrixFilter,
        [string]$CustomFilterInputPath,
        [string]$StreamMap = '0:v:0',
        [string]$LogDir = ''
    )

    $prefixPlan = @{ InputMatrixFilter = $InputMatrixFilter; FilterGraph = '' }
    if ($CustomFilterInputPath) {
        # Mesurer exactement la chaine en amont du resize, y compris la cadence.
        $prefix = Join-VideoFilterGraph -VideoFilter $script:VideoFilter -FrameRatePlan $FrameRatePlan -FilterPlan $prefixPlan
        $geometry = Get-FilteredVideoGeometry -Path $CustomFilterInputPath -StreamMap $StreamMap -FilterGraph $prefix -LogDir $LogDir
    } else {
        $geometry = @{
            Width = [int](Get-ObjectPropertyValue $VideoStream 'width' 0)
            Height = [int](Get-ObjectPropertyValue $VideoStream 'height' 0)
            SampleAspectRatio = [string](Get-ObjectPropertyValue $VideoStream 'sample_aspect_ratio' '1:1')
            DisplayAspectRatio = [string](Get-ObjectPropertyValue $VideoStream 'display_aspect_ratio' '')
        }
    }
    $filterPlan = Get-VideoFilterPlan @geometry -HdrInfo $HdrInfo
    if ($InputMatrixFilter) { $filterPlan | Add-Member -NotePropertyName InputMatrixFilter -NotePropertyValue $InputMatrixFilter }
    $vfScale = Join-VideoFilterGraph -VideoFilter $script:VideoFilter -FrameRatePlan $FrameRatePlan -FilterPlan $filterPlan -InteractiveFilters $script:InteractiveSelectedFilters
    $filterPlan | Add-Member -NotePropertyName EffectiveFilterGraph -NotePropertyValue $vfScale

    $displayW = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $filterPlan 'DisplayWidth' $null)
    $displayH = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $filterPlan 'DisplayHeight' $null)
    $darValue = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $filterPlan 'DisplayAspectRatioValue' $null)
    $displayWText = if ($null -ne $displayW) { Format-NumberInvariant ([double]$displayW) } else { 'N/A' }
    $displayHText = if ($null -ne $displayH) { Format-NumberInvariant ([double]$displayH) } else { 'N/A' }
    $darText = if ($null -ne $darValue) { Format-NumberInvariant ([double]$darValue) } else { 'N/A' }
    Write-Host ("  geometrie video : coded={0}x{1} SAR={2} DAR_calc={3} display={4}x{5} ({6})" -f `
        $geometry.Width,$geometry.Height,$geometry.SampleAspectRatio,$darText,$displayWText,$displayHText,(Get-ObjectPropertyValue $filterPlan 'DisplayAspectRatioSource' '')) -ForegroundColor Cyan

    if ([bool]$filterPlan.Resize) {
        Write-Host ("  resize obligatoire : affichage {0}x{1} -> {2}x{3}, SAR sortie={4} [{5}] ({6})" -f `
            $displayWText,$displayHText,$filterPlan.Width,$filterPlan.Height,$filterPlan.OutputSar,$filterPlan.Method,$filterPlan.ResizeReason) -ForegroundColor DarkYellow
        if (-not [string]::IsNullOrWhiteSpace($script:VideoFilter)) {
            Write-Host ("  filtre video additionnel : {0}" -f $script:VideoFilter) -ForegroundColor DarkYellow
        }
    } elseif (-not [string]::IsNullOrWhiteSpace($vfScale)) {
        Write-Host ("  resize : non ({0}); SAR sortie={1}" -f $filterPlan.ResizeReason,$filterPlan.OutputSar) -ForegroundColor DarkGray
        Write-Host ("  filtre video : {0} [{1}]" -f $vfScale,$filterPlan.Method) -ForegroundColor DarkYellow
    } elseif ($geometry.Width -gt 0) {
        Write-Host ("  resize : non ({0}); sortie codee={1}x{2}; SAR conservee" -f $filterPlan.ResizeReason,$geometry.Width,$geometry.Height) -ForegroundColor DarkGray
        if (-not [string]::IsNullOrWhiteSpace($script:VideoFilter)) {
            Write-Host ("  filtre video : {0}" -f $script:VideoFilter) -ForegroundColor DarkYellow
        }
    }
    Write-JobJsonLog -LogDir $LogDir -FileName 'video-filter-plan.json' -Object $filterPlan
    return $filterPlan
}

function Join-VideoFilterGraph {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$VideoFilter,
        [Parameter(Mandatory)][object]$FrameRatePlan,
        [Parameter(Mandatory)][object]$FilterPlan,
        [AllowNull()][object]$InteractiveFilters = $null
    )

    $parts = [System.Collections.Generic.List[string]]::new()
    $menu = Get-MenuVideoFilterLayout $VideoFilter $InteractiveFilters
    $inputMatrixFilter = [string](Get-ObjectPropertyValue $FilterPlan 'InputMatrixFilter' '')
    if ($inputMatrixFilter) { [void]$parts.Add($inputMatrixFilter) }

    # Une chaine libre reste opaque : ne pas decouper ses expressions/virgules echappees.
    if ($menu) { $parts.AddRange($menu.Denoise.ToArray()) }
    if ($FrameRatePlan.Enabled) { [void]$parts.Add([string]$FrameRatePlan.FilterGraph) }
    if (-not $menu -and -not [string]::IsNullOrWhiteSpace($VideoFilter)) { [void]$parts.Add($VideoFilter) }
    $automatic = [string]$FilterPlan.FilterGraph
    if (-not [string]::IsNullOrWhiteSpace($automatic)) { [void]$parts.Add($automatic) }
    if ($menu) {
        # Imposer la precision de travail avant les conversions RGB/YUV des couleurs.
        $automaticSetsFormat = $automatic -ceq "format=$PixFormat" -or $automatic.EndsWith(",format=$PixFormat", [StringComparison]::Ordinal)
        if ($menu.Color.Count -gt 0 -and -not $automaticSetsFormat) {
            [void]$parts.Add("format=$PixFormat")
        }
        $parts.AddRange($menu.Color.ToArray())
        $parts.AddRange($menu.Sharpen.ToArray())
        if ($menu.Color.Count -gt 0 -or $menu.Sharpen.Count -gt 0 -or -not $automaticSetsFormat) {
            [void]$parts.Add("format=$PixFormat")
        }
    }
    return ($parts.ToArray() -join ',')
}

function Get-ObjectPropertyValue {
    param(
        [AllowNull()]
        $Object,

        [Parameter(Mandatory)]
        [string]$Name,

        [AllowNull()]
        $Default = $null
    )

    if ($null -eq $Object) {
        return $Default
    }

    if ($Object -is [System.Collections.IDictionary]) {
        $dictionary = [System.Collections.IDictionary]$Object
        if ($dictionary.Contains($Name) -and $null -ne $dictionary[$Name]) {
            return $dictionary[$Name]
        }
        return $Default
    }

    $property = $Object.PSObject.Properties.Match($Name)

    if (
        $property.Count -eq 0 -or
        $null -eq $property[0].Value
    ) {
        return $Default
    }

    return $property[0].Value
}

function ConvertTo-LowerText { param([AllowNull()]$Value)
    if ($null -eq $Value) { return '' }
    return ([string]$Value).Trim().ToLowerInvariant()
}

function ConvertTo-NullableDoubleInvariant {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'N/A') { return $null }

    $d = 0.0
    if ([double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) {
        return $d
    }

    return $null
}

function ConvertFrom-FFprobeDurationText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'N/A') { return $null }

    $direct = ConvertTo-NullableDoubleInvariant $text
    if ($null -ne $direct) { return $direct }

    $m = [regex]::Match($text, '^(?<h>\d+):(?<m>\d{2}):(?<s>\d{2}(?:\.\d+)?)$')
    if ($m.Success) {
        $h = [int]$m.Groups['h'].Value
        $mn = [int]$m.Groups['m'].Value
        $sec = [double]::Parse($m.Groups['s'].Value, [System.Globalization.CultureInfo]::InvariantCulture)
        return ([double]($h * 3600 + $mn * 60) + $sec)
    }

    return $null
}

function Format-SecondsInvariant {
    param([Parameter(Mandatory)][double]$Seconds)

    return $Seconds.ToString('0.######', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-StreamStartTimeSeconds {
    param([Parameter(Mandatory)][object]$Stream)

    $start = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Stream 'start_time' $null)
    if ($null -ne $start) { return [double]$start }

    # Certains conteneurs n'exposent pas start_time par stream. Dans ce cas,
    # on considere 0 comme base de travail, mais le plan de sync indiquera que
    # la valeur n'etait pas explicite.
    return 0.0
}

function Get-StreamDurationInfo {
    <#
    .SYNOPSIS
        Extrait la duree d'un flux ffprobe en priorisant tags.DURATION (Matroska/mkvmerge),
        avec repli sur stream.duration puis format.duration.
    #>
    param(
        [Parameter(Mandatory)][object]$Stream,
        [AllowNull()][object]$Format = $null
    )

    # 1. Priorite 1 : tags.DURATION (tag Matroska precis de piste)
    $tags = Get-ObjectPropertyValue $Stream 'tags' $null
    if ($null -ne $tags) {
        foreach ($tagName in @('DURATION','duration','DURATION-eng','duration-eng')) {
            $duration = ConvertFrom-FFprobeDurationText (Get-ObjectPropertyValue $tags $tagName $null)
            if ($null -ne $duration -and [double]$duration -gt 0) {
                return [pscustomobject]@{
                    Seconds = [double]$duration
                    Source = "stream.tags.$tagName"
                }
            }
        }
        # Recherche insensible a la casse dans tous les tags
        if ($tags -is [System.Management.Automation.PSCustomObject] -or $tags -is [System.Collections.IDictionary]) {
            $props = if ($tags -is [System.Management.Automation.PSCustomObject]) { $tags.PSObject.Properties } else { $tags.Keys }
            foreach ($p in $props) {
                $pName = if ($tags -is [System.Management.Automation.PSCustomObject]) { $p.Name } else { $p }
                if ($pName -match 'duration' -and $pName -notmatch 'source_duration') {
                    $val = if ($tags -is [System.Management.Automation.PSCustomObject]) { $p.Value } else { $tags[$p] }
                    $duration = ConvertFrom-FFprobeDurationText $val
                    if ($null -ne $duration -and [double]$duration -gt 0) {
                        return [pscustomobject]@{
                            Seconds = [double]$duration
                            Source = "stream.tags.$pName"
                        }
                    }
                }
            }
        }
    }

    # 2. Priorite 2 : stream.duration
    $duration = ConvertFrom-FFprobeDurationText (Get-ObjectPropertyValue $Stream 'duration' $null)
    if ($null -ne $duration -and [double]$duration -gt 0) {
        return [pscustomobject]@{
            Seconds = [double]$duration
            Source = 'stream.duration'
        }
    }

    # 3. Repli : format.duration (duree globale du conteneur)
    if ($null -ne $Format) {
        $duration = ConvertFrom-FFprobeDurationText (Get-ObjectPropertyValue $Format 'duration' $null)
        if ($null -ne $duration -and [double]$duration -gt 0) {
            return [pscustomobject]@{
                Seconds = [double]$duration
                Source = 'format.duration'
            }
        }
    }

    return [pscustomobject]@{
        Seconds = $null
        Source = 'unavailable'
    }
}

function Get-StreamDurationSeconds {
    param(
        [Parameter(Mandatory)][object]$Stream,
        [AllowNull()][object]$Format = $null
    )

    $info = Get-StreamDurationInfo -Stream $Stream -Format $Format
    return $info.Seconds
}

function Get-VideoDurationInfo {
    param(
        [Parameter(Mandatory)][object]$Stream,
        [AllowNull()][object]$Format = $null
    )

    return (Get-StreamDurationInfo -Stream $Stream -Format $Format)
}

function Get-AudioDurationInfo {
    param(
        [Parameter(Mandatory)][object]$Stream,
        [AllowNull()][object]$Format = $null
    )

    return (Get-StreamDurationInfo -Stream $Stream -Format $Format)
}

function Get-SourceStreamSpanInfo {
    param(
        [Parameter(Mandatory)][object]$Stream,
        [AllowNull()][object]$Format = $null,
        [Parameter(Mandatory)][double]$StartTimeSeconds,
        [AllowEmptyString()][string]$SourcePath = '',
        [AllowEmptyString()][string]$LogDir = ''
    )

    $raw = Get-StreamDurationInfo -Stream $Stream -Format $Format
    $seconds = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $raw 'Seconds' $null)
    $rawSource = [string](Get-ObjectPropertyValue $raw 'Source' '')
    $info = [pscustomobject]@{
        Seconds = $seconds
        Source = $rawSource
        RawSeconds = $seconds
        RawSource = $rawSource
        StartTimeSeconds = $StartTimeSeconds
        EndTimeSeconds = $seconds
    }
    # La duree globale du conteneur peut suivre la video et masquer une piste audio plus courte.
    $needsAudioEnd = $rawSource -eq 'format.duration' -and
        (Get-ObjectPropertyValue $Stream 'codec_type' '') -eq 'audio' -and
        -not [string]::IsNullOrWhiteSpace($SourcePath)
    if ([Math]::Abs($StartTimeSeconds) -le 0.000001 -and -not $needsAudioEnd) { return $info }
    if ($null -eq $seconds -or -not [double]::IsFinite([double]$seconds) -or $seconds -le 0 -or
        [string]::IsNullOrWhiteSpace($SourcePath)) {
        throw "Duree de piste decalee invérifiable : fin FFprobe requise pour $SourcePath."
    }

    # DURATION de mkvmerge peut etre une duree, celui de FFmpeg une fin de timeline.
    # Mesurer la fin evite de retirer deux fois l'offset. Lire toutes les pistes
    # permet de detecter le plafond de paquets sans le confondre avec EOF.
    $index = [int](Get-ObjectPropertyValue $Stream 'index' -1)
    if ($index -lt 0) { throw 'Index absent pour la verification de fin de piste.' }
    $maxPackets = 32768
    $seek = [Math]::Max(0.0, [double]$seconds + [Math]::Min(0.0, $StartTimeSeconds) - 60.0)
    $interval = '{0}%+#{1}' -f (Format-SecondsInvariant $seek), $maxPackets
    $args = @('-v','error','-read_intervals',$interval,'-show_packets',
        '-show_entries','packet=stream_index,pts_time,duration_time:packet_side_data=discard_padding',
        '-of','json',$SourcePath)
    $name = "source-span-stream-$index"
    Write-CommandLog -LogDir $LogDir -FileName "command-$name.txt" -Command ffprobe -ArgumentList $args
    try {
        $probe = Invoke-JsonCommand -FilePath ffprobe -ArgumentList $args -TimeoutSeconds 120
        $packets = @(Get-ObjectPropertyValue $probe 'packets' @())
        if ($packets.Count -ge $maxPackets) {
            throw "Fin de piste #$index non verifiee : plafond de $maxPackets paquets atteint avant EOF."
        }
        $end = $null
        $rate = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Stream 'sample_rate' $null)
        foreach ($packet in $packets) {
            if ([int](Get-ObjectPropertyValue $packet 'stream_index' -1) -ne $index) { continue }
            $pts = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $packet 'pts_time' $null)
            $duration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $packet 'duration_time' $null)
            if ($null -eq $pts -or $null -eq $duration -or $duration -le 0) { continue }
            $packetEnd = [double]$pts + [double]$duration
            if ($null -ne $rate -and $rate -gt 0) {
                foreach ($side in @(Get-ObjectPropertyValue $packet 'side_data_list' @())) {
                    $padding = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $side 'discard_padding' $null)
                    if ($null -ne $padding -and $padding -gt 0) { $packetEnd -= $padding / $rate }
                }
            }
            if ([double]::IsFinite($packetEnd) -and ($null -eq $end -or $packetEnd -gt $end)) { $end = $packetEnd }
        }
        if ($null -eq $end -or $end -le $StartTimeSeconds) {
            throw "Fin reelle de piste #$index introuvable : duree source non verifiable pour $SourcePath."
        }
        $info.Seconds = [Math]::Round([double]$end - $StartTimeSeconds, 6)
        $info.EndTimeSeconds = [Math]::Round([double]$end, 6)
        $info.Source = 'ffprobe.packets.end-minus-start'
        Write-JobJsonLog -LogDir $LogDir -FileName "$name.json" -Object ([ordered]@{
            StreamIndex = $index; SeekSeconds = $seek; PacketsRead = $packets.Count
            DurationBasis = 'Span'; Duration = $info
        })
    } catch {
        Write-JobTextLog -LogDir $LogDir -FileName "$name-error.txt" -Content $_.Exception.Message
        if ($needsAudioEnd -and [Math]::Abs($StartTimeSeconds) -le 0.000001) {
            Write-Warning "Fin de piste audio #$index non verifiee. Repli sur la duree du conteneur : $($_.Exception.Message)"
            return $info
        }
        throw
    }
    return $info
}

function New-VmafSamplingPlan {
    param(
        [Parameter(Mandatory)][object]$VideoStream,
        [AllowNull()][object]$Format = $null
    )

    $duration = Get-StreamDurationSeconds -Stream $VideoStream -Format $Format
    $durationMinutes = if ($null -ne $duration -and [double]$duration -gt 0) { [double]$duration / 60.0 } else { $null }

    if ($Samples -gt 0) {
        return [pscustomobject]@{
            Mode = 'ManualSamples'
            Samples = [int]$Samples
            SampleEvery = ''
            MinSamples = [int]$MinSamples
            SampleDuration = $SampleDuration
            DurationSeconds = $duration
            DurationMinutes = $durationMinutes
            Reason = 'Samples explicite'
        }
    }

    if ($script:SampleEveryExplicit) {
        return [pscustomobject]@{
            Mode = 'ManualSampleEvery'
            Samples = $null
            SampleEvery = $SampleEvery
            MinSamples = [int]$MinSamples
            SampleDuration = $SampleDuration
            DurationSeconds = $duration
            DurationMinutes = $durationMinutes
            Reason = 'SampleEvery explicite'
        }
    }

    $autoSamples = [int]$MinSamples
    $reason = 'duree indisponible, fallback MinSamples'

    if ($null -ne $duration -and [double]$duration -gt 0) {
        $durationSeconds = [double]$duration
        $thresholdToleranceSeconds = 1.0
        if ($durationSeconds -le (25.0 * 60.0 + $thresholdToleranceSeconds)) {
            $autoSamples = 8
            $reason = 'anime / episode court <= 25 min'
        } elseif ($durationSeconds -le (60.0 * 60.0 + $thresholdToleranceSeconds)) {
            $autoSamples = 12
            $reason = 'serie <= 60 min'
        } elseif ($durationSeconds -le (120.0 * 60.0 + $thresholdToleranceSeconds)) {
            $autoSamples = 18
            $reason = 'film standard <= 120 min'
        } elseif ($durationSeconds -le (180.0 * 60.0 + $thresholdToleranceSeconds)) {
            $autoSamples = 24
            $reason = 'film long <= 180 min'
        } else {
            $autoSamples = 30
            $reason = 'tres long metrage > 180 min'
        }
    }

    return [pscustomobject]@{
        Mode = 'AutoDurationSamples'
        Samples = [int]$autoSamples
        SampleEvery = ''
        MinSamples = [int]$MinSamples
        SampleDuration = $SampleDuration
        DurationSeconds = $duration
        DurationMinutes = $durationMinutes
        Reason = $reason
    }
}

function ConvertFrom-FrameRateText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq '0/0' -or $text -eq 'N/A') { return $null }

    $m = [regex]::Match($text, '^(?<num>\d+(?:\.\d+)?)/(?<den>\d+(?:\.\d+)?)$')
    if ($m.Success) {
        $num = [double]::Parse($m.Groups['num'].Value, [System.Globalization.CultureInfo]::InvariantCulture)
        $den = [double]::Parse($m.Groups['den'].Value, [System.Globalization.CultureInfo]::InvariantCulture)
        if ($den -le 0) { return $null }
        return ($num / $den)
    }

    return (ConvertTo-NullableDoubleInvariant $text)
}

function Get-VideoFrameRateInfo {
    param([Parameter(Mandatory)][object]$VideoStream)

    $avgText = [string](Get-ObjectPropertyValue $VideoStream 'avg_frame_rate' '')
    $rText   = [string](Get-ObjectPropertyValue $VideoStream 'r_frame_rate' '')
    $avg     = ConvertFrom-FrameRateText $avgText
    $r       = ConvertFrom-FrameRateText $rText

    $fps = $null
    $source = ''
    if ($null -ne $avg -and $avg -gt 0.5 -and $avg -lt 240.0) {
        $fps = [double]$avg
        $source = 'avg_frame_rate'
    } elseif ($null -ne $r -and $r -gt 0.5 -and $r -lt 240.0) {
        $fps = [double]$r
        $source = 'r_frame_rate'
    } else {
        $fps = 24.0
        $source = 'fallback_24fps'
        Write-Warning "Impossible de determiner le FPS source (avg_frame_rate='$avgText', r_frame_rate='$rText'). Utilisation du fallback 24 fps."
    }

    return [pscustomobject]@{
        Fps = [Math]::Round([double]$fps, 6)
        Source = $source
        AvgFrameRate = $avgText
        RFrameRate = $rText
        Assumed = ($source -eq 'fallback_24fps')
    }
}

function Get-OutputFrameRatePlan {
    param(
        [Parameter(Mandatory)][object]$VideoStream,
        [ValidateSet('Preserve','Limit30')][string]$Policy = 'Preserve'
    )

    $source = Get-VideoFrameRateInfo -VideoStream $VideoStream
    $sourceFps = [double]$source.Fps
    $plan = [pscustomobject]@{
        Enabled = $false
        Policy = $Policy
        SourceFps = $sourceFps
        TargetFps = $sourceFps
        TargetRateText = ''
        FilterGraph = ''
        Reason = 'Cadence source preservee'
    }
    if ($Policy -eq 'Preserve' -or $sourceFps -le 30.0) { return $plan }

    $fieldOrder = [string](Get-ObjectPropertyValue $VideoStream 'field_order' '')
    if ($fieldOrder -notin @('','unknown','progressive')) {
        $plan.Reason = "Cadence preservee : source entrelacee ($fieldOrder)"
        return $plan
    }
    $avg = ConvertFrom-FrameRateText (Get-ObjectPropertyValue $VideoStream 'avg_frame_rate' '')
    $nominal = ConvertFrom-FrameRateText (Get-ObjectPropertyValue $VideoStream 'r_frame_rate' '')
    if ($null -eq $avg -or $null -eq $nominal -or [Math]::Abs([double]$avg - [double]$nominal) -gt 0.1) {
        $plan.Reason = 'Cadence preservee : frequences moyennes et nominales incoherentes'
        return $plan
    }

    $factor = [int][Math]::Ceiling($sourceFps / 30.0)
    $dividedFps = $sourceFps / $factor
    if ($dividedFps -lt 23.5) {
        $targetRate = '30'
        $targetFps = 30.0
        $reason = 'Plafond 30 i/s : division reguliere inferieure a 24 i/s'
    } else {
        $canonical = @(
            @{ Rate='24000/1001'; Fps=(24000.0 / 1001.0) },
            @{ Rate='24'; Fps=24.0 },
            @{ Rate='25'; Fps=25.0 },
            @{ Rate='30000/1001'; Fps=(30000.0 / 1001.0) },
            @{ Rate='30'; Fps=30.0 }
        ) | Sort-Object { [Math]::Abs($_.Fps - $dividedFps) }
        if ([Math]::Abs($canonical[0].Fps - $dividedFps) -le 0.01) {
            $targetRate = [string]$canonical[0].Rate
            $targetFps = [double]$canonical[0].Fps
        } else {
            $rateText = [string](Get-ObjectPropertyValue $VideoStream 'avg_frame_rate' '')
            if ($rateText -match '^(?<num>\d+)/(?<den>\d+)$') {
                $targetRate = '{0}/{1}' -f $Matches.num, ([long]$Matches.den * $factor)
            } else {
                $targetRate = $dividedFps.ToString('0.######', [System.Globalization.CultureInfo]::InvariantCulture)
            }
            $targetFps = $dividedFps
        }
        $reason = "Division reguliere par $factor"
    }
    $plan.Enabled = $true
    $plan.TargetFps = $targetFps
    $plan.TargetRateText = $targetRate
    $plan.FilterGraph = "fps=$targetRate"
    $plan.Reason = $reason
    return $plan
}

function Get-AutoGopPlan {
    param(
        [Parameter(Mandatory)][object]$VideoStream,
        [AllowNull()][object]$Format = $null,
        [double]$EffectiveFps = 0.0
    )

    $fpsInfo = Get-VideoFrameRateInfo -VideoStream $VideoStream
    if ($EffectiveFps -gt 0.0) {
        $fpsInfo.Fps = $EffectiveFps
        $fpsInfo.Source = 'output-frame-rate-plan'
        $fpsInfo.Assumed = $false
    }
    $duration = Get-StreamDurationSeconds -Stream $VideoStream -Format $Format

    if ($GopMode -eq 'Off') {
        return [pscustomobject]@{
            Enabled = $false
            Mode = 'Off'
            Frames = 0
            TargetSeconds = $null
            MinFrames = $GopMinFrames
            MaxFrames = $GopMaxFrames
            Fps = $fpsInfo.Fps
            FpsSource = $fpsInfo.Source
            DurationSeconds = $duration
            Reason = 'GOP automatique desactive'
            EncArgument = ''
        }
    }

    $targetSeconds = 10.0
    $reason = 'long-form film/episode'
    if ($null -ne $duration) {
        if ([double]$duration -le 300.0) {
            $targetSeconds = 4.0
            $reason = 'source courte <= 5 min'
        } elseif ([double]$duration -le 2700.0) {
            $targetSeconds = 8.0
            $reason = 'episode / programme moyen <= 45 min'
        } else {
            $targetSeconds = 10.0
            $reason = 'film / programme long > 45 min'
        }
    } else {
        $targetSeconds = 10.0
        $reason = 'duree source indisponible, profil long prudent'
    }

    # --- Compatibilite decodeur hardware (Fire TV, etc.) ---
    # Pour du contenu haute frequence (>30 fps), on reduit le GOP cible
    # afin de garantir des keyframes plus frequentes. Les decodeurs hardware
    # ont besoin de keyframes rapprochees pour le seek sans artefacts de mosaique.
    $highFpsThreshold = 30.0
    $highFpsMaxTargetSeconds = 4.0
    if ([double]$fpsInfo.Fps -gt $highFpsThreshold -and $targetSeconds -gt $highFpsMaxTargetSeconds) {
        $originalTarget = $targetSeconds
        $targetSeconds = $highFpsMaxTargetSeconds
        $reason = ('{0}, reduit {1}s -> {2}s (fps={3} > {4})' -f $reason, $originalTarget, $targetSeconds, [Math]::Round($fpsInfo.Fps, 2), $highFpsThreshold)
    }

    $frames = 0
    $mode = 'Auto'
    if ($GopFrames -gt 0) {
        $frames = $GopFrames
        $mode = 'Manual'
        $reason = 'override manuel GopFrames'
    } else {
        $frames = [int][Math]::Round(([double]$fpsInfo.Fps * $targetSeconds), [System.MidpointRounding]::AwayFromZero)
        if ($frames -lt $GopMinFrames) { $frames = $GopMinFrames }
        if ($frames -gt $GopMaxFrames) { $frames = $GopMaxFrames }
    }

    return [pscustomobject]@{
        Enabled = $true
        Mode = $mode
        Frames = $frames
        TargetSeconds = $targetSeconds
        MinFrames = $GopMinFrames
        MaxFrames = $GopMaxFrames
        Fps = $fpsInfo.Fps
        FpsSource = $fpsInfo.Source
        AvgFrameRate = $fpsInfo.AvgFrameRate
        RFrameRate = $fpsInfo.RFrameRate
        FpsAssumed = $fpsInfo.Assumed
        DurationSeconds = $duration
        Reason = $reason
        EncArgument = ("g={0}" -f $frames)
    }
}


function Get-SourceStreamPresentationStart {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][object]$Stream,
        [AllowEmptyString()][string]$LogDir = ''
    )
    $index = [int](Get-ObjectPropertyValue $Stream 'index' -1)
    if ($index -lt 0) { throw 'Index de piste absent pour la verification du debut audio/video.' }
    $type = [string](Get-ObjectPropertyValue $Stream 'codec_type' '')
    $probeArgs = @('-v','error','-select_streams',([string]$index))
    if ($type -eq 'video') {
        # Le premier paquet en ordre de decodage peut preceder une image B en presentation.
        $probeArgs += @('-read_intervals','%+#16','-show_frames','-show_entries','frame=best_effort_timestamp_time')
    } elseif ($type -eq 'audio') {
        $probeArgs += @('-read_intervals','%+#1','-show_packets','-show_entries','packet=pts_time:packet_side_data=side_data_type,skip_samples')
    } else { throw "Type de piste non pris en charge pour la synchronisation : $type" }
    $probeArgs += @('-of','json',$SourcePath)
    $name = "source-start-stream-$index"
    Write-CommandLog -LogDir $LogDir -FileName "command-$name.txt" -Command ffprobe -ArgumentList $probeArgs
    # Le lecteur JSON dedie preserve l'ordre exact des lignes de ffprobe.
    try {
        $probe = Invoke-JsonCommand -FilePath ffprobe -ArgumentList $probeArgs
        Write-JobJsonLog -LogDir $LogDir -FileName "$name-stdout.json" -Object $probe
    } catch {
        Write-JobTextLog -LogDir $LogDir -FileName "$name-error.txt" -Content $_.Exception.Message
        throw
    }
    $start = $null
    if ($type -eq 'video') {
        for ($attempt = 0; $attempt -lt 2; $attempt++) {
            $values = @(foreach ($frame in @(Get-ObjectPropertyValue $probe 'frames' @())) {
                $value = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $frame 'best_effort_timestamp_time' $null)
                if ($null -ne $value) { $value }
            })
            if ($values.Count) {
                $start = [double]($values | Measure-Object -Minimum).Minimum
                break
            }
            if ($attempt -eq 1) { break }

            # Un GOP initial incomplet peut ne produire aucune image dans les 16 premiers paquets.
            Write-Warning "Aucune image horodatee dans les 16 premiers paquets de la piste #$index : recherche etendue aux 30 premieres secondes."
            $intervalIndex = [Array]::IndexOf($probeArgs, '-read_intervals') + 1
            $probeArgs[$intervalIndex] = '%+30'
            $extendedName = "$name-extended"
            Write-CommandLog -LogDir $LogDir -FileName "command-$extendedName.txt" -Command ffprobe -ArgumentList $probeArgs
            try {
                $probe = Invoke-JsonCommand -FilePath ffprobe -ArgumentList $probeArgs
                Write-JobJsonLog -LogDir $LogDir -FileName "$extendedName-stdout.json" -Object $probe
            } catch {
                Write-JobTextLog -LogDir $LogDir -FileName "$extendedName-error.txt" -Content $_.Exception.Message
                throw
            }
        }
    } else {
        $packets = @(Get-ObjectPropertyValue $probe 'packets' @())
        if ($packets.Count) {
            $start = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $packets[0] 'pts_time' $null)
            $rate = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Stream 'sample_rate' $null)
            foreach ($side in @(Get-ObjectPropertyValue $packets[0] 'side_data_list' @())) {
                $skip = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $side 'skip_samples' $null)
                if ($null -ne $start -and $null -ne $skip -and $skip -gt 0 -and $null -ne $rate -and $rate -gt 0) { $start += $skip / $rate }
            }
        }
    }
    if ($null -eq $start -or -not [double]::IsFinite([double]$start)) {
        throw "Debut reel de piste #$index introuvable : synchronisation non verifiable pour $SourcePath."
    }
    return [double]$start
}

function Get-AudioSyncPlan {
    param(
        [Parameter(Mandatory)][object]$VideoStream,
        [Parameter(Mandatory)][object]$AudioStream,
        [AllowNull()][object]$Format = $null,
        [AllowEmptyString()][string]$SourcePath = '',
        [AllowEmptyString()][string]$LogDir = ''
    )

    $videoStart = Get-StreamStartTimeSeconds -Stream $VideoStream
    $audioStart = Get-StreamStartTimeSeconds -Stream $AudioStream
    if (-not [string]::IsNullOrWhiteSpace($SourcePath)) {
        $videoStart = Get-SourceStreamPresentationStart -SourcePath $SourcePath -Stream $VideoStream -LogDir $LogDir
        $audioStart = Get-SourceStreamPresentationStart -SourcePath $SourcePath -Stream $AudioStream -LogDir $LogDir
    }
    $sourceOffset = [Math]::Round(([double]$audioStart - [double]$videoStart), 6)
    $manualOffset = [Math]::Round(([double]$AudioDelayMs / 1000.0), 6)

    $effectiveOffset = 0.0
    switch ($script:AudioSyncPolicy) {
        'NormalizeToZero' {
            $effectiveOffset = $manualOffset
        }
        default {
            $effectiveOffset = [Math]::Round(($sourceOffset + $manualOffset), 6)
        }
    }

    if ($script:AudioSyncPolicy -eq 'Strict' -and [Math]::Abs($sourceOffset) -gt $MaxAllowedSourceAvOffsetSeconds) {
        throw ("Offset audio/video source trop eleve en mode Strict : {0}s > {1}s. videoStart={2}s audioStart={3}s" -f `
            (Format-SecondsInvariant ([Math]::Abs($sourceOffset))),
            (Format-SecondsInvariant $MaxAllowedSourceAvOffsetSeconds),
            (Format-SecondsInvariant $videoStart),
            (Format-SecondsInvariant $audioStart))
    }

    if ($script:AudioSyncPolicy -eq 'PreserveSourceOffset' -and [Math]::Abs($sourceOffset) -gt $MaxAllowedSourceAvOffsetSeconds) {
        Write-Warning ("Offset audio/video source eleve : {0}s. Le script le preserve. Verifier la source si la sync semble deja mauvaise." -f (Format-SecondsInvariant $sourceOffset))
    }

    $action = 'none'
    $delayMs = 0
    $trimStart = 0.0

    if ($effectiveOffset -ge 0.001) {
        $action = 'delay-audio'
        $delayMs = [int][Math]::Round($effectiveOffset * 1000.0)
    } elseif ($effectiveOffset -le -0.001) {
        $action = 'trim-audio'
        $trimStart = [Math]::Round((-1.0 * $effectiveOffset), 6)
    }

    $videoDurationInfo = Get-SourceStreamSpanInfo -Stream $VideoStream -Format $Format -StartTimeSeconds $videoStart -SourcePath $SourcePath -LogDir $LogDir
    $videoDuration = Get-ObjectPropertyValue $videoDurationInfo 'Seconds' $null
    $audioDurationInfo = Get-SourceStreamSpanInfo -Stream $AudioStream -Format $Format -StartTimeSeconds $audioStart -SourcePath $SourcePath -LogDir $LogDir
    $audioDuration = Get-ObjectPropertyValue $audioDurationInfo 'Seconds' $null

    return [pscustomobject]@{
        Policy = $script:AudioSyncPolicy
        VideoStartTimeSeconds = [Math]::Round($videoStart, 6)
        AudioStartTimeSeconds = [Math]::Round($audioStart, 6)
        StartTimeSource = if ([string]::IsNullOrWhiteSpace($SourcePath)) { 'stream.start_time' } else { 'ffprobe.frames/packets' }
        SourceOffsetSeconds = $sourceOffset
        ManualDelayMs = $AudioDelayMs
        ManualDelaySeconds = $manualOffset
        EffectiveOffsetSeconds = [Math]::Round($effectiveOffset, 6)
        Action = $action
        DelayMs = $delayMs
        TrimStartSeconds = $trimStart
        MaxAllowedSourceAvOffsetSeconds = $MaxAllowedSourceAvOffsetSeconds
        SyncToleranceSeconds = $SyncToleranceSeconds
        SourceVideoDurationSeconds = $videoDuration
        SourceVideoDurationSource = [string](Get-ObjectPropertyValue $videoDurationInfo 'Source' '')
        SourceVideoDurationBasis = 'Span'
        SourceVideoDurationRawSeconds = $videoDurationInfo.RawSeconds
        SourceVideoDurationRawSource = $videoDurationInfo.RawSource
        SourceAudioDurationSeconds = $audioDuration
        SourceAudioDurationSource = [string](Get-ObjectPropertyValue $audioDurationInfo 'Source' '')
        SourceAudioDurationBasis = 'Span'
        SourceAudioDurationRawSeconds = $audioDurationInfo.RawSeconds
        SourceAudioDurationRawSource = $audioDurationInfo.RawSource
    }
}

function Update-AudioSyncPlanSourceVideoDurationFromVideoOnly {
    param(
        [Parameter(Mandatory)]$SyncPlan,
        [Parameter(Mandatory)][string]$VideoOnlyPath,
        [AllowEmptyString()][string]$LogDir = ''
    )

    if (-not (Test-Path -LiteralPath $VideoOnlyPath -PathType Leaf)) {
        Write-Warning "Correction duree video source impossible : video-only introuvable : $VideoOnlyPath"
        return $SyncPlan
    }

    try {
        $probe = Get-FFprobeJsonCached -Path $VideoOnlyPath
        Write-JobJsonLog -LogDir $LogDir -FileName 'probe-source-video-only.json' -Object $probe
    } catch {
        Write-Warning "Correction duree video source ignoree : ffprobe video-only impossible ($($_.Exception.Message))"
        return $SyncPlan
    }

    $streams = @(Get-ObjectPropertyValue $probe 'streams' @())
    $videoStreams = @($streams | Where-Object {
        (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' -and
        [int](Get-ObjectPropertyValue (Get-ObjectPropertyValue $_ 'disposition' $null) 'attached_pic' 0) -eq 0
    })
    if ($videoStreams.Count -lt 1) {
        Write-Warning "Correction duree video source ignoree : aucun stream video dans le video-only."
        return $SyncPlan
    }

    $videoOnlyStream = $videoStreams | Select-Object -First 1
    $videoOnlyStart = Get-StreamStartTimeSeconds -Stream $videoOnlyStream
    if ([Math]::Abs([double](Get-ObjectPropertyValue $SyncPlan 'VideoStartTimeSeconds' 0.0)) -gt 0.000001) {
        $videoOnlyLogDir = if ([string]::IsNullOrWhiteSpace($LogDir)) { '' } else { Join-Path $LogDir 'video-only-sync' }
        $videoOnlyStart = Get-SourceStreamPresentationStart -SourcePath $VideoOnlyPath -Stream $videoOnlyStream -LogDir $videoOnlyLogDir
    }
    $videoOnlyDurationInfo = Get-SourceStreamSpanInfo -Stream $videoOnlyStream -Format (Get-ObjectPropertyValue $probe 'format' $null) -StartTimeSeconds $videoOnlyStart -SourcePath $VideoOnlyPath -LogDir $LogDir
    $videoOnlyDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $videoOnlyDurationInfo 'Seconds' $null)
    if ($null -eq $videoOnlyDuration -or [double]$videoOnlyDuration -le 0.0) {
        Write-Warning "Correction duree video source ignoree : duree video-only indisponible."
        return $SyncPlan
    }

    $oldDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $SyncPlan 'SourceVideoDurationSeconds' $null)
    $oldSource = [string](Get-ObjectPropertyValue $SyncPlan 'SourceVideoDurationSource' '')
    $newSource = 'video-only.{0}' -f [string](Get-ObjectPropertyValue $videoOnlyDurationInfo 'Source' 'unknown')

    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoDurationOriginalSeconds' -Value $oldDuration
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoDurationOriginalSource' -Value $oldSource
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoDurationSeconds' -Value ([double]$videoOnlyDuration)
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoDurationSource' -Value $newSource
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoDurationBasis' -Value 'Span'
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoOnlyStartTimeSeconds' -Value $videoOnlyStart
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoDurationCorrectedFromVideoOnly' -Value $true
    Set-ObjectNoteProperty -InputObject $SyncPlan -Name 'SourceVideoOnlyPath' -Value $VideoOnlyPath

    if ($null -ne $oldDuration) {
        $delta = [Math]::Abs([double]$oldDuration - [double]$videoOnlyDuration)
        if ($delta -gt 1.0) {
            Write-Host ("  sync audio : duree video source corrigee via video-only {0}s -> {1}s ({2})" -f `
                (Format-SecondsInvariant ([double]$oldDuration)),
                (Format-SecondsInvariant ([double]$videoOnlyDuration)),
                $newSource) -ForegroundColor Cyan
        }
    }

    return $SyncPlan
}

function Get-AudioSyncFilterParts {
    param([Parameter(Mandatory)][object]$SyncPlan)

    # Combler les trous d'horodatage avant de reconstruire les PTS depuis les echantillons.
    # L'origine est normalisee ici ; le delai source reste gere par le plan de sync.
    # async=1 comble/coupe sans etirement ; le reset final regularise les petits defauts PTS.
    # Ne pas placer aresample=async/first_pts apres loudnorm : certaines pistes DTS
    # reinjectent alors des timestamps depuis zero pendant le flush Opus.
    $pre = 'asetpts=PTS-STARTPTS,aresample=async=1,asetpts=N/SR/TB,'
    $post = ''

    $action = [string](Get-ObjectPropertyValue $SyncPlan 'Action' 'none')
    if ($action -eq 'trim-audio') {
        $trim = [double](Get-ObjectPropertyValue $SyncPlan 'TrimStartSeconds' 0.0)
        if ($trim -gt 0) {
            $pre += ('atrim=start={0},asetpts=N/SR/TB,' -f (Format-SecondsInvariant $trim))
        }
    } elseif ($action -eq 'delay-audio') {
        $delayMs = [int](Get-ObjectPropertyValue $SyncPlan 'DelayMs' 0)
        if ($delayMs -gt 0) {
            # Le delai est applique apres loudnorm pour ne pas fausser la mesure de loudness
            # avec du silence ajoute artificiellement.
            $post = ('adelay={0}:all=1,' -f $delayMs)
        }
    }

    return [pscustomobject]@{
        PreLoudnormFilter = $pre
        PostLoudnormFilter = $post
    }
}

function Invoke-JsonCommand {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$ArgumentList,
        [ValidateRange(1, 2147483)][int]$TimeoutSeconds = 120
    )

    # Ne jamais melanger stdout et stderr pour une commande JSON.
    # ffprobe ecrit parfois des diagnostics sur stderr ; ConvertFrom-Json ne doit recevoir
    # que stdout, sinon un fichier imparfait peut produire une erreur de parsing trompeuse.
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    foreach ($arg in $ArgumentList) {
        [void]$psi.ArgumentList.Add($arg)
    }

    $exitCode = -1
    $stdout = ''
    $stderr = ''
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $stdoutTask = $p.StandardOutput.ReadToEndAsync()
        $stderrTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
            try { $p.Kill() } catch {}
            throw "$FilePath n'a pas termine dans le delai de $TimeoutSeconds secondes et a ete arrete."
        }
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $exitCode = $p.ExitCode
    } finally {
        $p.Dispose()
    }

    $text = $stdout.Trim()
    $errText = $stderr.Trim()

    if ($exitCode -ne 0) {
        throw "$FilePath a echoue (code $exitCode).`n$errText`n$text"
    }
    if ([string]::IsNullOrWhiteSpace($text)) {
        throw "$FilePath n'a retourne aucune sortie JSON.`n$errText"
    }

    try {
        return ($text | ConvertFrom-Json -AsHashtable)
    } catch {
        throw "Conversion JSON echouee pour $FilePath.`nSTDERR:`n$errText`nSTDOUT:`n$text`n$($_.Exception.Message)"
    }
}

function Get-FFprobeCacheKey {
    param([Parameter(Mandatory)][string]$Path)

    $fullPath = Get-FullPathSafe $Path
    try {
        $item = Get-Item -LiteralPath $fullPath -ErrorAction Stop
        if ($item.PSIsContainer) { return $fullPath }
        return ('{0}|{1}|{2}' -f $fullPath,$item.Length,$item.LastWriteTimeUtc.Ticks)
    } catch {
        return $fullPath
    }
}

function Initialize-FFprobeJsonCache {
    if (-not (Get-Variable -Scope Script -Name 'FFprobeJsonCache' -ErrorAction SilentlyContinue)) {
        $script:FFprobeJsonCache = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }

    if ($null -ne $script:_InitialSourceProbeJson -and -not [string]::IsNullOrWhiteSpace($script:_InitialSourceProbePath)) {
        $initialKey = Get-FFprobeCacheKey -Path $script:_InitialSourceProbePath
        $script:FFprobeJsonCache[$initialKey] = $script:_InitialSourceProbeJson
        $script:_InitialSourceProbeJson = $null
        $script:_InitialSourceProbePath = ''
    }
}

function Set-FFprobeJsonCache {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowNull()][object]$Probe
    )

    if ($null -eq $Probe) { return }
    Initialize-FFprobeJsonCache
    $key = Get-FFprobeCacheKey -Path $Path
    $script:FFprobeJsonCache[$key] = $Probe
}

function Test-Interlaced {
    param([string]$FilePath)
    try {
        $probe = Get-FFprobeJsonCached -Path $FilePath
        $videos = @((Get-ObjectPropertyValue $probe 'streams' @()) | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' })
        if ($videos.Count -eq 0) { throw 'Aucune piste video pour lire la parite.' }
        $fieldOrder = [string](Get-ObjectPropertyValue $videos[0] 'field_order' 'unknown')

        $isInterlaced = $fieldOrder -match '^(tt|bb|tb|bt)$'
        $tff = $true
        # Le second caractere indique la premiere trame AFFICHEE (tb != bt).
        if ($fieldOrder -match '^(bb|tb)$') {
            $tff = $false
        }

        return [pscustomobject]@{
            IsInterlaced = $isInterlaced
            Tff          = $tff
            FieldOrder   = $fieldOrder
        }
    } catch {
        throw "Detection entrelacement impossible pour $FilePath : $($_.Exception.Message)"
    }
}

function Get-FFprobeJsonCached {
    param([Parameter(Mandatory)][string]$Path)

    Initialize-FFprobeJsonCache
    $key = Get-FFprobeCacheKey -Path $Path
    if ($script:FFprobeJsonCache.ContainsKey($key)) {
        return $script:FFprobeJsonCache[$key]
    }

    $probe = Invoke-JsonCommand 'ffprobe' @('-v','error','-show_streams','-show_format','-of','json',$Path)
    $script:FFprobeJsonCache[$key] = $probe
    return $probe
}

function Get-PrimaryVideoCodecName {
    param([Parameter(Mandatory)][string]$Path)

    $probe = Get-FFprobeJsonCached -Path $Path
    $streams = @(Get-ObjectPropertyValue $probe 'streams' @())
    $videoStream = $streams | Where-Object { [string](Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' } | Select-Object -First 1
    if ($null -eq $videoStream) { return '' }
    return (ConvertTo-LowerText ([string](Get-ObjectPropertyValue $videoStream 'codec_name' '')))
}

function Test-SvtNvdecRuntimeForSource {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Get-Variable -Scope Script -Name 'SvtNvdecRuntimeCache' -ErrorAction SilentlyContinue)) {
        $script:SvtNvdecRuntimeCache = @{}
    }

    $key = Get-FFprobeCacheKey -Path $Path
    if ($script:SvtNvdecRuntimeCache.ContainsKey($key)) {
        return [bool]$script:SvtNvdecRuntimeCache[$key]
    }

    $args = @(
        '-hide_banner', '-loglevel', 'error',
        '-hwaccel', 'cuda',
        '-i', $Path,
        '-map', '0:v:0',
        '-frames:v', '1',
        '-f', 'null',
        'NUL'
    )
    $output = & ffmpeg @args 2>&1 | ForEach-Object { $_.ToString() }
    $ok = ($LASTEXITCODE -eq 0)
    $script:SvtNvdecRuntimeCache[$key] = $ok
    if (-not $ok) {
        Write-Verbose ("Test runtime NVDEC echoue pour '{0}' : {1}" -f $Path,($output -join ' '))
    }
    return $ok
}

function Get-SvtNvdecInputPlan {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [ValidateSet('Auto','Off','On')][string]$Mode = 'Auto'
    )

    if (-not $script:IsLibSvtAv1) {
        return [pscustomobject]@{ Enabled = $false; Codec = ''; Reason = 'encodeur non SVT' }
    }
    if ($Mode -eq 'Off') {
        return [pscustomobject]@{ Enabled = $false; Codec = ''; Reason = 'desactive' }
    }
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        if ($Mode -eq 'On') { throw "SVT NVDEC input impossible : source introuvable pour test runtime : $SourcePath" }
        return [pscustomobject]@{ Enabled = $false; Codec = ''; Reason = 'source test indisponible' }
    }

    $codec = Get-PrimaryVideoCodecName -Path $SourcePath
    if ($codec -notin @('h264','hevc')) {
        if ($Mode -eq 'On') { throw "SVT NVDEC input impossible : codec non pris en charge par cette option ($codec). Attendu : h264/hevc." }
        return [pscustomobject]@{ Enabled = $false; Codec = $codec; Reason = "codec=$codec" }
    }

    if (-not (Test-FFmpegHwaccelAvailable -HwaccelName 'cuda')) {
        if ($Mode -eq 'On') { throw "SVT NVDEC input impossible : ffmpeg ne declare pas hwaccel=cuda." }
        return [pscustomobject]@{ Enabled = $false; Codec = $codec; Reason = 'cuda indisponible' }
    }

    $decoderName = if ($codec -eq 'h264') { 'h264_cuvid' } else { 'hevc_cuvid' }
    if (-not (Test-FFmpegDecoderAvailable -DecoderName $decoderName)) {
        if ($Mode -eq 'On') { throw "SVT NVDEC input impossible : decodeur $decoderName indisponible dans ffmpeg." }
        return [pscustomobject]@{ Enabled = $false; Codec = $codec; Reason = "$decoderName indisponible" }
    }

    if (-not (Test-SvtNvdecRuntimeForSource -Path $SourcePath)) {
        if ($Mode -eq 'On') { throw "SVT NVDEC input impossible : test runtime ffmpeg -hwaccel cuda echoue pour $SourcePath" }
        return [pscustomobject]@{ Enabled = $false; Codec = $codec; Reason = 'runtime test echoue' }
    }

    return [pscustomobject]@{ Enabled = $true; Codec = $codec; Reason = 'ok' }
}

function Write-SvtNvdecInputPlanLog {
    param(
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][string]$SourcePath
    )

    if (-not (Get-Variable -Scope Script -Name 'SvtNvdecInputLogCache' -ErrorAction SilentlyContinue)) {
        $script:SvtNvdecInputLogCache = @{}
    }

    $logKey = '{0}|{1}|{2}' -f (Get-FullPathSafe $SourcePath),([bool](Get-ObjectPropertyValue $Plan 'Enabled' $false)),([string](Get-ObjectPropertyValue $Plan 'Reason' ''))
    if ($script:SvtNvdecInputLogCache.ContainsKey($logKey)) { return }
    $script:SvtNvdecInputLogCache[$logKey] = $true

    if ([bool](Get-ObjectPropertyValue $Plan 'Enabled' $false)) {
        Write-Host ("  SVT NVDEC input : actif (codec={0})" -f [string](Get-ObjectPropertyValue $Plan 'Codec' '')) -ForegroundColor DarkGreen
    } else {
        Write-Host ("  SVT NVDEC input : CPU decode ({0})" -f [string](Get-ObjectPropertyValue $Plan 'Reason' '')) -ForegroundColor DarkGray
    }
}

function Get-ToolVersionSnapshotText {
    if (-not (Get-Variable -Scope Script -Name 'ToolVersionSnapshotText' -ErrorAction SilentlyContinue)) {
        $ffmpegVersion = ((& ffmpeg -version 2>&1 | Select-Object -First 1) -join [Environment]::NewLine)
        $ffprobeVersion = ((& ffprobe -version 2>&1 | Select-Object -First 1) -join [Environment]::NewLine)
        $abAv1Version = ((& ab-av1 --version 2>&1) -join [Environment]::NewLine)
        $script:ToolVersionSnapshotText = (
            "ffmpeg:`n$ffmpegVersion`n`n" +
            "ffprobe:`n$ffprobeVersion`n`n" +
            "ab-av1:`n$abAv1Version"
        )
    }

    return [string]$script:ToolVersionSnapshotText
}

function Invoke-NativeCommandCaptured {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowNull()][string[]]$ArgumentList = $null,
        [AllowEmptyString()][string]$RawArguments = '',
        [AllowEmptyString()][string]$LogDir = '',
        [Parameter(Mandatory)][string]$StdOutFileName,
        [Parameter(Mandatory)][string]$StdErrFileName,
        [AllowEmptyString()][string]$WorkingDirectory = '',
        [AllowNull()][scriptblock]$OnOutputLine = $null,
        [AllowNull()][scriptblock]$OnHeartbeat = $null,
        [ValidateRange(0,86400)][int]$InactivityTimeoutSeconds = 0
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $psi.WorkingDirectory = (Get-FullPathSafe $WorkingDirectory)
    }

    if (-not [string]::IsNullOrWhiteSpace($RawArguments)) {
        $psi.Arguments = $RawArguments
    } elseif ($null -ne $ArgumentList) {
        foreach ($arg in $ArgumentList) {
            [void]$psi.ArgumentList.Add($arg)
        }
    }

    $p = [System.Diagnostics.Process]::new()
    $p.StartInfo = $psi

    try {
        [void]$p.Start()
    } catch {
        $launchError = "Erreur de lancement $FilePath : $($_.Exception.Message)"
        Write-JobTextLog -LogDir $LogDir -FileName $StdErrFileName -Content $launchError
        throw $launchError
    }

    $stdoutBuilder = [System.Text.StringBuilder]::new()
    $stderrBuilder = [System.Text.StringBuilder]::new()
    $sourceSuffix = [guid]::NewGuid().ToString('N')
    $stdoutEventId = "NativeStdOut_$sourceSuffix"
    $stderrEventId = "NativeStdErr_$sourceSuffix"
    $capturedExitCode = -1
    $lastActivityAt = Get-Date
    $timedOut = $false
    $timeoutReason = ''

    function Receive-NativeCommandOutputEvents {
        param(
            [Parameter(Mandatory)][string]$SourceIdentifier,
            [Parameter(Mandatory)][System.Text.StringBuilder]$Builder,
            [Parameter(Mandatory)][string]$StreamName,
            [AllowNull()][scriptblock]$LineCallback
        )

        $eventCount = 0
        foreach ($evt in @(Get-Event -SourceIdentifier $SourceIdentifier -ErrorAction SilentlyContinue)) {
            Remove-Event -EventIdentifier $evt.EventIdentifier -ErrorAction SilentlyContinue
            $line = $evt.SourceEventArgs.Data
            if ($null -eq $line) { continue }
            $eventCount++
            [void]$Builder.AppendLine([string]$line)
            if ($null -ne $LineCallback) {
                try {
                    & $LineCallback ([string]$line) $StreamName
                } catch {
                    Write-Verbose ("Callback d'affichage ignore apres erreur sur {0} : {1}" -f $StreamName,$_.Exception.Message)
                }
            }
        }
        return $eventCount
    }

    try {
        Register-ObjectEvent -InputObject $p -EventName OutputDataReceived -SourceIdentifier $stdoutEventId
        Register-ObjectEvent -InputObject $p -EventName ErrorDataReceived -SourceIdentifier $stderrEventId
        $p.BeginOutputReadLine()
        $p.BeginErrorReadLine()

        while (-not $p.HasExited) {
            [void](Wait-Event -Timeout 1)
            $stdoutEventCount = Receive-NativeCommandOutputEvents -SourceIdentifier $stdoutEventId -Builder $stdoutBuilder -StreamName 'StdOut' -LineCallback $OnOutputLine
            $stderrEventCount = Receive-NativeCommandOutputEvents -SourceIdentifier $stderrEventId -Builder $stderrBuilder -StreamName 'StdErr' -LineCallback $OnOutputLine
            if (($stdoutEventCount + $stderrEventCount) -gt 0) {
                $lastActivityAt = Get-Date
            }
            if ($null -ne $OnHeartbeat) {
                try {
                    & $OnHeartbeat
                } catch {
                    Write-Verbose ("Callback heartbeat ignore apres erreur : {0}" -f $_.Exception.Message)
                }
            }
            if ($InactivityTimeoutSeconds -gt 0 -and ((Get-Date) - $lastActivityAt).TotalSeconds -ge $InactivityTimeoutSeconds) {
                $timedOut = $true
                $timeoutReason = "Inactivite native de $InactivityTimeoutSeconds s sans sortie StdOut/StdErr."
                try {
                    if (-not $p.HasExited) { $p.Kill($true) }
                } catch {
                    $timeoutReason += " Echec de l'arret force : $($_.Exception.Message)"
                }
                break
            }
        }

        $p.WaitForExit()
        [void](Receive-NativeCommandOutputEvents -SourceIdentifier $stdoutEventId -Builder $stdoutBuilder -StreamName 'StdOut' -LineCallback $OnOutputLine)
        [void](Receive-NativeCommandOutputEvents -SourceIdentifier $stderrEventId -Builder $stderrBuilder -StreamName 'StdErr' -LineCallback $OnOutputLine)
    } finally {
        # Sans -Action, Register-ObjectEvent ne retourne aucun objet abonnement.
        Unregister-Event -SourceIdentifier $stdoutEventId -ErrorAction SilentlyContinue
        Unregister-Event -SourceIdentifier $stderrEventId -ErrorAction SilentlyContinue
        Get-Event -SourceIdentifier $stdoutEventId -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
        Get-Event -SourceIdentifier $stderrEventId -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue
        if (-not $p.HasExited) {
            try {
                $p.Kill($true)
                if (-not $p.WaitForExit(5000)) {
                    Write-Warning "Processus enfant $FilePath toujours actif apres tentative d'arret (PID $($p.Id))."
                }
            } catch {
                Write-Warning "Arret du processus enfant $FilePath impossible (PID $($p.Id)) : $($_.Exception.Message)"
            }
        }
        if ($p.HasExited) { $capturedExitCode = $p.ExitCode }
        $p.Dispose()
    }

    $stdout = $stdoutBuilder.ToString()
    $stderr = $stderrBuilder.ToString()

    Write-JobTextLog -LogDir $LogDir -FileName $StdOutFileName -Content $stdout
    Write-JobTextLog -LogDir $LogDir -FileName $StdErrFileName -Content $stderr

    return [pscustomobject]@{
        ExitCode      = $capturedExitCode
        StdOut        = $stdout
        StdErr        = $stderr
        TimedOut      = $timedOut
        TimeoutReason = $timeoutReason
    }
}

function Get-LastNonEmptyTextLines {
    param(
        [AllowEmptyString()][string]$Text = '',
        [int]$LineCount = 8
    )

    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $lines = @($Text -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($lines.Count -eq 0) { return '' }
    return (($lines | Select-Object -Last $LineCount) -join [Environment]::NewLine)
}

function Get-NativeFailureTail {
    param(
        [AllowEmptyString()][string]$StdErr = '',
        [AllowEmptyString()][string]$StdOut = '',
        [int]$LineCount = 8,
        [string]$Label = 'outil'
    )

    $tail = Get-LastNonEmptyTextLines -Text $StdErr -LineCount $LineCount
    if ([string]::IsNullOrWhiteSpace($tail)) {
        $tail = Get-LastNonEmptyTextLines -Text $StdOut -LineCount $LineCount
    }
    if ([string]::IsNullOrWhiteSpace($tail)) { return '' }

    return ([Environment]::NewLine + "Dernieres lignes $Label :" + [Environment]::NewLine + $tail)
}

function Get-AbAv1SelectedCrf {
    param(
        [bool]$UseFixedCrf,
        [double]$FixedCrf,
        [AllowEmptyString()][string]$StdOut = '',
        [AllowEmptyString()][string]$StdErr = ''
    )

    if ($UseFixedCrf) {
        return [pscustomobject]@{
            Crf = [double]$FixedCrf
            Source = 'FixedCrf'
        }
    }

    $combined = @(
        if (-not [string]::IsNullOrWhiteSpace($StdErr)) { $StdErr -split '\r?\n' }
        if (-not [string]::IsNullOrWhiteSpace($StdOut)) { $StdOut -split '\r?\n' }
    )

    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    $patterns = @(
        @{ Source = 'ab-av1 crf_search'; Pattern = 'command::crf_search\]\s+crf\s+([0-9]+(?:\.[0-9]+)?)\s+VMAF' },
        @{ Source = 'ab-av1 sample_encode'; Pattern = 'command::sample_encode\]\s+crf\s+([0-9]+(?:\.[0-9]+)?)\s+VMAF' }
    )

    $selectedMatch = $null
    $selectedSource = 'NotDetected'
    foreach ($line in $combined) {
        foreach ($entry in $patterns) {
            $m = [regex]::Match([string]$line, [string]$entry.Pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            if ($m.Success) {
                $selectedMatch = $m
                $selectedSource = [string]$entry.Source
            }
        }
    }

    if ($null -ne $selectedMatch) {
        $value = [double]::Parse($selectedMatch.Groups[1].Value, $culture)
        return [pscustomobject]@{
            Crf = $value
            Source = $selectedSource
        }
    }

    return [pscustomobject]@{
        Crf = $null
        Source = 'NotDetected'
    }
}

function Get-CrfFromAbAv1MetadataText {
    param(
        [AllowEmptyString()][string]$Text = '',
        [Parameter(Mandatory)][string]$Source
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return [pscustomobject]@{
            Crf = $null
            Source = 'NotDetected'
        }
    }

    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    foreach ($pattern in @('(?:^|\s)-crf\s+([0-9]+(?:\.[0-9]+)?)', '(?:^|[:\s])crf=([0-9]+(?:\.[0-9]+)?)')) {
        $m = [regex]::Match([string]$Text, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) {
            return [pscustomobject]@{
                Crf = [double]::Parse($m.Groups[1].Value, $culture)
                Source = $Source
            }
        }
    }

    return [pscustomobject]@{
        Crf = $null
        Source = 'NotDetected'
    }
}

function Get-AbAv1EncodedVideoCrf {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{
            Crf = $null
            Source = 'NotDetected'
        }
    }

    $probe = $null
    try {
        $probe = Invoke-JsonCommand 'ffprobe' @('-v','error','-show_streams','-show_format','-of','json',$Path)
    } catch {
        Write-Warning ("CRF retenu : lecture metadata impossible via ffprobe ({0}). Fallback logs ab-av1." -f $_.Exception.Message)
        return [pscustomobject]@{
            Crf = $null
            Source = 'NotDetected'
        }
    }

    $format = Get-ObjectPropertyValue $probe 'format' $null
    $formatTags = Get-ObjectPropertyValue $format 'tags' $null
    $formatArgs = [string](Get-ObjectPropertyValue $formatTags 'AB_AV1_FFMPEG_ARGS' '')
    $formatInfo = Get-CrfFromAbAv1MetadataText -Text $formatArgs -Source 'encoded video metadata format AB_AV1_FFMPEG_ARGS'
    if ($null -ne $formatInfo.Crf) { return $formatInfo }

    foreach ($stream in @(Get-ObjectPropertyValue $probe 'streams' @())) {
        $streamTags = Get-ObjectPropertyValue $stream 'tags' $null
        $streamArgs = [string](Get-ObjectPropertyValue $streamTags 'AB_AV1_FFMPEG_ARGS' '')
        $streamInfo = Get-CrfFromAbAv1MetadataText -Text $streamArgs -Source 'encoded video metadata stream AB_AV1_FFMPEG_ARGS'
        if ($null -ne $streamInfo.Crf) { return $streamInfo }
    }

    return [pscustomobject]@{
        Crf = $null
        Source = 'NotDetected'
    }
}

function Test-AbAv1FinalEncodeStarted {
    param([AllowEmptyString()][string]$Line = '')

    return [regex]::IsMatch(
        [string]$Line,
        'ab_av1::command::encode\]\s+encoding\s+',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
}

function Get-AbAv1FinalEncodeProgressInfo {
    param([AllowEmptyString()][string]$Line = '')

    $match = [regex]::Match(
        [string]$Line,
        'ab_av1::command::encode\]\s+(?<Percent>\d{1,3})%,\s*(?<Fps>[0-9]+(?:[.,][0-9]+)?)\s+fps,\s*eta\s+(?<Eta>.+?)\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return $null }

    $percent = 0
    if (-not [int]::TryParse($match.Groups['Percent'].Value, [ref]$percent)) { return $null }
    if ($percent -lt 0 -or $percent -gt 100) { return $null }

    return [pscustomobject]@{
        Percent = $percent
        Fps = ([string]$match.Groups['Fps'].Value).Replace(',', '.')
        Eta = ([string]$match.Groups['Eta'].Value).Trim()
    }
}

function Get-AbAv1VmafSampleStartInfo {
    param([AllowEmptyString()][string]$Line = '')

    $match = [regex]::Match(
        [string]$Line,
        'ab_av1::command::sample_encode\]\s+encoding\s+sample\s+(?<Index>\d+)/(?<Total>\d+)\s+crf\s+(?<Crf>[0-9]+(?:[.,][0-9]+)?)',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return $null }

    return [pscustomobject]@{
        Index = [int]$match.Groups['Index'].Value
        Total = [int]$match.Groups['Total'].Value
        Crf = ([string]$match.Groups['Crf'].Value).Replace(',', '.')
    }
}

function Get-AbAv1VmafSampleResultInfo {
    param([AllowEmptyString()][string]$Line = '')

    $match = [regex]::Match(
        [string]$Line,
        'ab_av1::command::sample_encode\]\s+sample\s+(?<Index>\d+)/(?<Total>\d+)\s+crf\s+(?<Crf>[0-9]+(?:[.,][0-9]+)?)\s+VMAF\s+(?<Vmaf>[0-9]+(?:[.,][0-9]+)?)',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return $null }

    return [pscustomobject]@{
        Index = [int]$match.Groups['Index'].Value
        Total = [int]$match.Groups['Total'].Value
        Crf = ([string]$match.Groups['Crf'].Value).Replace(',', '.')
        Vmaf = ([string]$match.Groups['Vmaf'].Value).Replace(',', '.')
    }
}

function Get-AbAv1VmafCrfSummaryInfo {
    param([AllowEmptyString()][string]$Line = '')

    $match = [regex]::Match(
        [string]$Line,
        'ab_av1::command::sample_encode\]\s+crf\s+(?<Crf>[0-9]+(?:[.,][0-9]+)?)\s+VMAF\s+(?<Vmaf>[0-9]+(?:[.,][0-9]+)?)\s+predicted video stream size\s+(?<Size>.+?)\s+taking\s+(?<Taking>.+?)\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return $null }

    $sizeText = ([string]$match.Groups['Size'].Value).Trim()
    $encodedPercent = $null
    $percentMatch = [regex]::Match($sizeText, '\((?<Percent>[0-9]+(?:[.,][0-9]+)?)%\)')
    if ($percentMatch.Success) {
        $encodedPercent = ConvertTo-NullableDoubleInvariant $percentMatch.Groups['Percent'].Value
    }

    return [pscustomobject]@{
        Crf = ([string]$match.Groups['Crf'].Value).Replace(',', '.')
        Vmaf = ([string]$match.Groups['Vmaf'].Value).Replace(',', '.')
        Size = $sizeText
        EncodedPercent = $encodedPercent
        Taking = ([string]$match.Groups['Taking'].Value).Trim()
    }
}

function Get-AbAv1VmafCrfSearchInfo {
    param([AllowEmptyString()][string]$Line = '')

    $match = [regex]::Match(
        [string]$Line,
        'ab_av1::command::crf_search\]\s+crf\s+(?<Crf>[0-9]+(?:[.,][0-9]+)?)\s+VMAF\s+(?<Vmaf>[0-9]+(?:[.,][0-9]+)?)',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return $null }

    return [pscustomobject]@{
        Crf = ([string]$match.Groups['Crf'].Value).Replace(',', '.')
        Vmaf = ([string]$match.Groups['Vmaf'].Value).Replace(',', '.')
    }
}

function Get-AbAv1VmafProgressInfo {
    param([AllowEmptyString()][string]$Line = '')

    $match = [regex]::Match(
        [string]$Line,
        'ab_av1::vmaf\]\s+(?<Percent>\d{1,3})%,\s*(?<Fps>[0-9]+(?:[.,][0-9]+)?)\s+fps,\s*eta\s+(?<Eta>.+?)\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return $null }

    $percent = 0
    if (-not [int]::TryParse($match.Groups['Percent'].Value, [ref]$percent)) { return $null }
    if ($percent -lt 0 -or $percent -gt 100) { return $null }

    return [pscustomobject]@{
        Percent = $percent
        Fps = ([string]$match.Groups['Fps'].Value).Replace(',', '.')
        Eta = ([string]$match.Groups['Eta'].Value).Trim()
    }
}

function Get-VmafRetryQualityValues {
    param(
        [Parameter(Mandatory)][int]$InitialMinQuality,
        [Parameter(Mandatory)][int]$RetryFloor,
        [ValidateRange(0,2)][int]$RetryAttempts = 1
    )

    $values = [System.Collections.Generic.List[int]]::new()
    [void]$values.Add($InitialMinQuality)
    if ($RetryAttempts -le 0 -or $InitialMinQuality -le $RetryFloor) {
        return [int[]]$values.ToArray()
    }

    $previous = $InitialMinQuality
    for ($attempt = 1; $attempt -le $RetryAttempts; $attempt++) {
        $candidate = if ($RetryAttempts -eq 1) {
            $RetryFloor
        } else {
            [int][math]::Round($InitialMinQuality - (($InitialMinQuality - $RetryFloor) * ($attempt / [double]$RetryAttempts)))
        }
        if ($candidate -lt $RetryFloor) { $candidate = $RetryFloor }
        if ($candidate -ge $previous) { $candidate = $previous - 1 }
        if ($candidate -lt $RetryFloor) { $candidate = $RetryFloor }
        if ($candidate -lt $previous -and -not $values.Contains($candidate)) {
            [void]$values.Add($candidate)
            $previous = $candidate
        }
    }

    return [int[]]$values.ToArray()
}

function Get-AbAv1VmafSearchSummary {
    param(
        [AllowEmptyString()][string]$StdErr = '',
        [AllowEmptyString()][string]$StdOut = '',
        [string]$QualityName = 'CRF',
        [int]$Attempt = 0,
        [int]$MinQuality = 0,
        [AllowNull()][object]$ErrorText = $null
    )

    $rows = [System.Collections.Generic.List[object]]::new()
    $fallbackRows = [System.Collections.Generic.List[object]]::new()
    foreach ($line in @($StdErr -split '\r?\n') + @($StdOut -split '\r?\n')) {
        $sample = Get-AbAv1VmafSampleResultInfo -Line $line
        if ($null -ne $sample) {
            $quality = ConvertTo-NullableDoubleInvariant $sample.Crf
            $vmaf = ConvertTo-NullableDoubleInvariant $sample.Vmaf
            if ($null -ne $quality -and $null -ne $vmaf) {
                [void]$rows.Add([pscustomobject]@{
                    Index = [int]$sample.Index
                    Total = [int]$sample.Total
                    Quality = [double]$quality
                    Vmaf = [double]$vmaf
                    EncodedPercent = $null
                    Size = ''
                    Taking = ''
                    Source = 'sample'
                })
            }
            continue
        }

        $summary = Get-AbAv1VmafCrfSummaryInfo -Line $line
        if ($null -eq $summary) { $summary = Get-AbAv1VmafCrfSearchInfo -Line $line }
        if ($null -eq $summary) { continue }

        $quality = ConvertTo-NullableDoubleInvariant $summary.Crf
        $vmaf = ConvertTo-NullableDoubleInvariant $summary.Vmaf
        if ($null -eq $quality -or $null -eq $vmaf) { continue }
        [void]$fallbackRows.Add([pscustomobject]@{
            Index = 0
            Total = 0
            Quality = [double]$quality
            Vmaf = [double]$vmaf
            EncodedPercent = Get-ObjectPropertyValue $summary 'EncodedPercent' $null
            Size = [string](Get-ObjectPropertyValue $summary 'Size' '')
            Taking = [string](Get-ObjectPropertyValue $summary 'Taking' '')
            Source = 'summary'
        })
    }

    $metricRows = if ($rows.Count -gt 0) { $rows } else { $fallbackRows }
    $groups = @(
        $metricRows |
            Group-Object Quality |
            ForEach-Object {
                $groupRows = @($_.Group)
                $weakest = $groupRows | Sort-Object Vmaf,Index | Select-Object -First 1
                $groupQuality = if ($groupRows.Count -gt 0) { [double]$groupRows[0].Quality } else { 0.0 }
                $summaryMatches = @($fallbackRows | Where-Object { [Math]::Abs([double]$_.Quality - [double]$groupQuality) -lt 0.000001 })
                $summaryWithSizeMatches = @($summaryMatches | Where-Object { $null -ne (Get-ObjectPropertyValue $_ 'EncodedPercent' $null) })
                $summaryForQuality = if ($summaryWithSizeMatches.Count -gt 0) {
                    $summaryWithSizeMatches[-1]
                } elseif ($summaryMatches.Count -gt 0) {
                    $summaryMatches[-1]
                } else {
                    $null
                }
                $weakestSample = if ($null -eq $weakest) {
                    ''
                } elseif ([int]$weakest.Index -gt 0) {
                    '{0}/{1} VMAF {2:0.###}' -f $weakest.Index,$weakest.Total,$weakest.Vmaf
                } else {
                    'VMAF {0:0.###}' -f $weakest.Vmaf
                }
                [pscustomobject]@{
                    Quality = $groupQuality
                    Samples = $groupRows.Count
                    VmafMean = [double](($groupRows | Measure-Object Vmaf -Average).Average)
                    VmafMin = [double](($groupRows | Measure-Object Vmaf -Minimum).Minimum)
                    VmafMax = [double](($groupRows | Measure-Object Vmaf -Maximum).Maximum)
                    EncodedPercent = if ($null -ne $summaryForQuality) { Get-ObjectPropertyValue $summaryForQuality 'EncodedPercent' $null } else { $null }
                    PredictedSize = if ($null -ne $summaryForQuality) { [string](Get-ObjectPropertyValue $summaryForQuality 'Size' '') } else { '' }
                    PredictedTaking = if ($null -ne $summaryForQuality) { [string](Get-ObjectPropertyValue $summaryForQuality 'Taking' '') } else { '' }
                    WeakestSample = $weakestSample
                }
            }
    )

    $best = $groups | Sort-Object @{E={$_.VmafMean};D=$true},@{E={$_.VmafMin};D=$true},@{E={$_.Quality};D=$false} | Select-Object -First 1
    $weakestOverall = $metricRows | Sort-Object Vmaf,Index | Select-Object -First 1
    $weakestText = if ($null -eq $weakestOverall) {
        ''
    } elseif ([int]$weakestOverall.Index -gt 0) {
        '{0} {1:0.###} sample {2}/{3} VMAF {4:0.###}' -f $QualityName,$weakestOverall.Quality,$weakestOverall.Index,$weakestOverall.Total,$weakestOverall.Vmaf
    } else {
        '{0} {1:0.###} VMAF {2:0.###}' -f $QualityName,$weakestOverall.Quality,$weakestOverall.Vmaf
    }

    return [pscustomobject]@{
        FailureReason = 'FailedToFindSuitableCrf'
        Attempt = $Attempt
        QualityName = $QualityName
        MinQuality = $MinQuality
        Error = if ($null -ne $ErrorText) { [string]$ErrorText } else { '' }
        SampleCount = $metricRows.Count
        BestAttemptQuality = if ($null -ne $best) { $best.Quality } else { $null }
        BestAttemptVmafMean = if ($null -ne $best) { [math]::Round([double]$best.VmafMean, 6) } else { $null }
        BestAttemptVmafMin = if ($null -ne $best) { [math]::Round([double]$best.VmafMin, 6) } else { $null }
        WeakestSample = $weakestText
        QualityGroups = $groups
    }
}

function Get-NoSizeGainVmafCandidate {
    param(
        [AllowNull()][object[]]$AttemptSummaries = @(),
        [Parameter(Mandatory)][double]$TargetVmaf,
        [string]$QualityName = 'CRF'
    )

    $targetHits = [System.Collections.Generic.List[object]]::new()
    $oversizedBelowTarget = $null
    $allEstimatesOverLimit = $true
    foreach ($attemptSummary in @($AttemptSummaries | Where-Object { $null -ne $_ })) {
        $attempt = Get-ObjectPropertyValue $attemptSummary 'Attempt' $null
        foreach ($group in @((Get-ObjectPropertyValue $attemptSummary 'QualityGroups' @()) | Where-Object { $null -ne $_ })) {
            $vmafMean = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $group 'VmafMean' $null)
            $vmafMin = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $group 'VmafMin' $null)
            $encodedPercent = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $group 'EncodedPercent' $null)
            $quality = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $group 'Quality' $null)

            if ($null -eq $vmafMean -or $null -eq $encodedPercent -or $null -eq $quality) {
                $allEstimatesOverLimit = $false
                continue
            }
            # Le pourcentage affiche est arrondi. Une estimation de 99% est ambigue.
            if ($encodedPercent -le 99) { $allEstimatesOverLimit = $false }
            $targetMetric = if ($null -ne $vmafMin) { [double]$vmafMin } else { [double]$vmafMean }

            $candidate = [pscustomobject]@{
                Attempt = $attempt
                QualityName = $QualityName
                Quality = [double]$quality
                VmafMean = [double]$vmafMean
                VmafMin = $vmafMin
                EncodedPercent = [double]$encodedPercent
                PredictedSize = [string](Get-ObjectPropertyValue $group 'PredictedSize' '')
                WeakestSample = [string](Get-ObjectPropertyValue $group 'WeakestSample' '')
            }
            if ($targetMetric -ge $TargetVmaf) {
                [void]$targetHits.Add($candidate)
            } elseif ($vmafMean -lt $TargetVmaf -and
                ($null -eq $oversizedBelowTarget -or $encodedPercent -lt $oversizedBelowTarget.EncodedPercent)) {
                $oversizedBelowTarget = $candidate
            }
        }
    }

    if ($targetHits.Count -eq 0) {
        if ($allEstimatesOverLimit) { return $oversizedBelowTarget }
        return $null
    }

    # --max-encoded-percent 99 porte sur l'estimation du flux video d'ab-av1.
    $withGain = @($targetHits | Where-Object { [double]$_.EncodedPercent -lt 99.0 })
    if ($withGain.Count -gt 0) { return $null }

    return @($targetHits | Sort-Object @{E={$_.EncodedPercent};D=$false},@{E={$_.VmafMean};D=$true},@{E={$_.VmafMin};D=$true}) | Select-Object -First 1
}

function Format-NoSizeGainVmafSkipMessage {
    param(
        [Parameter(Mandatory)][object]$Candidate,
        [Parameter(Mandatory)][double]$TargetVmaf
    )

    $qualityName = [string](Get-ObjectPropertyValue $Candidate 'QualityName' 'CRF')
    $quality = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Candidate 'Quality' $null)
    $vmafMean = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Candidate 'VmafMean' $null)
    $vmafMin = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Candidate 'VmafMin' $null)
    $encodedPercent = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Candidate 'EncodedPercent' $null)
    $predictedSize = [string](Get-ObjectPropertyValue $Candidate 'PredictedSize' '')
    $weakest = [string](Get-ObjectPropertyValue $Candidate 'WeakestSample' '')

    $sizeText = if ([string]::IsNullOrWhiteSpace($predictedSize)) {
        ('{0:0.##}%' -f [double]$encodedPercent)
    } else {
        $predictedSize
    }

    $minimumText = if ($null -ne $vmafMin) { ', minimum {0:0.###}' -f [double]$vmafMin } else { '' }
    $weakestText = if ([string]::IsNullOrWhiteSpace($weakest)) { '' } else { " Echantillon le plus faible : $weakest." }

    return ("SKIP seuil taille ab-av1 : aucun reglage retenu pour la cible VMAF {0:0.###} et le plafond de taille video de 99%. Source conservee. Essai mesure : {1} {2:0.###}, VMAF moyenne {3:0.###}{4}, taille estimee {5}.{6}" -f `
        $TargetVmaf,$qualityName,[double]$quality,[double]$vmafMean,$minimumText,$sizeText,$weakestText)
}

function Test-ShouldSkipFinalOutputWithoutSizeGain {
    param(
        [long]$SourceSizeBytes,
        [long]$OutputSizeBytes,
        [bool]$UseFixedQuality
    )

    return (-not $UseFixedQuality -and
        $SourceSizeBytes -gt 0 -and
        $OutputSizeBytes -ge $SourceSizeBytes)
}

function Format-AbAv1VmafFailureDiagnostic {
    param(
        [AllowNull()][object]$Summary = $null,
        [string]$QualityName = 'CRF',
        [int]$RetryFloor = 0
    )

    if ($null -eq $Summary -or $null -eq (Get-ObjectPropertyValue $Summary 'BestAttemptQuality' $null)) { return '' }
    $quality = Get-ObjectPropertyValue $Summary 'BestAttemptQuality' $null
    $mean = Get-ObjectPropertyValue $Summary 'BestAttemptVmafMean' $null
    $min = Get-ObjectPropertyValue $Summary 'BestAttemptVmafMin' $null
    $weakest = [string](Get-ObjectPropertyValue $Summary 'WeakestSample' '')

    return ([Environment]::NewLine +
        ("Diagnostic VMAF : meilleur {0} teste={1}, moyenne={2:0.###}, minimum={3:0.###}. Echantillon le plus faible : {4}. Action : baisser -MinVmaf ou relancer avec borne basse {0} <= {5}." -f `
            $QualityName,$quality,[double]$mean,[double]$min,$weakest,$RetryFloor))
}

function Add-VmafQuarantineRecord {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$TargetPath,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowEmptyString()][string]$ErrorText = ''
    )

    $summaryPath = if (-not [string]::IsNullOrWhiteSpace($LogDir)) { Join-Path $LogDir 'ab-av1-vmaf-search-summary.json' } else { '' }
    if ([string]::IsNullOrWhiteSpace($summaryPath) -or -not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) { return }

    try {
        $summary = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
    } catch {
        Write-Warning "Add-VmafQuarantineRecord : JSON illisible dans $summaryPath : $($_.Exception.Message)"
        return
    }
    if ([string](Get-ObjectPropertyValue $summary 'FailureReason' '') -ne 'FailedToFindSuitableCrf') { return }

    if ([string]::IsNullOrWhiteSpace($script:VmafQuarantineReportPath)) {
        $script:VmafQuarantineReportPath = Join-Path $LogDir 'vmaf-quarantine.csv'
    }

    [void]$script:VmafQuarantineRows.Add([pscustomobject]@{
        Source = $SourcePath
        Target = $TargetPath
        Encoder = [string](Get-ObjectPropertyValue $summary 'Encoder' $VideoEncoder)
        MinVmaf = Get-ObjectPropertyValue $summary 'MinVmaf' $MinVmaf
        InitialMinQuality = Get-ObjectPropertyValue $summary 'InitialMinQuality' $null
        RetryMinQuality = Get-ObjectPropertyValue $summary 'RetryMinQuality' $null
        BestAttemptQuality = Get-ObjectPropertyValue $summary 'BestAttemptQuality' $null
        BestAttemptVmafMean = Get-ObjectPropertyValue $summary 'BestAttemptVmafMean' $null
        BestAttemptVmafMin = Get-ObjectPropertyValue $summary 'BestAttemptVmafMin' $null
        WeakestSample = [string](Get-ObjectPropertyValue $summary 'WeakestSample' '')
        LogDir = $LogDir
        RetryAttempted = [bool](Get-ObjectPropertyValue $summary 'RetryAttempted' $false)
        Error = if ([string]::IsNullOrWhiteSpace($ErrorText)) { [string](Get-ObjectPropertyValue $summary 'Error' '') } else { $ErrorText }
    })
}

function Assert-ReportDestinations {
    $reports = [ordered]@{ OutputReport = $OutputReport; VmafQuarantineReport = $script:VmafQuarantineReportPath }
    foreach ($entry in $reports.GetEnumerator()) {
        $path = $entry.Value
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        $leaf = [IO.Path]::GetFileName($path)
        if (-not $leaf -or $leaf.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
            $leaf -match '[. ]$' -or [IO.Directory]::Exists($path)) {
            throw "$($entry.Key) : destination de rapport invalide '$path'."
        }
        if ([IO.Path]::GetExtension($leaf) -in $script:ReportVideoExtensions) {
            throw "$($entry.Key) : destination de rapport avec extension video interdite '$path'."
        }
        foreach ($mediaPath in $script:ReportMediaPaths) {
            if (Test-SamePath $path $mediaPath) {
                throw "$($entry.Key) : le rapport '$path' designe le media '$mediaPath'."
            }
        }
    }
    if ($OutputReport -and $script:VmafQuarantineReportPath -and
        (Test-SamePath $OutputReport $script:VmafQuarantineReportPath -CompareParents)) {
        throw "Collision entre OutputReport '$OutputReport' et VmafQuarantineReport '$script:VmafQuarantineReportPath'."
    }
}

function Export-EncodeCsvReport {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Rows)

    Assert-ReportDestinations
    $dir = Get-ParentDirectorySafe $Path
    [void][IO.Directory]::CreateDirectory($dir)
    $temporary = Join-Path $dir ("__abav1_report_{0:N}.tmp" -f [guid]::NewGuid())
    try {
        $Rows | Export-Csv -LiteralPath $temporary -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
        Assert-ReportDestinations
        [IO.File]::Move($temporary, $Path, $true)
    } finally {
        [IO.File]::Delete($temporary)
    }
}

function Export-VmafQuarantineReport {
    if ($script:VmafQuarantineRows.Count -eq 0) { return }
    if ([string]::IsNullOrWhiteSpace($script:VmafQuarantineReportPath)) { return }

    try {
        $reportPath = Get-FullPathSafe $script:VmafQuarantineReportPath
        Export-EncodeCsvReport -Path $reportPath -Rows @($script:VmafQuarantineRows)
        Write-Host "Rapport quarantaine VMAF : $reportPath" -ForegroundColor Yellow
    } catch {
        Write-Warning "Export-VmafQuarantineReport : echec de l'export : $($_.Exception.Message)"
    }
}

function Format-FileSize { param([long]$Bytes)
    if ($Bytes -ge 1GB) { return '{0:F2} GB' -f ($Bytes/1GB) }
    if ($Bytes -ge 1MB) { return '{0:F1} MB' -f ($Bytes/1MB) }
    if ($Bytes -ge 1KB) { return '{0:F0} KB' -f ($Bytes/1KB) }
    return "$Bytes B"
}

# ── ENCODE RESULT FACTORY ────────────────────────────────────
# Fabrique centralisee pour les objets resultat d'encodage.
# Les proprietes non specifiees prennent des valeurs par defaut vides/nulles.
function New-EncodeResult {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][string]$Status,
        [Alias('Error')][string]$ErrorText = '',
        [string]$Duration = '',
        [long]$SizeSrc = 0,
        [long]$SizeDst = 0,
        [string]$Ratio = '',
        [string]$QualityMode = '',
        $FixedCrf = '',
        $NvencCq = '',
        $SelectedNvencCq = '',
        $SelectedCrf = '',
        $MinVmaf = '',
        $FinalVmafEnabled = '',
        $FinalVmafMean = $null,
        $FinalVmafThreshold = $null,
        $FinalVmafPassed = $null,
        $GopFrames = $null,
        $GopFps = $null,
        $GopTargetSeconds = $null,
        $AudioSyncPlan = $null,
        $FrameRatePlan = $null,
        $ExpectedHdr = $null,
        [string]$LogDir = ''
    )

    return [pscustomobject]@{
        Source = $Source
        Target = $Target
        Status = $Status
        Error = $ErrorText
        Duration = $Duration
        SizeSrc = $SizeSrc
        SizeDst = $SizeDst
        Ratio = $Ratio
        QualityMode = $QualityMode
        FixedCrf = $FixedCrf
        NvencCq = $NvencCq
        SelectedNvencCq = $SelectedNvencCq
        SelectedCrf = $SelectedCrf
        MinVmaf = $MinVmaf
        FinalVmafEnabled = $FinalVmafEnabled
        FinalVmafMean = $FinalVmafMean
        FinalVmafThreshold = $FinalVmafThreshold
        FinalVmafPassed = $FinalVmafPassed
        GopFrames = $GopFrames
        GopFps = $GopFps
        GopTargetSeconds = $GopTargetSeconds
        AudioSyncPlan = $AudioSyncPlan
        FrameRatePlan = $FrameRatePlan
        ExpectedHdr = $ExpectedHdr
        LogDir = $LogDir
    }
}

# ── REGISTER ENCODE FAILURE ─────────────────────────────────
# Enregistre un echec d'encodage : message console, quarantaine VMAF, objet Failed.
# Retourne l'objet Failed pour ajout aux listes results/failures.
function Register-EncodeFailure {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$TargetPath,
        [Parameter(Mandatory)][string]$ErrorText,
        [string]$DisplayLabel = ''
    )

    if (-not [string]::IsNullOrWhiteSpace($DisplayLabel)) {
        Write-Host "$DisplayLabel ECHEC : $SourcePath" -ForegroundColor Red
    } else {
        Write-Host "ECHEC : $SourcePath" -ForegroundColor Red
    }
    Write-Host $ErrorText -ForegroundColor Red

    $failedLogDir = Get-DefaultLogDirectory -TargetPath $TargetPath
    Add-VmafQuarantineRecord -SourcePath $SourcePath -TargetPath $TargetPath -LogDir $failedLogDir -ErrorText $ErrorText

    return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'Failed' -Error $ErrorText -LogDir $failedLogDir
}

# ── DISK SPACE CHECK ─────────────────────────────────────────
# Verifie qu'un espace disque minimal est disponible sur le lecteur cible.
# Utilise un calcul MB inline (pas Format-FileSize) car l'ordre de definition importe.
function Assert-DiskSpaceAvailable {
    param(
        [Parameter(Mandatory)][string]$Path,
        [long]$MinimumBytes = 1GB
    )

    # API Windows : accepte les volumes locaux, lecteurs mappes et partages UNC,
    # et tient compte du quota de l'utilisateur courant.
    if ($null -eq ('Encodeuse.NativeDiskSpace' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Encodeuse {
    public static class NativeDiskSpace {
        [DllImport("kernel32.dll", EntryPoint="GetDiskFreeSpaceExW", CharSet=CharSet.Unicode, SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetFreeSpace(string path, out ulong available, out ulong total, out ulong free);
    }
}
'@ -ErrorAction Stop
    }
    $directory = Get-FullPathSafe $Path
    while (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        $parent = [IO.Path]::GetDirectoryName($directory.TrimEnd('\'))
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $directory) {
            throw "Controle d'espace disque impossible : repertoire/partage inaccessible pour $Path"
        }
        $directory = $parent
    }
    [ulong]$availableBytes = 0; [ulong]$totalBytes = 0; [ulong]$freeBytes = 0
    if (-not [Encodeuse.NativeDiskSpace]::GetFreeSpace($directory, [ref]$availableBytes, [ref]$totalBytes, [ref]$freeBytes)) {
        $nativeError = [ComponentModel.Win32Exception]::new([Runtime.InteropServices.Marshal]::GetLastWin32Error())
        throw "Controle d'espace disque impossible sur $directory : $($nativeError.Message)"
    }
    if ($availableBytes -lt $MinimumBytes) {
        $freeMB = [Math]::Round([double]$availableBytes / 1MB, 1)
        $requiredMB = [Math]::Round([double]$MinimumBytes / 1MB, 1)
        throw "Espace disque insuffisant sur ${directory}: ${freeMB} MB disponible, ${requiredMB} MB requis."
    }
}

function Test-IsDiskSpaceFailureText {
    param([AllowEmptyString()][string]$Text = '')

    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return ($Text -match 'Espace disque insuffisant|No space left on device|not enough space|There is not enough space')
}

function Assert-SourceGrainPrerequisites {
    param([Parameter(Mandatory)][ValidateSet('lsmas','ffms2')][string]$SourcePlugin)

    $python = (Get-Command -Name 'python.exe' -CommandType Application -TotalCount 1 -ErrorAction Stop).Source
    $sourceFunction = if ($SourcePlugin -eq 'ffms2') { 'ffms2.Source' } else { 'lsmas.LWLibavSource' }
    $pyCheck = @"
import vapoursynth as vs
import dfttest2

if not callable(vs.core.$sourceFunction) or not callable(dfttest2.DFTTest):
    raise RuntimeError('Fonction de lecture ou DFTTest2 indisponible.')
if not any(hasattr(vs.core, name) for name in ('dfttest2_nvrtc', 'dfttest2_cpu')):
    raise RuntimeError('Aucun backend DFTTest2 NVRTC ou CPU charge dans VapourSynth.')
"@
    $PSNativeCommandUseErrorActionPreference = $false
    $pyOutput = @(& $python -c $pyCheck 2>&1 | ForEach-Object { $_.ToString() })
    $pyExitCode = $LASTEXITCODE
    if ($pyExitCode -ne 0) {
        $detail = Get-LastNonEmptyTextLines -Text ($pyOutput -join [Environment]::NewLine) -LineCount 1
        throw "Preflight grain avec '$python' (code $pyExitCode, source $SourcePlugin) : $detail"
    }
}

function Measure-SourceGrainProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$VideoPath,
        [Parameter(Mandatory)][ValidateSet('lsmas','ffms2')][string]$SourcePlugin,
        [Parameter(Mandatory)][string]$JobTempDir,
        [AllowEmptyString()][string]$LogDir = '',
        [ValidateRange(1,10)][int]$RequestedSampleCount = 10,
        [ValidateRange(3,5)][int]$FramesPerZone = 5
    )

    $newFailedProfile = {
        param([int]$PlannedSampleCount = 0)
        return [pscustomobject]@{
            GrainScore         = [double]0.0
            SpatialScore       = [double]0.0
            TemporalScore      = [double]0.0
            CompressionScore   = $null
            Confidence         = [double]0.0
            SampleCount        = [int]$PlannedSampleCount
            ValidSampleCount   = [int]0
            MeasurementStatus  = 'Failed'
            ZoneScores         = @()
        }
    }

    if (-not (Test-Path -LiteralPath $VideoPath -PathType Leaf)) {
        return (& $newFailedProfile 0)
    }

    Write-Host '  Analyse automatique du profil de grain de la source...' -ForegroundColor Yellow

    $sourcePath = $VideoPath -replace '\\', '/'
    $sourcePathLiteral = $sourcePath.Replace("'", "\'")
    $loadLine = if ($SourcePlugin -eq 'ffms2') {
        "clip = core.ffms2.Source('$sourcePathLiteral', cache=0)"
    } else {
        "clip = core.lsmas.LWLibavSource('$sourcePathLiteral', cache=0)"
    }

    $pyAnalysis = @"
import json
import math
import statistics
import sys
import vapoursynth as vs
import dfttest2

core = vs.core
# PlaneStatsDiff est une moyenne absolue normalisee. La conversion
# diff * 255 * sqrt(pi/2) estime sigma uniquement sous l'hypothese d'un
# residu approximativement gaussien et centre.
MAD_TO_GAUSSIAN_SIGMA = math.sqrt(math.pi / 2.0)
# La division temporelle par sqrt(2) est un estimateur heuristique qui
# suppose les composantes residuelles successives approximativement independantes.
TEMPORAL_INDEPENDENCE_SCALE = math.sqrt(2.0)
# Dix zones reparties entre 8 % et 92 % limitent l'influence des generiques
# et des scenes atypiques sans decoder toute la video.
BASE_RATIOS = [0.08, 0.17, 0.26, 0.35, 0.44, 0.56, 0.65, 0.74, 0.83, 0.92]
REQUESTED_SAMPLE_COUNT = $RequestedSampleCount
REQUESTED_FRAMES_PER_ZONE = $FramesPerZone

try:
    $loadLine
except Exception as exc:
    print(f"FAIL_LOAD:{exc}", file=sys.stderr)
    sys.exit(1)

total_frames = int(clip.num_frames)
if total_frames < 3:
    print("FAIL_FRAMES:moins de trois images disponibles", file=sys.stderr)
    sys.exit(2)

# Trois a cinq images consecutives permettent de comparer un detail fixe a un
# residu qui varie dans le temps ; les videos courtes reduisent zones/frames.
frames_per_zone = min(REQUESTED_FRAMES_PER_ZONE, total_frames)
max_distinct_windows = max(1, total_frames // frames_per_zone)
target_count = min(REQUESTED_SAMPLE_COUNT, max_distinct_windows)
if target_count == 1:
    ratios = [0.50]
elif target_count == 10:
    ratios = BASE_RATIOS
else:
    ratios = [0.08 + ((0.92 - 0.08) * i / (target_count - 1)) for i in range(target_count)]

max_start = max(0, total_frames - frames_per_zone)
starts = []
for ratio in ratios:
    start = int(round(max_start * ratio))
    start = min(max(start, 0), max_start)
    if start not in starts:
        starts.append(start)

def clear_invalid_yuv_matrix(n, f):
    frame = f
    fmt = frame.format
    if (fmt.color_family == vs.YUV and (fmt.subsampling_w or fmt.subsampling_h)
            and frame.props.get('_Matrix') == 0):
        frame = frame.copy()
        frame.props['_Matrix'] = 2
    return frame

def measure_zone(start, backend):
    zone = clip[start:start + frames_per_zone]
    zone = core.std.ModifyFrame(zone, clips=zone, selector=clear_invalid_yuv_matrix)
    gray_zone = core.resize.Bicubic(zone, format=vs.GRAYS)
    denoised = dfttest2.DFTTest(
        gray_zone,
        sigma=30.0,
        tbsize=1,
        backend=backend
    )

    spatial_stats = core.std.PlaneStats(
        gray_zone,
        denoised,
        prop='SpatialResidual'
    )
    residual = core.std.MakeDiff(gray_zone, denoised)
    temporal_stats = core.std.PlaneStats(
        residual[:-1],
        residual[1:],
        prop='TemporalResidual'
    )

    # get_frame force l'evaluation du graphe : la reprise CPU doit couvrir
    # aussi une erreur NVRTC differee, pas seulement la construction DFTTest.
    spatial_values = []
    for frame_index in range(frames_per_zone):
        frame = spatial_stats.get_frame(frame_index)
        diff_value = frame.props.get('SpatialResidualDiff')
        if diff_value is None:
            raise RuntimeError('SpatialResidualDiff absent')
        spatial_values.append(
            float(diff_value) * 255.0 * MAD_TO_GAUSSIAN_SIGMA
        )

    temporal_values = []
    for frame_index in range(frames_per_zone - 1):
        frame = temporal_stats.get_frame(frame_index)
        diff_value = frame.props.get('TemporalResidualDiff')
        if diff_value is None:
            raise RuntimeError('TemporalResidualDiff absent')
        temporal_values.append(
            float(diff_value) * 255.0 * MAD_TO_GAUSSIAN_SIGMA
            / TEMPORAL_INDEPENDENCE_SCALE
        )

    return {
        'spatial_score': float(statistics.median(spatial_values)),
        'temporal_score': float(statistics.median(temporal_values))
    }

zones = []
for zone_index, start in enumerate(starts):
    try:
        try:
            measured = measure_zone(start, dfttest2.Backend.NVRTC())
            backend_name = 'NVRTC'
        except Exception as nvrtc_exc:
            print(f"ZONE_NVRTC_FALLBACK:{zone_index}:{start}:{nvrtc_exc}", file=sys.stderr)
            measured = measure_zone(start, dfttest2.Backend.CPU())
            backend_name = 'CPU'

        zones.append({
            'zone_index': zone_index,
            'start_frame': start,
            'frame_count': frames_per_zone,
            'backend': backend_name,
            'spatial_score': measured['spatial_score'],
            'temporal_score': measured['temporal_score']
        })
    except Exception as exc:
        print(f"ZONE_ERROR_AFTER_CPU:{zone_index}:{start}:{exc}", file=sys.stderr)

payload = {
    'sample_count': len(starts),
    'frames_per_zone': frames_per_zone,
    'total_frames': total_frames,
    'zones': zones
}
print('RESULT_GRAIN_PROFILE:' + json.dumps(payload, separators=(',', ':')))
"@

    $tempRoot = if (Test-Path -LiteralPath $JobTempDir -PathType Container) {
        $JobTempDir
    } else {
        [System.IO.Path]::GetTempPath()
    }
    $pyTempFile = Join-Path $tempRoot ("vapoursynth-grain-analysis-{0:N}.py" -f [guid]::NewGuid())
    $pyOutput = @()
    $pyExitCode = -1
    $python = 'python.exe'
    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $python = (Get-Command -Name $python -CommandType Application -TotalCount 1 -ErrorAction Stop).Source
        Set-Content -LiteralPath $pyTempFile -Value $pyAnalysis -Encoding UTF8 -Force
        $pyOutput = @(& $python $pyTempFile 2>&1 | ForEach-Object { $_.ToString() })
        $pyExitCode = $LASTEXITCODE
    } catch {
        $pyOutput = @($_.Exception.Message)
        $pyExitCode = -1
    } finally {
        Remove-Item -LiteralPath $pyTempFile -Force -ErrorAction SilentlyContinue
    }

    if (-not [string]::IsNullOrWhiteSpace($LogDir)) {
        Write-JobTextLog -LogDir $LogDir -FileName 'vapoursynth-grain-analysis.log' `
            -Content ("Commande : {0}`nCode de sortie : {1}`n=== python grain analysis stdout/stderr ===`n{2}" -f
                (Format-CommandLineForDisplay $python @($pyTempFile)), $pyExitCode, ($pyOutput -join "`n"))
    }

    if ($pyExitCode -ne 0) {
        $detail = Get-LastNonEmptyTextLines -Text ($pyOutput -join [Environment]::NewLine) -LineCount 1
        Write-Warning "L'analyse automatique du grain a echoue (code $pyExitCode). $detail"
        return (& $newFailedProfile 0)
    }

    $resultLine = @($pyOutput | Where-Object { $_ -like 'RESULT_GRAIN_PROFILE:*' } | Select-Object -Last 1)
    if ($resultLine.Count -eq 0) {
        Write-Warning "L'analyse automatique du grain n'a retourne aucun profil exploitable."
        return (& $newFailedProfile 0)
    }

    try {
        $jsonText = $resultLine[0].Substring('RESULT_GRAIN_PROFILE:'.Length)
        $payload = $jsonText | ConvertFrom-Json -ErrorAction Stop
        $plannedSampleCount = [int]$payload.sample_count
        if ($plannedSampleCount -lt 1) {
            return (& $newFailedProfile 0)
        }

        $zones = @($payload.zones | ForEach-Object {
            [pscustomobject]@{
                ZoneIndex     = [int]$_.zone_index
                StartFrame    = [int]$_.start_frame
                FrameCount    = [int]$_.frame_count
                Backend       = [string]$_.backend
                SpatialScore  = [double]$_.spatial_score
                TemporalScore = [double]$_.temporal_score
            }
        })
        return (Get-GrainProfileAggregate -ZoneScores $zones -SampleCount $plannedSampleCount)
    } catch {
        Write-Warning "Profil de grain invalide : $($_.Exception.Message)"
        return (& $newFailedProfile 0)
    }
}

function Measure-SourceNoiseLevel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$VideoPath,
        [Parameter(Mandatory)][string]$SourcePlugin,
        [Parameter(Mandatory)][string]$JobTempDir,
        [string]$LogDir = ''
    )

    $grainProfile = Measure-SourceGrainProfile -VideoPath $VideoPath -SourcePlugin $SourcePlugin `
        -JobTempDir $JobTempDir -LogDir $LogDir
    if ($grainProfile.MeasurementStatus -eq 'Failed') {
        Write-Warning "L'analyse automatique du bruit a echoue. Utilisation des parametres par defaut (thSAD=300, tr=2)."
        return @{ Sigma = 0.0; thSAD = 300; tr = 2 }
    }

    $sigmaResult = [double]$grainProfile.GrainScore
    $thSAD = 300
    $tr = 2
    $label = 'Modere'
    if ($sigmaResult -lt 3.0) {
        $thSAD = 150; $tr = 1; $label = 'Tres leger'
    } elseif ($sigmaResult -lt 6.0) {
        $thSAD = 250; $tr = 2; $label = 'Leger'
    } elseif ($sigmaResult -lt 12.0) {
        $thSAD = 350; $tr = 2; $label = 'Fort'
    } else {
        $thSAD = 500; $tr = 3; $label = 'Tres fort'
    }

    Write-Host ("  Auto-calibrage : bruit mesure (sigma) = {0:F3} -> Profil auto-detecte : {1} (thSAD={2}, tr={3})" -f $sigmaResult,$label,$thSAD,$tr) -ForegroundColor Green
    return @{ Sigma = $sigmaResult; thSAD = $thSAD; tr = $tr }
}


function Get-CachedSourceGrainProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.IO.FileInfo]$VideoFile,
        [Parameter(Mandatory)][ValidateSet('lsmas','ffms2')][string]$SourcePlugin,
        [Parameter(Mandatory)][string]$JobTempDir,
        [AllowEmptyString()][string]$LogDir = ''
    )

    $VideoFile.Refresh()
    $fullPath = [System.IO.Path]::GetFullPath($VideoFile.FullName)
    $cacheKey = ('{0}|{1}|{2}' -f `
        $fullPath.ToLowerInvariant(),
        $VideoFile.Length,
        $VideoFile.LastWriteTimeUtc.Ticks)
    if ($null -eq $script:GrainAnalysisCache) {
        $script:GrainAnalysisCache = @{}
    }
    if ($script:GrainAnalysisCache.ContainsKey($cacheKey)) {
        return $script:GrainAnalysisCache[$cacheKey]
    }

    $grainProfile = Measure-SourceGrainProfile `
        -VideoPath $fullPath `
        -SourcePlugin $SourcePlugin `
        -JobTempDir $JobTempDir `
        -LogDir $LogDir
    $script:GrainAnalysisCache[$cacheKey] = $grainProfile
    return $grainProfile
}

function Get-CurrentGrainFilterSettings {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$SourcePath = '')

    $selectedFilters = if ($null -eq $script:InteractiveSelectedFilters) {
        $null
    } else {
        @($script:InteractiveSelectedFilters | ForEach-Object { [string]$_ })
    }
    return [pscustomobject]@{
        SourcePath                 = $SourcePath
        VideoFilter                = [string]$script:VideoFilter
        VapourSynthFilter          = [string]$script:VapourSynthFilter
        SmDegrainThSAD             = [int]$script:SmDegrainThSAD
        SmDegrainTr                = [int]$script:SmDegrainTr
        SmDegrainRefineMotion      = [bool]$script:SmDegrainRefineMotion
        SmDegrainAutoTune          = [string]$script:SmDegrainAutoTune
        InteractiveSelectedFilters = $selectedFilters
        # Mesure de grain figee avec les filtres : c'est elle qui pilote la
        # compensation de cible VMAF, y compris en traitement par lot ou chaque
        # film possede son propre score.
        GrainScore                 = [double]$script:CurrentGrainScore
        GrainClassification        = [string]$script:CurrentGrainClassification
    }
}

function Set-CurrentGrainFilterSettings {
    [CmdletBinding()]
    param([Parameter(Mandatory)][psobject]$Settings)

    $script:VideoFilter = [string]$Settings.VideoFilter
    $script:VapourSynthFilter = [string]$Settings.VapourSynthFilter
    $script:SmDegrainThSAD = [int]$Settings.SmDegrainThSAD
    $script:SmDegrainTr = [int]$Settings.SmDegrainTr
    $script:SmDegrainRefineMotion = [bool]$Settings.SmDegrainRefineMotion
    $script:SmDegrainAutoTune = [string]$Settings.SmDegrainAutoTune
    $script:CurrentGrainScore = [double](Get-ObjectPropertyValue $Settings 'GrainScore' 0.0)
    $script:CurrentGrainClassification = [string](Get-ObjectPropertyValue $Settings 'GrainClassification' '')
    if ($null -eq $Settings.InteractiveSelectedFilters) {
        $script:InteractiveSelectedFilters = $null
    } else {
        $restoredFilters = [System.Collections.Generic.List[string]]::new()
        foreach ($filter in @($Settings.InteractiveSelectedFilters)) {
            [void]$restoredFilters.Add([string]$filter)
        }
        $script:InteractiveSelectedFilters = $restoredFilters
    }
}

function Get-GrainFilterSettingsForSource {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SourcePath)

    $fullPath = [System.IO.Path]::GetFullPath($SourcePath)
    if ($null -ne $script:GrainAnalysisSettingsBySource -and
        $script:GrainAnalysisSettingsBySource.ContainsKey($fullPath)) {
        return $script:GrainAnalysisSettingsBySource[$fullPath]
    }
    return (Get-CurrentGrainFilterSettings -SourcePath $fullPath)
}

function Get-EffectiveMinVmafForSource {
    <#
    .SYNOPSIS
        Point unique de calcul de la cible VMAF effective d'une source.
    .DESCRIPTION
        Retourne la cible nominale telle quelle si la compensation est desactivee,
        si aucune analyse de grain n'a ete demandee, ou dans un processus enfant
        parallele (l'enfant recoit deja une cible compensee par la racine : la
        recalculer produirait une double minoration).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [double]$TargetVmaf = 0.0
    )

    $nominal = if ($TargetVmaf -gt 0.0) { [double]$TargetVmaf } else { [double]$script:MinVmaf }
    $result = [pscustomobject]@{
        NominalTargetVmaf   = $nominal
        EffectiveTargetVmaf = $nominal
        GrainOffset         = 0.0
        GrainScore          = 0.0
        GrainClassification = ''
        Applied             = $false
        Reason              = ''
    }

    if ($nominal -le 0.0) { return $result }
    if (-not $script:EnableGrainVmafCompensation) { return $result }
    if ($script:_IsParallelChild) { return $result }
    if (-not $script:GrainAnalysisRequested) { return $result }

    $settings = $null
    try {
        $settings = Get-GrainFilterSettingsForSource -SourcePath $SourcePath
    } catch {
        Write-Verbose "Parametres de grain indisponibles pour '$SourcePath' : $($_.Exception.Message)"
        return $result
    }

    $grainScore = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $settings 'GrainScore' $null)
    if ($null -eq $grainScore) { return $result }
    $classification = [string](Get-ObjectPropertyValue $settings 'GrainClassification' '')

    $compensation = Get-GrainCompensatedTargetVmaf -TargetVmaf $nominal `
        -GrainScore ([double]$grainScore) -Classification $classification

    $result.EffectiveTargetVmaf = [double]$compensation.EffectiveTargetVmaf
    $result.GrainOffset         = [double]$compensation.GrainOffset
    $result.GrainScore          = [double]$grainScore
    $result.GrainClassification = $classification
    $result.Applied             = ([double]$compensation.GrainOffset -gt 0.0)
    $result.Reason              = [string]$compensation.Reason
    return $result
}

function Add-GrainFilterSettingsToChildParameters {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Parameters,
        [Parameter(Mandatory)][string]$SourcePath
    )

    $settings = Get-GrainFilterSettingsForSource -SourcePath $SourcePath
    if (-not [string]::IsNullOrWhiteSpace([string]$settings.VideoFilter)) {
        $Parameters.VideoFilter = [string]$settings.VideoFilter
        $menuFilters = Get-ObjectPropertyValue $settings 'InteractiveSelectedFilters' $null
        if ($null -ne $menuFilters) { $Parameters._InteractiveVideoFilters = [string[]]@($menuFilters) }
    }
    if ([string]$settings.VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
        $Parameters.VapourSynthFilter = [string]$settings.VapourSynthFilter
        $Parameters.VapourSynthSource = $VapourSynthSource
        if ([string]$settings.VapourSynthFilter -eq 'KNLMeansCL') {
            $Parameters.KnlMeansH = $KnlMeansH
            $Parameters.KnlMeansD = $KnlMeansD
            $Parameters.KnlMeansA = $KnlMeansA
            $Parameters.KnlMeansDeviceType = $KnlMeansDeviceType
            $Parameters.KnlMeansDeviceId = $KnlMeansDeviceId
        } else {
            $Parameters.SmDegrainTr = [int]$settings.SmDegrainTr
            $Parameters.SmDegrainThSAD = [int]$settings.SmDegrainThSAD
            $Parameters.SmDegrainRefineMotion = [bool]$settings.SmDegrainRefineMotion
            $Parameters.SmDegrainAutoTune = [string]$settings.SmDegrainAutoTune
        }
    }
    return $Parameters
}

function Invoke-PendingGrainAnalysisForSources {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][System.IO.FileInfo[]]$Sources,
        [Parameter(Mandatory)][ValidateSet('lsmas','ffms2')][string]$SourcePlugin,
        [Parameter(Mandatory)][string]$JobTempDir,
        [Parameter(Mandatory)][scriptblock]$LogDirectoryResolver
    )

    if (-not $script:GrainAnalysisRequested -or $script:GrainAnalysisCompleted) {
        return $script:GrainAnalysisSettingsBySource
    }

    $baseSettings = Get-CurrentGrainFilterSettings
    if ($null -eq $script:GrainAnalysisSettingsBySource) {
        $script:GrainAnalysisSettingsBySource = [System.Collections.Generic.Dictionary[string,object]]::new(
            [System.StringComparer]::OrdinalIgnoreCase
        )
    }
    $script:GrainAnalysisSettingsBySource.Clear()
    $orderedSources = @(
        $Sources |
            Where-Object { $null -ne $_ -and $_.Exists } |
            Sort-Object FullName
    )

    try {
        if ($orderedSources.Count -gt 0) {
            try {
                Assert-SourceGrainPrerequisites -SourcePlugin $SourcePlugin
            } catch {
                $diagnostic = $_.Exception.Message
                try {
                    $preflightLogDir = [string](& $LogDirectoryResolver $orderedSources[0])
                    Write-JobTextLog -LogDir $preflightLogDir -FileName 'grain-preflight.log' -Content $diagnostic
                } catch {
                    Write-Verbose "Journal du preflight grain indisponible : $($_.Exception.Message)"
                }
                $fallback = if ($script:GrainAnalysisVmafOnly) {
                    'Cible VMAF nominale conservee pour le lot.'
                } else {
                    'Encodage poursuivi avec les filtres de base pour le lot.'
                }
                Write-Warning "$diagnostic $fallback"
                return $script:GrainAnalysisSettingsBySource
            }
        }

        for ($index = 0; $index -lt $orderedSources.Count; $index++) {
            $source = [System.IO.FileInfo]$orderedSources[$index]
            $fullPath = [System.IO.Path]::GetFullPath($source.FullName)
            Set-CurrentGrainFilterSettings -Settings $baseSettings
            $script:GrainAnalysisCompleted = $false
            $effectiveSettings = $null
            try {
                $resolvedLogDir = & $LogDirectoryResolver $source
                $logDir = if ($null -eq $resolvedLogDir) { '' } else { [string]$resolvedLogDir }
                Write-Host ("Analyse grain film [{0}/{1}] : {2}" -f `
                    ($index + 1),$orderedSources.Count,$source.FullName) -ForegroundColor Cyan
                [void](Invoke-PendingInteractiveGrainAnalysis `
                    -RepresentativeSource $source `
                    -SourcePlugin $SourcePlugin `
                    -JobTempDir $JobTempDir `
                    -LogDir $logDir)
                $effectiveSettings = Get-CurrentGrainFilterSettings -SourcePath $fullPath
            } catch {
                Write-Warning "Analyse automatique du grain impossible pour '$fullPath' : $($_.Exception.Message)"
                Write-Warning 'Parametres de base conserves pour ce film ; analyse des autres films poursuivie.'
                $effectiveSettings = [pscustomobject]@{
                    SourcePath                  = $fullPath
                    VideoFilter                 = [string]$baseSettings.VideoFilter
                    VapourSynthFilter           = [string]$baseSettings.VapourSynthFilter
                    SmDegrainThSAD              = [int]$baseSettings.SmDegrainThSAD
                    SmDegrainTr                 = [int]$baseSettings.SmDegrainTr
                    SmDegrainRefineMotion       = [bool]$baseSettings.SmDegrainRefineMotion
                    SmDegrainAutoTune           = [string]$baseSettings.SmDegrainAutoTune
                    InteractiveSelectedFilters = $baseSettings.InteractiveSelectedFilters
                    # Analyse en echec : aucun score, donc aucune compensation VMAF
                    # pour ce film (cible nominale conservee).
                    GrainScore                  = 0.0
                    GrainClassification         = ''
                }
            } finally {
                Set-CurrentGrainFilterSettings -Settings $baseSettings
            }
            $script:GrainAnalysisSettingsBySource[$fullPath] = $effectiveSettings
        }
    } finally {
        Set-CurrentGrainFilterSettings -Settings $baseSettings
        $script:GrainAnalysisCompleted = $true
    }
    return $script:GrainAnalysisSettingsBySource
}

function Apply-GrainRecommendation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$Recommendation
    )

    $recommendedFilter = [string]$Recommendation.RecommendedFilter
    switch ($recommendedFilter) {
        'None' {
            return $true
        }
        'hqdn3d' {
            if (Test-InitialParameterBound -Name 'VideoFilter') {
                Write-Warning 'Recommandation hqdn3d non appliquee : -VideoFilter a ete fourni explicitement.'
                return $false
            }
            if ([string]$script:VapourSynthFilter -in @('SMDegrain','KNLMeansCL')) {
                Write-Warning ("Recommandation hqdn3d non appliquee : le filtre VapourSynth '{0}' est deja actif." -f `
                    $script:VapourSynthFilter)
                return $false
            }
            $hqdn3d = [string]$Recommendation.RecommendedHqdn3d
            if ([string]::IsNullOrWhiteSpace($hqdn3d)) {
                Write-Warning 'Recommandation hqdn3d incomplete : aucun parametre applicable.'
                return $false
            }
            if ($null -eq $script:InteractiveSelectedFilters) {
                $script:InteractiveSelectedFilters = [System.Collections.Generic.List[string]]::new()
                if (-not [string]::IsNullOrWhiteSpace($script:VideoFilter)) {
                    [void]$script:InteractiveSelectedFilters.Add([string]$script:VideoFilter)
                }
            }
            # L'analyse arrive apres la selection de la source : insertion en
            # tete pour conserver l'ordre historique debruitage,couleur,nettete.
            $script:InteractiveSelectedFilters.Insert(0, $hqdn3d)
            $script:VideoFilter = ($script:InteractiveSelectedFilters -join ',')
            return $true
        }
        'KNLMeansCL' {
            if (Test-InitialParameterBound -Name 'VapourSynthFilter') {
                Write-Warning 'Recommandation KNLMeansCL non appliquee : -VapourSynthFilter a ete fourni explicitement.'
                return $false
            }
            $script:VapourSynthFilter = 'KNLMeansCL'
            return $true
        }
        'SMDegrain' {
            if (Test-InitialParameterBound -Name 'VapourSynthFilter') {
                Write-Warning 'Recommandation SMDegrain non appliquee : -VapourSynthFilter a ete fourni explicitement.'
                return $false
            }
            if ((Test-InitialParameterBound -Name 'SmDegrainAutoTune') -and
                $script:SmDegrainAutoTune -eq 'Auto') {
                Write-Warning ('Recommandation SMDegrain non appliquee : -SmDegrainAutoTune Auto a ete fourni ' +
                    'explicitement et relancerait une analyse dans chaque job.')
                return $false
            }
            $script:VapourSynthFilter = 'SMDegrain'
            if ($null -ne $Recommendation.RecommendedThSAD -and -not (Test-InitialParameterBound -Name 'SmDegrainThSAD')) {
                $script:SmDegrainThSAD = [int]$Recommendation.RecommendedThSAD
            } elseif ($null -ne $Recommendation.RecommendedThSAD -and
                $script:SmDegrainThSAD -ne [int]$Recommendation.RecommendedThSAD) {
                Write-Warning ("SmDegrainThSAD explicite conserve : effectif={0}, recommande={1}." -f `
                    $script:SmDegrainThSAD,$Recommendation.RecommendedThSAD)
            }
            if ($null -ne $Recommendation.RecommendedTr -and -not (Test-InitialParameterBound -Name 'SmDegrainTr')) {
                $script:SmDegrainTr = [int]$Recommendation.RecommendedTr
            } elseif ($null -ne $Recommendation.RecommendedTr -and
                $script:SmDegrainTr -ne [int]$Recommendation.RecommendedTr) {
                Write-Warning ("SmDegrainTr explicite conserve : effectif={0}, recommande={1}." -f `
                    $script:SmDegrainTr,$Recommendation.RecommendedTr)
            }
            if ($null -ne $Recommendation.RecommendedThSAD -and
                $null -ne $Recommendation.RecommendedTr -and
                -not (Test-InitialParameterBound -Name 'SmDegrainAutoTune')) {
                # Auto fournit deja thSAD/tr : ne pas relancer l'ancien
                # auto-calibrage pendant chaque prefiltrage de job.
                $script:SmDegrainAutoTune = 'Off'
            }
            return $true
        }
        default {
            Write-Warning "Filtre automatique inconnu : $recommendedFilter"
            return $false
        }
    }
}

function Get-EncodingSourceFiles {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.IO.FileSystemInfo]$InputItem,
        [Parameter(Mandatory)][string[]]$NormalizedExtensions,
        [Parameter(Mandatory)][string]$OutputPath,
        [Parameter(Mandatory)][string]$OutputSuffix,
        [bool]$ProcessSubfolders = $false,
        [AllowEmptyString()][string]$RequestedSubfolderName = '',
        [Parameter(Mandatory)][hashtable]$SourcesByFolder
    )

    if (-not $InputItem.PSIsContainer) {
        return @([System.IO.FileInfo]$InputItem)
    }

    $inputRoot = Get-FullPathSafe $InputItem.FullName
    $outputRoot = Get-FullPathSafe $OutputPath
    $sameRoot = Test-SamePath $inputRoot $outputRoot
    $scanRoots = @()
    if ($ProcessSubfolders) {
        if (-not [string]::IsNullOrWhiteSpace($RequestedSubfolderName)) {
            $requestedRoot = Join-Path $inputRoot $RequestedSubfolderName
            if (-not (Test-Path -LiteralPath $requestedRoot -PathType Container)) {
                throw "Sous-dossier direct introuvable pour -SubfolderName '$RequestedSubfolderName' : $requestedRoot"
            }
            $scanRoots = @(Get-Item -LiteralPath $requestedRoot -ErrorAction Stop)
        } else {
            $scanRoots = @(Get-ChildItem -LiteralPath $inputRoot -Directory -Force -ErrorAction Stop | Sort-Object FullName)
        }
    } else {
        $scanRoots = @($InputItem)
    }

    $candidates = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    foreach ($scanRoot in $scanRoots) {
        $folderSources = @(
            Get-ChildItem -LiteralPath $scanRoot.FullName -File -Recurse -ErrorAction Stop |
                Where-Object { $NormalizedExtensions -contains $_.Extension.ToLowerInvariant() } |
                Where-Object { -not $_.BaseName.EndsWith($OutputSuffix,[System.StringComparison]::OrdinalIgnoreCase) } |
                Where-Object { -not (Test-IsAbAv1InternalPath -Path $_.FullName) } |
                Where-Object { $sameRoot -or -not (Test-IsSubPath $_.FullName $outputRoot) } |
                Sort-Object FullName
        )
        $SourcesByFolder[$scanRoot.FullName] = $folderSources
        foreach ($candidate in $folderSources) { $candidates.Add($candidate) }
    }
    return @($candidates | Sort-Object FullName)
}

function Show-GrainAnalysisRecommendation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$GrainProfile,
        [Parameter(Mandatory)][psobject]$Recommendation,
        [Parameter(Mandatory)][ValidateSet('LiveAction','Anime')][string]$ContentType
    )

    $displayContentType = if ($ContentType -eq 'Anime') { 'Anime' } else { 'Live-action' }
    Write-Host ''
    Write-Host '================================================' -ForegroundColor Cyan
    Write-Host ' ANALYSE AUTOMATIQUE DU GRAIN' -ForegroundColor Cyan
    Write-Host '================================================' -ForegroundColor Cyan
    Write-Host ("Type de contenu      : {0}" -f $displayContentType)
    Write-Host ("Zones demandees      : {0}" -f $GrainProfile.SampleCount)
    Write-Host ("Zones valides        : {0}" -f $GrainProfile.ValidSampleCount)
    Write-Host ''
    Write-Host ("Score grain          : {0:F2}" -f [double]$GrainProfile.GrainScore)
    Write-Host ("Score spatial        : {0:F2}" -f [double]$GrainProfile.SpatialScore)
    Write-Host ("Score temporel       : {0:F2}" -f [double]$GrainProfile.TemporalScore)
    Write-Host 'Compression          : non mesure'
    Write-Host ("Confiance            : {0:P0}" -f [double]$GrainProfile.Confidence)
    Write-Host ''
    Write-Host ("Classification       : {0}" -f $Recommendation.Classification)
    Write-Host ("Filtre recommande    : {0}" -f $Recommendation.RecommendedFilter)
    if ($Recommendation.RecommendedFilter -eq 'hqdn3d') {
        Write-Host ("Parametres           : {0}" -f $Recommendation.RecommendedHqdn3d)
    } elseif ($Recommendation.RecommendedFilter -eq 'SMDegrain') {
        Write-Host ("Parametres           : thSAD={0}, tr={1}" -f $Recommendation.RecommendedThSAD,$Recommendation.RecommendedTr)
    }
    Write-Host ("Raison               : {0}" -f $Recommendation.Reason)
    Write-Host ''
}

function Write-GrainAnalysisLog {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$LogDir,
        [Parameter(Mandatory)][System.IO.FileInfo]$Source,
        [Parameter(Mandatory)][ValidateSet('LiveAction','Anime')][string]$ContentType,
        [Parameter(Mandatory)][psobject]$GrainProfile,
        [AllowNull()][psobject]$Recommendation = $null
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    [void]$lines.Add("[GrainAnalysis] Source=$($Source.FullName)")
    [void]$lines.Add("[GrainAnalysis] ContentType=$ContentType")
    [void]$lines.Add("[GrainAnalysis] RequestedSamples=$($GrainProfile.SampleCount)")
    [void]$lines.Add("[GrainAnalysis] ValidSamples=$($GrainProfile.ValidSampleCount)")
    [void]$lines.Add("[GrainAnalysis] MeasurementStatus=$($GrainProfile.MeasurementStatus)")
    [void]$lines.Add(("[GrainAnalysis] GrainScore={0:F4}" -f [double]$GrainProfile.GrainScore))
    [void]$lines.Add(("[GrainAnalysis] SpatialScore={0:F4}" -f [double]$GrainProfile.SpatialScore))
    [void]$lines.Add(("[GrainAnalysis] TemporalScore={0:F4}" -f [double]$GrainProfile.TemporalScore))
    [void]$lines.Add('[GrainAnalysis] Compression=NotMeasured')
    [void]$lines.Add(("[GrainAnalysis] Confidence={0:F4}" -f [double]$GrainProfile.Confidence))
    if ($null -ne $Recommendation) {
        [void]$lines.Add("[GrainAnalysis] Classification=$($Recommendation.Classification)")
        [void]$lines.Add("[GrainAnalysis] RecommendedFilter=$($Recommendation.RecommendedFilter)")
        if ($Recommendation.RecommendedFilter -eq 'hqdn3d') {
            [void]$lines.Add("[GrainAnalysis] RecommendedHqdn3d=$($Recommendation.RecommendedHqdn3d)")
        } elseif ($Recommendation.RecommendedFilter -eq 'SMDegrain') {
            [void]$lines.Add("[GrainAnalysis] thSAD=$($Recommendation.RecommendedThSAD)")
            [void]$lines.Add("[GrainAnalysis] tr=$($Recommendation.RecommendedTr)")
        }
    }
    Write-JobTextLog -LogDir $LogDir -FileName 'grain-analysis.txt' -Content ($lines -join [Environment]::NewLine)
}

function Invoke-PendingInteractiveGrainAnalysis {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.IO.FileInfo]$RepresentativeSource,
        [Parameter(Mandatory)][ValidateSet('lsmas','ffms2')][string]$SourcePlugin,
        [Parameter(Mandatory)][string]$JobTempDir,
        [AllowEmptyString()][string]$LogDir = ''
    )

    if (-not $script:GrainAnalysisRequested -or $script:GrainAnalysisCompleted) { return $null }

    $snapshot = [pscustomobject]@{
        VideoFilter               = $script:VideoFilter
        VapourSynthFilter         = $script:VapourSynthFilter
        SmDegrainThSAD            = $script:SmDegrainThSAD
        SmDegrainTr               = $script:SmDegrainTr
        SmDegrainRefineMotion     = $script:SmDegrainRefineMotion
        SmDegrainAutoTune         = $script:SmDegrainAutoTune
        GrainScore                = $script:CurrentGrainScore
        GrainClassification       = $script:CurrentGrainClassification
        InteractiveSelectedFilters = if ($null -eq $script:InteractiveSelectedFilters) { $null } else { @($script:InteractiveSelectedFilters) }
    }
    # Le restore annule les FILTRES en cas d'echec, mais conserve volontairement
    # la mesure de grain : un filtre VapourSynth refuse n'invalide pas le score,
    # et la compensation de cible VMAF doit rester applicable.
    $restoreSnapshot = {
        $script:VideoFilter = $snapshot.VideoFilter
        $script:VapourSynthFilter = $snapshot.VapourSynthFilter
        $script:SmDegrainThSAD = $snapshot.SmDegrainThSAD
        $script:SmDegrainTr = $snapshot.SmDegrainTr
        $script:SmDegrainRefineMotion = $snapshot.SmDegrainRefineMotion
        $script:SmDegrainAutoTune = $snapshot.SmDegrainAutoTune
        if ($null -eq $snapshot.InteractiveSelectedFilters) {
            $script:InteractiveSelectedFilters = $null
        } else {
            $restoredFilters = [System.Collections.Generic.List[string]]::new()
            foreach ($filter in $snapshot.InteractiveSelectedFilters) { [void]$restoredFilters.Add([string]$filter) }
            $script:InteractiveSelectedFilters = $restoredFilters
        }
    }

    try {
        $grainProfile = Get-CachedSourceGrainProfile `
            -VideoFile $RepresentativeSource `
            -SourcePlugin $SourcePlugin `
            -JobTempDir $JobTempDir `
            -LogDir $LogDir
        if ($null -eq $grainProfile -or $grainProfile.MeasurementStatus -eq 'Failed') {
            if ($null -ne $grainProfile) {
                Write-GrainAnalysisLog -LogDir $LogDir -Source $RepresentativeSource `
                    -ContentType $script:GrainAnalysisContentType -GrainProfile $grainProfile
            }
            $script:CurrentGrainScore = 0.0
            $script:CurrentGrainClassification = ''
            Write-Warning 'Analyse automatique du grain impossible.'
            if ($script:GrainAnalysisVmafOnly) {
                Write-Warning 'Cible VMAF nominale conservee (aucune compensation du grain).'
            } else {
                Write-Warning 'Aucun filtre automatique ne sera applique.'
            }
            return $null
        }

        $recommendation = Resolve-GrainRecommendation `
            -GrainScore ([double]$grainProfile.GrainScore) `
            -SpatialScore ([double]$grainProfile.SpatialScore) `
            -TemporalScore ([double]$grainProfile.TemporalScore) `
            -CompressionScore $null `
            -Confidence ([double]$grainProfile.Confidence) `
            -ContentType $script:GrainAnalysisContentType
        Show-GrainAnalysisRecommendation -GrainProfile $grainProfile -Recommendation $recommendation `
            -ContentType $script:GrainAnalysisContentType
        Write-GrainAnalysisLog -LogDir $LogDir -Source $RepresentativeSource `
            -ContentType $script:GrainAnalysisContentType -GrainProfile $grainProfile -Recommendation $recommendation

        # Le score est publie avant toute decision de filtrage : il alimente la
        # compensation de cible VMAF meme lorsque aucun filtre n'est applique.
        $script:CurrentGrainScore = [double]$grainProfile.GrainScore
        $script:CurrentGrainClassification = [string]$recommendation.Classification

        if ($script:GrainAnalysisVmafOnly) {
            # Mode cible VMAF uniquement : la recommandation de debruitage est
            # mesuree et journalisee, mais jamais appliquee a l'encodage.
            $compensationPreview = Get-GrainCompensatedTargetVmaf `
                -TargetVmaf ([double]$script:MinVmaf) `
                -GrainScore ([double]$grainProfile.GrainScore) `
                -Classification ([string]$recommendation.Classification)
            if ([double]$compensationPreview.GrainOffset -gt 0.0) {
                Write-Host ("  Compensation grain : cible VMAF {0:0.##} -> {1:0.##} (-{2:0.##}), aucun filtre applique." -f `
                    [double]$script:MinVmaf, [double]$compensationPreview.EffectiveTargetVmaf, [double]$compensationPreview.GrainOffset) -ForegroundColor Green
            } else {
                Write-Host '  Compensation grain : grain non significatif, cible VMAF nominale conservee.' -ForegroundColor DarkGray
            }
            return $recommendation
        }

        $applied = Apply-GrainRecommendation -Recommendation $recommendation
        if (-not $applied) {
            return $recommendation
        }

        if ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
            try {
                Assert-VapourSynthPrerequisites `
                    -SourcePlugin $SourcePlugin `
                    -VapourSynthFilter $script:VapourSynthFilter `
                    -KnlMeansH $KnlMeansH `
                    -KnlMeansD $KnlMeansD `
                    -KnlMeansA $KnlMeansA `
                    -KnlMeansDeviceType $KnlMeansDeviceType `
                    -KnlMeansDeviceId $KnlMeansDeviceId `
                    -SmDegrainTr $script:SmDegrainTr `
                    -SmDegrainThSAD $script:SmDegrainThSAD `
                    -SmDegrainRefineMotion $script:SmDegrainRefineMotion
            } catch {
                & $restoreSnapshot
                Write-Warning "Filtre automatique VapourSynth non applique : $($_.Exception.Message)"
                Write-Warning 'Encodage poursuivi sans filtre automatique.'
                return $recommendation
            }
        }

        Write-Host ("  Recommandation appliquee : {0}." -f $recommendation.RecommendedFilter) -ForegroundColor Green
        return $recommendation
    } catch {
        & $restoreSnapshot
        Write-Warning "Analyse automatique du grain impossible : $($_.Exception.Message)"
        Write-Warning 'Aucun filtre automatique ne sera applique. Encodage poursuivi.'
        return $null
    } finally {
        # Verrou racine : pilotes serie, jobs sequentiels et jobs paralleles ne
        # doivent jamais relancer cette analyse interactive.
        $script:GrainAnalysisCompleted = $true
    }
}

function Get-VapourSynthPrefilterRequiredFreeBytes {
    param(
        [long]$SourceSizeBytes,
        [string]$VapourSynthFilter = 'Off'
    )

    $safeSourceSize = [Math]::Max(0.0, [double]$SourceSizeBytes)
    if ($VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
        return [long][Math]::Max([double]120GB, $safeSourceSize * 80.0)
    }

    return [long][Math]::Max([double]80GB, $safeSourceSize * 8.0)
}

function Assert-PostPrefilterWorkDiskSpace {
    param(
        [Parameter(Mandatory)][string]$Path,
        [long]$MinimumBytes = 24GB,
        [string]$Context = 'ab-av1 apres prefiltre'
    )

    try {
        Assert-DiskSpaceAvailable -Path $Path -MinimumBytes $MinimumBytes
    } catch {
        $requiredGB = [Math]::Round([double]$MinimumBytes / 1GB, 1)
        throw "$Context impossible : $($_.Exception.Message) Reserve minimale apres prefiltre FFV1 : ${requiredGB} GiB. Le dossier temporaire sera nettoye pour recuperer l'espace."
    }
}

function Assert-VapourSynthPrefilterDiskSpace {
    param(
        [Parameter(Mandatory)][string]$Path,
        [long]$SourceSizeBytes,
        [string]$VapourSynthFilter = 'Off',
        [string]$Context = 'VapourSynth prefiltre'
    )

    $requiredBytes = Get-VapourSynthPrefilterRequiredFreeBytes -SourceSizeBytes $SourceSizeBytes -VapourSynthFilter $VapourSynthFilter
    try {
        Assert-DiskSpaceAvailable -Path $Path -MinimumBytes $requiredBytes
    } catch {
        $requiredGB = [Math]::Round([double]$requiredBytes / 1GB, 1)
        throw "$Context impossible : $($_.Exception.Message) Marge requise pour intermediaire FFV1 VapourSynth : ${requiredGB} GiB. Libere de l'espace ou choisis un dossier de sortie sur un disque plus grand."
    }
}

function Assert-VapourSynthBatchDiskSpace {
    param(
        [AllowEmptyCollection()][object[]]$JobList,
        [Parameter(Mandatory)][string]$OutputRoot
    )

    if ($DryRun) { return }
    if ($null -eq $JobList -or @($JobList).Count -eq 0) { return }

    $maxSourceSize = 0L
    $requiredFilter = 'Off'
    $hasVapourSynthJob = $false
    foreach ($job in @($JobList)) {
        $sourcePath = [string](Get-ObjectPropertyValue $job 'Source' '')
        if ([string]::IsNullOrWhiteSpace($sourcePath) -or -not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) { continue }
        $settings = Get-GrainFilterSettingsForSource -SourcePath $sourcePath
        $jobFilter = [string]$settings.VapourSynthFilter
        if ($jobFilter -notin @('KNLMeansCL','SMDegrain')) { continue }
        $hasVapourSynthJob = $true
        $sourceSize = [long](Get-Item -LiteralPath $sourcePath -ErrorAction Stop).Length
        if ($sourceSize -ge $maxSourceSize) {
            $maxSourceSize = $sourceSize
            $requiredFilter = $jobFilter
        }
    }

    if (-not $hasVapourSynthJob) { return }
    Assert-VapourSynthPrefilterDiskSpace -Path $OutputRoot -SourceSizeBytes $maxSourceSize -VapourSynthFilter $requiredFilter -Context 'Precheck lot VapourSynth'
}

# ── VAPOURSYNTH / KNLMEANSCL (EXPERIMENTAL) ─────────────────

# Verifie que vspipe, Python, vapoursynth, core.knlm et core.lsmas/ffms2 sont disponibles.
# Lance egalement un test runtime court sur un clip synthetique.
function Assert-VapourSynthPrerequisites {
    param(
        [Parameter(Mandatory)][string]$SourcePlugin,  # 'lsmas' ou 'ffms2'
        [string]$DeinterlaceFilter = 'off',
        [string]$VapourSynthFilter = 'Off',
        [double]$KnlMeansH = 1.2,
        [int]$KnlMeansD = 1,
        [int]$KnlMeansA = 2,
        [ValidateSet('gpu','cpu')][string]$KnlMeansDeviceType = 'gpu',
        [ValidateRange(0,15)][int]$KnlMeansDeviceId = 0,
        [int]$SmDegrainTr = 2,
        [int]$SmDegrainThSAD = 300,
        [bool]$SmDegrainRefineMotion = $false
    )

    # 1. vspipe dans le PATH
    if (-not (Get-Command 'vspipe' -ErrorAction SilentlyContinue)) {
        throw "VapourSynth prerequis : 'vspipe' introuvable dans le PATH. Installez VapourSynth et assurez-vous que vspipe est dans le PATH."
    }

    # 2. Python + import vapoursynth
    $pyCheck = @'
import sys
try:
    import vapoursynth as vs
except ImportError as e:
    print(f"FAIL_IMPORT:{e}", file=sys.stderr)
    sys.exit(1)
core = vs.core
errors = []

# PLUGIN CHECKS
if PLUGIN_CHECK_LSMAS and not hasattr(core, 'lsmas'):
    errors.append("core.lsmas (LSMASHSource) introuvable - requis pour VapourSynthSource=lsmas")
if PLUGIN_CHECK_FFMS2 and not hasattr(core, 'ffms2'):
    errors.append("core.ffms2 introuvable - requis pour VapourSynthSource=ffms2")

if KNLMEANS_CHECK:
    if not hasattr(core, 'knlm'):
        errors.append("core.knlm (KNLMeansCL) introuvable")

if QTGMC_CHECK:
    try:
        import havsfunc as haf
    except ImportError as e:
        errors.append(f"havsfunc (requis pour QTGMC) introuvable : {e}")

if SMDEGRAIN_CHECK:
    try:
        import havsfunc as haf
    except ImportError as e:
        errors.append(f"havsfunc (requis pour SMDegrain) introuvable : {e}")
    if not hasattr(core, 'mv'):
        errors.append("core.mv (MVTools) introuvable - requis pour SMDegrain")
    try:
        import dfttest2
    except ImportError as e:
        errors.append(f"dfttest2 (prefiltre GPU pour SMDegrain) introuvable : {e}")

if errors:
    print("FAIL_PLUGINS:" + ";".join(errors), file=sys.stderr)
    sys.exit(2)

# Test runtime court sur clip synthetique.
try:
    # Le chemin QTGMC/MVTools installe peut planter sur le clip 64x64.
    test_width = 1920 if KNLMEANS_CHECK else (320 if (SMDEGRAIN_CHECK or QTGMC_CHECK) else 64)
    test_height = 1080 if KNLMEANS_CHECK else (240 if (SMDEGRAIN_CHECK or QTGMC_CHECK) else 64)
    test_length = 5 if (KNLMEANS_CHECK or SMDEGRAIN_CHECK) else 4
    blank = core.std.BlankClip(width=test_width, height=test_height, length=test_length, format=vs.YUV420P8)
    clip = blank
    if QTGMC_CHECK:
        import havsfunc as haf
        clip = haf.QTGMC(clip, Preset='ultra fast', TFF=True)
    if KNLMEANS_CHECK:
        clip16 = core.resize.Bicubic(clip, format=vs.YUV420P16)
        clip = core.knlm.KNLMeansCL(clip16, d=KNLMEANS_D, a=KNLMEANS_A, h=KNLMEANS_H, channels='Y', device_type='KNLMEANS_DEVICE_TYPE', device_id=KNLMEANS_DEVICE_ID)
        clip = core.knlm.KNLMeansCL(clip, d=KNLMEANS_D, a=KNLMEANS_A, h=KNLMEANS_H_CHROMA, channels='UV', device_type='KNLMEANS_DEVICE_TYPE', device_id=KNLMEANS_DEVICE_ID)
    if SMDEGRAIN_CHECK:
        import havsfunc as haf
        import dfttest2
        clip16 = core.resize.Bicubic(clip, format=vs.YUV420P16)
        try:
            prefilter = dfttest2.DFTTest(clip16, sigma=4.0, backend=dfttest2.Backend.NVRTC())
            prefilter.get_frame(0)
        except Exception:
            prefilter = dfttest2.DFTTest(clip16, sigma=4.0, backend=dfttest2.Backend.CPU())
        clip = haf.SMDegrain(clip16, tr=SMDEGRAIN_TR, thSAD=SMDEGRAIN_THSAD, prefilter=prefilter, RefineMotion=SMDEGRAIN_REFINE)
    clip.get_frame(0)
    clip.set_output()
except Exception as e:
    print(f"FAIL_RUNTIME:{e}", file=sys.stderr)
    sys.exit(3)
print("OK")
'@

    $pluginCheckLsmas = if ($SourcePlugin -eq 'lsmas') { 'True' } else { 'False' }
    $pluginCheckFfms2 = if ($SourcePlugin -eq 'ffms2') { 'True' } else { 'False' }
    $knlMeansCheck = if ($VapourSynthFilter -eq 'KNLMeansCL') { 'True' } else { 'False' }
    $smDegrainCheck = if ($VapourSynthFilter -eq 'SMDegrain') { 'True' } else { 'False' }
    $qtgmcCheck = if ($DeinterlaceFilter -eq 'qtgmc') { 'True' } else { 'False' }
    $knlH = $KnlMeansH.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
    $knlHChroma = ($KnlMeansH * 0.6).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
    $smRefineVal = if ($SmDegrainRefineMotion) { 'True' } else { 'False' }

    $pyScript = $pyCheck `
        -replace 'PLUGIN_CHECK_LSMAS', $pluginCheckLsmas `
        -replace 'PLUGIN_CHECK_FFMS2', $pluginCheckFfms2 `
        -replace 'KNLMEANS_CHECK', $knlMeansCheck `
        -replace 'SMDEGRAIN_CHECK', $smDegrainCheck `
        -replace 'QTGMC_CHECK', $qtgmcCheck `
        -replace 'KNLMEANS_DEVICE_TYPE', $KnlMeansDeviceType `
        -replace 'KNLMEANS_DEVICE_ID', ([string]$KnlMeansDeviceId) `
        -replace 'KNLMEANS_H_CHROMA', $knlHChroma `
        -replace 'KNLMEANS_H', $knlH `
        -replace 'KNLMEANS_D', ([string]$KnlMeansD) `
        -replace 'KNLMEANS_A', ([string]$KnlMeansA) `
        -replace 'SMDEGRAIN_TR', ([string]$SmDegrainTr) `
        -replace 'SMDEGRAIN_THSAD', ([string]$SmDegrainThSAD) `
        -replace 'SMDEGRAIN_REFINE', $smRefineVal

    $pyTempFile = Join-Path ([IO.Path]::GetTempPath()) ('encodeuse-vs-preflight-' + [guid]::NewGuid().ToString('N') + '.py')
    try {
        Set-Content -LiteralPath $pyTempFile -Value $pyScript -Encoding UTF8 -Force
        $pyOutput = & python $pyTempFile 2>&1 | ForEach-Object { $_.ToString() }
        $pyExitCode = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath $pyTempFile -Force -ErrorAction SilentlyContinue
    }

    if ($pyExitCode -ne 0) {
        $pyText = $pyOutput -join [Environment]::NewLine
        throw "VapourSynth prerequis echoue (code $pyExitCode) :`n$pyText`n`nVerifiez : python, vapoursynth, havsfunc (QTGMC/SMDegrain), MVTools, dfttest2, drivers CUDA/OpenCL GPU. Filtres testes : KNLMeansCL=$knlMeansCheck, SMDegrain=$smDegrainCheck."
    }

    Write-Host '  VapourSynth prerequis : OK (runtime test reussi).' -ForegroundColor Green
}

function New-VapourSynthScript {
    param(
        [Parameter(Mandatory)][string]$VideoOnlyPath,
        [Parameter(Mandatory)][string]$OutputVpyPath,
        [Parameter(Mandatory)][string]$SourcePlugin,   # 'lsmas' ou 'ffms2'
        [string]$DeinterlaceFilter = 'off',
        [string]$QtgmcPreset       = 'fast',
        [bool]$QtgmcUltra          = $false,
        [bool]$Tff                 = $true,
        [switch]$NormalizeTo25Fps,
        [double]$ExpectedDurationSeconds = 0.0,
        [string]$VapourSynthFilter = 'Off',
        [double]$H                 = 1.2,
        [int]$D                    = 1,
        [int]$A                    = 2,
        [string]$DeviceType        = 'gpu',
        [int]$DeviceId             = 0,
        [int]$SmDegrainTr          = 2,
        [int]$SmDegrainThSAD       = 300,
        [bool]$SmDegrainRefineMotion = $false
    )

    $sourcePath = $VideoOnlyPath -replace '\\', '/'
    $sourcePathLiteral = $sourcePath.Replace('\', '\\').Replace("'", "\'")
    $hInv = $H.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)

    if ($NormalizeTo25Fps) {
        # L-SMASH ignore fpsnum si des PTS manquent ; FFMS2 reconstruit ici la timeline.
        $indexPathLiteral = ($OutputVpyPath + '.ffindex').Replace('\', '/').Replace("'", "\'")
        $loadLine = "clip = core.ffms2.Source('$sourcePathLiteral', cachefile='$indexPathLiteral', fpsnum=25, fpsden=1)"
    } elseif ($SourcePlugin -eq 'ffms2') {
        $loadLine = "clip = core.ffms2.Source('$sourcePathLiteral')"
    } else {
        $loadLine = "clip = core.lsmas.LWLibavSource('$sourcePathLiteral')"
    }

    $vpyContent = [System.Text.StringBuilder]::new()
    [void]$vpyContent.AppendLine("# VapourSynth script genere automatiquement par encodeuse.v3.vapoursynth.ps1")
    [void]$vpyContent.AppendLine("# Source : $VideoOnlyPath")
    [void]$vpyContent.AppendLine("import vapoursynth as vs")
    [void]$vpyContent.AppendLine("core = vs.core")
    if ($DeinterlaceFilter -eq 'qtgmc' -or $VapourSynthFilter -eq 'SMDegrain') {
        [void]$vpyContent.AppendLine("import havsfunc as haf")
    }
    if ($VapourSynthFilter -eq 'SMDegrain') {
        [void]$vpyContent.AppendLine("import dfttest2")
    }
    [void]$vpyContent.AppendLine("")
    if ($NormalizeTo25Fps) {
        [void]$vpyContent.AppendLine("if not hasattr(core, 'ffms2'):")
        [void]$vpyContent.AppendLine("    raise RuntimeError('FFMS2 requis pour normaliser cette source entrelacee a 25 i/s avant QTGMC')")
    }
    [void]$vpyContent.AppendLine($loadLine)
    [void]$vpyContent.AppendLine("")
    if ($NormalizeTo25Fps) {
        $durationInv = $ExpectedDurationSeconds.ToString('0.#########', [Globalization.CultureInfo]::InvariantCulture)
        [void]$vpyContent.AppendLine("if clip.fps_num != 25 * clip.fps_den or abs(clip.num_frames * clip.fps_den / clip.fps_num - $durationInv) > 0.08:")
        [void]$vpyContent.AppendLine("    raise RuntimeError('Normalisation FFMS2 25 i/s invalide : cadence ou duree non conservee avant QTGMC')")
        [void]$vpyContent.AppendLine("")
    }

    if ($DeinterlaceFilter -eq 'qtgmc') {
        $tffVal = if ($Tff) { 'True' } else { 'False' }
        $qtgmcOpts = "Preset=`"$QtgmcPreset`", TFF=$tffVal, Sharpness=0.4"
        if ($QtgmcUltra) {
            $qtgmcOpts += ", SourceMatch=3, Lossless=2"
        }
        [void]$vpyContent.AppendLine("# Desentrelacement QTGMC")
        [void]$vpyContent.AppendLine("clip = haf.QTGMC(clip, $qtgmcOpts)")
        [void]$vpyContent.AppendLine("")
    }

    if ($VapourSynthFilter -eq 'KNLMeansCL') {
        [void]$vpyContent.AppendLine("# Convertir en YUV420P16 pour KNLMeansCL (evite artefacts sur 8-bit)")
        [void]$vpyContent.AppendLine("clip = core.resize.Bicubic(clip, format=vs.YUV420P16)")
        [void]$vpyContent.AppendLine("# Nettoyage grain KNLMeansCL - luminance (Y) force h pleine")
        [void]$vpyContent.AppendLine("clip = core.knlm.KNLMeansCL(clip, d=$D, a=$A, h=$hInv, channels='Y', device_type='$DeviceType', device_id=$DeviceId)")
        $hChroma = ($H * 0.6).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
        [void]$vpyContent.AppendLine("# Nettoyage grain KNLMeansCL - chrominance (UV) force h reduite")
        [void]$vpyContent.AppendLine("clip = core.knlm.KNLMeansCL(clip, d=$D, a=$A, h=$hChroma, channels='UV', device_type='$DeviceType', device_id=$DeviceId)")
        [void]$vpyContent.AppendLine("")
    }

    if ($VapourSynthFilter -eq 'SMDegrain') {
        $refineVal = if ($SmDegrainRefineMotion) { 'True' } else { 'False' }
        [void]$vpyContent.AppendLine("# Conversion YUV420P16 pour precision de calcul")
        [void]$vpyContent.AppendLine("clip = core.resize.Bicubic(clip, format=vs.YUV420P16)")
        [void]$vpyContent.AppendLine("# Prefiltre DFTTest2 pour guider MVTools (CUDA/NVRTC avec repli CPU)")
        [void]$vpyContent.AppendLine("try:")
        [void]$vpyContent.AppendLine("    prefilter = dfttest2.DFTTest(clip, sigma=4.0, backend=dfttest2.Backend.NVRTC())")
        [void]$vpyContent.AppendLine("    prefilter.get_frame(0)")
        [void]$vpyContent.AppendLine("except Exception:")
        [void]$vpyContent.AppendLine("    prefilter = dfttest2.DFTTest(clip, sigma=4.0, backend=dfttest2.Backend.CPU())")
        [void]$vpyContent.AppendLine("# SMDegrain temporel avec compensation de mouvement")
        [void]$vpyContent.AppendLine("clip = haf.SMDegrain(clip, tr=$SmDegrainTr, thSAD=$SmDegrainThSAD, prefilter=prefilter, RefineMotion=$refineVal, contrasharp=True, plane=4)")
        [void]$vpyContent.AppendLine("")
    }

    [void]$vpyContent.AppendLine("clip.get_frame(0)")
    [void]$vpyContent.AppendLine("clip.set_output()")

    Set-Content -LiteralPath $OutputVpyPath -Value ($vpyContent.ToString()) -Encoding UTF8 -Force
    return $OutputVpyPath
}

function Assert-VapourSynthSourceTiming {
    param(
        [Parameter(Mandatory)][string]$Path,
        [AllowEmptyString()][string]$LogDir = '',
        [string]$DeinterlaceFilter = 'off',
        [AllowNull()]$VideoStream = $null
    )
    # Le pipe Y4M impose une cadence fixe. Examiner les PTS de TOUS les paquets,
    # sans decoder les images, pour ne pas aplatir silencieusement une source VFR.
    $probeArgs = @('-v','error','-select_streams','v:0','-show_entries','packet=pts_time','-of','json',$Path)
    Write-CommandLog -LogDir $LogDir -FileName 'command-vs-timing.txt' -Command ffprobe -ArgumentList $probeArgs
    $timing = Invoke-JsonCommand -FilePath ffprobe -ArgumentList $probeArgs
    $timestamps = [Collections.Generic.List[double]]::new()
    $missingPts = 0
    foreach ($packet in @(Get-ObjectPropertyValue $timing 'packets' @())) {
        $pts = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $packet 'pts_time' $null)
        if ($null -eq $pts -or -not [double]::IsFinite($pts)) { $missingPts++; continue }
        $timestamps.Add($pts)
    }
    if ($timestamps.Count -eq 0) { throw 'VapourSynth : aucun PTS video, cadence non verifiable.' }
    $timestamps.Sort()
    $minStep = [double]::PositiveInfinity; $maxStep = 0.0
    $duplicatePts = 0; $steps25Fps = 0
    for ($i=1; $i -lt $timestamps.Count; $i++) {
        $step = $timestamps[$i] - $timestamps[$i-1]
        if ($step -le 0) { $duplicatePts++ }
        if ([math]::Abs($step - 0.04) -le 0.001001) { $steps25Fps++ }
        $minStep = [math]::Min($minStep,$step); $maxStep = [math]::Max($maxStep,$step)
    }
    # Cas HDTV H.264 25 images/50 champs declare a 50 images/s : ne jamais lire a double vitesse.
    $normalizeTo25Fps = ($DeinterlaceFilter -eq 'qtgmc' -and $timestamps.Count -gt 2 -and
        [string](Get-ObjectPropertyValue $VideoStream 'codec_name' '') -eq 'h264' -and
        [string](Get-ObjectPropertyValue $VideoStream 'field_order' '') -in @('tt','tb','bt','bb') -and
        [string](Get-ObjectPropertyValue $VideoStream 'avg_frame_rate' '') -eq '50/1' -and
        [string](Get-ObjectPropertyValue $VideoStream 'r_frame_rate' '') -eq '50/1' -and
        ([double]$missingPts / ($timestamps.Count + $missingPts)) -le 0.01 -and
        ([double]$steps25Fps / ($timestamps.Count - 1)) -ge 0.99)
    $expectedDuration = if ($normalizeTo25Fps) { $timestamps[-1] - $timestamps[0] + 0.04 } else { 0.0 }
    # Matroska quantifie souvent les PTS a 1 ms : accepter cette alternance CFR.
    $variable = $timestamps.Count -gt 2 -and ($maxStep-$minStep) -gt [math]::Max(0.002,0.02*$minStep)
    Write-JobJsonLog -LogDir $LogDir -FileName 'vs-source-timing.json' -Object @{
        PacketCount=($timestamps.Count+$missingPts); MissingPts=$missingPts; DuplicatePts=$duplicatePts
        MinStep=$minStep; MaxStep=$maxStep; Variable=$variable
        NormalizeTo25Fps=$normalizeTo25Fps; ExpectedDurationSeconds=$expectedDuration
        SourcePlugin=if ($normalizeTo25Fps) { 'ffms2' } else { 'unchanged' }
    }
    if ($normalizeTo25Fps) {
        Write-Warning "VapourSynth : source entrelacee 25 images/50 champs declaree a 50 i/s ($missingPts PTS absents/invalides, $duplicatePts doublons). Normalisation FFMS2 a 25 i/s par duplication/suppression selon les timestamps, puis QTGMC a 50 i/s ; duree attendue $expectedDuration s."
        return [pscustomobject]@{ NormalizeTo25Fps=$true; ExpectedDurationSeconds=$expectedDuration }
    }
    if ($missingPts -gt 0) { throw "VapourSynth : $missingPts PTS source absents/invalides, cadence non verifiable. Diagnostic : vs-source-timing.json." }
    if ($duplicatePts -gt 0) { throw 'VapourSynth : PTS video dupliques, cadence non verifiable.' }
    if ($variable) {
        throw "VapourSynth : cadence variable (VFR) detectee ($minStep a $maxStep s). Le transport Y4M aplatirait les PTS. Utiliser une chaine conservant les timestamps ; aucun prefiltrage effectue."
    }
}

# Prefiltre la video via VapourSynth + KNLMeansCL/SMDegrain et produit un intermediaire FFV1 seekable.
# Retourne le chemin du fichier intermediaire prefiltre.
function New-VapourSynthPrefilter {
    param(
        [Parameter(Mandatory)][string]$VideoOnlyPath,
        [Parameter(Mandatory)][string]$JobTempDir,
        [AllowEmptyString()][string]$LogDir = '',
        [string]$SourcePlugin  = 'lsmas',
        [string]$DeinterlaceFilter = 'off',
        [string]$QtgmcPreset       = 'fast',
        [bool]$QtgmcUltra          = $false,
        [bool]$Tff                 = $true,
        [string]$VapourSynthFilter = 'Off',
        [double]$H             = 1.2,
        [int]$D                = 1,
        [int]$A                = 2,
        [string]$DeviceType    = 'gpu',
        [int]$DeviceId         = 0,
        [int]$SmDegrainTr      = 2,
        [int]$SmDegrainThSAD   = 300,
        [bool]$SmDegrainRefineMotion = $false,
        [string]$SmDegrainAutoTune = 'Auto'
    )

    # VapourSynth produit un FFV1 1080p/SD tres volumineux; garder une marge avant le pipe.
    $srcSize = (Get-Item -LiteralPath $VideoOnlyPath -ErrorAction Stop).Length
    Assert-VapourSynthPrefilterDiskSpace -Path $JobTempDir -SourceSizeBytes $srcSize -VapourSynthFilter $VapourSynthFilter -Context 'VapourSynth prefiltre'
    $sourceProbe = Get-FFprobeJsonCached -Path $VideoOnlyPath
    $sourceVideo = @($sourceProbe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
    $timingPlan = Assert-VapourSynthSourceTiming -Path $VideoOnlyPath -LogDir $LogDir -DeinterlaceFilter $DeinterlaceFilter -VideoStream $sourceVideo
    $normalizeTo25Fps = ($null -ne $timingPlan -and $timingPlan.NormalizeTo25Fps)
    $expectedDuration = if ($normalizeTo25Fps) { [double]$timingPlan.ExpectedDurationSeconds } else { 0.0 }
    $transportFilters = [Collections.Generic.List[string]]::new()
    $sourceSar = [string](Get-ObjectPropertyValue $sourceVideo 'sample_aspect_ratio' '')
    if ($sourceSar -match '^[1-9][0-9]*:[1-9][0-9]*$') {
        [void]$transportFilters.Add(('setsar={0}:max=1000000' -f $sourceSar.Replace(':','/')))
    }
    $transportColor = New-HdrSetParamsFilter -HdrInfo (Get-VideoDynamicRangeInfo -VideoStream $sourceVideo)
    if ($transportColor) { [void]$transportFilters.Add($transportColor) }

    $finalTr = $SmDegrainTr
    $finalThSAD = $SmDegrainThSAD
    if ($VapourSynthFilter -eq 'SMDegrain' -and $SmDegrainAutoTune -eq 'Auto') {
        $measure = Measure-SourceNoiseLevel -VideoPath $VideoOnlyPath -SourcePlugin $SourcePlugin -JobTempDir $JobTempDir -LogDir $LogDir
        $finalTr = $measure.tr
        $finalThSAD = $measure.thSAD
    }

    # Generer le script .vpy
    $vpyPath = Join-Path $JobTempDir 'vapoursynth-script.vpy'
    [void](New-VapourSynthScript -VideoOnlyPath $VideoOnlyPath -OutputVpyPath $vpyPath `
        -SourcePlugin $SourcePlugin -DeinterlaceFilter $DeinterlaceFilter -QtgmcPreset $QtgmcPreset `
        -QtgmcUltra $QtgmcUltra -Tff $Tff -NormalizeTo25Fps:$normalizeTo25Fps -ExpectedDurationSeconds $expectedDuration -VapourSynthFilter $VapourSynthFilter `
        -H $H -D $D -A $A -DeviceType $DeviceType -DeviceId $DeviceId `
        -SmDegrainTr $finalTr -SmDegrainThSAD $finalThSAD -SmDegrainRefineMotion $SmDegrainRefineMotion)
    Write-Host "  VapourSynth script genere : $vpyPath" -ForegroundColor DarkCyan

    # Chemin de sortie intermediaire
    $prefilteredPath = Join-Path $JobTempDir 'prefiltered-video-only.mkv'

    # Construire les arguments vspipe
    $vspipeArgs = @('--container', 'y4m', '--progress', $vpyPath, '-')
    Write-CommandLog -LogDir $LogDir -FileName 'command-vspipe-prefilter.txt' -Command 'vspipe' -ArgumentList $vspipeArgs

    # Construire les arguments ffmpeg (ingestion pipe y4m -> FFV1)
    $ffIngestArgs = @(
        '-y', '-hide_banner', '-loglevel', 'warning',
        '-f', 'yuv4mpegpipe', '-i', 'pipe:0',
        '-c:v', 'ffv1', '-level', '3',
        '-threads', '0'
    )
    # Y4M ne transporte ni les tags couleur ni le SAR de VapourSynth.
    if ($transportFilters.Count -gt 0) { $ffIngestArgs += @('-vf', ($transportFilters -join ',')) }
    $ffIngestArgs += $prefilteredPath
    Write-CommandLog -LogDir $LogDir -FileName 'command-ffmpeg-vspipe-ingest.txt' -Command 'ffmpeg' -ArgumentList $ffIngestArgs

    Write-Host "  VapourSynth $VapourSynthFilter prefiltre en cours (vspipe | ffmpeg FFV1)..." -ForegroundColor Yellow
    Write-Host "  Source    : $VideoOnlyPath" -ForegroundColor DarkCyan
    Write-Host "  Sortie    : $prefilteredPath" -ForegroundColor DarkCyan

    # Ecrire le log vspipe dans un fichier
    $vspipeLogPath = Join-Path $LogDir 'vspipe-prefilter.log'

    # Executer la pipeline : vspipe | ffmpeg
    $psiVspipe = [System.Diagnostics.ProcessStartInfo]::new()
    $psiVspipe.FileName               = 'vspipe'
    $psiVspipe.UseShellExecute        = $false
    $psiVspipe.RedirectStandardOutput = $true
    $psiVspipe.RedirectStandardError  = $true
    foreach ($arg in $vspipeArgs) {
        [void]$psiVspipe.ArgumentList.Add($arg)
    }

    $psiFfmpeg = [System.Diagnostics.ProcessStartInfo]::new()
    $psiFfmpeg.FileName               = 'ffmpeg'
    $psiFfmpeg.UseShellExecute        = $false
    $psiFfmpeg.RedirectStandardInput  = $true
    $psiFfmpeg.RedirectStandardError  = $true
    foreach ($arg in $ffIngestArgs) {
        [void]$psiFfmpeg.ArgumentList.Add($arg)
    }

    $vspipeProcess = [System.Diagnostics.Process]::new()
    $vspipeProcess.StartInfo = $psiVspipe
    $ffmpegProcess = [System.Diagnostics.Process]::new()
    $ffmpegProcess.StartInfo = $psiFfmpeg

    try {
        [void]$vspipeProcess.Start()
        [void]$ffmpegProcess.Start()

        # Lire stderr ffmpeg en arriere-plan
        $ffmpegStderrTask = $ffmpegProcess.StandardError.ReadToEndAsync()

        # Preparer la lecture de stderr vspipe pour la progression
        $vspipeStderr = $vspipeProcess.StandardError
        $vspipeStderrBuilder = [System.Text.StringBuilder]::new()

        # Pipe stdout vspipe -> stdin ffmpeg par blocs
        $vspipeOut  = $vspipeProcess.StandardOutput.BaseStream
        $ffmpegIn   = $ffmpegProcess.StandardInput.BaseStream

        $phaseMsg = if ($DeinterlaceFilter -eq 'qtgmc' -and $VapourSynthFilter -eq 'KNLMeansCL') {
            'QTGMC + KNLMeansCL'
        } elseif ($DeinterlaceFilter -eq 'qtgmc' -and $VapourSynthFilter -eq 'SMDegrain') {
            'QTGMC + SMDegrain'
        } elseif ($DeinterlaceFilter -eq 'qtgmc') {
            'QTGMC GPU'
        } elseif ($VapourSynthFilter -eq 'SMDegrain') {
            'SMDegrain'
        } else {
            'KNLMeansCL GPU'
        }

        $pipeCopyException = $null
        try {
            $copyTask = $vspipeOut.CopyToAsync($ffmpegIn)
            $readTask = $vspipeStderr.ReadLineAsync()
            $vspipeProgressStart = Get-Date

            while (-not $copyTask.IsCompleted) {
                if ($readTask.IsCompleted) {
                    $line = $readTask.Result
                    if ($null -ne $line) {
                        [void]$vspipeStderrBuilder.AppendLine($line)

                        # Extraire: Frame: 120/12000 (1.00%) fps: 15.42
                        # VSPipe R76 peut aussi emettre seulement "Frame: 120/12000".
                        $progressMatch = [regex]::Match($line, 'Frame:\s*(?<Frame>\d+)/(?<Total>\d+)(?:\s*\((?<Percent>[\d.,]+)%\))?(?:\s*fps:\s*(?<Fps>[\d.,]+))?')
                        if ($progressMatch.Success) {
                            $frame = [int64]$progressMatch.Groups['Frame'].Value
                            $total = [int64]$progressMatch.Groups['Total'].Value
                            $percentValue = if ($progressMatch.Groups['Percent'].Success) {
                                [double]::Parse(($progressMatch.Groups['Percent'].Value).Replace(',', '.'), [System.Globalization.CultureInfo]::InvariantCulture)
                            } elseif ($total -gt 0) {
                                ([double]$frame / [double]$total) * 100.0
                            } else {
                                -1.0
                            }
                            $percent = if ($percentValue -ge 0.0) { [int][math]::Min(100, [math]::Floor($percentValue)) } else { -1 }

                            $fpsValue = $null
                            if ($progressMatch.Groups['Fps'].Success) {
                                $fpsValue = [double]::Parse(($progressMatch.Groups['Fps'].Value).Replace(',', '.'), [System.Globalization.CultureInfo]::InvariantCulture)
                            } else {
                                $elapsedSeconds = ((Get-Date) - $vspipeProgressStart).TotalSeconds
                                if ($elapsedSeconds -gt 0.0 -and $frame -gt 0) { $fpsValue = [double]$frame / $elapsedSeconds }
                            }
                            $fps = if ($null -ne $fpsValue -and $fpsValue -gt 0.0) { $fpsValue.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture) } else { '' }
                            $eta = ''
                            if ($null -ne $fpsValue -and $fpsValue -gt 0.0 -and $total -gt $frame) {
                                $eta = Format-ProgressDuration (([double]($total - $frame)) / $fpsValue)
                            }
                            Update-ProgressState -Phase 'VapourSynth prefiltre' -Percent $percent -Fps $fps -Eta $eta -Message ("{0} | frame {1}/{2}" -f $phaseMsg,$frame,$total)
                        }
                        $readTask = $vspipeStderr.ReadLineAsync()
                    }
                }
                Start-Sleep -Milliseconds 250
            }
            [void]$copyTask.GetAwaiter().GetResult()
        } catch {
            $pipeCopyException = $_.Exception
        } finally {
            try { $ffmpegIn.Close() } catch {}
        }

        $vspipeProcess.WaitForExit()
        $ffmpegProcess.WaitForExit()

        # Recuperer le reste du log vspipe sans chevaucher la lecture async en cours.
        try {
            if ($null -ne $readTask) {
                $line = $readTask.GetAwaiter().GetResult()
                while ($null -ne $line) {
                    [void]$vspipeStderrBuilder.AppendLine($line)
                    $line = $vspipeStderr.ReadLine()
                }
            } else {
                [void]$vspipeStderrBuilder.Append($vspipeStderr.ReadToEnd())
            }
        } catch {
            [void]$vspipeStderrBuilder.AppendLine("Lecture stderr vspipe incomplete : $($_.Exception.Message)")
        }
        $vspipeStderrText = $vspipeStderrBuilder.ToString()
        $ffmpegStderrText = $ffmpegStderrTask.Result

        # Ecrire les logs
        if (-not [string]::IsNullOrWhiteSpace($LogDir)) {
            $logContent = "=== vspipe stderr ===`n$vspipeStderrText`n`n=== ffmpeg stderr ===`n$ffmpegStderrText"
            Set-Content -LiteralPath $vspipeLogPath -Value $logContent -Encoding UTF8 -Force -ErrorAction SilentlyContinue
        }

        $vspipeLogInfo = if (-not [string]::IsNullOrWhiteSpace($LogDir)) {
            "Log : $vspipeLogPath"
        } else {
            "Log : <LogDir non defini>"
        }

        if ($vspipeProcess.ExitCode -ne 0) {
            throw ("vspipe a echoue (code $($vspipeProcess.ExitCode)).`nVPY : $vpyPath`n$vspipeLogInfo`n$vspipeStderrText")
        }
        if ($ffmpegProcess.ExitCode -ne 0) {
            throw ("ffmpeg ingestion FFV1 a echoue (code $($ffmpegProcess.ExitCode)).`nVPY : $vpyPath`n$vspipeLogInfo`n$ffmpegStderrText")
        }
        if ($null -ne $pipeCopyException) {
            throw ("Pipeline vspipe|ffmpeg interrompu pendant la copie du flux.`nVPY : $vpyPath`n$vspipeLogInfo`nErreur copie : $($pipeCopyException.Message)`n`n=== vspipe stderr ===`n$vspipeStderrText`n`n=== ffmpeg stderr ===`n$ffmpegStderrText")
        }
    } finally {
        foreach ($procInfo in @(
            [pscustomobject]@{ Name = 'vspipe'; Process = $vspipeProcess },
            [pscustomobject]@{ Name = 'ffmpeg'; Process = $ffmpegProcess }
        )) {
            try {
                if ($null -ne $procInfo.Process -and -not $procInfo.Process.HasExited) {
                    $procInfo.Process.Kill($true)
                }
            } catch {
                Write-Verbose ("Nettoyage processus {0} ignore : {1}" -f $procInfo.Name,$_.Exception.Message)
            }
        }
        try { $vspipeProcess.Dispose() } catch {}
        try { $ffmpegProcess.Dispose() } catch {}
    }

    if (-not (Test-Path -LiteralPath $prefilteredPath -PathType Leaf)) {
        throw "Le fichier intermediaire prefiltre est absent apres vspipe|ffmpeg : $prefilteredPath"
    }

    $prefSize = (Get-Item -LiteralPath $prefilteredPath).Length
    Write-Host ("  Prefiltre FFV1 cree : {0}" -f (Format-FileSize $prefSize)) -ForegroundColor Green

    # Probe du fichier prefiltre
    try {
        $prefProbe = Get-FFprobeJsonCached -Path $prefilteredPath
        Write-JobJsonLog -LogDir $LogDir -FileName 'probe-prefiltered-video-only.json' -Object $prefProbe
        $prefVideo = @($prefProbe.streams | Where-Object { $_.codec_type -eq 'video' })[0]
        if ($normalizeTo25Fps) {
            $prefDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue (Get-ObjectPropertyValue $prefProbe 'format' $null) 'duration' $null)
            if ([string](Get-ObjectPropertyValue $prefVideo 'avg_frame_rate' '') -ne '50/1' -or
                $null -eq $prefDuration -or [math]::Abs($prefDuration - $expectedDuration) -gt 0.08) {
                throw "Normalisation QTGMC invalide : sortie 50 i/s et duree $expectedDuration s attendues (duree obtenue=$prefDuration)."
            }
        }
        foreach ($tag in @('color_transfer','color_primaries','color_space','color_range')) {
            $expectedTag = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $sourceVideo $tag '')
            if ($expectedTag -and (Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $prefVideo $tag '')) -ne $expectedTag) {
                throw "Metadonnee $tag perdue dans le prefiltre (attendu=$expectedTag)."
            }
        }
        if ($sourceSar -match '^[1-9][0-9]*:[1-9][0-9]*$') {
            $actualSar = ConvertFrom-AspectRatioText ([string](Get-ObjectPropertyValue $prefVideo 'sample_aspect_ratio' ''))
            if ($null -eq $actualSar -or [math]::Abs($actualSar - (ConvertFrom-AspectRatioText $sourceSar)) -gt 0.000001) {
                throw "Rapport de pixels perdu dans le prefiltre (SAR attendu=$sourceSar)."
            }
        }
    } catch {
        throw "Validation du prefiltre echouee : $($_.Exception.Message)"
    }

    return $prefilteredPath
}



# ── PREP VIDEO-ONLY SOURCE ──────────────────────────
# Cree un fichier MKV temporaire ne contenant que la piste video principale.
# Cela evite qu'ab-av1 copie les streams video secondaires / attached_pic.
function New-VideoOnlySource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][int]$MainVideoStreamIndex,
        [Parameter(Mandatory)][string]$TempDir,
        [AllowEmptyString()][string]$LogDir = '',
        # Compatibilite interne V5 ; la fraction exacte provient du probe source.
        [double]$ExpectedFps = 0.0,
        [switch]$RequireTemporaryCopy
    )
    New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
    $tempPath = Join-Path $TempDir ('video-only-' + [System.IO.Path]::GetRandomFileName() + '.mkv')
    $probe = Get-FFprobeJsonCached -Path $SourcePath
    $video = @($probe.streams | Where-Object { $_.index -eq $MainVideoStreamIndex -and $_.codec_type -eq 'video' })
    if ($video.Count -ne 1) { throw "Piste video #$MainVideoStreamIndex introuvable : $SourcePath" }
    $avgText = [string](Get-ObjectPropertyValue $video[0] 'avg_frame_rate' '')
    $rText = [string](Get-ObjectPropertyValue $video[0] 'r_frame_rate' '')
    $avg = ConvertFrom-FrameRateText $avgText
    $r = ConvertFrom-FrameRateText $rText
    $repairRate = ($null -ne $avg -and ($avg -le 0.5 -or $avg -ge 240.0))
    if ($repairRate -and ($null -eq $r -or $r -le 0.5 -or $r -ge 240.0)) {
        throw "VIDEO_SAMPLE_RATE_UNRELIABLE : avg_frame_rate='$avgText', r_frame_rate='$rText'. Impossible de dimensionner les echantillons VMAF."
    }

    # Acces direct limite a une video unique en premiere piste. La duree
    # conteneur doit deja etre celle de la video, comme apres le remux.
    # Exclure le prefiltrage : ses consommateurs suppriment leur entree.
    $streams = @(Get-ObjectPropertyValue $probe 'streams' @())
    $format = Get-ObjectPropertyValue $probe 'format' $null
    $streamStart = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $video[0] 'start_time' $null)
    $formatStart = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $format 'start_time' $null)
    $otherVideoStreams = @($streams | Where-Object {
        [string](Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video'
    })
    $unsupportedStreams = @($streams | Where-Object {
        [string](Get-ObjectPropertyValue $_ 'codec_type' '') -notin @('video','audio','subtitle')
    })
    $videoDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $video[0] 'duration' $null)
    if ($null -eq $videoDuration) {
        $videoDuration = ConvertFrom-FFprobeDurationText (Get-ObjectPropertyValue (Get-ObjectPropertyValue $video[0] 'tags' $null) 'DURATION' $null)
    }
    $formatDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $format 'duration' $null)
    $directSource = (-not $RequireTemporaryCopy -and -not $repairRate -and
        [IO.Path]::GetExtension($SourcePath) -ieq '.mkv' -and
        [string](Get-ObjectPropertyValue $format 'format_name' '') -eq 'matroska,webm' -and
        $otherVideoStreams.Count -eq 1 -and $unsupportedStreams.Count -eq 0 -and $MainVideoStreamIndex -eq 0 -and
        $null -ne $videoDuration -and [double]::IsFinite($videoDuration) -and $videoDuration -gt 0.0 -and
        $null -ne $formatDuration -and [double]::IsFinite($formatDuration) -and
        [Math]::Abs($videoDuration - $formatDuration) -lt 0.000001 -and
        [int](Get-ObjectPropertyValue (Get-ObjectPropertyValue $video[0] 'disposition' $null) 'attached_pic' 1) -eq 0 -and
        [string](Get-ObjectPropertyValue $video[0] 'time_base' '') -eq '1/1000' -and
        [string](Get-ObjectPropertyValue $video[0] 'field_order' '') -eq 'progressive' -and
        [int](Get-ObjectPropertyValue $video[0] 'has_b_frames' -1) -eq 0 -and
        [string](Get-ObjectPropertyValue $video[0] 'codec_name' '') -in @('h264','hevc','av1','ffv1') -and
        $null -ne $streamStart -and $streamStart -eq 0.0 -and
        $null -ne $formatStart -and $formatStart -eq 0.0 -and
        $null -ne $avg -and $avg -gt 0.5 -and $avg -lt 240.0 -and
        $null -ne $r -and [Math]::Abs($avg - $r) -lt 0.000001 -and
        ($ExpectedFps -eq 0.0 -or [Math]::Abs($ExpectedFps - $avg) -lt 0.000001))
    Write-JobJsonLog -LogDir $LogDir -FileName 'video-only-source-plan.json' -Object ([pscustomobject]@{
        SourcePath = $SourcePath; MainVideoStreamIndex = $MainVideoStreamIndex
        DirectSource = [bool]$directSource; RequireTemporaryCopy = [bool]$RequireTemporaryCopy
        Method = if ($directSource) { 'direct MKV video unique, durees identiques' } else { 'remux historique conservateur' }
    })
    if ($directSource) {
        Write-Host '  source MKV compatible : acces direct a la video, sans remux.' -ForegroundColor DarkCyan
        return $SourcePath
    }
    $ffList = @(
        '-y', '-hide_banner', '-nostdin', '-loglevel', 'warning',
        '-i', $SourcePath,
        '-map', "0:$MainVideoStreamIndex",
        '-map_chapters', '0',
        '-c', 'copy'
    )
    if ($repairRate) {
        # En copie de flux, -r en SORTIE corrige uniquement la cadence declaree
        # au muxer. Ne jamais le placer avant -i : les PTS seraient regeneres.
        # Police federale : DefaultDuration=1 ms -> 1000 fps -> 20000 images/20s.
        # Le remux a 24000/1001 conserve les paquets et leurs PTS/DTS (test reel).
        $ffList += @('-r:v:0', $rText)
        Write-Warning "Cadence declaree aberrante ($avgText) : remux temporaire avec r_frame_rate=$rText."
    }
    $ffList += $tempPath
    Write-Host '  remux source video-only...' -ForegroundColor DarkCyan
    Write-CommandLog -LogDir $LogDir -FileName 'command-ffmpeg-video-only.txt' -Command 'ffmpeg' -ArgumentList $ffList
    $run = Invoke-NativeCommandCaptured -FilePath 'ffmpeg' -ArgumentList $ffList -LogDir $LogDir `
        -StdOutFileName 'ffmpeg-video-only-stdout.txt' -StdErrFileName 'ffmpeg-video-only-stderr.txt'
    if ($run.ExitCode -ne 0) {
        throw "Remux video-only temporaire echoue (code $($run.ExitCode)).`n$($run.StdErr)"
    }
    if ($repairRate) {
        $verifiedProbe = Get-FFprobeJsonCached -Path $tempPath
        $verifiedText = [string]$verifiedProbe.streams[0].avg_frame_rate
        $verifiedFps = ConvertFrom-FrameRateText $verifiedText
        Write-JobJsonLog -LogDir $LogDir -FileName 'video-only-framerate-repair.json' -Object ([pscustomobject]@{
            SourceAvgFrameRate = $avgText; SourceRFrameRate = $rText
            GopExpectedFps = $ExpectedFps
            OutputAvgFrameRate = $verifiedText; Method = 'ffmpeg output -r, stream copy'
        })
        if ($null -eq $verifiedFps -or [Math]::Abs($verifiedFps - $r) -gt 0.001) {
            throw "VIDEO_SAMPLE_RATE_REPAIR_FAILED : cadence temporaire '$verifiedText', attendue '$rText'. Logs : $LogDir"
        }
    }
    return $tempPath
}

# ── DOWNMIX PAN FILTER ───────────────────────────────────────
function Get-DownmixPanFilter { param([AllowEmptyString()][string]$Layout,[int]$Channels)
    switch (([string]$Layout).Trim().ToLowerInvariant()) {
        'mono'       { return 'pan=stereo|FL=FC|FR=FC,' }
        'stereo'     { return '' }
        '2.1'        { return 'pan=stereo|FL=FL|FR=FR,' }
        '3.0'        { return 'pan=stereo|FL<0.66*FL+0.34*FC|FR<0.66*FR+0.34*FC,' }
        '3.1'        { return 'pan=stereo|FL<0.66*FL+0.34*FC|FR<0.66*FR+0.34*FC,' }
        # 4.0 = FL+FR+FC+BC ; les canaux SL/SR n'existent pas dans ce layout.
        '4.0'        { return 'pan=stereo|FL<0.38*FL+0.34*FC+0.28*BC|FR<0.38*FR+0.34*FC+0.28*BC,' }
        '5.1'        { return 'pan=stereo|FL<0.38*FL+0.34*FC+0.28*BL|FR<0.38*FR+0.34*FC+0.28*BR,' }
        '5.1(side)'  { return 'pan=stereo|FL<0.38*FL+0.34*FC+0.28*SL|FR<0.38*FR+0.34*FC+0.28*SR,' }
        '7.1'        { return 'pan=stereo|FL<0.35*FL+0.33*FC+0.16*BL+0.16*SL|FR<0.35*FR+0.33*FC+0.16*BR+0.16*SR,' }
        '7.1(side)'  { return 'pan=stereo|FL<0.35*FL+0.33*FC+0.16*BL+0.16*SL|FR<0.35*FR+0.33*FC+0.16*BR+0.16*SR,' }
        '7.1(wide)'  { return 'pan=stereo|FL<0.35*FL+0.33*FC+0.16*BL+0.16*FLC|FR<0.35*FR+0.33*FC+0.16*BR+0.16*FRC,' }
        default {
            if ($Channels -le 1) { return 'pan=stereo|FL=FC|FR=FC,' }
            if ($Channels -le 2) { return '' }
            return 'aformat=channel_layouts=stereo,'
        }
    }
}

# ── SELECTION AUDIO ──────────────────────────────────────────
function Get-FrenchAudioVariant {
    param(
        [AllowEmptyString()][string]$Language,
        [AllowEmptyString()][string]$Title
    )

    function ConvertTo-FrenchAudioMetadataKey {
        param([AllowNull()]$Value)

        if ($null -eq $Value) { return '' }
        $normalized = ([string]$Value).Trim().ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD)
        $builder = [Text.StringBuilder]::new($normalized.Length)
        foreach ($character in $normalized.ToCharArray()) {
            if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($character) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
                [void]$builder.Append($character)
            }
        }
        return $builder.ToString().Normalize([Text.NormalizationForm]::FormC)
    }

    $languageKey = (ConvertTo-FrenchAudioMetadataKey $Language) -replace '_','-'
    $titleKey = ConvertTo-FrenchAudioMetadataKey $Title

    $isVfq = ($languageKey -match '^(fr|fra|fre)-ca$') -or
             ($titleKey -match '(^|[^a-z0-9])vfq([^a-z0-9]|$)') -or
             ($titleKey -match '(^|[^a-z0-9])vq([^a-z0-9]|$)') -or
             ($titleKey -match '(^|[^a-z0-9])quebec(?:ois|oise)?([^a-z0-9]|$)') -or
             ($titleKey -match '(^|[^a-z0-9])(canadian[^a-z0-9]+french|canada[^a-z0-9]+french|french[^a-z0-9]+(?:canadian|canada))([^a-z0-9]|$)') -or
             ($titleKey -match '(^|[^a-z0-9])francais(?:e)?\s+(?:du\s+)?canad(?:a|ien|ienne)([^a-z0-9]|$)')
    if ($isVfq) { return 'VFQ' }

    $isVff = ($languageKey -match '^(fr|fra|fre)-fr$') -or
             ($titleKey -match '(^|[^a-z0-9])vff([^a-z0-9]|$)') -or
             (($languageKey -match '^(fr|fra|fre|french|francais)$') -and
              ($titleKey -match '(^|[^a-z0-9])france([^a-z0-9]|$)')) -or
             ($titleKey -match 'francais(?:e)?[^a-z0-9]+(?:de[^a-z0-9]+)?france([^a-z0-9]|$)') -or
             ($titleKey -match '(^|[^a-z0-9])france[^a-z0-9]+francais(?:e)?([^a-z0-9]|$)') -or
             ($titleKey -match '(^|[^a-z0-9])french([^a-z0-9]|$).*?(^|[^a-z0-9])france([^a-z0-9]|$)')
    if ($isVff) { return 'VFF' }

    $isFrench = ($languageKey -match '^(fr|fra|fre|french|francais)$') -or
                ($titleKey -match '(^|[\s_.-])(fr|vf|francais|french)([\s_.-]|$)')
    if ($isFrench) { return 'GenericFrench' }

    return 'Other'
}

function Test-AudioLooksCommentaryOrDescriptive {
    param(
        [AllowEmptyString()][string]$Title,
        [AllowNull()]$Disposition
    )

    $t = ConvertTo-LowerText $Title
    $isCommentary = ($t -match '(commentary|commentaire|director|réalisateur|realisateur|crew|cast|podcast)')
    $isDescriptive = ($t -match '(audio description|description audio|descriptive|audiodescription|ad\s|^ad$|visual impaired|visually impaired|malvoyant|malvoyants)')

    $dispCommentary = [int](Get-ObjectPropertyValue $Disposition 'commentary' 0)
    $dispVisual = [int](Get-ObjectPropertyValue $Disposition 'visual_impaired' 0)

    return [pscustomobject]@{
        IsCommentary = [bool]($isCommentary -or $dispCommentary -eq 1)
        IsDescriptive = [bool]($isDescriptive -or $dispVisual -eq 1)
    }
}

# ── SELECTION AUDIO ──────────────────────────────────────────
function Select-AudioStream {
    param(
        [Parameter(Mandatory)][object[]]$AudioStreams,
        [AllowEmptyString()][string]$ForcedLang = ''
    )

    if ($AudioStreams.Count -eq 0) { throw 'Aucune piste audio trouvee.' }
    $normForced = $ForcedLang.Trim().ToLowerInvariant()
    $relIdx = 0
    $candidates = foreach ($s in $AudioStreams) {
        $idx   = [int](Get-ObjectPropertyValue $s 'index' -1)
        $codec = ConvertTo-LowerText (Get-ObjectPropertyValue $s 'codec_name' '')
        $ch    = [int](Get-ObjectPropertyValue $s 'channels' 2)
        $lay   = [string](Get-ObjectPropertyValue $s 'channel_layout' '')
        $tags  = Get-ObjectPropertyValue $s 'tags' $null
        $disp  = Get-ObjectPropertyValue $s 'disposition' $null
        $lang  = ConvertTo-LowerText (Get-ObjectPropertyValue $tags 'language' '')
        $originalTitle = [string](Get-ObjectPropertyValue $tags 'title' '')
        $title = ConvertTo-LowerText $originalTitle
        $isDef = [int](Get-ObjectPropertyValue $disp 'default' 0)
        $flags = Test-AudioLooksCommentaryOrDescriptive -Title $title -Disposition $disp
        $isExcluded = [bool]($flags.IsCommentary -or $flags.IsDescriptive)

        $frenchVariant = Get-FrenchAudioVariant -Language $lang -Title $title
        $isFr = $frenchVariant -in @('VFF','GenericFrench')
        $isQuebecFrench = $frenchVariant -eq 'VFQ'
        $variantPriority = switch ($frenchVariant) {
            'VFF' { 2 }
            'GenericFrench' { 1 }
            default { 0 }
        }
        $score = 0
        if ($isFr) { $score += 100 }
        if ($frenchVariant -eq 'VFF') { $score += 40 }
        if ($isDef -eq 1) { $score += 10 }
        if ($codec -match '^(aac|ac3|eac3|dts|truehd|flac|opus)$') { $score += 3 }
        $score += [Math]::Min($ch,8)
        if ($flags.IsCommentary) { $score -= 300 }
        if ($flags.IsDescriptive) { $score -= 250 }

        [pscustomobject]@{
            Index=$idx; Codec=$codec; Channels=$ch; Layout=$lay; Language=$lang; Title=$originalTitle;
            IsFrench=[bool]$isFr; FrenchVariant=$frenchVariant; IsQuebecFrench=[bool]$isQuebecFrench;
            VariantPriority=$variantPriority; Score=$score; RelativeIndex=$relIdx;
            IsCommentary=[bool]$flags.IsCommentary; IsDescriptive=[bool]$flags.IsDescriptive; IsExcluded=[bool]$isExcluded
        }
        $relIdx++
    }

    if (-not [string]::IsNullOrEmpty($normForced)) {
        $forcedVariant = Get-FrenchAudioVariant -Language $normForced -Title ''
        $forcedIsFrench = $forcedVariant -ne 'Other'
        $fm = if ($forcedIsFrench) {
            @($candidates | Where-Object { $_.IsFrench -and -not $_.IsQuebecFrench })
        } else {
            @($candidates | Where-Object { $_.Language -eq $normForced -and -not $_.IsQuebecFrench })
        }
        if ($fm.Count -gt 0) {
            $preferred = @($fm | Where-Object { -not $_.IsExcluded })
            if ($preferred.Count -eq 0) {
                Write-Warning "AudioLang '$normForced' trouve uniquement sur piste commentaire/descriptive. Selection de la meilleure piste disponible malgre le risque."
                $preferred = $fm
            }
            $sel = $preferred | Sort-Object @{E={$_.VariantPriority};D=$true},@{E={$_.Score};D=$true},@{E={$_.Index};D=$false} | Select-Object -First 1
            Write-Verbose "  Audio force : stream #$($sel.Index) lang=$($sel.Language) variante=$($sel.FrenchVariant)"
            return $sel
        }
        if ($forcedIsFrench -and @($candidates | Where-Object { $_.IsQuebecFrench }).Count -gt 0) {
            throw "Piste audio VFQ detectee, mais aucune piste VFF ou francaise non quebecoise admissible n'a ete trouvee. Encodage refuse."
        }
        Write-Warning "AudioLang '$normForced' introuvable. Passage en auto-detection."
    }

    $frenchPreferred = @($candidates | Where-Object { $_.IsFrench -and -not $_.IsQuebecFrench -and -not $_.IsExcluded })
    if ($frenchPreferred.Count -gt 0) {
        return ($frenchPreferred | Sort-Object @{E={$_.VariantPriority};D=$true},@{E={$_.Score};D=$true},@{E={$_.Index};D=$false} | Select-Object -First 1)
    }

    $frenchAny = @($candidates | Where-Object { $_.IsFrench -and -not $_.IsQuebecFrench })
    if ($frenchAny.Count -gt 0) {
        Write-Warning "Toutes les pistes FR detectees semblent commentaire/descriptives. Fallback sur la moins mauvaise piste FR."
        return ($frenchAny | Sort-Object @{E={$_.VariantPriority};D=$true},@{E={$_.Score};D=$true},@{E={$_.Index};D=$false} | Select-Object -First 1)
    }

    if (@($candidates | Where-Object { $_.IsQuebecFrench }).Count -gt 0) {
        throw "Piste audio VFQ detectee, mais aucune piste VFF ou francaise non quebecoise admissible n'a ete trouvee. Encodage refuse."
    }

    $nonExcluded = @($candidates | Where-Object { -not $_.IsExcluded -and -not $_.IsQuebecFrench })
    if ($nonExcluded.Count -gt 0) {
        $fallback = $nonExcluded | Sort-Object @{E={$_.Score};D=$true},@{E={$_.Index};D=$false} | Select-Object -First 1
        Write-Warning "Aucune piste FR trouvee. Fallback sur stream #$($fallback.Index) (lang='$($fallback.Language)')."
        return $fallback
    }

    $fallbackAll = $candidates | Where-Object { -not $_.IsQuebecFrench } | Sort-Object @{E={$_.Score};D=$true},@{E={$_.Index};D=$false} | Select-Object -First 1
    if ($null -eq $fallbackAll) {
        throw "Piste audio VFQ detectee, mais aucune piste VFF ou francaise non quebecoise admissible n'a ete trouvee. Encodage refuse."
    }
    Write-Warning "Toutes les pistes audio semblent commentaire/descriptives. Fallback sur stream #$($fallbackAll.Index)."
    return $fallbackAll
}

# ── SELECTION SOUS-TITRES ────────────────────────────────────
function Test-SubtitleLooksCommentary {
    param([AllowEmptyString()][string]$Title)
    $t = ConvertTo-LowerText $Title
    return [bool]($t -match '(commentary|commentaire|director|réalisateur|realisateur)')
}

# ── SELECTION SOUS-TITRES ────────────────────────────────────
function Select-SubtitleStreams { param([object[]]$SubtitleStreams)
    if ($script:SubtitlePolicy -eq 'None') { return @() }
    if ($SubtitleStreams.Count -eq 0) { return @() }

    $relIdx = 0
    $candidates = foreach ($s in $SubtitleStreams) {
        $idx   = [int](Get-ObjectPropertyValue $s 'index' -1)
        $codec = ConvertTo-LowerText (Get-ObjectPropertyValue $s 'codec_name' '')
        $tags  = Get-ObjectPropertyValue $s 'tags' $null
        $disp  = Get-ObjectPropertyValue $s 'disposition' $null
        $lang  = ConvertTo-LowerText (Get-ObjectPropertyValue $tags 'language' '')
        $title = ConvertTo-LowerText (Get-ObjectPropertyValue $tags 'title' '')
        $isForced = ([int](Get-ObjectPropertyValue $disp 'forced' 0) -eq 1) -or
                    ($title -match '\b(forced|force|forcé|forces|forcés)\b')
        $isDefault = ([int](Get-ObjectPropertyValue $disp 'default' 0) -eq 1)
        $isHearing = ([int](Get-ObjectPropertyValue $disp 'hearing_impaired' 0) -eq 1) -or
                     ($title -match '(sdh|hearing impaired|malentendant|malentendants|sourds)')
        $isCommentary = Test-SubtitleLooksCommentary -Title $title
        $isFr  = ($lang -match '^(fr|fra|fre|french|francais|français)$') -or
                 ($title -match '(^|[\s_.-])(fr|vf|vff|vfq|francais|français|french)([\s_.-]|$)')
        $isUnk = [string]::IsNullOrWhiteSpace($lang) -or $lang -in @('und','-')

        [pscustomobject]@{
            Index=$idx; Codec=$codec; Language=$lang; Title=$title;
            IsFrench=[bool]$isFr; IsUnknown=[bool]$isUnk; IsForced=[bool]$isForced;
            IsDefault=[bool]$isDefault; IsHearingImpaired=[bool]$isHearing; IsCommentary=[bool]$isCommentary;
            RelativeIndex=$relIdx
        }
        $relIdx++
    }

    switch ($script:SubtitlePolicy) {
        'All' {
            return @($candidates | Sort-Object Index)
        }
        'ForcedOnly' {
            return @($candidates | Where-Object { $_.IsForced -and -not $_.IsCommentary } | Sort-Object Index)
        }
        'FrenchOnly' {
            $fr = @($candidates | Where-Object { $_.IsFrench -and -not $_.IsCommentary } | Sort-Object @{E={$_.IsForced};D=$true},@{E={$_.IsDefault};D=$true},Index)
            if ($fr.Count -gt 0) { return @($fr) }
            return @()
        }
        default { # FrenchAndForced
            $sel = @($candidates | Where-Object {
                -not $_.IsCommentary -and ($_.IsFrench -or ($_.IsUnknown -and $_.IsForced))
            } | Sort-Object @{E={$_.IsForced};D=$true},@{E={$_.IsDefault};D=$true},Index)
            if ($sel.Count -gt 0) { return @($sel) }

            # Fallback prudent : conserver uniquement les FR non commentaire. Ne plus copier tous les inconnus.
            return @($candidates | Where-Object { $_.IsFrench -and -not $_.IsCommentary } | Sort-Object Index)
        }
    }
}

# ── FFMPEG PROGRESS (AUDIO) ──────────────────────────────────
function ConvertFrom-FFmpegProgressTime {
    param(
        [Parameter(Mandatory)][string]$Key,
        [AllowNull()]$Value
    )

    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'N/A') { return $null }

    if ($Key -eq 'out_time_us' -or $Key -eq 'out_time_ms') {
        $units = ConvertTo-NullableDoubleInvariant $text
        if ($null -ne $units) { return ([double]$units / 1000000.0) }
    }

    if ($Key -eq 'out_time') {
        return (ConvertFrom-FFprobeDurationText $text)
    }

    return $null
}

function ConvertFrom-FFmpegSpeedText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return $null }
    $text = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'N/A') { return $null }
    $text = $text.TrimEnd('x')
    return (ConvertTo-NullableDoubleInvariant $text)
}

function Add-FFmpegProgressArguments {
    param([Parameter(Mandatory)][string[]]$ArgumentList)

    if ($ArgumentList -contains '-progress') { return $ArgumentList }
    return @('-progress','pipe:1','-stats_period','0.5') + $ArgumentList
}

function Update-FFmpegAudioProgressState {
    param(
        [Parameter(Mandatory)][hashtable]$Snapshot,
        [Parameter(Mandatory)][string]$Phase,
        [Parameter(Mandatory)][string]$Message,
        [AllowNull()]$DurationSeconds,
        [switch]$Completed
    )

    $duration = ConvertTo-NullableDoubleInvariant $DurationSeconds
    $outSeconds = ConvertTo-NullableDoubleInvariant $Snapshot['OutTimeSeconds']
    $speedText = [string]$Snapshot['Speed']
    $speedValue = ConvertFrom-FFmpegSpeedText $speedText

    $percent = -1
    if ($Completed -and $null -ne $duration -and [double]$duration -gt 0.0) {
        $percent = 100
    } elseif ($null -ne $duration -and [double]$duration -gt 0.0 -and $null -ne $outSeconds -and [double]$outSeconds -ge 0.0) {
        $percent = [Math]::Min(99, [Math]::Max(0, [int][Math]::Floor(([double]$outSeconds / [double]$duration) * 100.0)))
    }

    $eta = ''
    if (-not $Completed -and
        $null -ne $duration -and [double]$duration -gt 0.0 -and
        $null -ne $outSeconds -and [double]$outSeconds -ge 0.0 -and
        $null -ne $speedValue -and [double]$speedValue -gt 0.0) {
        $remaining = [Math]::Max(0.0, [double]$duration - [double]$outSeconds)
        $eta = Format-ProgressDuration ($remaining / [double]$speedValue)
    } elseif ($Completed) {
        $eta = '00:00'
    }

    $detail = $Message
    if ($null -ne $duration -and [double]$duration -gt 0.0 -and $null -ne $outSeconds) {
        $detail = ('{0} | audio {1}/{2}' -f $Message,(Format-ProgressDuration $outSeconds),(Format-ProgressDuration $duration))
    }
    if (-not [string]::IsNullOrWhiteSpace($speedText)) {
        $detail = ('{0} | speed {1}' -f $detail,$speedText)
    }

    Update-ProgressState -Phase $Phase -Percent $percent -Fps $speedText -Eta $eta -Message $detail
}

function Invoke-FFmpegCapturedWithAudioProgress {
    param(
        [Parameter(Mandatory)][string[]]$ArgumentList,
        [AllowEmptyString()][string]$LogDir = '',
        [Parameter(Mandatory)][string]$CommandLogFileName,
        [Parameter(Mandatory)][string]$StdOutFileName,
        [Parameter(Mandatory)][string]$StdErrFileName,
        [Parameter(Mandatory)][string]$Phase,
        [Parameter(Mandatory)][string]$Message,
        [AllowNull()]$ProgressDurationSeconds = $null
    )

    $ffArgs = Add-FFmpegProgressArguments -ArgumentList $ArgumentList
    Write-CommandLog -LogDir $LogDir -FileName $CommandLogFileName -Command 'ffmpeg' -ArgumentList $ffArgs

    $snapshot = @{
        OutTimeSeconds = 0.0
        Speed = ''
        LastUpdate = [datetime]::MinValue
    }

    $onOutputLine = {
        param([string]$Line, [string]$StreamName)

        $trimmed = $Line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) { return }

        $updated = $false
        if ($trimmed -match '^(?<key>[A-Za-z0-9_]+)=(?<value>.*)$') {
            $key = $Matches['key']
            $value = $Matches['value'].Trim()
            $seconds = ConvertFrom-FFmpegProgressTime -Key $key -Value $value
            if ($null -ne $seconds) {
                $snapshot['OutTimeSeconds'] = [double]$seconds
                $updated = $true
            } elseif ($key -eq 'speed') {
                $snapshot['Speed'] = [string]$value
                $updated = $true
            } elseif ($key -eq 'progress' -and $value -eq 'end') {
                Update-FFmpegAudioProgressState -Snapshot $snapshot -Phase $Phase -Message $Message -DurationSeconds $ProgressDurationSeconds -Completed
                return
            }
        } else {
            $timeMatch = [regex]::Match($trimmed, 'time=(?<time>\d+:\d{2}:\d{2}(?:\.\d+)?)')
            if ($timeMatch.Success) {
                $seconds = ConvertFrom-FFprobeDurationText $timeMatch.Groups['time'].Value
                if ($null -ne $seconds) {
                    $snapshot['OutTimeSeconds'] = [double]$seconds
                    $updated = $true
                }
            }
            $speedMatch = [regex]::Match($trimmed, 'speed=\s*(?<speed>[0-9.]+\s*x)')
            if ($speedMatch.Success) {
                $snapshot['Speed'] = $speedMatch.Groups['speed'].Value -replace '\s+', ''
                $updated = $true
            }
        }

        if ($updated) {
            $now = Get-Date
            if (($now - [datetime]$snapshot['LastUpdate']).TotalMilliseconds -ge [Math]::Max(250, $ProgressRefreshMs)) {
                $snapshot['LastUpdate'] = $now
                Update-FFmpegAudioProgressState -Snapshot $snapshot -Phase $Phase -Message $Message -DurationSeconds $ProgressDurationSeconds
            }
        }
    }

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'ffmpeg'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    foreach ($arg in $ffArgs) {
        [void]$psi.ArgumentList.Add($arg)
    }

    $p = [System.Diagnostics.Process]::new()
    $p.StartInfo = $psi
    try {
        [void]$p.Start()
    } catch {
        $launchError = "Erreur de lancement ffmpeg : $($_.Exception.Message)"
        Write-JobTextLog -LogDir $LogDir -FileName $StdErrFileName -Content $launchError
        throw $launchError
    }

    $stdoutBuilder = [System.Text.StringBuilder]::new()
    $stderrTask = $p.StandardError.ReadToEndAsync()
    $capturedExitCode = -1
    try {
        while ($true) {
            $line = $p.StandardOutput.ReadLine()
            if ($null -eq $line) { break }
            [void]$stdoutBuilder.AppendLine([string]$line)
            try {
                & $onOutputLine ([string]$line) 'StdOut'
            } catch {
                Write-Verbose ("Progression FFmpeg ignoree apres erreur : {0}" -f $_.Exception.Message)
            }
        }
        $p.WaitForExit()
        $capturedExitCode = $p.ExitCode
    } catch {
        try {
            if (-not $p.HasExited) { $p.Kill($true) }
        } catch {}
        try { $p.Dispose() } catch {}
        throw
    }

    $stdout = $stdoutBuilder.ToString()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $p.Dispose()
    Write-JobTextLog -LogDir $LogDir -FileName $StdOutFileName -Content $stdout
    Write-JobTextLog -LogDir $LogDir -FileName $StdErrFileName -Content $stderr

    $result = [pscustomobject]@{
        ExitCode = $capturedExitCode
        StdOut = $stdout
        StdErr = $stderr
    }

    if ($result.ExitCode -eq 0) {
        Update-FFmpegAudioProgressState -Snapshot $snapshot -Phase $Phase -Message $Message -DurationSeconds $ProgressDurationSeconds -Completed
    }
    return $result
}

# ── LOUDNORM PASS 1 ──────────────────────────────────────────
function Invoke-LoudnormMeasure {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][int]$AudioStreamIndex,
        [AllowEmptyString()][string]$BaseFilter,
        [switch]$AllowFormatRecovery,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowNull()]$ProgressDurationSeconds = $null
    )
    $lnSpec  = "I=${LoudnormI}:LRA=${LoudnormLRA}:TP=${LoudnormTP}"
    $af      = "${BaseFilter}aresample=48000,loudnorm=${lnSpec}:print_format=json"
    $ffArgs  = @('-hide_banner','-nostats','-loglevel','info','-i',$Path,'-vn','-map',"0:$AudioStreamIndex",'-af',$af,'-f','null','NUL')
    Write-Host '  loudnorm 1/2 : mesure audio...' -ForegroundColor Yellow
    $result = Invoke-FFmpegCapturedWithAudioProgress -ArgumentList $ffArgs -LogDir $LogDir -CommandLogFileName 'command-ffmpeg-loudnorm-measure.txt' -StdOutFileName 'ffmpeg-loudnorm-measure-stdout.txt' -StdErrFileName 'ffmpeg-loudnorm-measure-stderr.txt' -Phase 'loudnorm mesure' -Message 'audio pass 1/2' -ProgressDurationSeconds $ProgressDurationSeconds
    $text = @($result.StdOut,$result.StdErr) -join [Environment]::NewLine
    Write-JobTextLog -LogDir $LogDir -FileName 'loudnorm-measure-raw.txt' -Content $text
    if ($result.ExitCode -ne 0) { throw "Mesure loudnorm echouee (code $($result.ExitCode)).`n$text" }
    if ($result.StdErr -match 'Reconfiguring filter graph because audio parameters changed') {
        if (-not $AllowFormatRecovery) {
            throw "Le format audio change encore apres stabilisation PCM. Mesure loudnorm non exploitable.`n$text"
        }
        Write-JobTextLog -LogDir $LogDir -FileName 'loudnorm-audio-format-change.txt' -Content $text
        return $null
    }
    $jsonMatches = [regex]::Matches($text,'(?s)\{\s*"input_i"\s*:[\s\S]*?\}')
    if ($jsonMatches.Count -lt 1) { throw "JSON loudnorm introuvable dans la sortie FFmpeg.`n$text" }
    $measure = $jsonMatches[$jsonMatches.Count - 1].Value | ConvertFrom-Json
    foreach ($field in @('input_i','input_tp','input_lra','input_thresh','target_offset')) {
        $v = [string](Get-ObjectPropertyValue $measure $field '')
        if ([string]::IsNullOrWhiteSpace($v)) { throw "Champ loudnorm manquant : $field" }
        if ($v -eq '-inf') { throw "Loudnorm invalide : $field = -inf (piste silencieuse ou vide ?)" }
    }
    Write-JobJsonLog -LogDir $LogDir -FileName 'loudnorm.json' -Object $measure
    return $measure
}

function New-StableAudioTemp {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][int]$AudioStreamIndex,
        [Parameter(Mandatory)][string]$TempDir,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowNull()]$ProgressDurationSeconds = $null
    )

    if (-not (Test-FFmpegEncoderAvailable -EncoderName 'pcm_f32le')) {
        throw "Stabilisation audio impossible : encodeur FFmpeg pcm_f32le indisponible."
    }
    $pcmBytes = [long][Math]::Ceiling([double]$ProgressDurationSeconds * 48000 * 2 * 4)
    Assert-DiskSpaceAvailable -Path $TempDir -MinimumBytes ([Math]::Max(128MB, $pcmBytes + 64MB))

    $stablePath = Join-Path $TempDir 'audio-stable.nut'
    # Isoler le reechantillonnage : les reconfigurations ne doivent pas vider le tampon
    # de loudnorm ni reinitialiser ses PTS. NUT conserve les PTS du PCM a 48 kHz.
    $ffArgs = @('-nostdin','-n','-hide_banner','-loglevel','info','-i',$SourcePath,
        '-map',"0:$AudioStreamIndex",'-c:a','pcm_f32le','-ac:a','2','-ar:a','48000','-f','nut',$stablePath)
    Write-Warning 'Parametres audio variables : stabilisation PCM stereo 48 kHz avant loudnorm.'
    $result = Invoke-FFmpegCapturedWithAudioProgress -ArgumentList $ffArgs -LogDir $LogDir -CommandLogFileName 'command-ffmpeg-audio-stable.txt' -StdOutFileName 'ffmpeg-audio-stable-stdout.txt' -StdErrFileName 'ffmpeg-audio-stable-stderr.txt' -Phase 'loudnorm mesure' -Message 'stabilisation audio en PCM' -ProgressDurationSeconds $ProgressDurationSeconds
    if ($result.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $stablePath -PathType Leaf)) {
        throw "Stabilisation audio echouee (code FFmpeg $($result.ExitCode)).`n$($result.StdErr)"
    }
    return $stablePath
}

function New-NormalizedAudioTemp {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][object]$SelectedAudio,
        [Parameter(Mandatory)][int]$AudioStreamIndex,
        [Parameter(Mandatory)][string]$AudioFilter,
        [Parameter(Mandatory)][string]$TempDir,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowNull()]$ProgressDurationSeconds = $null
    )
    New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
    $tempPath = Join-Path $TempDir ('audio-' + [System.IO.Path]::GetRandomFileName() + '.opus')

    $ffArgs = [System.Collections.Generic.List[string]]::new()
    $ffArgs.AddRange([string[]]@(
        '-y', '-hide_banner', '-loglevel', 'warning',
        '-i', $SourcePath,
        '-map', "0:$AudioStreamIndex",
        '-vn',
        '-c:a', 'libopus',
        '-b:a', "${AudioBitrate}k",
        '-vbr:a', 'constrained',
        '-application:a', 'audio',
        '-compression_level:a', '10',
        '-frame_duration:a', '20',
        '-mapping_family:a', '0',
        '-ac:a', '2',
        '-ar:a', '48000',
        '-af:a', $AudioFilter
    ))
    if (-not [string]::IsNullOrWhiteSpace($SelectedAudio.Language)) {
        $ffArgs.AddRange([string[]]@('-metadata:s:a:0', "language=$($SelectedAudio.Language)"))
    }
    if (-not [string]::IsNullOrWhiteSpace($SelectedAudio.Title)) {
        $ffArgs.AddRange([string[]]@('-metadata:s:a:0', "title=$($SelectedAudio.Title)"))
    }
    $ffArgs.Add($tempPath)
    Write-Host '  audio : encodage opus/loudnorm...' -ForegroundColor Yellow
    $ffAudioResult = Invoke-FFmpegCapturedWithAudioProgress -ArgumentList ($ffArgs.ToArray()) -LogDir $LogDir -CommandLogFileName 'command-ffmpeg-audio.txt' -StdOutFileName 'ffmpeg-audio-stdout.txt' -StdErrFileName 'ffmpeg-audio-stderr.txt' -Phase 'audio opus/loudnorm' -Message 'audio pass 2/2' -ProgressDurationSeconds $ProgressDurationSeconds
    if ($ffAudioResult.ExitCode -ne 0) {
        $ffAudioText = @($ffAudioResult.StdOut,$ffAudioResult.StdErr) -join [Environment]::NewLine
        if (Test-Path -LiteralPath $tempPath -PathType Leaf) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
        throw "Encodage audio temporaire echoue (code $($ffAudioResult.ExitCode)).`n$ffAudioText"
    }
    return $tempPath
}

function Test-AbAv1SampleCacheEnabled {
    <#
    .SYNOPSIS
        Indique si le cache d'echantillons d'ab-av1 peut etre utilise sans risque.
    .DESCRIPTION
        Le cache est une base sled qui prend un verrou EXCLUSIF sur
        %LOCALAPPDATA%\ab-av1\sample-encode-cache et n'attend ce verrou que 2 s
        (open_db / LOCK_MAX_WAIT dans sample_encode/cache.rs). Deux jobs paralleles
        se le disputent donc : le second echoue avec "could not acquire lock", puis
        enchaine les "cache error: Read corrupted data" a chaque echantillon.

        Le chemin vient de dirs::cache_dir(), qui sous Windows passe par l'API Known
        Folder : il n'est redirigeable par aucune variable d'environnement, on ne
        peut donc pas attribuer un cache distinct a chaque job. Le cache est par
        consequent desactive des qu'une execution concurrente est possible, et
        conserve en sequentiel ou il apporte un gain reel entre deux passes.

        Le parent encode sequentiellement, meme avec Jobs=2. Un enfant reste
        prudent ; le lanceur resout Auto en On si son lot ne permet qu'un job.
    #>
    [CmdletBinding()]
    param()

    switch ($AbAv1SampleCache) {
        'On'  { return $true }
        'Off' { return $false }
        default { return (-not $script:_IsParallelChild -and -not $script:AbAv1SampleCacheReadFailed) }
    }
}

# ── ARGUMENTS AB-AV1 ─────────────────────────────────────────
# SourcePath : MKV temporaire, ou source directe en qualite fixe sans prefiltre.
# La sortie est video-only ; l'audio/sous-titres sont remuxes ensuite avec FFmpeg.
function Get-AbAv1Arguments { param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$TargetPath,
    [string]$VideoFilter = '',
    [AllowEmptyString()][string]$AbAv1TempDir = '',
    [AllowNull()][object]$GopPlan = $null,
    [AllowNull()][object]$VmafSamplingPlan = $null,
    [int]$SvtAutoMaxParallel = $script:Jobs,
    [int]$EffectiveMinQuality = 0,
    # Cible VMAF deja compensee par le grain ; 0 = utiliser la cible nominale.
    [double]$EffectiveMinVmaf = 0.0,
    [Alias('SvtFinalCrf')][double]$FinalQuality = 0.0,
    [int]$SampleCq = 0)

    $abArgsList = [System.Collections.Generic.List[string]]::new()
    $searchOnly = ($script:IsLibSvtAv1 -or $script:UseNvencVmafSearch) -and -not $script:UseFixedCrf -and $FinalQuality -eq 0.0

    if ($script:UseFixedCrf -or $FinalQuality -gt 0.0) {
        # En av1_nvenc, ab-av1 traduit --crf vers le CQ FFmpeg; l'interface publique reste -NvencCq.
        # Meme si la source est deja video-only, --video-only garantit qu'ab-av1 n'injecte pas d'audio.
        $crf = if ($FinalQuality -gt 0.0) { $FinalQuality } else { [double]$script:FixedCrf }
        $crfText = Format-NumberInvariant $crf
        $abArgsList.AddRange([string[]]@(
            'encode',
            '-i', $SourcePath,
            '-e', $VideoEncoder,
            '--video-only',
            '--preset', $Preset,
            '--crf', $crfText,
            '--pix-format', $PixFormat
        ))
    } else {
        # En SVT-AV1, appliquer le plancher apres la recherche permet de conserver une recommandation sous 24.
        $minVmafValue = if ($EffectiveMinVmaf -gt 0.0) { [double]$EffectiveMinVmaf } else { [double]$MinVmaf }
        $minVmafText = $minVmafValue.ToString([System.Globalization.CultureInfo]::InvariantCulture)
        $minQualityValue = if ($EffectiveMinQuality -gt 0) {
            $EffectiveMinQuality
        } elseif ($script:UseNvencVmafSearch) {
            $NvencMinCq
        } else {
            $MinCrf
        }
        $minQualityText = [string]$minQualityValue
        $maxQualityText = if ($script:UseNvencVmafSearch) { ([string]$NvencMaxCq) } else { ([string]$MaxCrf) }
        # crf-search refuse deux bornes egales. Mesurer directement le seul CQ autorise.
        if ($script:UseNvencVmafSearch -and -not $SampleCq -and ($NvencMaxCq - $minQualityValue) -lt $NvencCqIncrement) {
            $SampleCq = $minQualityValue
        }
        $abArgsList.AddRange([string[]]@(
            $(if ($SampleCq) { 'sample-encode' } elseif ($searchOnly) { 'crf-search' } else { 'auto-encode' }),
            '-i', $SourcePath,
            '-e', $VideoEncoder,
            '--preset', $Preset,
            '--pix-format', $PixFormat
        ))
        if ($SampleCq) {
            $abArgsList.AddRange([string[]]@('--crf', [string]$SampleCq))
        } else {
            $abArgsList.AddRange([string[]]@('-vv', '--min-vmaf', $minVmafText, '--min-crf', $minQualityText,
                '--max-crf', $maxQualityText, '--max-encoded-percent', '99'))
        }
        if (-not $searchOnly) { $abArgsList.Add('--video-only') }
        # Meme repartition des threads que Get-FinalVmafArguments.
        $vmafThreads = [Math]::Max(1, [int][Math]::Floor([Environment]::ProcessorCount / [Math]::Max(1, [int]$script:Jobs)))
        $abArgsList.AddRange([string[]]@('--vmaf', ('n_threads={0}' -f $vmafThreads)))
        # --cache appartient a crf_search::SearchArgs, herite par auto-encode
        # (verifie sur le tag v0.11.7) ; la sous-commande 'encode' ne l'expose pas,
        # d'ou son absence de la branche CRF fixe ci-dessus.
        if ($SampleCq -or -not (Test-AbAv1SampleCacheEnabled)) {
            $abArgsList.AddRange([string[]]@('--cache', 'false'))
        }
        if ($script:UseNvencVmafSearch) {
            $abArgsList.AddRange([string[]]@('--stdout-format', 'json', '--keep'))
            if (-not $SampleCq) { $abArgsList.AddRange([string[]]@('--crf-increment', ([string]$NvencCqIncrement))) }
        }
        # Mesure predictive identique a Get-FinalVmafArguments pour SVT et NVENC :
        # resolution/cadence natives et meme modele, sans passe ni echantillon supplementaire.
        # Un arrondi de PTS en MKV peut sinon faire comparer deux images consecutives.
        $vmafSyncMode = if ($script:IsLibSvtAv1 -or $script:IsAv1Nvenc) { 'nearest' } else { 'default' }
        $abArgsList.AddRange([string[]]@(
            '--vmaf-scale', 'none', '--vmaf-fps', '0',
            '--vmaf', 'model=version=vmaf_v0.6.1', '--vmaf', 'n_subsample=1',
            '--vmaf', ('ts_sync_mode={0}' -f $vmafSyncMode), '--vmaf', 'eof_action=endall', '--vmaf', 'repeatlast=0'
        ))

        if (-not [string]::IsNullOrWhiteSpace($AbAv1TempDir)) {
            $abArgsList.AddRange([string[]]@('--temp-dir', $AbAv1TempDir))
        }
        $plannedSamples = Get-ObjectPropertyValue $VmafSamplingPlan 'Samples' $null
        $plannedSampleEvery = [string](Get-ObjectPropertyValue $VmafSamplingPlan 'SampleEvery' '')
        $plannedMinSamples = [int](Get-ObjectPropertyValue $VmafSamplingPlan 'MinSamples' $MinSamples)
        $plannedSampleDuration = [string](Get-ObjectPropertyValue $VmafSamplingPlan 'SampleDuration' $SampleDuration)

        if ($null -ne $plannedSamples) {
            $abArgsList.AddRange([string[]]@('--samples',([string][int]$plannedSamples)))
        } elseif (-not [string]::IsNullOrWhiteSpace($plannedSampleEvery)) {
            $abArgsList.AddRange([string[]]@('--sample-every',$plannedSampleEvery))
        }
        $abArgsList.AddRange([string[]]@('--min-samples',([string]$plannedMinSamples)))
        $abArgsList.AddRange([string[]]@('--sample-duration',$plannedSampleDuration))
    }

    # -xerror via ab-av1 : arret sur erreur FFmpeg, sans seconde passe de lecture.
    if (-not $searchOnly -and
        (Get-Variable -Scope Script -Name 'AbAv1FailFastSupported' -ErrorAction SilentlyContinue) -and
        $script:AbAv1FailFastSupported) {
        $abArgsList.Add('--fail-fast')
    }

    if ($script:IsLibSvtAv1) {
        $nvdecPlan = Get-SvtNvdecInputPlan -SourcePath $SourcePath -Mode $SvtNvdecInput
        Write-SvtNvdecInputPlanLog -Plan $nvdecPlan -SourcePath $SourcePath
        if ([bool](Get-ObjectPropertyValue $nvdecPlan 'Enabled' $false)) {
            $abArgsList.AddRange([string[]]@('--enc-input', 'hwaccel=cuda'))
        }
    }

    if ($script:IsLibSvtAv1) {
        $svtLevelPlan = Get-SvtLevelOfParallelismPlan -MaxParallel $SvtAutoMaxParallel
        $effectiveSvtLevel = [int](Get-ObjectPropertyValue $svtLevelPlan 'Level' $SvtLevelOfParallelism)
        if ($effectiveSvtLevel -gt 0 -or [bool](Get-ObjectPropertyValue $svtLevelPlan 'AutoApplied' $false)) {
            $abArgsList.AddRange([string[]]@('--svt', ('lp={0}' -f $effectiveSvtLevel)))
        }
        # --- Compatibilite decodeur hardware (Fire TV, etc.) ---
        # 1) irefresh-type=2 : keyframes et GOP fermes, conserves pour le seek.
        # 2) enable-overlays=1 : images liees aux ALTREF pour la prediction.
        #    Aucun gain de seek hardware garanti ; reglage V1 conserve en
        #    attendant une comparaison qualite/compression sur le materiel cible.
        # Chaque parametre est ignore si l'utilisateur l'a deja specifie via -SvtParams.
        $hasIrefresh = $false
        $hasOverlays = $false
        foreach ($sp in $script:SvtParamsClean) {
            if ($sp -match '(?i)^irefresh-type=') { $hasIrefresh = $true }
            if ($sp -match '(?i)^enable-overlays=') { $hasOverlays = $true }
        }
        if (-not $hasIrefresh) {
            $abArgsList.AddRange([string[]]@('--svt', 'irefresh-type=2'))
        }
        if (-not $hasOverlays) {
            $abArgsList.AddRange([string[]]@('--svt', 'enable-overlays=1'))
        }
        foreach ($svtParam in $script:SvtParamsClean) {
            $abArgsList.AddRange([string[]]@('--svt', $svtParam))
        }
    }
    if ($script:IsAv1Nvenc) {
        $spatialAqValue = if ([bool]$NvencSpatialAq) { '1' } else { '0' }
        $temporalAqValue = if ([bool]$NvencTemporalAq) { '1' } else { '0' }
        $abArgsList.AddRange([string[]]@(
            '--enc', ('rc={0}' -f $NvencRcMode),
            '--enc', ('tune={0}' -f $NvencTune),
            '--enc', ('multipass={0}' -f $NvencMultipass),
            '--enc', ('spatial-aq={0}' -f $spatialAqValue),
            '--enc', ('temporal-aq={0}' -f $temporalAqValue),
            '--enc', ('b_ref_mode={0}' -f $NvencBRefMode)
        ))
        if ($NvencBframes -gt 0) {
            $abArgsList.AddRange([string[]]@('--enc', ('bf={0}' -f $NvencBframes)))
        }
        if ([bool]$NvencSpatialAq) {
            $abArgsList.AddRange([string[]]@('--enc', ('aq-strength={0}' -f $NvencAqStrength)))
        }
        if ($NvencRcLookahead -gt 0) {
            $abArgsList.AddRange([string[]]@('--enc', ('rc-lookahead={0}' -f $NvencRcLookahead)))
        }
        if ($NvencSurfaces -gt 0) {
            $abArgsList.AddRange([string[]]@('--enc', ('surfaces={0}' -f $NvencSurfaces)))
        }
    }
    if ($null -ne $GopPlan -and [bool](Get-ObjectPropertyValue $GopPlan 'Enabled' $false) -and [int](Get-ObjectPropertyValue $GopPlan 'Frames' 0) -gt 0) {
        $abArgsList.AddRange([string[]]@('--enc', ('g={0}' -f [int](Get-ObjectPropertyValue $GopPlan 'Frames' 0))))
    }
    if (-not [string]::IsNullOrWhiteSpace($VideoFilter)) {
        $abArgsList.AddRange([string[]]@('--vfilter', $VideoFilter))
    }

    if (-not $searchOnly) { $abArgsList.AddRange([string[]]@('-o', $TargetPath)) }
    return $abArgsList.ToArray()
}

function Read-NvencVmafMeasurements {
    param($Result, [string]$Directory)

    $samples = @{}
    $pairs = @{}
    foreach ($line in ($Result.StdErr -split '\r?\n')) {
        $start = Get-AbAv1VmafSampleStartInfo -Line $line
        if ($null -ne $start) {
            $cq = [int]$start.Crf
            if (-not $samples.ContainsKey($cq)) { $samples[$cq] = @{} }
            if (-not $samples[$cq].ContainsKey([int]$start.Index)) {
                $samples[$cq][[int]$start.Index] = [pscustomobject]@{ Index = $start.Index; Total = $start.Total; Vmaf = $null; Reference = ''; Distorted = '' }
            }
        } elseif ($line -match 'ab_av1::vmaf\]\s+vmaf (?<dist>.+\.crf(?<cq>\d+)\..+) vs reference (?<ref>.+)$') {
            $cq = [int]$Matches.cq
            $dist = $Matches.dist.Trim()
            $ref = $Matches.ref.Trim()
            $offset = if ($ref -match '\.sample(\d+(?:\.\d+)?)\+\d+f\.') { [double]$Matches[1] } else { 0.0 }
            if (-not $pairs.ContainsKey($cq)) { $pairs[$cq] = @{} }
            $pairs[$cq][$ref] = @{ Distorted = $dist; Reference = $ref; Offset = $offset }
        } else {
            $row = Get-AbAv1VmafSampleResultInfo -Line $line
            if ($null -ne $row) {
                # Une lecture du cache peut ne pas annoncer le debut de l'extrait.
                $cq = [int]$row.Crf
                if (-not $samples.ContainsKey($cq)) { $samples[$cq] = @{} }
                $index = [int]$row.Index
                if (-not $samples[$cq].ContainsKey($index)) {
                    $samples[$cq][$index] = [pscustomobject]@{ Index = $index; Total = $row.Total; Vmaf = $null; Reference = ''; Distorted = '' }
                }
                $samples[$cq][$index].Vmaf = [double]$row.Vmaf
            }
        }
    }
    foreach ($line in ($Result.StdOut -split '\r?\n')) {
        if (-not $line.Trim()) { continue }
        $event = $line | ConvertFrom-Json -ErrorAction Stop
        if ($event.type -ne 'sample-encode-done') { continue }
        $cq = [int]$event.crf
        $score = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $event 'vmaf' $null)
        $percent = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $event 'predicted_encode_percent' $null)
        $bytes = Get-ObjectPropertyValue $event 'predicted_encode_size' $null
        if ($null -eq $score -or -not [double]::IsFinite($score) -or $null -eq $percent -or
            -not [double]::IsFinite($percent) -or $percent -le 0 -or $null -eq $bytes -or $bytes -le 0 -or $cq -ne $event.crf) {
            throw "Mesure VMAF non fiable : bilan JSON incomplet au CQ $cq."
        }
        $rows = @(if ($samples.ContainsKey($cq)) { $samples[$cq].Values | Sort-Object Index })
        if ($pairs.ContainsKey($cq) -and $pairs[$cq].Count -eq $rows.Count) {
            $orderedPairs = @($pairs[$cq].Values | Sort-Object { $_.Offset })
            for ($i = 0; $i -lt $rows.Count; $i++) {
                $rows[$i].Reference = $orderedPairs[$i].Reference
                $rows[$i].Distorted = $orderedPairs[$i].Distorted
            }
        }
        if ($rows.Count -eq 1 -and $rows[0].Total -eq 1) { $rows[0].Vmaf = $score }
        $complete = $rows.Count -gt 0
        for ($i = 0; $i -lt $rows.Count; $i++) {
            if ($rows[$i].Index -ne $i + 1 -or $rows[$i].Total -ne $rows.Count -or $null -eq $rows[$i].Vmaf) { $complete = $false }
        }
        [pscustomobject]@{ Cq = $cq; Vmaf = $score; Percent = $percent; PredictedBytes = [long]$bytes
            Samples = $rows; Complete = $complete; Directory = $Directory; CounterScore = $null
            ReferenceBytes = $null; EncodedBytes = $null; WithinSize = $percent -le 99.0 }
    }
}

function Get-NvencSamplePath {
    param([string]$Directory, [string]$Name, [string]$Source)
    if (-not $Name -or [IO.Path]::GetFileName($Name) -cne $Name) { return }
    if ($Name -ceq [IO.Path]::GetFileName($Source)) { return $Source }
    $files = @(Get-ChildItem -LiteralPath $Directory -Directory -Force | Where-Object Name -Like '.ab-av1-*' |
        ForEach-Object { $path = Join-Path $_.FullName $Name; if ([IO.File]::Exists($path)) { $path } })
    if ($files.Count -eq 1) { return $files[0] }
}

function Measure-NvencWeakSample {
    param([string]$Reference, [string]$Distorted, [string]$Filter, [string]$LogDir, [string]$Label)
    $json = "$Label.json"
    $arguments = Get-FinalVmafArguments -SourcePath $Reference -DistortedPath $Distorted -SourceFilterGraph $Filter -LogPath $json
    $graphIndex = [array]::IndexOf($arguments, '-lavfi') + 1
    # Lire les deux branches jusqu'a EOF meme si libvmaf s'arrete au flux le plus court.
    $arguments[$graphIndex] = $arguments[$graphIndex].Replace('[dist];', ',showinfo@dist=checksum=0,split[dist][distcount];').Replace('[ref];', ',showinfo@ref=checksum=0,split[ref][refcount];')
    $map = [array]::IndexOf($arguments, '-map')
    $arguments = @($arguments[0..($map-1)]) + @('-map','[distcount]','-map','[refcount]') + @($arguments[$map..($arguments.Count-1)])
    $result = Invoke-NativeCommandCaptured -FilePath ffmpeg -ArgumentList $arguments -WorkingDirectory $LogDir -LogDir $LogDir -StdOutFileName "$Label-out.txt" -StdErrFileName "$Label-pts.txt" -InactivityTimeoutSeconds ($AbAv1InactivityTimeoutMinutes * 60)
    if ($result.ExitCode -ne 0 -or $result.TimedOut) { throw "Contre-mesure FFmpeg echouee. Voir $LogDir\$Label-pts.txt" }
    $metric = Get-FinalVmafSummaryFromJson -LogPath (Join-Path $LogDir $json)
    $pts = @{ ref = @{}; dist = @{} }
    foreach ($match in [regex]::Matches($result.StdErr, 'showinfo@(?<stream>dist|ref)[^\]]*\]\s+n:\s*(?<index>\d+)\s+pts:\s*-?\d+\s+pts_time:\s*(?<time>[-+\d.eE]+)')) {
        $value = ConvertTo-NullableDoubleInvariant $match.Groups['time'].Value
        if ($null -eq $value) { throw 'Horodatage de contre-mesure illisible.' }
        $pts[$match.Groups['stream'].Value].Add([int]$match.Groups['index'].Value, $value)
    }
    if ($pts.ref.Count -ne $metric.FrameCount -or $pts.dist.Count -ne $metric.FrameCount) {
        throw "Couverture incomplete : reference=$($pts.ref.Count), sortie=$($pts.dist.Count), mesure=$($metric.FrameCount)."
    }
    for ($i = 0; $i -lt $pts.ref.Count; $i++) {
        if (-not $pts.ref.ContainsKey($i) -or -not $pts.dist.ContainsKey($i)) { throw "Image $i absente de la contre-mesure." }
        $gap = [Math]::Abs($pts.dist[$i] - $pts.ref[$i])
        $before = if ($i) { $pts.ref[$i] - $pts.ref[$i-1] } else { [double]::PositiveInfinity }
        $after = if ($i+1 -lt $pts.ref.Count) { $pts.ref[$i+1] - $pts.ref[$i] } else { [double]::PositiveInfinity }
        if ($before -le 0 -or ($i -and $pts.dist[$i] -le $pts.dist[$i-1]) -or
            $gap -ge [Math]::Min($before,$after) / 2) { throw "Chronologies incompatibles a l'image $i." }
    }
    return $metric.VmafMean
}

function Test-NvencVmafMeasurement {
    param($Measurement, [string]$Source, [string]$Filter, [string]$LogDir, [string]$Label)
    if (-not $Measurement.Complete) { throw 'Liste des extraits incomplete.' }
    $weak = $Measurement.Samples | Sort-Object Vmaf,Index | Select-Object -First 1
    $median = Get-MedianDouble $Measurement.Samples.Vmaf
    $nearLimit = [Math]::Abs($Measurement.Percent - 99.0) -le 0.5
    $outlier = $median - $weak.Vmaf -ge 10
    if (-not $nearLimit -and -not $outlier) { return }
    [long]$encoded = 0
    [long]$reference = 0
    foreach ($row in $Measurement.Samples) {
        if (-not $nearLimit -and $row.Index -ne $weak.Index) { continue }
        $ref = Get-NvencSamplePath $Measurement.Directory $row.Reference $Source
        $dist = Get-NvencSamplePath $Measurement.Directory $row.Distorted $Source
        if (-not $ref -or -not $dist) { throw "Fichiers de l'extrait $($row.Index) indisponibles." }
        if ($nearLimit) {
            $reference += (Get-Item -LiteralPath $ref).Length
            $encoded += (Get-Item -LiteralPath $dist).Length
        }
        if ($outlier -and $row.Index -eq $weak.Index) {
            $Measurement.CounterScore = Measure-NvencWeakSample $ref $dist $Filter $LogDir "$Label-sample$($row.Index)"
            if ([Math]::Abs($Measurement.CounterScore - $row.Vmaf) -gt 1) {
                throw "Extrait $($row.Index) : VMAF $($row.Vmaf), contre-mesure $($Measurement.CounterScore)."
            }
        }
    }
    if ($nearLimit) {
        $Measurement.ReferenceBytes = $reference
        $Measurement.EncodedBytes = $encoded
        $Measurement.WithinSize = [decimal]$encoded * 100 -le [decimal]$reference * 99
    }
}

function Get-NvencCqDecision {
    param([hashtable]$Measured, [int[]]$Grid, [double]$Target)
    $points = @(foreach ($cq in $Grid) { if ($Measured.ContainsKey($cq)) { $Measured[$cq] } })
    if (-not $points.Count) { return @{ Action = 'Measure'; Cq = $Grid[-1] } }
    for ($i = 1; $i -lt $points.Count; $i++) {
        $left = $points[$i-1]
        $right = $points[$i]
        if (($left.WithinSize -and -not $right.WithinSize) -or
            ($left.Vmaf -lt $Target -and $right.Vmaf -ge $Target -and $right.Vmaf - $left.Vmaf -gt 1)) {
            throw "Mesure VMAF non fiable : contraintes contradictoires aux CQ $($left.Cq) et $($right.Cq)."
        }
    }
    $valid = $points | Where-Object { $_.WithinSize -and $_.Vmaf -ge $Target } | Select-Object -Last 1
    if ($valid) { return @{ Action = 'Encode'; Cq = $valid.Cq } }
    $large = $points | Where-Object { -not $_.WithinSize } | Select-Object -Last 1
    if (-not $large) {
        if (-not $Measured.ContainsKey($Grid[0])) { return @{ Action = 'Measure'; Cq = $Grid[0] } }
        $floor = $Measured[$Grid[0]]
        $margin = if ($null -ne $floor.ReferenceBytes) {
            [decimal]$floor.EncodedBytes * 100 -lt [decimal]$floor.ReferenceBytes * 99
        } else { $floor.Percent -lt 99.0 }
        return @{ Action = 'Quality'; Cq = $Grid[0]; AllowRetry = $margin }
    }
    if (-not $Measured.ContainsKey($Grid[-1])) { return @{ Action = 'Measure'; Cq = $Grid[-1] } }
    if ($points.Count -eq 1 -and $Grid.Count -gt 1) { return @{ Action = 'Measure'; Cq = $Grid[0] } }
    $small = $points | Where-Object { $_.WithinSize -and $_.Cq -gt $large.Cq } | Select-Object -First 1
    if ($small) {
        $between = @($Grid | Where-Object { $_ -gt $large.Cq -and $_ -lt $small.Cq })
        if ($between.Count) { return @{ Action = 'Measure'; Cq = $between[[int][Math]::Floor($between.Count / 2)] } }
    }
    return @{ Action = 'Size'; Cq = $large.Cq }
}

function Invoke-NvencCqProbe {
    param([int]$Cq, [hashtable]$ArgumentPlan, [string]$LogDir, [string]$Label)
    $directory = Join-Path $ArgumentPlan.AbAv1TempDir $Label
    [void][IO.Directory]::CreateDirectory($directory)
    $probePlan = $ArgumentPlan.Clone()
    $probePlan.AbAv1TempDir = $directory
    $arguments = Get-AbAv1Arguments @probePlan -SampleCq $Cq
    Write-CommandLog -LogDir $LogDir -FileName "$Label-command.txt" -Command ab-av1 -ArgumentList $arguments
    Update-ProgressState -Phase 'VMAF sample' -Quality "CQ NVENC $Cq" -Status Running -Message 'verification hors cache'
    $result = Invoke-NativeCommandCaptured -FilePath ab-av1 -ArgumentList $arguments -LogDir $LogDir -StdOutFileName "$Label-out.txt" -StdErrFileName "$Label-err.txt" -InactivityTimeoutSeconds ($AbAv1InactivityTimeoutMinutes * 60)
    if ($result.ExitCode -ne 0 -or $result.TimedOut -or $result.StdErr -match '(?im)^cache error:') {
        throw "Mesure VMAF non fiable au CQ $Cq. Voir $LogDir\$Label-err.txt"
    }
    $measurements = @(Read-NvencVmafMeasurements $result $directory)
    if ($measurements.Count -ne 1 -or $measurements[0].Cq -ne $Cq) { throw "Bilan hors cache manquant au CQ $Cq." }
    return $measurements[0]
}

function Resolve-NvencVmafSearch {
    param($Result, [hashtable]$ArgumentPlan, [hashtable]$Measured, [string]$LogDir, [int]$Attempt)
    $minimum = [int]$ArgumentPlan.EffectiveMinQuality
    $target = [double]$ArgumentPlan.EffectiveMinVmaf
    $grid = @(for ($cq = $minimum; $cq -le $NvencMaxCq; $cq += $NvencCqIncrement) { $cq })
    $corrupt = $Result.StdErr -match '(?im)^cache error:'
    $audit = [ordered]@{ Target = $target; SizeLimitPercent = 99; CacheError = $corrupt; Decision = ''; Checks = @(); Measurements = @() }
    try {
        $initial = @(Read-NvencVmafMeasurements $Result $ArgumentPlan.AbAv1TempDir)
        if (-not $initial.Count) { throw 'Aucun bilan de CQ fourni par crf-search.' }
        $pending = [Collections.Generic.Queue[object]]::new()
        foreach ($m in $initial) { if ($m.Cq -in $grid) { $pending.Enqueue($m) } }
        while ($true) {
            $fresh = $false
            if ($pending.Count) {
                $m = $pending.Dequeue()
                $label = "nvenc-$Attempt-cq$($m.Cq)"
            } else {
                $decision = Get-NvencCqDecision $Measured $grid $target
                if ($decision.Action -ne 'Measure') {
                    $audit.Decision = $decision.Action
                    $audit.SelectedCq = $decision.Cq
                    return $decision
                }
                $label = "nvenc-$Attempt-cq$($decision.Cq)-probe"
                $m = Invoke-NvencCqProbe $decision.Cq $ArgumentPlan $LogDir $label
                $fresh = $true
            }
            try {
                if ($corrupt -and -not $fresh) { throw 'Erreur de lecture du cache signalee par crf-search.' }
                Test-NvencVmafMeasurement $m $ArgumentPlan.SourcePath $ArgumentPlan.VideoFilter $LogDir $label
            } catch {
                $audit.Checks += @{ Cq = $m.Cq; Vmaf = $m.Vmaf; CounterScore = $m.CounterScore; Reason = $_.Exception.Message }
                $label += '-repeat'
                $m = Invoke-NvencCqProbe $m.Cq $ArgumentPlan $LogDir $label
                Test-NvencVmafMeasurement $m $ArgumentPlan.SourcePath $ArgumentPlan.VideoFilter $LogDir $label
            }
            foreach ($previous in $Measured.Values | Select-Object -First 1) {
                if ($previous.Samples.Count -ne $m.Samples.Count) { throw 'Nombre de zones different entre deux mesures.' }
                for ($i = 0; $i -lt $m.Samples.Count; $i++) {
                    $oldRef = $previous.Samples[$i].Reference
                    $newRef = $m.Samples[$i].Reference
                    if ($oldRef -and $newRef -and $oldRef -cne $newRef) { throw "Extrait $($i+1) different entre deux mesures." }
                }
            }
            $Measured[[int]$m.Cq] = $m
        }
    } catch {
        $audit.Decision = 'Unreliable'
        $audit.Error = $_.Exception.Message
        throw "Mesure VMAF NVENC non fiable : $($audit.Error)"
    } finally {
        $audit.Measurements = @($Measured.Values | Sort-Object Cq)
        Write-JobJsonLog -LogDir $LogDir -FileName "nvenc-vmaf-decision-$Attempt.json" -Object $audit
    }
}

function Format-CommandLineForDisplay { param([Parameter(Mandatory)][string]$Command,[Parameter(Mandatory)][string[]]$ArgumentList)
    $quoted = foreach ($arg in $ArgumentList) {
        if ($arg -match '[\s"''|&;<>()]') { '"' + ($arg -replace '"','\"') + '"' } else { $arg }
    }
    return "$Command $($quoted -join ' ')"
}

function Assert-OutputContainerMkv {
    param([Parameter(Mandatory)][string]$Path)
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($ext -ne '.mkv') {
        throw "Sortie MKV obligatoire pour ce pipeline (AV1 + Opus + sous-titres copy). Recu : $Path"
    }
}

function Assert-FrameRatePlanMatchesOutput {
    param(
        [Parameter(Mandatory)][object]$FrameRatePlan,
        [Parameter(Mandatory)][object]$Probe
    )
    if (-not [bool](Get-ObjectPropertyValue $FrameRatePlan 'Enabled' $false)) { return }
    $video = @((Get-ObjectPropertyValue $Probe 'streams' @()) | Where-Object {
        (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' -and
        [int](Get-ObjectPropertyValue (Get-ObjectPropertyValue $_ 'disposition' $null) 'attached_pic' 0) -eq 0
    }) | Select-Object -First 1
    if ($null -eq $video) { throw 'Validation cadence finale echouee : piste video absente.' }
    $expected = [double](Get-ObjectPropertyValue $FrameRatePlan 'TargetFps' 0.0)
    $actualText = [string](Get-ObjectPropertyValue $video 'avg_frame_rate' '')
    $actual = ConvertFrom-FrameRateText $actualText
    if ($null -eq $actual -or [Math]::Abs([double]$actual - $expected) -gt 0.02) {
        throw ("Validation cadence finale echouee : cadence attendue {0} i/s, obtenue {1} i/s." -f
            (Get-ObjectPropertyValue $FrameRatePlan 'TargetRateText' ''),$actualText)
    }
}

function Assert-FrameRateAudioSyncDelta {
    param(
        [AllowNull()][object]$FrameRatePlan,
        [AllowNull()][object]$IntroducedDeltaSeconds
    )
    if ($null -eq $FrameRatePlan -or -not [bool]$FrameRatePlan.Enabled) { return }
    if ($null -eq $IntroducedDeltaSeconds) {
        throw 'Validation sync Limit30 impossible : durees audio/video source ou sortie indisponibles.'
    }
    if ([Math]::Abs([double]$IntroducedDeltaSeconds) -gt 0.1) {
        throw ("Validation sync Limit30 echouee : derive introduite de {0}s > 0.1s." -f (Format-SecondsInvariant ([Math]::Abs([double]$IntroducedDeltaSeconds))))
    }
}

function Assert-EncodedOutputValid {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][bool]$AudioExpected,
        [Parameter(Mandatory)][int]$ExpectedMaxWidth,
        [Parameter(Mandatory)][int]$ExpectedMaxHeight,
        [AllowEmptyString()][string]$LogDir = '',
        [AllowNull()][object]$AudioSyncPlan = $null,
        [AllowNull()][object]$ExpectedHdr = $null,
        [AllowNull()][object]$FrameRatePlan = $null
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Validation finale impossible : fichier absent : $Path"
    }

    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($item.Length -lt $MinFileSizeBytes) {
        throw "Validation finale echouee : fichier trop petit ($($item.Length) octets < $MinFileSizeBytes)."
    }

    $probe = Invoke-JsonCommand 'ffprobe' @('-v','error','-show_streams','-show_format','-of','json',$Path)
    Write-JobJsonLog -LogDir $LogDir -FileName 'probe-output.json' -Object $probe

    $format = Get-ObjectPropertyValue $probe 'format' $null
    $formatName = ConvertTo-LowerText (Get-ObjectPropertyValue $format 'format_name' '')
    if ($formatName -notmatch 'matroska') {
        throw "Validation finale echouee : conteneur non-MKV detecte par ffprobe ('$formatName')."
    }

    $durationText = [string](Get-ObjectPropertyValue $format 'duration' '')
    $duration = 0.0
    if (-not [double]::TryParse($durationText,[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$duration) -or $duration -le 0) {
        throw "Validation finale echouee : duree nulle ou illisible ('$durationText')."
    }

    $streams = @(Get-ObjectPropertyValue $probe 'streams' @())
    $videoStreams = @($streams | Where-Object {
        (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' -and
        [int](Get-ObjectPropertyValue (Get-ObjectPropertyValue $_ 'disposition' $null) 'attached_pic' 0) -eq 0
    })
    if ($videoStreams.Count -lt 1) {
        throw "Validation finale echouee : aucune piste video principale."
    }
    $video = $videoStreams | Select-Object -First 1
    $codec = ConvertTo-LowerText (Get-ObjectPropertyValue $video 'codec_name' '')
    if ($codec -ne 'av1') {
        throw "Validation finale echouee : codec video attendu av1, detecte '$codec'."
    }

    $w = [int](Get-ObjectPropertyValue $video 'width' 0)
    $h = [int](Get-ObjectPropertyValue $video 'height' 0)
    if ($w -le 0 -or $h -le 0) {
        throw "Validation finale echouee : resolution illisible (${w}x${h})."
    }
    if ($w -gt $ExpectedMaxWidth -or $h -gt $ExpectedMaxHeight) {
        throw "Validation finale echouee : resolution ${w}x${h} > enveloppe attendue ${ExpectedMaxWidth}x${ExpectedMaxHeight}."
    }
    if ($w -gt $script:MaxOutputWidth -or $h -gt $script:MaxOutputHeight) {
        throw "Validation finale echouee : resolution ${w}x${h} depasse $($script:MaxOutputWidth)x$($script:MaxOutputHeight) max."
    }

    $pix = ConvertTo-LowerText (Get-ObjectPropertyValue $video 'pix_fmt' '')
    if (-not [string]::IsNullOrWhiteSpace($PixFormat) -and -not [string]::IsNullOrWhiteSpace($pix) -and $pix -ne (ConvertTo-LowerText $PixFormat)) {
        Write-Warning "Validation finale : pix_fmt detecte '$pix', attendu '$PixFormat'. Non bloquant."
    }

    $expectedHdrEnabled = ($null -ne $ExpectedHdr -and [bool](Get-ObjectPropertyValue $ExpectedHdr 'Enabled' $false))
    if ($expectedHdrEnabled) {
        $outTransfer = ConvertTo-LowerText (Get-ObjectPropertyValue $video 'color_transfer' '')
        $outPrimaries = ConvertTo-LowerText (Get-ObjectPropertyValue $video 'color_primaries' '')
        $outColorSpace = ConvertTo-LowerText (Get-ObjectPropertyValue $video 'color_space' '')
        $outRange = ConvertTo-LowerText (Get-ObjectPropertyValue $video 'color_range' '')
        $hdrValidation = [ordered]@{
            Expected = $ExpectedHdr
            Output = [ordered]@{
                Transfer = $outTransfer
                Primaries = $outPrimaries
                ColorSpace = $outColorSpace
                Range = $outRange
            }
            Status = 'ok'
            Reason = ''
        }

        if ([bool](Get-ObjectPropertyValue $ExpectedHdr 'RequireTransfer' $true) -and -not (Test-KnownFFmpegColorTag $outTransfer)) {
            $hdrValidation.Status = 'failed'
            $hdrValidation.Reason = 'color_transfer absent ou unknown'
            Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-validation.json' -Object $hdrValidation
            throw "Validation HDR Preserve echouee : color_transfer absent ou unknown en sortie."
        }
        if ([bool](Get-ObjectPropertyValue $ExpectedHdr 'RequirePrimaries' $true) -and -not (Test-KnownFFmpegColorTag $outPrimaries)) {
            $hdrValidation.Status = 'failed'
            $hdrValidation.Reason = 'color_primaries absent ou unknown'
            Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-validation.json' -Object $hdrValidation
            throw "Validation HDR Preserve echouee : color_primaries absent ou unknown en sortie."
        }

        $expectedTags = @(
            [pscustomobject]@{ Name = 'color_transfer'; Expected = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $ExpectedHdr 'Transfer' ''); Actual = $outTransfer },
            [pscustomobject]@{ Name = 'color_primaries'; Expected = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $ExpectedHdr 'Primaries' ''); Actual = $outPrimaries },
            [pscustomobject]@{ Name = 'color_space'; Expected = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $ExpectedHdr 'ColorSpace' ''); Actual = $outColorSpace },
            [pscustomobject]@{ Name = 'color_range'; Expected = Get-KnownFFmpegColorTag (Get-ObjectPropertyValue $ExpectedHdr 'Range' ''); Actual = $outRange }
        )
        foreach ($tag in $expectedTags) {
            if ([string]::IsNullOrWhiteSpace($tag.Expected)) { continue }
            if (-not (Test-KnownFFmpegColorTag $tag.Actual)) {
                $hdrValidation.Status = 'failed'
                $hdrValidation.Reason = "$($tag.Name) absent ou unknown"
                Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-validation.json' -Object $hdrValidation
                throw "Validation HDR Preserve echouee : $($tag.Name) absent ou unknown en sortie, attendu '$($tag.Expected)'."
            }
            if ($tag.Actual -ne $tag.Expected) {
                $hdrValidation.Status = 'failed'
                $hdrValidation.Reason = "$($tag.Name) different de la source"
                Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-validation.json' -Object $hdrValidation
                throw "Validation HDR Preserve echouee : $($tag.Name) sortie='$($tag.Actual)', attendu='$($tag.Expected)'."
            }
        }

        Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-validation.json' -Object $hdrValidation
    }

    $audioStreams = @($streams | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'audio' })
    if ($AudioExpected) {
        if ($audioStreams.Count -lt 1) {
            throw "Validation finale echouee : piste audio absente."
        }

        $audio = $audioStreams | Select-Object -First 1
        $audioCodec = ConvertTo-LowerText (Get-ObjectPropertyValue $audio 'codec_name' '')
        if ($audioCodec -ne 'opus') {
            throw "Validation finale echouee : codec audio attendu opus, detecte '$audioCodec'."
        }

        $videoDurationInfo = Get-VideoDurationInfo -Stream $video -Format $format
        $videoDuration = Get-ObjectPropertyValue $videoDurationInfo 'Seconds' $null
        $audioDurationInfo = Get-AudioDurationInfo -Stream $audio -Format $format
        $audioDuration = Get-ObjectPropertyValue $audioDurationInfo 'Seconds' $null
        $sourceVideoDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $AudioSyncPlan 'SourceVideoDurationSeconds' $null)
        $sourceAudioDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $AudioSyncPlan 'SourceAudioDurationSeconds' $null)
        $sourceVideoDurationSource = [string](Get-ObjectPropertyValue $AudioSyncPlan 'SourceVideoDurationSource' '')
        $sourceAudioDurationSource = [string](Get-ObjectPropertyValue $AudioSyncPlan 'SourceAudioDurationSource' '')
        $outputVideoDurationSource = [string](Get-ObjectPropertyValue $videoDurationInfo 'Source' '')
        $outputAudioDurationSource = [string](Get-ObjectPropertyValue $audioDurationInfo 'Source' '')
        $syncValidation = [ordered]@{
            Policy = $script:AudioSyncPolicy
            AudioDelayMs = $AudioDelayMs
            VideoDurationSeconds = $videoDuration
            VideoDurationSource = $outputVideoDurationSource
            AudioDurationSeconds = $audioDuration
            AudioDurationSource = $outputAudioDurationSource
            DeltaSeconds = $null # Compat CSV : alias de OutputDeltaSeconds, conserve pour ne pas casser les rapports existants
            OutputDeltaSeconds = $null
            OutputSignedDeltaSeconds = $null
            SourceVideoDurationSeconds = $sourceVideoDuration
            SourceVideoDurationSource = $sourceVideoDurationSource
            SourceAudioDurationSeconds = $sourceAudioDuration
            SourceAudioDurationSource = $sourceAudioDurationSource
            SourceDeltaSeconds = $null
            SourceDurationDeltaSeconds = $null
            EffectiveOffsetSeconds = $null
            ExpectedOutputDeltaSeconds = $null
            ExpectedOutputSignedDeltaSeconds = $null
            IntroducedDeltaSeconds = $null
            SyncDriftSeconds = $null
            SourceTailTrimmedSeconds = $null
            OutputAlignedAfterTrim = $false
            VideoTruncationSeconds = $null
            VideoTruncationToleranceSeconds = $null
            ToleranceSeconds = $SyncToleranceSeconds
            Status = 'unknown'
            Reason = ''
            SourceSyncPlan = $AudioSyncPlan
        }

        if ($null -eq $videoDuration -or $null -eq $audioDuration -or $videoDuration -le 0 -or $audioDuration -le 0) {
            $syncValidation.Status = 'warning'
            $syncValidation.Reason = 'duree video ou audio indisponible dans ffprobe'
            Write-Warning "Validation sync : duree video/audio indisponible. Controle de delta ignore."
            if ($script:AudioSyncPolicy -eq 'Strict') {
                Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                throw "Validation sync echouee en mode Strict : duree video/audio indisponible."
            }
            try { Assert-FrameRateAudioSyncDelta -FrameRatePlan $FrameRatePlan -IntroducedDeltaSeconds $null }
            catch {
                $syncValidation.Status = 'failed'
                $syncValidation.Reason = $_.Exception.Message
                Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                throw
            }
        } else {
            $outputSignedDelta = [double]$audioDuration - [double]$videoDuration
            $outputDelta = [Math]::Abs($outputSignedDelta)
            $dynamicTolerance = [Math]::Min(3.0, [Math]::Max($SyncToleranceSeconds, ([double]$videoDuration * 0.001)))
            $syncValidation.DeltaSeconds = [Math]::Round($outputDelta, 6)
            $syncValidation.OutputDeltaSeconds = [Math]::Round($outputDelta, 6)
            $syncValidation.OutputSignedDeltaSeconds = [Math]::Round($outputSignedDelta, 6)
            $syncValidation.ToleranceSeconds = [Math]::Round($dynamicTolerance, 6)
            $syncValidation.VideoTruncationToleranceSeconds = [Math]::Round($dynamicTolerance, 6)

            # Les nouveaux plans stockent des durees depuis le premier PTS utilisable.
            # Garder le repli pour les plans precedents, sans reutiliser le debut
            # de la source originale sur une piste video-only deja normalisee.
            $sourceVideoSpan = $sourceVideoDuration
            if ($null -ne $sourceVideoSpan -and $sourceVideoDurationSource -match 'stream\.tags\.' -and
                (Get-ObjectPropertyValue $AudioSyncPlan 'SourceVideoDurationBasis' '') -ne 'Span') {
                $durationStart = if ($sourceVideoDurationSource -like 'video-only.*') {
                    Get-ObjectPropertyValue $AudioSyncPlan 'SourceVideoOnlyStartTimeSeconds' 0.0
                } else { Get-ObjectPropertyValue $AudioSyncPlan 'VideoStartTimeSeconds' 0.0 }
                $sourceVideoSpan = [double]$sourceVideoSpan - [double]$durationStart
            }
            $sourceAudioSpan = $sourceAudioDuration
            if ($null -ne $sourceAudioSpan -and $sourceAudioDurationSource -match 'stream\.tags\.' -and
                (Get-ObjectPropertyValue $AudioSyncPlan 'SourceAudioDurationBasis' '') -ne 'Span') {
                $sourceAudioSpan = [double]$sourceAudioSpan - [double](Get-ObjectPropertyValue $AudioSyncPlan 'AudioStartTimeSeconds' 0.0)
            }

            if ($null -ne $sourceVideoDuration -and $sourceVideoDuration -gt 0) {
                $videoTruncation = [Math]::Round([double]$sourceVideoSpan - [double]$videoDuration, 6)
                $syncValidation.VideoTruncationSeconds = $videoTruncation
                if ($videoTruncation -gt $dynamicTolerance) {
                    $syncValidation.Status = 'failed'
                    $syncValidation.Reason = 'video sortie tronquee par rapport a la source'
                    Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                    throw ("Validation finale echouee : video sortie tronquee de {0}s > tolerance {1}s. sourceVideo={2}s sortieVideo={3}s" -f `
                        (Format-SecondsInvariant $videoTruncation),
                        (Format-SecondsInvariant $dynamicTolerance),
                        (Format-SecondsInvariant ([double]$sourceVideoSpan)),
                        (Format-SecondsInvariant ([double]$videoDuration)))
                }
            }

            $sourceDurationAvailable = ($null -ne $sourceVideoSpan -and $null -ne $sourceAudioSpan -and $sourceVideoSpan -gt 0 -and $sourceAudioSpan -gt 0)
            if ($sourceDurationAvailable) {
                $sourceDurationDelta = [double]$sourceAudioSpan - [double]$sourceVideoSpan
                $sourceDelta = [Math]::Abs($sourceDurationDelta)
                $effectiveOffsetSeconds = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $AudioSyncPlan 'EffectiveOffsetSeconds' $null)
                if ($null -eq $effectiveOffsetSeconds) { $effectiveOffsetSeconds = 0.0 }
                $expectedOutputSignedDelta = $sourceDurationDelta + [double]$effectiveOffsetSeconds
                $expectedOutputDelta = [Math]::Abs($expectedOutputSignedDelta)
                $introducedDelta = [Math]::Abs($outputSignedDelta - $expectedOutputSignedDelta)
                $syncValidation.SourceDeltaSeconds = [Math]::Round($sourceDelta, 6)
                $syncValidation.SourceDurationDeltaSeconds = [Math]::Round($sourceDurationDelta, 6)
                $syncValidation.EffectiveOffsetSeconds = [Math]::Round([double]$effectiveOffsetSeconds, 6)
                $syncValidation.ExpectedOutputDeltaSeconds = [Math]::Round($expectedOutputDelta, 6)
                $syncValidation.ExpectedOutputSignedDeltaSeconds = [Math]::Round($expectedOutputSignedDelta, 6)
                $syncValidation.IntroducedDeltaSeconds = [Math]::Round($introducedDelta, 6)
                $syncValidation.SyncDriftSeconds = [Math]::Round($introducedDelta, 6)
                try { Assert-FrameRateAudioSyncDelta -FrameRatePlan $FrameRatePlan -IntroducedDeltaSeconds $introducedDelta }
                catch {
                    $syncValidation.Status = 'failed'
                    $syncValidation.Reason = $_.Exception.Message
                    Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                    throw
                }

                if ($expectedOutputDelta -gt $dynamicTolerance) {
                    $sourceRelation = 'queue audio effective divergente'
                    if ($expectedOutputSignedDelta -gt 0) {
                        $sourceRelation = 'audio effectif attendu plus long que video'
                    } elseif ($expectedOutputSignedDelta -lt 0) {
                        $sourceRelation = 'audio effectif attendu plus court que video'
                    }
                    $syncValidation.Reason = "$sourceRelation ; controle en preservation du delta attendu"
                    Write-Warning ("Validation sync : {0} ({1}s ; delta duree source={2}s, offset effectif={3}s). Controle en preservation du delta attendu." -f `
                        $sourceRelation,
                        (Format-SecondsInvariant $expectedOutputDelta),
                        (Format-SecondsInvariant $sourceDurationDelta),
                        (Format-SecondsInvariant ([double]$effectiveOffsetSeconds)))
                }

                if ($script:AudioSyncPolicy -eq 'Strict' -and $sourceDelta -gt $dynamicTolerance) {
                    $syncValidation.Status = 'failed'
                    $syncValidation.Reason = 'delta duree video/audio source superieur a la tolerance en mode Strict'
                    Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                    throw ("Validation sync echouee en mode Strict : delta source video/audio {0}s > tolerance {1}s. sourceVideo={2}s sourceAudio={3}s" -f `
                        (Format-SecondsInvariant $sourceDelta),
                        (Format-SecondsInvariant $dynamicTolerance),
                        (Format-SecondsInvariant ([double]$sourceVideoSpan)),
                        (Format-SecondsInvariant ([double]$sourceAudioSpan)))
                }

                if ($introducedDelta -gt $dynamicTolerance) {
                    if ($outputDelta -le $dynamicTolerance) {
                        $syncValidation.Status = 'ok'
                        $syncValidation.OutputAlignedAfterTrim = $true
                        $syncValidation.SourceTailTrimmedSeconds = [Math]::Round($introducedDelta, 6)
                        $syncValidation.Reason = 'sortie video/audio alignee apres normalisation du delta attendu'
                        Write-Warning ("Validation sync : delta attendu divergent ({0}s), sortie alignee ({1}s <= tolerance {2}s)." -f `
                            (Format-SecondsInvariant $expectedOutputDelta),
                            (Format-SecondsInvariant $outputDelta),
                            (Format-SecondsInvariant $dynamicTolerance))
                    } else {
                        $syncValidation.Status = 'failed'
                        $syncValidation.Reason = 'derive sortie superieure a la tolerance par rapport au delta attendu'
                        Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                        throw ("Validation sync echouee : derive sortie {0}s > tolerance {1}s. deltaSortie={2}s deltaAttendu={3}s deltaDureeSource={4}s offsetEffectif={5}s video={6}s audio={7}s" -f `
                            (Format-SecondsInvariant $introducedDelta),
                            (Format-SecondsInvariant $dynamicTolerance),
                            (Format-SecondsInvariant $outputSignedDelta),
                            (Format-SecondsInvariant $expectedOutputSignedDelta),
                            (Format-SecondsInvariant $sourceDurationDelta),
                            (Format-SecondsInvariant ([double]$effectiveOffsetSeconds)),
                            (Format-SecondsInvariant ([double]$videoDuration)),
                            (Format-SecondsInvariant ([double]$audioDuration)))
                    }
                }
            } elseif ($outputDelta -gt $dynamicTolerance) {
                if ($null -eq $AudioSyncPlan) {
                    $syncValidation.Status = 'warning'
                    $syncValidation.Reason = 'delta sortie non comparable sans plan de synchronisation source'
                    Write-Warning "Validation sync sortie existante : delta de $(Format-SecondsInvariant $outputDelta)s non comparable sans plan source."
                } else {
                    $syncValidation.Status = 'failed'
                    $syncValidation.Reason = 'delta duree video/audio superieur a la tolerance et delta source indisponible'
                    Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                    throw ("Validation sync echouee : delta video/audio {0}s > tolerance {1}s, delta source indisponible. video={2}s audio={3}s" -f `
                        (Format-SecondsInvariant $outputDelta),
                        (Format-SecondsInvariant $dynamicTolerance),
                        (Format-SecondsInvariant ([double]$videoDuration)),
                        (Format-SecondsInvariant ([double]$audioDuration)))
                }
            }
            if (-not $sourceDurationAvailable) {
                try { Assert-FrameRateAudioSyncDelta -FrameRatePlan $FrameRatePlan -IntroducedDeltaSeconds $null }
                catch {
                    $syncValidation.Status = 'failed'
                    $syncValidation.Reason = $_.Exception.Message
                    Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
                    throw
                }
            }

            if ($syncValidation.Status -eq 'unknown') {
                $syncValidation.Status = 'ok'
            }
        }

        Write-JobJsonLog -LogDir $LogDir -FileName 'sync-validation.json' -Object $syncValidation
    }

    return $probe
}

# Echappe un chemin pour utilisation dans un filtre FFmpeg.
# Seul l'apostrophe est echappee ; les caracteres :;[] sont proteges
# par le wrapping en quotes simples et ne necessitent pas d'echappement supplementaire.
function ConvertTo-FFmpegFilterEscapedPath {
    param([Parameter(Mandatory)][string]$Path)

    $escaped = (Get-FullPathSafe $Path).Replace('\','/')
    $escaped = $escaped.Replace("'", "\'")
    return "'$escaped'"
}

function Get-FinalVmafArguments {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DistortedPath,
        [AllowEmptyString()][string]$SourceFilterGraph = '',
        [Parameter(Mandatory)][string]$LogPath
    )

    $distFilters = 'setpts=PTS-STARTPTS,format=yuv420p10le'
    $refFilterParts = [System.Collections.Generic.List[string]]::new()
    [void]$refFilterParts.Add('setpts=PTS-STARTPTS')
    if (-not [string]::IsNullOrWhiteSpace($SourceFilterGraph)) {
        [void]$refFilterParts.Add($SourceFilterGraph)
    }
    [void]$refFilterParts.Add('format=yuv420p10le')

    $refFilters = $refFilterParts.ToArray() -join ','
    $vmafLogPath = if ([System.IO.Path]::IsPathRooted($LogPath)) {
        ConvertTo-FFmpegFilterEscapedPath -Path $LogPath
    } else {
        $LogPath.Replace('\','/')
    }
    # Repartir le pool de calcul VMAF entre les jobs configures (y compris enfants).
    $vmafThreads = [Math]::Max(1, [int][Math]::Floor([Environment]::ProcessorCount / [Math]::Max(1, [int]$script:Jobs)))
    $vmafSyncOption = if ($script:IsLibSvtAv1 -or $script:IsAv1Nvenc) { ':ts_sync_mode=nearest' } else { '' }
    if ($script:IsAv1Nvenc) { $vmafSyncOption += ':model=version=vmaf_v0.6.1:n_subsample=1' }
    $filterGraph = "[0:v:0]$distFilters[dist];[1:v:0]$refFilters[ref];[dist][ref]libvmaf=n_threads=${vmafThreads}:shortest=1${vmafSyncOption}:eof_action=endall:repeatlast=0:log_fmt=json:log_path=$vmafLogPath[vmafout]"
    $nullSink = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) { 'NUL' } else { '/dev/null' }

    return [string[]]@(
        '-hide_banner',
        '-y',
        '-i', $DistortedPath,
        '-i', $SourcePath,
        '-lavfi', $filterGraph,
        '-map', '[vmafout]',
        '-an',
        '-f', 'null',
        $nullSink
    )
}

function Get-FinalVmafSummaryFromJson {
    param(
        [Parameter(Mandatory)][string]$LogPath,
        [AllowNull()][object]$Threshold = $null
    )

    if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        throw "Validation VMAF finale echouee : log VMAF absent : $LogPath"
    }

    # JsonDocument evite la creation de millions de proprietes PowerShell.
    # Le FileStream evite aussi une copie UTF-16 integrale du journal.
    $inputStream = [IO.File]::OpenRead($LogPath)
    $document = $null
    try {
        $options = [System.Text.Json.JsonDocumentOptions]::new()
        $options.MaxDepth = 1024
        $document = [System.Text.Json.JsonDocument]::Parse($inputStream, $options)
        $root = $document.RootElement
        $pooled = [System.Text.Json.JsonElement]::new()
        $metric = [System.Text.Json.JsonElement]::new()
        $values = @{ mean = $null; min = $null; harmonic_mean = $null }
        if ($root.ValueKind -eq [System.Text.Json.JsonValueKind]::Object -and
            $root.TryGetProperty('pooled_metrics', [ref]$pooled) -and
            $pooled.ValueKind -eq [System.Text.Json.JsonValueKind]::Object -and
            $pooled.TryGetProperty('vmaf', [ref]$metric) -and
            $metric.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
            foreach ($name in @('mean','min','harmonic_mean')) {
                $value = [System.Text.Json.JsonElement]::new()
                if ($metric.TryGetProperty($name, [ref]$value)) {
                    $values[$name] = ConvertTo-NullableDoubleInvariant ($value.ToString())
                }
            }
        }
        $mean = $values.mean
        if ($null -eq $mean -or -not [double]::IsFinite($mean)) {
            throw "Validation VMAF finale echouee : moyenne VMAF introuvable dans $LogPath"
        }

        $frames = [System.Text.Json.JsonElement]::new()
        if (-not $root.TryGetProperty('frames', [ref]$frames) -or
            $frames.ValueKind -ne [System.Text.Json.JsonValueKind]::Array -or $frames.GetArrayLength() -eq 0) {
            throw "Validation VMAF finale echouee : aucune image mesuree dans $LogPath"
        }
        $frameCount = $frames.GetArrayLength()
        $sum = 0.0
        $i = 0
        $numberElement = [System.Text.Json.JsonElement]::new()
        $metricsElement = [System.Text.Json.JsonElement]::new()
        $scoreElement = [System.Text.Json.JsonElement]::new()
        foreach ($frame in $frames.EnumerateArray()) {
            if ($frame.ValueKind -ne [System.Text.Json.JsonValueKind]::Object -or
                -not $frame.TryGetProperty('frameNum', [ref]$numberElement) -or
                -not $frame.TryGetProperty('metrics', [ref]$metricsElement) -or
                $metricsElement.ValueKind -ne [System.Text.Json.JsonValueKind]::Object -or
                -not $metricsElement.TryGetProperty('vmaf', [ref]$scoreElement)) {
                throw "Validation VMAF finale echouee : mesure absente/invalide a l'image $i dans $LogPath"
            }
            $frameNumber = if ($numberElement.ValueKind -eq [System.Text.Json.JsonValueKind]::Number) {
                $numberElement.GetDouble()
            } else { ConvertTo-NullableDoubleInvariant ($numberElement.ToString()) }
            $score = if ($scoreElement.ValueKind -eq [System.Text.Json.JsonValueKind]::Number) {
                $scoreElement.GetDouble()
            } else { ConvertTo-NullableDoubleInvariant ($scoreElement.ToString()) }
            if ($null -eq $frameNumber -or $frameNumber -ne $i -or $null -eq $score -or -not [double]::IsFinite($score)) {
                throw "Validation VMAF finale echouee : mesure absente/invalide a l'image $i dans $LogPath"
            }
            $sum += $score
            $i++
        }
        if ([Math]::Abs(($sum / $frameCount) - $mean) -gt 0.00001) {
            throw "Validation VMAF finale echouee : moyenne incoherente avec les images mesurees dans $LogPath"
        }

        $thresholdValue = ConvertTo-NullableDoubleInvariant $Threshold
        $passed = if ($null -eq $thresholdValue) { $null } else { [bool]([double]$mean -ge [double]$thresholdValue) }
        return [pscustomobject]@{
            Enabled = $true
            LogPath = $LogPath
            VmafMean = [double]$mean
            FrameCount = $frameCount
            VmafMin = $values.min
            VmafHarmonicMean = $values.harmonic_mean
            Threshold = $thresholdValue
            Passed = $passed
        }
    } finally {
        if ($null -ne $document) { $document.Dispose() }
        $inputStream.Dispose()
    }
}

function Invoke-FinalVmafValidation {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$DistortedPath,
        [AllowEmptyString()][string]$SourceFilterGraph = '',
        [AllowEmptyString()][string]$LogDir = '',
        [AllowNull()][object]$Threshold = $null
    )

    if (-not (Test-FFmpegFilterAvailable -FilterName 'libvmaf')) {
        throw "Validation VMAF finale impossible : le filtre FFmpeg libvmaf est indisponible dans cette build."
    }

    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    $vmafLogPath = Join-Path $LogDir 'vmaf-final.json'
    if (Test-Path -LiteralPath $vmafLogPath -PathType Leaf) {
        Remove-Item -LiteralPath $vmafLogPath -Force
    }

    $ffArgs = Get-FinalVmafArguments -SourcePath $SourcePath -DistortedPath $DistortedPath -SourceFilterGraph $SourceFilterGraph -LogPath 'vmaf-final.json'
    Write-Host '  VMAF final : mesure complete du fichier produit...' -ForegroundColor Yellow
    $vmafCommandLog = "WorkingDirectory: $LogDir$([Environment]::NewLine)$(Format-CommandLineForDisplay 'ffmpeg' $ffArgs)"
    Write-JobTextLog -LogDir $LogDir -FileName 'command-ffmpeg-vmaf-final.txt' -Content $vmafCommandLog

    $result = Invoke-NativeCommandCaptured -FilePath 'ffmpeg' -ArgumentList $ffArgs -LogDir $LogDir -StdOutFileName 'ffmpeg-vmaf-final-stdout.txt' -StdErrFileName 'ffmpeg-vmaf-final-stderr.txt' -WorkingDirectory $LogDir
    if ($result.ExitCode -ne 0) {
        $tail = Get-NativeFailureTail -StdErr ([string]$result.StdErr) -StdOut ([string]$result.StdOut) -LineCount 12 -Label 'ffmpeg/libvmaf'
        throw "Validation VMAF finale echouee : ffmpeg/libvmaf a retourne le code $($result.ExitCode).$tail"
    }

    $summary = Get-FinalVmafSummaryFromJson -LogPath $vmafLogPath -Threshold $Threshold
    # Meme decodeur et comptage integral ; borner le budget CPU entre les jobs.
    $logicalCores = [Environment]::ProcessorCount
    $countThreads = [int][Math]::Max(1, [Math]::Min(8, [Math]::Floor($logicalCores / [Math]::Max(1, [int]$script:Jobs))))
    $countArgs = @('-v','error','-threads',([string]$countThreads),'-select_streams','v:0','-count_frames','-show_entries','stream=nb_read_frames','-of','json',$DistortedPath)
    Write-CommandLog -LogDir $LogDir -FileName 'command-vmaf-frame-count.txt' -Command ffprobe -ArgumentList $countArgs
    # -count_frames decode tout le film : le delai des probes de metadonnees est insuffisant.
    $countProbe = Invoke-JsonCommand -FilePath ffprobe -ArgumentList $countArgs -TimeoutSeconds 3600
    $countStreams = @(Get-ObjectPropertyValue $countProbe 'streams' @())
    if ($countStreams.Count -ne 1) { throw 'Validation VMAF finale : comptage video impossible.' }
    $decodedCount = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $countStreams[0] 'nb_read_frames' $null)
    if ($null -eq $decodedCount -or $decodedCount -le 0 -or $summary.FrameCount -ne $decodedCount) {
        throw "Validation VMAF finale incomplete : $($summary.FrameCount) images mesurees pour $decodedCount images produites. Reference tronquee ou chronologies incompatibles."
    }
    Write-JobJsonLog -LogDir $LogDir -FileName 'vmaf-final-summary.json' -Object $summary

    $meanText = ([double]$summary.VmafMean).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
    if ($null -ne $summary.Threshold) {
        $thresholdText = ([double]$summary.Threshold).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
        if (-not [bool]$summary.Passed) {
            throw "Validation VMAF finale echouee : VMAF moyen $meanText < seuil $thresholdText. Logs : $vmafLogPath"
        }
        Write-Host ("  VMAF final : {0} >= {1} OK" -f $meanText,$thresholdText) -ForegroundColor Green
    } else {
        Write-Host ("  VMAF final : {0} (mesure informative, sans seuil)" -f $meanText) -ForegroundColor Green
    }

    return $summary
}

# ── ENCODAGE D'UN FICHIER ────────────────────────────────────
function Invoke-OneAbAv1Encode { param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$TargetPath,
    [int]$Index=1,
    [int]$Total=1,
    [AllowEmptyString()][string]$LogDir = '')

    Assert-OutputContainerMkv -Path $TargetPath
    if (Test-SamePath $SourcePath $TargetPath) { throw "Sortie identique a la source interdite : $TargetPath" }

    $targetDir = Get-ParentDirectorySafe $TargetPath
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    Remove-OrphanedPublishArtifacts -Directory $targetDir

    if ([string]::IsNullOrWhiteSpace($LogDir)) {
        $LogDir = Get-DefaultLogDirectory -TargetPath $TargetPath
    }
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

    $replaceExistingInvalid = $false
    if (Test-Path -LiteralPath $TargetPath -PathType Leaf) {
        if (-not $Overwrite) {
            try {
                [void](Assert-EncodedOutputValid -Path $TargetPath -AudioExpected $true -ExpectedMaxWidth $script:MaxOutputWidth -ExpectedMaxHeight $script:MaxOutputHeight -LogDir $LogDir -AudioSyncPlan $null)
                Write-Host "[$Index/$Total] SKIP valide : $TargetPath" -ForegroundColor DarkGreen
                return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedValidated' -SizeDst (Get-Item -LiteralPath $TargetPath).Length -LogDir $LogDir
            } catch {
                $replaceExistingInvalid = $true
                Write-Warning "Fichier existant invalide, re-encodage autorise sans -Overwrite : $TargetPath"
                Write-Warning $_.Exception.Message
            }
        } else {
            Write-Warning "Sortie existante detectee. Elle sera remplacee uniquement apres validation complete de la nouvelle sortie : $TargetPath"
        }
    }

    Write-Host "[$Index/$Total] Source : $SourcePath" -ForegroundColor Cyan
    Write-Host "[$Index/$Total] Sortie finale locale : $TargetPath" -ForegroundColor Cyan
    Write-Host "[$Index/$Total] Logs : $LogDir" -ForegroundColor DarkGray
    Set-ProgressSourceName -SourcePath $SourcePath
    Update-ProgressState -Phase 'probe source' -Status 'Running' -Message ("{0}/{1}" -f $Index,$Total)

    Write-JobTextLog -LogDir $LogDir -FileName 'versions.txt' -Content (Get-ToolVersionSnapshotText)

    Assert-DiskSpaceAvailable -Path $targetDir
    $sizeSrc = (Get-Item -LiteralPath $SourcePath -ErrorAction Stop).Length
    $probe = Get-FFprobeJsonCached -Path $SourcePath
    Write-JobJsonLog -LogDir $LogDir -FileName 'probe-source.json' -Object $probe

    $streams    = @(Get-ObjectPropertyValue $probe 'streams' @())
    $vidStreams = @($streams | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' })
    $audStreams = @($streams | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'audio' })
    $subStreams = @($streams | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'subtitle' })
    # Les attachments MKV (polices ASS/SSA) sont orthogonaux a la selection des sous-titres.
    $attachmentStreams = @($streams | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'attachment' })

    if ($vidStreams.Count -eq 0) { throw "Aucun stream video detecte dans : $SourcePath" }

    $mainVid = $vidStreams | Where-Object {
        [int](Get-ObjectPropertyValue (Get-ObjectPropertyValue $_ 'disposition' $null) 'attached_pic' 0) -eq 0
    } | Select-Object -First 1
    if ($null -eq $mainVid) { throw "Aucune piste video principale exploitable (hors attached_pic) : $SourcePath" }

    $mainVidIndex = [int](Get-ObjectPropertyValue $mainVid 'index' -1)
    $vidWidth     = [int](Get-ObjectPropertyValue $mainVid 'width'  0)
    $vidHeight    = [int](Get-ObjectPropertyValue $mainVid 'height' 0)
    $vidSar       = [string](Get-ObjectPropertyValue $mainVid 'sample_aspect_ratio' '1:1')
    if ($vidSar -ne '1:1' -and -not [string]::IsNullOrWhiteSpace($vidSar)) {
        Write-Warning "SAR source non carre detecte : $vidSar. Le downscale normalisera en pixels carres (SAR 1:1)."
    }
    $hdrInfo      = Get-VideoDynamicRangeInfo -VideoStream $mainVid
    Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-source.json' -Object $hdrInfo
    $inputMatrixFilter = ''
    $sourcePixelFormat = [string](Get-ObjectPropertyValue $mainVid 'pix_fmt' '')
    if ($hdrInfo.ColorSpace -eq 'gbr' -and $sourcePixelFormat -match '^yuv[aj]?(?:410|411|420|422|440)p') {
        if (-not (Test-FFmpegFilterAvailable -FilterName 'setparams')) {
            throw 'Matrice RGB invalide sur une source YUV sous-echantillonnee. Le filtre FFmpeg setparams est requis.'
        }
        # La matrice YUV d'origine est inconnue : corriger le tag sans convertir les pixels.
        $inputMatrixFilter = 'setparams=colorspace=unknown'
        $hdrInfo.ColorSpace = ''
        Write-Warning "Matrice RGB (gbr) incompatible avec $sourcePixelFormat : matrice non specifiee pour le traitement."
    }
    Write-JobJsonLog -LogDir $LogDir -FileName 'source-attachments.json' -Object $attachmentStreams
    $expectedHdr = $null
    if ([bool]$hdrInfo.IsHdr -and $script:HdrPolicy -eq 'Preserve') {
        $expectedHdr = New-ExpectedHdrValidation -HdrInfo $hdrInfo
        Write-JobJsonLog -LogDir $LogDir -FileName 'hdr-expected.json' -Object $expectedHdr
    }

    $frameRatePlan = Get-OutputFrameRatePlan -VideoStream $mainVid -Policy $FrameRatePolicy
    Write-JobJsonLog -LogDir $LogDir -FileName 'frame-rate-plan.json' -Object $frameRatePlan
    if ($FrameRatePolicy -eq 'Limit30' -and -not $frameRatePlan.Enabled -and $frameRatePlan.SourceFps -gt 30.0) {
        Write-Warning $frameRatePlan.Reason
    }
    if ($frameRatePlan.Enabled) {
        Write-Host ("  cadence video : {0:0.###} -> {1} i/s [{2}]" -f $frameRatePlan.SourceFps,$frameRatePlan.TargetRateText,$frameRatePlan.Reason) -ForegroundColor Cyan
        if ($frameRatePlan.Reason -like 'Plafond 30 i/s*') {
            Write-Warning 'Cadence source atypique : plafonnement a 30 i/s avec suppression potentiellement irreguliere des images.'
        }
    }

    $measureCustomGeometry = $script:IsLibSvtAv1 -and -not [string]::IsNullOrWhiteSpace($script:VideoFilter) -and
        -not (Get-MenuVideoFilterLayout $script:VideoFilter $script:InteractiveSelectedFilters) -and
        -not ($hdrInfo.IsHdr -and $script:HdrPolicy -eq 'Reject')
    $videoPlanArgs = @{ VideoStream=$mainVid; HdrInfo=$hdrInfo; InputMatrixFilter=$inputMatrixFilter; LogDir=$LogDir }
    if ($DryRun -or -not $measureCustomGeometry) {
        if ($measureCustomGeometry) {
            $videoPlanArgs.CustomFilterInputPath = $SourcePath
            $videoPlanArgs.StreamMap = "0:$mainVidIndex"
        }
        $filterPlan = Get-JobVideoFilterPlan @videoPlanArgs -FrameRatePlan $frameRatePlan
        $vfScale = $filterPlan.EffectiveFilterGraph
    }

    $sourceFormat = Get-ObjectPropertyValue $probe 'format' $null
    $gopPlan = Get-AutoGopPlan -VideoStream $mainVid -Format $sourceFormat -EffectiveFps $(if ($frameRatePlan.Enabled) { [double]$frameRatePlan.TargetFps } else { 0.0 })
    Write-JobJsonLog -LogDir $LogDir -FileName 'gop-plan.json' -Object $gopPlan
    if ([bool]$gopPlan.Enabled) {
        Write-Host ("  GOP : {0} frames (~{1}s cible, fps={2}, {3}) [{4}]" -f $gopPlan.Frames,$gopPlan.TargetSeconds,$gopPlan.Fps,$gopPlan.FpsSource,$gopPlan.Reason) -ForegroundColor Cyan
    } else {
        Write-Host "  GOP : automatique desactive" -ForegroundColor DarkGray
    }

    $vmafSamplingPlan = $null
    if (-not $script:UseFixedCrf) {
        $vmafSamplingPlan = New-VmafSamplingPlan -VideoStream $mainVid -Format $sourceFormat
        Write-JobJsonLog -LogDir $LogDir -FileName 'vmaf-sampling-plan.json' -Object $vmafSamplingPlan
    }

    $qualityPlan = if ($script:UseFixedCrf) {
        [pscustomobject]@{
            Mode = if ($script:UseNvencCq) { 'NvencCq' } else { 'FixedCrf' }
            FixedCrf = if ($script:UseNvencCq) { $null } else { [double]$script:FixedCrf }
            NvencCq = if ($script:UseNvencCq) { [int]$NvencCq } else { $null }
            SelectedNvencCq = if ($script:UseNvencCq) { [int]$NvencCq } else { $null }
            NvencQualityMode = if ($script:IsAv1Nvenc) { $NvencQualityMode } else { $null }
            NvencMinCq = $null
            NvencMaxCq = $null
            NvencCqIncrement = $null
            MinVmaf = $script:_SeriesValidationMinVmaf
            MinCrf = $null
            MaxCrf = $null
            SelectedCrf = $null
            SelectedCrfSource = ''
            VmafSearchEnabled = $false
            Command = 'ab-av1 encode'
            VmafSamplingMode = ''
            VmafSamples = $null
            VmafSampleEvery = ''
            VmafMinSamples = $null
            VmafSampleDuration = ''
        }
    } else {
        [pscustomobject]@{
            Mode = if ($script:UseNvencVmafSearch) { 'NvencVmafSearch' } else { 'AutoVmaf' }
            FixedCrf = $null
            NvencCq = $null
            SelectedNvencCq = $null
            NvencQualityMode = if ($script:IsAv1Nvenc) { $NvencQualityMode } else { $null }
            NvencMinCq = if ($script:UseNvencVmafSearch) { [int]$NvencMinCq } else { $null }
            NvencMaxCq = if ($script:UseNvencVmafSearch) { [int]$NvencMaxCq } else { $null }
            NvencCqIncrement = if ($script:UseNvencVmafSearch) { [int]$NvencCqIncrement } else { $null }
            NominalMinVmaf = $MinVmaf
            MinVmaf = $MinVmaf
            MinCrf = if ($script:UseNvencVmafSearch) { $null } else { $MinCrf }
            MaxCrf = if ($script:UseNvencVmafSearch) { $null } else { $MaxCrf }
            MaxEncodedPercent = 99
            SelectedCrf = $null
            SelectedCrfSource = ''
            VmafSearchEnabled = $true
            Command = if ($script:IsLibSvtAv1 -or $script:UseNvencVmafSearch) { 'ab-av1 crf-search puis encode' } else { 'ab-av1 auto-encode' }
            VmafSamplingMode = [string](Get-ObjectPropertyValue $vmafSamplingPlan 'Mode' '')
            VmafSamples = Get-ObjectPropertyValue $vmafSamplingPlan 'Samples' $null
            VmafSampleEvery = [string](Get-ObjectPropertyValue $vmafSamplingPlan 'SampleEvery' '')
            VmafMinSamples = Get-ObjectPropertyValue $vmafSamplingPlan 'MinSamples' $null
            VmafSampleDuration = [string](Get-ObjectPropertyValue $vmafSamplingPlan 'SampleDuration' '')
        }
    }
    Write-JobJsonLog -LogDir $LogDir -FileName 'quality-plan.json' -Object $qualityPlan
    if ($script:UseFixedCrf) {
        if ($script:UseNvencCq) {
            Write-Host ("  qualite video : CQ NVENC {0} (recherche VMAF desactivee)" -f $NvencCq) -ForegroundColor Cyan
        } else {
            Write-Host ("  qualite video : CRF fixe {0} (recherche VMAF desactivee)" -f $script:FixedCrf) -ForegroundColor Cyan
        }
    } else {
        if ($script:UseNvencVmafSearch) {
            Write-Host ("  qualite video : VMAF cible {0} (CQ NVENC recherche entre {1} et {2}, pas={3})" -f $MinVmaf,$NvencMinCq,$NvencMaxCq,$NvencCqIncrement) -ForegroundColor Cyan
        } else {
            Write-Host ("  qualite video : VMAF cible {0} (CRF recherche entre {1} et {2})" -f $MinVmaf,$MinCrf,$MaxCrf) -ForegroundColor Cyan
        }
        $vmafDurationMinutes = Get-ObjectPropertyValue $vmafSamplingPlan 'DurationMinutes' $null
        $vmafDurationText = if ($null -ne $vmafDurationMinutes) { ([double]$vmafDurationMinutes).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture) } else { 'N/A' }
        $vmafSamples = Get-ObjectPropertyValue $vmafSamplingPlan 'Samples' $null
        $vmafSampleText = if ($null -ne $vmafSamples) { 'samples={0}' -f [int]$vmafSamples } else { 'sample-every={0}' -f [string](Get-ObjectPropertyValue $vmafSamplingPlan 'SampleEvery' '') }
        $vmafSamplingMode = [string](Get-ObjectPropertyValue $vmafSamplingPlan 'Mode' '')
        $vmafSamplingLabel = if ($vmafSamplingMode -eq 'AutoDurationSamples') { 'auto' } else { 'manuel' }
        Write-Host ("  echantillonnage VMAF {0} : duree={1} min, {2}, min-samples={3}, sample-duration={4} [{5}]" -f `
            $vmafSamplingLabel,$vmafDurationText,$vmafSampleText,(Get-ObjectPropertyValue $vmafSamplingPlan 'MinSamples' $null),(Get-ObjectPropertyValue $vmafSamplingPlan 'SampleDuration' ''),(Get-ObjectPropertyValue $vmafSamplingPlan 'Reason' '')) -ForegroundColor Cyan
    }

    $selAudio = Select-AudioStream -AudioStreams $audStreams -ForcedLang $AudioLang
    $selSubs  = @(Select-SubtitleStreams -SubtitleStreams $subStreams)
    Write-JobJsonLog -LogDir $LogDir -FileName 'selected-audio.json' -Object $selAudio
    Write-JobJsonLog -LogDir $LogDir -FileName 'selected-subtitles.json' -Object $selSubs

    $panFilt  = Get-DownmixPanFilter -Layout $selAudio.Layout -Channels $selAudio.Channels
    $selectedAudioStreamForSync = $streams | Where-Object { [int](Get-ObjectPropertyValue $_ 'index' -1) -eq [int]$selAudio.Index } | Select-Object -First 1
    if ($null -eq $selectedAudioStreamForSync) {
        throw "Stream audio selectionne introuvable dans le probe source : index $($selAudio.Index)"
    }
    $syncPlan = Get-AudioSyncPlan -VideoStream $mainVid -AudioStream $selectedAudioStreamForSync -Format (Get-ObjectPropertyValue $probe 'format' $null) -SourcePath $SourcePath -LogDir $LogDir
    $syncFilters = Get-AudioSyncFilterParts -SyncPlan $syncPlan
    $preLoudnormFilter = ('{0}{1}' -f $panFilt, ([string]$syncFilters.PreLoudnormFilter))
    $postLoudnormFilter = [string]$syncFilters.PostLoudnormFilter
    Write-JobJsonLog -LogDir $LogDir -FileName 'audio-sync-plan.json' -Object $syncPlan

    $effectiveJobs = [int]$script:Jobs
    $svtAutoMaxParallel = if ($script:_IsParallelChild) {
        $effectiveJobs
    } elseif ($Total -le 1 -or $effectiveJobs -eq 1) {
        1
    } else {
        $effectiveJobs
    }

    Write-Host ("  video : stream #{0} | {1}x{2}" -f $mainVidIndex,$vidWidth,$vidHeight) -ForegroundColor Cyan
    Write-Host ("  audio : stream #{0} | lang={1} | variante={2} | codec={3} | ch={4} | layout={5} | commentary={6} | descriptive={7}" -f $selAudio.Index,$selAudio.Language,$selAudio.FrenchVariant,$selAudio.Codec,$selAudio.Channels,$selAudio.Layout,$selAudio.IsCommentary,$selAudio.IsDescriptive) -ForegroundColor Cyan
    Write-Host ("  sync audio : policy={0} sourceOffset={1}s manualDelay={2}ms action={3}" -f $script:AudioSyncPolicy,(Format-SecondsInvariant ([double]$syncPlan.SourceOffsetSeconds)),$AudioDelayMs,$syncPlan.Action) -ForegroundColor Cyan
    if (-not $script:_IsParallelChild) {
        Write-SvtLevelOfParallelismPlan -Plan (Get-SvtLevelOfParallelismPlan -MaxParallel $svtAutoMaxParallel)
    }
    if ($selSubs.Count -gt 0) {
        Write-Host "  sous-titres [$($script:SubtitlePolicy)] : $((@($selSubs | ForEach-Object { '#{0}:{1}:{2}' -f $_.Index,$_.Language,$_.Title }) -join ', '))" -ForegroundColor Cyan
    } else { Write-Host "  sous-titres [$($script:SubtitlePolicy)] : aucun" -ForegroundColor Cyan }
    Write-Host ("  attachements MKV source : {0}" -f $attachmentStreams.Count) -ForegroundColor Cyan

    # Compensation VMAF du grain : calculee une seule fois par film, a partir du
    # chemin source d'origine (les settings de grain sont indexes dessus, pas sur
    # le video-only temporaire transmis a ab-av1). Calculee avant le DRY-RUN pour
    # que la commande affichee soit celle reellement executee.
    $grainVmafPlan = Get-EffectiveMinVmafForSource -SourcePath $SourcePath
    $effectiveMinVmaf = [double]$grainVmafPlan.EffectiveTargetVmaf
    if (-not $script:UseFixedCrf) {
        # Recherche, validation finale et rapport doivent utiliser la meme cible.
        $qualityPlan.MinVmaf = $effectiveMinVmaf
        Write-JobJsonLog -LogDir $LogDir -FileName 'quality-plan.json' -Object $qualityPlan
    }
    if ([bool]$grainVmafPlan.Applied) {
        Write-Host ("  Compensation grain : {0}" -f [string]$grainVmafPlan.Reason) -ForegroundColor Green
        Write-JobJsonLog -LogDir $LogDir -FileName 'grain-vmaf-compensation.json' -Object $grainVmafPlan
    }

    if ($DryRun) {
        # Plan VapourSynth DryRun
        if ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
            Write-Host '  DRY-RUN VapourSynth plan :' -ForegroundColor Magenta
            if ($script:VapourSynthFilter -eq 'KNLMeansCL') {
                $hInvDry = $KnlMeansH.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
                Write-Host ("  VapourSynthFilter={0} source={1} d={2} a={3} h={4} device_type={5} device_id={6}" -f `
                    $script:VapourSynthFilter,$VapourSynthSource,$KnlMeansD,$KnlMeansA,$hInvDry,$KnlMeansDeviceType,$KnlMeansDeviceId) -ForegroundColor Magenta
            } else {
                Write-Host ("  VapourSynthFilter={0} source={1} tr={2} thSAD={3} RefineMotion={4} AutoTune={5}" -f `
                    $script:VapourSynthFilter,$VapourSynthSource,$script:SmDegrainTr,$script:SmDegrainThSAD,$script:SmDegrainRefineMotion,$script:SmDegrainAutoTune) -ForegroundColor Magenta
            }
            Write-Host '  DRY-RUN vspipe commande :' -ForegroundColor Magenta
            Write-Host ("  vspipe --container y4m --progress <job-temp>\vapoursynth-script.vpy -") -ForegroundColor Magenta
            Write-Host '  DRY-RUN ffmpeg ingestion FFV1 :' -ForegroundColor Magenta
            Write-Host ("  ffmpeg -y -f yuv4mpegpipe -i pipe:0 -c:v ffv1 -level 3 -threads 0 <job-temp>\prefiltered-video-only.mkv") -ForegroundColor Magenta
            Write-Host '  DRY-RUN ab-av1 utilisera : <job-temp>\prefiltered-video-only.mkv' -ForegroundColor Magenta
        }
        $abDrySourcePath = if ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) { '<job-temp>\prefiltered-video-only.mkv' } else { $SourcePath }
        $abArgsDry = Get-AbAv1Arguments -SourcePath $abDrySourcePath -TargetPath '<job-temp>\encoded-video.mkv' -VideoFilter $vfScale -AbAv1TempDir '<job-temp>' -GopPlan $gopPlan -VmafSamplingPlan $vmafSamplingPlan -SvtAutoMaxParallel $svtAutoMaxParallel -EffectiveMinVmaf $effectiveMinVmaf
        Write-Host '  DRY-RUN ab-av1 :' -ForegroundColor Magenta
        Write-Host "  $(Format-CommandLineForDisplay 'ab-av1' $abArgsDry)" -ForegroundColor Magenta
        if ($script:IsLibSvtAv1 -and -not $script:UseFixedCrf) {
            Write-Host "  DRY-RUN SVT-AV1 : encodage final avec le CRF trouve, releve a $script:SvtMinEncodeCrf si necessaire." -ForegroundColor Magenta
        } elseif ($script:UseNvencVmafSearch -and -not $script:UseFixedCrf) {
            Write-Host '  DRY-RUN NVENC : verification du CQ avant ab-av1 encode.' -ForegroundColor Magenta
        }
        Write-Host ("  DRY-RUN audio filter pre-loudnorm : {0}" -f $preLoudnormFilter) -ForegroundColor Magenta
        Write-Host ("  DRY-RUN audio filter post-loudnorm : {0}" -f $postLoudnormFilter) -ForegroundColor Magenta
        if ($ValidateFinalVmaf) {
            $vmafArgsDry = Get-FinalVmafArguments -SourcePath $SourcePath -DistortedPath $TargetPath -SourceFilterGraph $vfScale -LogPath 'vmaf-final.json'
            Write-Host '  DRY-RUN VMAF final :' -ForegroundColor Magenta
            Write-Host "  Repertoire de travail : $LogDir" -ForegroundColor Magenta
            Write-Host "  $(Format-CommandLineForDisplay 'ffmpeg' $vmafArgsDry)" -ForegroundColor Magenta
        }
        return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'DryRun' -QualityMode $qualityPlan.Mode -FixedCrf $qualityPlan.FixedCrf -NvencCq $qualityPlan.NvencCq -SelectedNvencCq $qualityPlan.SelectedNvencCq -SelectedCrf $qualityPlan.SelectedCrf -MinVmaf $qualityPlan.MinVmaf -FinalVmafEnabled ([bool]$ValidateFinalVmaf) -AudioSyncPlan $syncPlan -ExpectedHdr $expectedHdr -LogDir $LogDir
    }

    if ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
        Update-ProgressState -Phase 'precheck disque' -Status 'Running' -Message "$($script:VapourSynthFilter) FFV1"
        Assert-VapourSynthPrefilterDiskSpace -Path $targetDir -SourceSizeBytes $sizeSrc -VapourSynthFilter $script:VapourSynthFilter -Context "Precheck $($script:VapourSynthFilter)"
    }

    $loudnormProgressDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $syncPlan 'SourceAudioDurationSeconds' $null)
    # loudnorm linear=true peut allonger l'audio de quelques secondes (queue FIR).
    # On tronque a la plus grande duree stream source connue pour preserver les queues audio legitimes.
    $sourceVideoDur = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $syncPlan 'SourceVideoDurationSeconds' $null)
    if ($null -eq $sourceVideoDur) {
        $sourceVideoDur = Get-StreamDurationSeconds -Stream $mainVid -Format (Get-ObjectPropertyValue $probe 'format' $null)
    }
    $sourceAudioDur = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $syncPlan 'SourceAudioDurationSeconds' $null)
    $audioTrimReferenceDur = $sourceVideoDur
    if ($null -ne $sourceAudioDur -and [double]$sourceAudioDur -gt 0) {
        if ($null -eq $audioTrimReferenceDur -or [double]$sourceAudioDur -gt [double]$audioTrimReferenceDur) {
            $audioTrimReferenceDur = [double]$sourceAudioDur
        }
    }
    $atrimSuffix = ''
    if ($null -ne $audioTrimReferenceDur -and [double]$audioTrimReferenceDur -gt 0) {
        $effectiveDelay = [Math]::Max(0, [double]$syncPlan.EffectiveOffsetSeconds)
        $trimEnd = [Math]::Round([double]$audioTrimReferenceDur + 0.5 + $effectiveDelay, 3)
        $atrimSuffix = (',atrim=end={0},asetpts=PTS-STARTPTS' -f (Format-SecondsInvariant $trimEnd))
        Write-Verbose "  audio : atrim=end=$trimEnd applique pour compenser la queue loudnorm"
    }
    $sw             = [Diagnostics.Stopwatch]::StartNew()
    $jobTempDir     = Join-Path $targetDir ('__abav1_job_' + [guid]::NewGuid().ToString('N'))
    $videoOnlyPath  = $null
    $audioTempPath  = $null
    $tempEncodedVideo = $null
    $encodeOk       = $false
    $jobFailureText = ''
    $validatedProbe = $null
    $finalVmafSummary = $null

    try {
        New-Item -ItemType Directory -Path $jobTempDir -Force | Out-Null
        Write-Host "  dossier temporaire job : $jobTempDir" -ForegroundColor DarkGray

        Update-ProgressState -Phase 'loudnorm mesure' -Status 'Running' -Message 'audio pass 1/2'
        $audioInputPath = $SourcePath
        $audioInputIndex = [int]$selAudio.Index
        $measureArgs = @{
            BaseFilter = $preLoudnormFilter
            LogDir = $LogDir
            ProgressDurationSeconds = $loudnormProgressDuration
        }
        $measure = Invoke-LoudnormMeasure -Path $audioInputPath -AudioStreamIndex $audioInputIndex @measureArgs -AllowFormatRecovery
        if ($null -eq $measure) {
            $audioInputPath = New-StableAudioTemp -SourcePath $SourcePath -AudioStreamIndex $audioInputIndex -TempDir $jobTempDir -LogDir $LogDir -ProgressDurationSeconds $loudnormProgressDuration
            $audioInputIndex = 0
            $measureArgs.BaseFilter = [string]$syncFilters.PreLoudnormFilter
            $preLoudnormFilter = $measureArgs.BaseFilter
            $measure = Invoke-LoudnormMeasure -Path $audioInputPath -AudioStreamIndex $audioInputIndex @measureArgs
        }

        $lnSpec = "I=${LoudnormI}:LRA=${LoudnormLRA}:TP=${LoudnormTP}"
        $audioFilter = ('{0}aresample=48000,loudnorm={1}:measured_I={2}:measured_TP={3}:measured_LRA={4}:measured_thresh={5}:offset={6}:linear=true:print_format=summary,{7}aresample=48000{8}' -f
            $preLoudnormFilter, $lnSpec,
            (Get-ObjectPropertyValue $measure 'input_i'),
            (Get-ObjectPropertyValue $measure 'input_tp'),
            (Get-ObjectPropertyValue $measure 'input_lra'),
            (Get-ObjectPropertyValue $measure 'input_thresh'),
            (Get-ObjectPropertyValue $measure 'target_offset'),
            $postLoudnormFilter,
            $atrimSuffix)

        Update-ProgressState -Phase 'remux video' -Status 'Running' -Message 'source video-only'
        # ab-av1 compare parfois au poids du fichier entier : conserver le remux
        # en recherche VMAF pour ne pas changer le critere max-encoded-percent.
        $videoOnlyPath = New-VideoOnlySource -SourcePath $SourcePath -MainVideoStreamIndex $mainVidIndex -TempDir $jobTempDir -LogDir $LogDir `
            -ExpectedFps ([double](Get-ObjectPropertyValue $gopPlan 'Fps' 0.0)) `
            -RequireTemporaryCopy:(-not $script:UseFixedCrf -or $script:DeinterlaceFilter -ne 'off' -or $script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain'))

        # ── Pre-filtrage / Desentrelacement / Debruitage ───────────────────
        $deintInfo = [pscustomobject]@{
            IsInterlaced = $false
            Tff          = $true
            FieldOrder   = 'unknown'
        }
        if ($script:DeinterlaceFilter -ne 'off') {
            Update-ProgressState -Phase 'scan entrelacement' -Status 'Running' -Message 'ffprobe field_order'
            $deintInfo = Test-Interlaced -FilePath $videoOnlyPath
            if ($script:ForceDeinterlace) {
                $deintInfo.IsInterlaced = $true
                Write-Host "  Desentrelacement : force active." -ForegroundColor Yellow
            } else {
                if ($deintInfo.IsInterlaced) {
                    Write-Host "  Desentrelacement : source detectee comme entrelacee ($($deintInfo.FieldOrder))." -ForegroundColor Yellow
                } else {
                    Write-Host "  Desentrelacement : source detectee comme progressive." -ForegroundColor DarkGray
                }
            }
        }

        $needsDeinterlace = $deintInfo.IsInterlaced
        $needsVapourSynth = ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) -or ($needsDeinterlace -and $script:DeinterlaceFilter -eq 'qtgmc')

        # S'il faut faire du desentrelacement FFmpeg direct (bwdif ou yadif)
        if ($needsDeinterlace -and ($script:DeinterlaceFilter -eq 'bwdif' -or $script:DeinterlaceFilter -eq 'yadif')) {
            $ffmpegDeintPath = Join-Path $jobTempDir 'deinterlaced-video-only.mkv'
            $deintFilterArg = if ($script:ForceDeinterlace) {
                # Une source mal marquee progressive doit aussi etre traitee en mode force.
                ('{0}=mode=send_field:parity=auto:deint=all' -f $script:DeinterlaceFilter)
            } else {
                ('{0}=mode=send_field:parity=auto:deint=interlaced' -f $script:DeinterlaceFilter)
            }

            Write-Host "  Desentrelacement direct FFmpeg ($($script:DeinterlaceFilter))..." -ForegroundColor Yellow
            Update-ProgressState -Phase 'FFmpeg deinterlace' -Status 'Running' -Message $script:DeinterlaceFilter

            # Espace disque : min max(80 Go, taille source x8)
            $srcSize = (Get-Item -LiteralPath $videoOnlyPath -ErrorAction Stop).Length
            $minSpace = [Math]::Max(80GB, $srcSize * 8)
            Assert-DiskSpaceAvailable -Path $jobTempDir -MinimumBytes $minSpace

            # Executer FFmpeg deinterlace vers FFV1
            $ffArgs = @(
                '-y', '-hide_banner', '-loglevel', 'warning',
                '-i', $videoOnlyPath,
                '-vf', $deintFilterArg,
                '-c:v', 'ffv1', '-level', '3',
                '-threads', '0',
                $ffmpegDeintPath
            )
            Write-CommandLog -LogDir $LogDir -FileName 'command-ffmpeg-deinterlace.txt' -Command 'ffmpeg' -ArgumentList $ffArgs

            $result = Invoke-NativeCommandCaptured -FilePath 'ffmpeg' -ArgumentList $ffArgs -LogDir $LogDir `
                -StdOutFileName 'ffmpeg-deint-stdout.txt' -StdErrFileName 'ffmpeg-deint-stderr.txt' -WorkingDirectory $jobTempDir

            if ($result.ExitCode -ne 0) {
                throw "Echec du desentrelacement FFmpeg direct (code $($result.ExitCode))."
            }

            # Remplacer le videoOnlyPath
            Remove-Item -LiteralPath $videoOnlyPath -Force -ErrorAction SilentlyContinue
            $videoOnlyPath = $ffmpegDeintPath
            Write-Host "  Desentrelacement FFmpeg termine avec succes." -ForegroundColor Green
        }

        # Si VapourSynth est requis (soit pour KNLMeansCL, soit pour QTGMC, soit les deux)
        if ($needsVapourSynth) {
            # Ecrire le plan de filtre dans les logs
            $vsPlan = [pscustomobject]@{
                VapourSynthFilter   = $script:VapourSynthFilter
                VapourSynthSource   = $VapourSynthSource
                DeinterlaceFilter   = if ($needsDeinterlace) { $script:DeinterlaceFilter } else { 'off' }
                QtgmcPreset         = $script:QtgmcPreset
                QtgmcUltra          = $script:QtgmcUltra
                Tff                 = $deintInfo.Tff
                KnlMeansD           = $KnlMeansD
                KnlMeansA           = $KnlMeansA
                KnlMeansH           = $KnlMeansH
                KnlMeansDeviceType  = $KnlMeansDeviceType
                KnlMeansDeviceId    = $KnlMeansDeviceId
                SmDegrainTr         = $script:SmDegrainTr
                SmDegrainThSAD      = $script:SmDegrainThSAD
                SmDegrainRefineMotion = $script:SmDegrainRefineMotion
                SmDegrainAutoTune   = $script:SmDegrainAutoTune
                VideoOnlySource     = $videoOnlyPath
                PrefilteredVideoOnlyPath = ''
            }
            Write-JobJsonLog -LogDir $LogDir -FileName 'vapoursynth-filter-plan.json' -Object $vsPlan

            # Valider les prerequis VapourSynth
            Assert-VapourSynthPrerequisites -SourcePlugin $VapourSynthSource -DeinterlaceFilter $vsPlan.DeinterlaceFilter -VapourSynthFilter $vsPlan.VapourSynthFilter `
                -KnlMeansH $KnlMeansH -KnlMeansD $KnlMeansD -KnlMeansA $KnlMeansA `
                -KnlMeansDeviceType $KnlMeansDeviceType -KnlMeansDeviceId $KnlMeansDeviceId `
                -SmDegrainTr $vsPlan.SmDegrainTr -SmDegrainThSAD $vsPlan.SmDegrainThSAD -SmDegrainRefineMotion $vsPlan.SmDegrainRefineMotion

            $phaseMsg = if ($vsPlan.DeinterlaceFilter -eq 'qtgmc' -and $vsPlan.VapourSynthFilter -eq 'KNLMeansCL') {
                'QTGMC + KNLMeansCL'
            } elseif ($vsPlan.DeinterlaceFilter -eq 'qtgmc' -and $vsPlan.VapourSynthFilter -eq 'SMDegrain') {
                'QTGMC + SMDegrain'
            } elseif ($vsPlan.DeinterlaceFilter -eq 'qtgmc') {
                'QTGMC GPU'
            } elseif ($vsPlan.VapourSynthFilter -eq 'SMDegrain') {
                'SMDegrain'
            } else {
                'KNLMeansCL GPU'
            }

            Update-ProgressState -Phase 'VapourSynth prefiltre' -Status 'Running' -Message $phaseMsg
            Write-Host "  VapourSynth prefiltre ($phaseMsg) : lancement..." -ForegroundColor Yellow

            $prefilteredPath = New-VapourSynthPrefilter `
                -VideoOnlyPath    $videoOnlyPath `
                -JobTempDir       $jobTempDir `
                -LogDir           $LogDir `
                -SourcePlugin     $VapourSynthSource `
                -DeinterlaceFilter $vsPlan.DeinterlaceFilter `
                -QtgmcPreset       $vsPlan.QtgmcPreset `
                -QtgmcUltra        $vsPlan.QtgmcUltra `
                -Tff               $vsPlan.Tff `
                -VapourSynthFilter $vsPlan.VapourSynthFilter `
                -H                $KnlMeansH `
                -D                $KnlMeansD `
                -A                $KnlMeansA `
                -DeviceType       $KnlMeansDeviceType `
                -DeviceId         $KnlMeansDeviceId `
                -SmDegrainTr       $vsPlan.SmDegrainTr `
                -SmDegrainThSAD    $vsPlan.SmDegrainThSAD `
                -SmDegrainRefineMotion $vsPlan.SmDegrainRefineMotion `
                -SmDegrainAutoTune $vsPlan.SmDegrainAutoTune

            # Mettre a jour le plan de log
            $vsPlan.PrefilteredVideoOnlyPath = $prefilteredPath
            Write-JobJsonLog -LogDir $LogDir -FileName 'vapoursynth-filter-plan.json' -Object $vsPlan

            # Le fichier video-only intermediaire precedent n'est plus necessaire
            Remove-Item -LiteralPath $videoOnlyPath -Force -ErrorAction SilentlyContinue
            $videoOnlyPath = $prefilteredPath
            Write-Host "  ab-av1 utilisera l'intermediaire prefiltre : $videoOnlyPath" -ForegroundColor Cyan
            if ($vsPlan.VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
                Assert-PostPrefilterWorkDiskSpace -Path $jobTempDir -MinimumBytes 24GB -Context "ab-av1 apres $($vsPlan.VapourSynthFilter)"
            }
        }
        # ── Fin prefiltre / Desentrelacement / Debruitage ──────────────────

        if ($needsDeinterlace -or $needsVapourSynth) {
            # send_field et QTGMC peuvent doubler la cadence. Le GOP et les
            # estimations de progression doivent suivre l'entree reelle d'ab-av1.
            $processedProbe = Get-FFprobeJsonCached -Path $videoOnlyPath
            $processedVideo = @((Get-ObjectPropertyValue $processedProbe 'streams' @()) | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' })
            if ($processedVideo.Count -ne 1) { throw "Prefiltre video invalide : une seule piste video attendue dans $videoOnlyPath" }
            Write-JobJsonLog -LogDir $LogDir -FileName 'frame-rate-plan-source.json' -Object $frameRatePlan
            $frameRatePlan = Get-OutputFrameRatePlan -VideoStream $processedVideo[0] -Policy $FrameRatePolicy
            if (-not $measureCustomGeometry) {
                $vfScale = Join-VideoFilterGraph -VideoFilter $script:VideoFilter -FrameRatePlan $frameRatePlan -FilterPlan $filterPlan -InteractiveFilters $script:InteractiveSelectedFilters
                $filterPlan.EffectiveFilterGraph = $vfScale
                Write-JobJsonLog -LogDir $LogDir -FileName 'video-filter-plan.json' -Object $filterPlan
            }
            Write-JobJsonLog -LogDir $LogDir -FileName 'frame-rate-plan.json' -Object $frameRatePlan
            Write-Host ("  Cadence apres prefiltre : {0:0.###} -> {1:0.###} i/s [{2}]" -f $frameRatePlan.SourceFps,$frameRatePlan.TargetFps,$frameRatePlan.Reason) -ForegroundColor Cyan
            Write-JobJsonLog -LogDir $LogDir -FileName 'gop-plan-source.json' -Object $gopPlan
            $gopPlan = Get-AutoGopPlan -VideoStream $processedVideo[0] -Format (Get-ObjectPropertyValue $processedProbe 'format' $null) -EffectiveFps $(if ($frameRatePlan.Enabled) { [double]$frameRatePlan.TargetFps } else { 0.0 })
            Write-JobJsonLog -LogDir $LogDir -FileName 'gop-plan.json' -Object $gopPlan
            Write-Host ("  GOP apres prefiltre : {0} frames, cadence={1} fps [{2}]" -f $gopPlan.Frames,$gopPlan.Fps,$gopPlan.Reason) -ForegroundColor Cyan
        }

        if ($measureCustomGeometry) {
            $streamMap = if ($videoOnlyPath -eq $SourcePath) { "0:$mainVidIndex" } else { '0:v:0' }
            $filterPlan = Get-JobVideoFilterPlan @videoPlanArgs -FrameRatePlan $frameRatePlan -CustomFilterInputPath $videoOnlyPath -StreamMap $streamMap
            $vfScale = $filterPlan.EffectiveFilterGraph
        }
        $syncPlan = Update-AudioSyncPlanSourceVideoDurationFromVideoOnly -SyncPlan $syncPlan -VideoOnlyPath $videoOnlyPath -LogDir $LogDir
        Write-JobJsonLog -LogDir $LogDir -FileName 'audio-sync-plan.json' -Object $syncPlan
        $liveCrfState = @{
            Printed = $false
            Crf = $null
            Source = ''
        }

        $qualitySearchName = if ($script:UseNvencVmafSearch) { 'CQ NVENC' } else { 'CRF' }
        $initialMinQuality = if ($script:UseNvencVmafSearch) { [int]$NvencMinCq } else { [int]$MinCrf }
        $retryFloor = if ($script:UseNvencVmafSearch) { [int]$NvencVmafRetryMinCq } else { [int]$VmafRetryMinCrf }
        $attemptQualities = @(
            if ($script:UseFixedCrf) {
                [int]$initialMinQuality
            } else {
                Get-VmafRetryQualityValues -InitialMinQuality $initialMinQuality -RetryFloor $retryFloor -RetryAttempts $VmafRetryAttempts
            }
        )
        $retryAttempted = $false
        $lastFailureSummary = $null
        $attemptFailureSummaries = [System.Collections.Generic.List[object]]::new()
        $abResult = $null
        $finalQuality = 0.0
        $nvencMeasurements = @{}

        for ($attemptIndex = 0; $attemptIndex -lt $attemptQualities.Count; $attemptIndex++) {
            $attemptNumber = $attemptIndex
            $effectiveMinQuality = [int]$attemptQualities[$attemptIndex]
            $retrySuffix = if ($attemptNumber -eq 0) { '' } else { "-retry$attemptNumber" }
            $commandLogName = "command-ab-av1$retrySuffix.txt"
            $stdoutLogName = "ab-av1$retrySuffix-stdout.txt"
            $stderrLogName = "ab-av1$retrySuffix-stderr.txt"

            if ($attemptNumber -gt 0) {
                $retryAttempted = $true
                Write-Warning ("Retry VMAF qualitatif {0}/{1} : {2} minimum {3} -> {4}" -f $attemptNumber,$VmafRetryAttempts,$qualitySearchName,$initialMinQuality,$effectiveMinQuality)
            }

            $tempEncodedVideo = Join-Path $jobTempDir ('encoded-video-' + [System.IO.Path]::GetRandomFileName() + '.mkv')
            Write-Host "  video temporaire ab-av1 : $tempEncodedVideo" -ForegroundColor DarkGray
            $argumentPlan = @{ SourcePath = $videoOnlyPath; TargetPath = $tempEncodedVideo; VideoFilter = $vfScale
                AbAv1TempDir = $jobTempDir; GopPlan = $gopPlan; VmafSamplingPlan = $vmafSamplingPlan
                SvtAutoMaxParallel = $svtAutoMaxParallel; EffectiveMinQuality = $effectiveMinQuality; EffectiveMinVmaf = $effectiveMinVmaf }
            if ($script:UseNvencVmafSearch -and -not $script:UseFixedCrf) {
                $argumentPlan.AbAv1TempDir = Join-Path $jobTempDir "nvenc-search-$attemptIndex"
                [void][IO.Directory]::CreateDirectory($argumentPlan.AbAv1TempDir)
            }
            $abArgs = Get-AbAv1Arguments @argumentPlan
            Write-CommandLog -LogDir $LogDir -FileName $commandLogName -Command 'ab-av1' -ArgumentList $abArgs

            Write-Host '  video : encodage ab-av1...' -ForegroundColor Yellow
            $sampleDurationSecondsForEstimate = ConvertFrom-AbAv1DurationText ([string](Get-ObjectPropertyValue $vmafSamplingPlan 'SampleDuration' $SampleDuration))
            $sampleFpsForEstimate = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $gopPlan 'Fps' $null)
            $sampleFramesForEstimate = 0
            if ($null -ne $sampleDurationSecondsForEstimate -and $null -ne $sampleFpsForEstimate -and [double]$sampleDurationSecondsForEstimate -gt 0.0 -and [double]$sampleFpsForEstimate -gt 0.0) {
                $sampleFramesForEstimate = [int][Math]::Round(([double]$sampleDurationSecondsForEstimate * [double]$sampleFpsForEstimate), [System.MidpointRounding]::AwayFromZero)
            }
            $videoProgressState = @{
                FinalEncodeActive = $false
                LastPercent = -1
                ProgressId = 20
                CurrentVmafCrf = ''
                CurrentVmafSampleIndex = 0
                CurrentVmafSampleTotal = 0
                CurrentVmafSampleStartedAt = [datetime]::MinValue
                CurrentVmafSampleEstimatedFrames = $sampleFramesForEstimate
                LastVmafProgressBucket = -1
                LastVmafProgressKey = ''
                LastVmafSampleStartKey = ''
                LastVmafSampleResultKey = ''
                LastVmafCrfSummaryKey = ''
                LastVmafCrfSearchKey = ''
                LastOutputAt = Get-Date
                LastHeartbeatAt = [datetime]::MinValue
                # Qualite retenue, affichee pendant l'encode final. Update-ProgressState
                # efface Quality a chaque changement de phase : sans memorisation, le
                # CRF trouve par la recherche VMAF disparait du tableau de bord des que
                # la phase 'encode final' demarre.
                # Derniere valeur vue, meme precedence que Get-AbAv1SelectedCrf
                # (dernier match crf_search ou sample_encode) : le tableau de bord
                # affiche donc exactement le CRF qui sera journalise en fin de job.
                SelectedQualityText = ''
                # Libelle aligne sur les messages console existants : 'CQ' en NVENC a
                # qualite fixe, 'CQ NVENC' en recherche VMAF NVENC, 'CRF' sinon.
                QualityLabel = if ($script:UseNvencCq) { 'CQ' } elseif ($script:UseNvencVmafSearch) { 'CQ NVENC' } else { 'CRF' }
            }
            if ($script:UseFixedCrf) {
                $videoProgressState.SelectedQualityText = ([double]$script:FixedCrf).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
            }
            if ($script:UseFixedCrf) {
                $fixedCrfText = ([double]$script:FixedCrf).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
                if ($script:UseNvencCq) {
                    Write-Host ("  CQ NVENC retenu : {0} (fixe)" -f $fixedCrfText) -ForegroundColor Cyan
                    if ($ProgressDisplay -eq 'Classic') { Write-Host ("  video : attente demarrage encode final ab-av1 (CQ NVENC {0})" -f $fixedCrfText) -ForegroundColor Cyan }
                    Update-ProgressState -Phase 'encode final' -Status 'Running' -Quality ("CQ {0}" -f $fixedCrfText) -Message 'attente ab-av1'
                } else {
                    Write-Host ("  CRF retenu : {0} (fixe)" -f $fixedCrfText) -ForegroundColor Cyan
                    if ($ProgressDisplay -eq 'Classic') { Write-Host ("  video : attente demarrage encode final ab-av1 (CRF fixe {0})" -f $fixedCrfText) -ForegroundColor Cyan }
                    Update-ProgressState -Phase 'encode final' -Status 'Running' -Quality ("CRF {0}" -f $fixedCrfText) -Message 'attente ab-av1'
                }
                $liveCrfState.Printed = $true
                $liveCrfState.Crf = [double]$script:FixedCrf
                $liveCrfState.Source = if ($script:UseNvencCq) { 'NvencCq' } else { 'FixedCrf' }
            } else {
                $plannedSamples = Get-ObjectPropertyValue $vmafSamplingPlan 'Samples' $null
                $plannedSampleEvery = [string](Get-ObjectPropertyValue $vmafSamplingPlan 'SampleEvery' '')
                $plannedSampleText = if ($null -ne $plannedSamples) {
                    'samples={0}' -f [int]$plannedSamples
                } elseif (-not [string]::IsNullOrWhiteSpace($plannedSampleEvery)) {
                    'sample-every={0}' -f $plannedSampleEvery
                } else {
                    'samples=N/A'
                }
                $qualitySearchMax = if ($script:UseNvencVmafSearch) { $NvencMaxCq } else { $MaxCrf }
                Write-Host ("  video VMAF : recherche {0} en cours, cible={1}, {2}, min-samples={3}, sample-duration={4}, plage={5}-{6}" -f `
                    $qualitySearchName,$effectiveMinVmaf,$plannedSampleText,(Get-ObjectPropertyValue $vmafSamplingPlan 'MinSamples' $null),(Get-ObjectPropertyValue $vmafSamplingPlan 'SampleDuration' ''),$effectiveMinQuality,$qualitySearchMax) -ForegroundColor Cyan
                Update-ProgressState -Phase 'VMAF recherche' -Status 'Running' -Quality $qualitySearchName -Vmaf ("cible {0}" -f $effectiveMinVmaf) -Message ("plage {0}-{1}" -f $effectiveMinQuality,$qualitySearchMax)
            }
            $onAbAv1OutputLine = {
                param([string]$Line)

                $videoProgressState.LastOutputAt = Get-Date

                if (-not [bool]$videoProgressState.FinalEncodeActive) {
                    if (Test-AbAv1FinalEncodeStarted -Line $Line) {
                        $videoProgressState.FinalEncodeActive = $true
                        $videoProgressState.LastPercent = -1
                        if ($ProgressDisplay -eq 'Classic') {
                            Write-Host "  video final : demarrage encode final" -ForegroundColor Cyan
                            Write-Progress -Id ([int]$videoProgressState.ProgressId) -Activity 'Encodage video final ab-av1' -Status 'demarrage encode final' -PercentComplete 0
                        }
                        $finalQualityText = if (-not [string]::IsNullOrWhiteSpace([string]$videoProgressState.SelectedQualityText)) {
                            '{0} {1}' -f $videoProgressState.QualityLabel,$videoProgressState.SelectedQualityText
                        } else { '' }
                        Update-ProgressState -Phase 'encode final' -Percent 0 -Status 'Running' -Quality $finalQualityText -Message 'demarrage encode final'
                    } else {
                        if (-not $script:UseFixedCrf) {
                            $sampleStartInfo = Get-AbAv1VmafSampleStartInfo -Line $Line
                            if ($null -ne $sampleStartInfo) {
                                $sampleStartKey = ('{0}|{1}|{2}' -f $sampleStartInfo.Crf,$sampleStartInfo.Index,$sampleStartInfo.Total)
                                if ($sampleStartKey -ne [string]$videoProgressState.LastVmafSampleStartKey) {
                                    $videoProgressState.LastVmafSampleStartKey = $sampleStartKey
                                    $videoProgressState.CurrentVmafCrf = [string]$sampleStartInfo.Crf
                                    $videoProgressState.CurrentVmafSampleIndex = [int]$sampleStartInfo.Index
                                    $videoProgressState.CurrentVmafSampleTotal = [int]$sampleStartInfo.Total
                                    $videoProgressState.CurrentVmafSampleStartedAt = Get-Date
                                    $videoProgressState.LastVmafProgressBucket = -1
                                    $videoProgressState.LastVmafProgressKey = ''
                                    if ($ProgressDisplay -eq 'Classic') {
                                        Write-Host ("  video VMAF : {0} {1} sample {2}/{3} encode..." -f $qualitySearchName,$sampleStartInfo.Crf,$sampleStartInfo.Index,$sampleStartInfo.Total) -ForegroundColor Cyan
                                    }
                                    if (Get-Variable -Scope Script -Name 'CurrentProgressState' -ErrorAction SilentlyContinue) {
                                        $script:CurrentProgressState['Fps'] = ''
                                        $script:CurrentProgressState['Eta'] = ''
                                        $script:CurrentProgressState['PhaseEta'] = ''
                                    }
                                    Update-ProgressState -Phase 'VMAF sample' -Status 'Running' -Quality ("{0} {1}" -f $qualitySearchName,$sampleStartInfo.Crf) -Sample ("sample {0}/{1}" -f $sampleStartInfo.Index,$sampleStartInfo.Total) -Message 'encode sample'
                                }
                                return
                            }

                            $vmafProgressInfo = Get-AbAv1VmafProgressInfo -Line $Line
                            if ($null -ne $vmafProgressInfo) {
                                if ([int]$videoProgressState.CurrentVmafSampleTotal -gt 0) {
                                    $videoProgressState.CurrentVmafSampleStartedAt = [datetime]::MinValue
                                    $progressBucket = [int]([Math]::Floor([double]$vmafProgressInfo.Percent / 10.0) * 10.0)
                                    if ([int]$vmafProgressInfo.Percent -eq 100) { $progressBucket = 100 }
                                    $progressKey = ('{0}|{1}|{2}|{3}' -f $videoProgressState.CurrentVmafCrf,$videoProgressState.CurrentVmafSampleIndex,$videoProgressState.CurrentVmafSampleTotal,$progressBucket)
                                    if ($progressBucket -ne [int]$videoProgressState.LastVmafProgressBucket -or $progressKey -ne [string]$videoProgressState.LastVmafProgressKey) {
                                        $videoProgressState.LastVmafProgressBucket = $progressBucket
                                        $videoProgressState.LastVmafProgressKey = $progressKey
                                        if ($ProgressDisplay -eq 'Classic') {
                                            Write-Host ("  video VMAF : {0} {1} sample {2}/{3} mesure {4}% | {5} fps | reste {6}" -f `
                                                $qualitySearchName,$videoProgressState.CurrentVmafCrf,$videoProgressState.CurrentVmafSampleIndex,$videoProgressState.CurrentVmafSampleTotal,$progressBucket,$vmafProgressInfo.Fps,$vmafProgressInfo.Eta) -ForegroundColor DarkCyan
                                        }
                                        Update-ProgressState -Phase 'VMAF mesure' -Percent $progressBucket -Status 'Running' -Fps ([string]$vmafProgressInfo.Fps) -Eta ([string]$vmafProgressInfo.Eta) -Quality ("{0} {1}" -f $qualitySearchName,$videoProgressState.CurrentVmafCrf) -Sample ("sample {0}/{1}" -f $videoProgressState.CurrentVmafSampleIndex,$videoProgressState.CurrentVmafSampleTotal)
                                    }
                                }
                                return
                            }

                            $sampleResultInfo = Get-AbAv1VmafSampleResultInfo -Line $Line
                            if ($null -ne $sampleResultInfo) {
                                $sampleResultKey = ('{0}|{1}|{2}|{3}' -f $sampleResultInfo.Crf,$sampleResultInfo.Index,$sampleResultInfo.Total,$sampleResultInfo.Vmaf)
                                if ($sampleResultKey -ne [string]$videoProgressState.LastVmafSampleResultKey) {
                                    $videoProgressState.CurrentVmafSampleStartedAt = [datetime]::MinValue
                                    $videoProgressState.LastVmafSampleResultKey = $sampleResultKey
                                    if ($ProgressDisplay -eq 'Classic') {
                                        Write-Host ("  video VMAF : {0} {1} sample {2}/{3} => VMAF {4}" -f $qualitySearchName,$sampleResultInfo.Crf,$sampleResultInfo.Index,$sampleResultInfo.Total,$sampleResultInfo.Vmaf) -ForegroundColor Cyan
                                    }
                                    if (Get-Variable -Scope Script -Name 'CurrentProgressState' -ErrorAction SilentlyContinue) {
                                        $script:CurrentProgressState['Fps'] = ''
                                        $script:CurrentProgressState['Eta'] = ''
                                        $script:CurrentProgressState['PhaseEta'] = ''
                                    }
                                    Update-ProgressState -Phase 'VMAF sample' -Status 'Running' -Quality ("{0} {1}" -f $qualitySearchName,$sampleResultInfo.Crf) -Vmaf ("VMAF {0}" -f $sampleResultInfo.Vmaf) -Sample ("sample {0}/{1}" -f $sampleResultInfo.Index,$sampleResultInfo.Total) -Message 'sample mesure'
                                }
                                return
                            }

                            $crfSummaryInfo = Get-AbAv1VmafCrfSummaryInfo -Line $Line
                            if ($null -ne $crfSummaryInfo) {
                                $crfSummaryKey = ('{0}|{1}|{2}|{3}' -f $crfSummaryInfo.Crf,$crfSummaryInfo.Vmaf,$crfSummaryInfo.Size,$crfSummaryInfo.Taking)
                                if ($crfSummaryKey -ne [string]$videoProgressState.LastVmafCrfSummaryKey) {
                                    $videoProgressState.LastVmafCrfSummaryKey = $crfSummaryKey
                                    $videoProgressState.SelectedQualityText = [string]$crfSummaryInfo.Crf
                                    if ($ProgressDisplay -eq 'Classic') {
                                        Write-Host ("  video VMAF : {0} {1} moyenne VMAF {2}, taille estimee {3}, duree estimee {4}" -f $qualitySearchName,$crfSummaryInfo.Crf,$crfSummaryInfo.Vmaf,$crfSummaryInfo.Size,$crfSummaryInfo.Taking) -ForegroundColor Cyan
                                    }
                                    Update-ProgressState -Phase 'VMAF synthese' -Status 'Running' -Quality ("{0} {1}" -f $qualitySearchName,$crfSummaryInfo.Crf) -Vmaf ("VMAF {0}" -f $crfSummaryInfo.Vmaf) -Message ("taille {0}" -f $crfSummaryInfo.Size)
                                }
                                return
                            }

                            $crfSearchInfo = Get-AbAv1VmafCrfSearchInfo -Line $Line
                            if ($null -ne $crfSearchInfo) {
                                $crfSearchKey = ('{0}|{1}' -f $crfSearchInfo.Crf,$crfSearchInfo.Vmaf)
                                if ($crfSearchKey -ne [string]$videoProgressState.LastVmafCrfSearchKey) {
                                    $videoProgressState.LastVmafCrfSearchKey = $crfSearchKey
                                    $videoProgressState.SelectedQualityText = [string]$crfSearchInfo.Crf
                                    if ($ProgressDisplay -eq 'Classic') {
                                        Write-Host ("  video VMAF : {0} teste {1} => VMAF {2}" -f $qualitySearchName,$crfSearchInfo.Crf,$crfSearchInfo.Vmaf) -ForegroundColor Cyan
                                    }
                                    Update-ProgressState -Phase 'VMAF recherche' -Status 'Running' -Quality ("{0} {1}" -f $qualitySearchName,$crfSearchInfo.Crf) -Vmaf ("VMAF {0}" -f $crfSearchInfo.Vmaf)
                                }
                                return
                            }
                        }
                        return
                    }
                }

                $progressInfo = Get-AbAv1FinalEncodeProgressInfo -Line $Line
                if ($null -eq $progressInfo) { return }
                $progressPercent = [int]$progressInfo.Percent
                if ($progressPercent -eq [int]$videoProgressState.LastPercent) { return }

                $videoProgressState.LastPercent = $progressPercent
                $progressStatus = ("{0}% encode | {1} fps | reste {2}" -f $progressPercent, $progressInfo.Fps, $progressInfo.Eta)
                if ($ProgressDisplay -eq 'Classic') {
                    Write-Host ("  video final : {0}" -f $progressStatus) -ForegroundColor Cyan
                    Write-Progress -Id ([int]$videoProgressState.ProgressId) -Activity 'Encodage video final ab-av1' -Status $progressStatus -PercentComplete $progressPercent
                }
                # Quality est re-transmis a chaque mise a jour : la valeur survit ainsi
                # a tout changement de phase ulterieur (retry, validation VMAF finale).
                $finalQualityText = if (-not [string]::IsNullOrWhiteSpace([string]$videoProgressState.SelectedQualityText)) {
                    '{0} {1}' -f $videoProgressState.QualityLabel,$videoProgressState.SelectedQualityText
                } else { '' }
                Update-ProgressState -Phase 'encode final' -Percent $progressPercent -Status 'Running' -Fps ([string]$progressInfo.Fps) -Eta ([string]$progressInfo.Eta) -Quality $finalQualityText -Message $progressStatus
            }

            $onAbAv1Heartbeat = {
                $now = Get-Date
                $lastOutputAt = [datetime]$videoProgressState.LastOutputAt
                $lastHeartbeatAt = [datetime]$videoProgressState.LastHeartbeatAt
                if (($now - $lastOutputAt).TotalSeconds -lt 2.0) { return }
                if (($now - $lastHeartbeatAt).TotalMilliseconds -lt [Math]::Max(1000, $ProgressRefreshMs)) { return }
                $videoProgressState.LastHeartbeatAt = $now

                if (-not (Get-Variable -Scope Script -Name 'CurrentProgressState' -ErrorAction SilentlyContinue)) { return }
                $phase = [string]$script:CurrentProgressState['Phase']
                if ([string]::IsNullOrWhiteSpace($phase)) { return }
                if ($phase -notin @('VMAF recherche','VMAF sample','VMAF mesure','VMAF synthese','encode final')) { return }

                $silenceText = Format-ProgressDuration ($now - $lastOutputAt)
                $message = ('{0} | attente sortie ab-av1 depuis {1}' -f $phase,$silenceText)
                $estimatedFpsText = ''
                if ($phase -eq 'VMAF sample') {
                    $sampleStartedAt = [datetime]$videoProgressState.CurrentVmafSampleStartedAt
                    $sampleFrames = [int]$videoProgressState.CurrentVmafSampleEstimatedFrames
                    $sampleElapsedSeconds = ($now - $sampleStartedAt).TotalSeconds
                    if ($sampleStartedAt -ne [datetime]::MinValue -and $sampleFrames -gt 0 -and $sampleElapsedSeconds -gt 0.5) {
                        $estimatedFps = [double]$sampleFrames / [double]$sampleElapsedSeconds
                        $estimatedFpsText = '~' + $estimatedFps.ToString('0.#', [System.Globalization.CultureInfo]::InvariantCulture)
                        $message = ('{0} | {1} fps estime | attente sortie ab-av1 depuis {2}' -f $phase,$estimatedFpsText,$silenceText)
                    }
                }
                # Le heartbeat reaffiche aussi la qualite retenue : c'est precisement
                # pendant les longs silences de l'encode final que l'information manque.
                $heartbeatQualityText = if ($phase -eq 'encode final' -and
                    -not [string]::IsNullOrWhiteSpace([string]$videoProgressState.SelectedQualityText)) {
                    '{0} {1}' -f $videoProgressState.QualityLabel,$videoProgressState.SelectedQualityText
                } else { '' }
                if ([string]::IsNullOrWhiteSpace($estimatedFpsText)) {
                    Update-ProgressState -Phase $phase -Status 'Running' -Quality $heartbeatQualityText -Message $message
                } else {
                    Update-ProgressState -Phase $phase -Status 'Running' -Fps $estimatedFpsText -Quality $heartbeatQualityText -Message $message
                }
            }

            try {
                $abResult = Invoke-NativeCommandCaptured -FilePath 'ab-av1' -ArgumentList $abArgs -LogDir $LogDir -StdOutFileName $stdoutLogName -StdErrFileName $stderrLogName -OnOutputLine $onAbAv1OutputLine -OnHeartbeat $onAbAv1Heartbeat -InactivityTimeoutSeconds ($AbAv1InactivityTimeoutMinutes * 60)
                if ($AbAv1SampleCache -eq 'Auto' -and -not $script:AbAv1SampleCacheReadFailed -and
                    $abResult.StdErr -match '(?im)^cache error:\s*Read corrupted data') {
                    $script:AbAv1SampleCacheReadFailed = $true
                    Write-Warning 'Cache ab-av1 illisible : les prochaines recherches de ce processus utiliseront --cache false.'
                }
                $nvencDecision = $null
                if ($script:UseNvencVmafSearch -and -not $script:UseFixedCrf -and -not $abResult.TimedOut -and
                    ($abResult.ExitCode -eq 0 -or $abResult.StdErr -match 'Failed to find a suitable crf')) {
                    $nvencDecision = Resolve-NvencVmafSearch $abResult $argumentPlan $nvencMeasurements $LogDir $attemptIndex
                    $point = $nvencMeasurements[[int]$nvencDecision.Cq]
                    if ($nvencDecision.Action -eq 'Size') {
                        $skipMessage = "SKIP NVENC : aucun CQ admissible apres verification (VMAF cible $effectiveMinVmaf, plafond video 99%). Voir nvenc-vmaf-decision-$attemptIndex.json."
                        Write-Host $skipMessage -ForegroundColor DarkYellow
                        Write-JobTextLog -LogDir $LogDir -FileName 'skip-no-size-gain.txt' -Content $skipMessage
                        $encodeOk = $true
                        return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedNoSizeGain' -Error $skipMessage -SizeSrc $sizeSrc -Ratio 'N/A' -QualityMode $qualityPlan.Mode -MinVmaf $qualityPlan.MinVmaf -FinalVmafEnabled ([bool]$ValidateFinalVmaf) -GopFrames $gopPlan.Frames -GopFps $gopPlan.Fps -GopTargetSeconds $gopPlan.TargetSeconds -AudioSyncPlan $syncPlan -LogDir $LogDir
                    }
                    if ($nvencDecision.Action -eq 'Quality') {
                        if ($nvencDecision.AllowRetry -and $attemptIndex + 1 -lt $attemptQualities.Count) { continue }
                        $reason = "Cible VMAF $effectiveMinVmaf non atteinte : CQ $($point.Cq), score $($point.Vmaf), taille estimee $($point.Percent)%."
                        Write-JobJsonLog -LogDir $LogDir -FileName 'ab-av1-vmaf-search-summary.json' -Object @{
                            FailureReason = 'FailedToFindSuitableCrf'; Encoder = $VideoEncoder; MinVmaf = $effectiveMinVmaf
                            InitialMinQuality = $initialMinQuality; RetryAttempted = $retryAttempted; RetryMinQuality = $effectiveMinQuality
                            BestAttemptQuality = $point.Cq; BestAttemptVmafMean = $point.Vmaf; Error = $reason }
                        throw $reason
                    }
                    $finalQuality = $point.Cq
                }
                if ($script:IsLibSvtAv1 -and -not $script:UseFixedCrf -and -not $abResult.TimedOut -and $abResult.ExitCode -eq 0) {
                    # Le stdout de crf-search donne le CRF gagnant. Le stderr contient aussi les essais rejetes.
                    $winner = [regex]::Match([string]$abResult.StdOut, '(?im)^\s*crf\s+([0-9]+(?:\.[0-9]+)?)\s+VMAF\b')
                    $searchCrf = ConvertTo-NullableDoubleInvariant $winner.Groups[1].Value
                    if ($null -eq $searchCrf -or $searchCrf -lt 1 -or $searchCrf -gt 63) {
                        throw "CRF SVT-AV1 introuvable ou invalide apres crf-search. Log : $(Join-Path $LogDir $stdoutLogName)"
                    }
                    $finalQuality = [Math]::Max([double]$script:SvtMinEncodeCrf, [double]$searchCrf)
                    if ($finalQuality -gt $searchCrf) {
                        Write-Warning ("SVT-AV1 : CRF {0} recommande par ab-av1, encodage impose a {1}." -f (Format-NumberInvariant $searchCrf),$script:SvtMinEncodeCrf)
                    }
                }
                if ($finalQuality -gt 0) {
                    $videoProgressState.SelectedQualityText = Format-NumberInvariant $finalQuality
                    $videoProgressState.LastOutputAt = Get-Date
                    Update-ProgressState -Phase 'encode final' -Status 'Running' -Quality ("{0} {1}" -f $qualitySearchName,$videoProgressState.SelectedQualityText) -Message 'attente ab-av1'
                    $encodeArgs = Get-AbAv1Arguments @argumentPlan -FinalQuality $finalQuality
                    Write-CommandLog -LogDir $LogDir -FileName 'command-ab-av1-encode.txt' -Command 'ab-av1' -ArgumentList $encodeArgs
                    $abResult = Invoke-NativeCommandCaptured -FilePath 'ab-av1' -ArgumentList $encodeArgs -LogDir $LogDir -StdOutFileName 'ab-av1-encode-stdout.txt' -StdErrFileName 'ab-av1-encode-stderr.txt' -OnOutputLine $onAbAv1OutputLine -OnHeartbeat $onAbAv1Heartbeat -InactivityTimeoutSeconds ($AbAv1InactivityTimeoutMinutes * 60)
                    if ($abResult.TimedOut) {
                        throw "ab-av1 encode interrompu apres delai d'inactivite : $($abResult.TimeoutReason)"
                    }
                    if ($abResult.ExitCode -ne 0) {
                        $encodeFailureTail = Get-NativeFailureTail -StdErr ([string]$abResult.StdErr) -StdOut ([string]$abResult.StdOut) -LineCount 8 -Label 'ab-av1 encode'
                        throw ("ab-av1 encode a echoue avec le code {0} au CRF {1}. Logs : {2} ; {3}{4}" -f $abResult.ExitCode,$videoProgressState.SelectedQualityText,(Join-Path $LogDir 'ab-av1-encode-stdout.txt'),(Join-Path $LogDir 'ab-av1-encode-stderr.txt'),$encodeFailureTail)
                    }
                }
            } finally {
                if ([bool]$videoProgressState.FinalEncodeActive -and $ProgressDisplay -eq 'Classic') {
                    Write-Progress -Id ([int]$videoProgressState.ProgressId) -Activity 'Encodage video final ab-av1' -Completed
                }
            }

            if ($abResult.TimedOut) {
                throw "ab-av1 interrompu apres delai d'inactivite : $($abResult.TimeoutReason)"
            }

            if ($abResult.ExitCode -eq 0) { break }

            $abFailureTail = Get-NativeFailureTail -StdErr ([string]$abResult.StdErr) -StdOut ([string]$abResult.StdOut) -LineCount 8 -Label 'ab-av1'
            if (-not $script:UseFixedCrf -and $abResult.StdErr -match 'Failed to find a suitable crf') {
                $attemptSummary = Get-AbAv1VmafSearchSummary -StdErr ([string]$abResult.StdErr) -StdOut ([string]$abResult.StdOut) -QualityName $qualitySearchName -Attempt $attemptNumber -MinQuality $effectiveMinQuality -ErrorText 'Failed to find a suitable crf'
                [void]$attemptFailureSummaries.Add($attemptSummary)
                $lastFailureSummary = $attemptSummary
                $noSizeGainCandidate = Get-NoSizeGainVmafCandidate -AttemptSummaries @($attemptFailureSummaries) -TargetVmaf ([double]$effectiveMinVmaf) -QualityName $qualitySearchName
                if ($null -eq $noSizeGainCandidate -and $attemptIndex -lt ($attemptQualities.Count - 1)) {
                    Write-Warning ("VMAF cible {0} non atteint avec {1} min {2}. Relance qualitative prevue." -f $effectiveMinVmaf,$qualitySearchName,$effectiveMinQuality)
                    continue
                }

                $bestFailureSummary = @($attemptFailureSummaries | Sort-Object @{E={Get-ObjectPropertyValue $_ 'BestAttemptVmafMean' 0};D=$true},@{E={Get-ObjectPropertyValue $_ 'BestAttemptVmafMin' 0};D=$true}) | Select-Object -First 1
                $diagnostic = Format-AbAv1VmafFailureDiagnostic -Summary $bestFailureSummary -QualityName $qualitySearchName -RetryFloor $retryFloor
                $failureRecord = [pscustomobject]@{
                    FailureReason = if ($null -eq $noSizeGainCandidate) { 'FailedToFindSuitableCrf' } elseif ($noSizeGainCandidate.VmafMean -lt $effectiveMinVmaf) { 'SizeLimitExceededBelowTargetVmaf' } else { 'NoSizeGainAtTargetVmaf' }
                    Source = $SourcePath
                    Target = $TargetPath
                    Encoder = $VideoEncoder
                    MinVmaf = $effectiveMinVmaf
                    QualityName = $qualitySearchName
                    InitialMinQuality = $initialMinQuality
                    RetryMinQuality = if ($retryAttempted) { $effectiveMinQuality } else { $null }
                    RetryAttempted = $retryAttempted
                    RetryAttemptsUsed = $attemptNumber
                    BestAttemptQuality = Get-ObjectPropertyValue $bestFailureSummary 'BestAttemptQuality' $null
                    BestAttemptVmafMean = Get-ObjectPropertyValue $bestFailureSummary 'BestAttemptVmafMean' $null
                    BestAttemptVmafMin = Get-ObjectPropertyValue $bestFailureSummary 'BestAttemptVmafMin' $null
                    WeakestSample = [string](Get-ObjectPropertyValue $bestFailureSummary 'WeakestSample' '')
                    NoSizeGainCandidate = $noSizeGainCandidate
                    AttemptSummaries = @($attemptFailureSummaries)
                    Error = if ($null -ne $noSizeGainCandidate) { 'No setting selected within VMAF and size constraints' } else { 'Failed to find a suitable crf' }
                }
                Write-JobJsonLog -LogDir $LogDir -FileName 'ab-av1-vmaf-search-summary.json' -Object $failureRecord

                if ($null -ne $noSizeGainCandidate) {
                    $skipMessage = Format-NoSizeGainVmafSkipMessage -Candidate $noSizeGainCandidate -TargetVmaf ([double]$effectiveMinVmaf)
                    Write-Host $skipMessage -ForegroundColor DarkYellow
                    Write-JobTextLog -LogDir $LogDir -FileName 'skip-no-size-gain.txt' -Content $skipMessage
                    $encodeOk = $true
                    return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedNoSizeGain' -Error $skipMessage -SizeSrc $sizeSrc -Ratio 'N/A' -QualityMode $qualityPlan.Mode -FixedCrf $qualityPlan.FixedCrf -NvencCq $qualityPlan.NvencCq -SelectedNvencCq $qualityPlan.SelectedNvencCq -SelectedCrf (Get-ObjectPropertyValue $noSizeGainCandidate 'Quality' $null) -MinVmaf $qualityPlan.MinVmaf -FinalVmafEnabled ([bool]$ValidateFinalVmaf) -GopFrames $gopPlan.Frames -GopFps $gopPlan.Fps -GopTargetSeconds $gopPlan.TargetSeconds -AudioSyncPlan $syncPlan -LogDir $LogDir
                }

                if ($script:UseNvencVmafSearch) {
                    throw ("ab-av1 a echoue avec le code {0}. Impossible d'atteindre MinVmaf {1} avec NvencMinCq {2} et NvencMaxCq {3}. Action manuelle : baisser -MinVmaf ou baisser -NvencMinCq, puis relancer ce fichier. Logs : {4} ; {5}{6}{7}" -f `
                        $abResult.ExitCode,$effectiveMinVmaf,$effectiveMinQuality,$NvencMaxCq,(Join-Path $LogDir $stdoutLogName),(Join-Path $LogDir $stderrLogName),$diagnostic,$abFailureTail)
                }
                throw ("ab-av1 a echoue avec le code {0}. Impossible d'atteindre MinVmaf {1} avec MinCrf {2} et MaxCrf {3}. Action manuelle : baisser -MinVmaf ou baisser -MinCrf, puis relancer ce fichier. Logs : {4} ; {5}{6}{7}" -f `
                    $abResult.ExitCode,$effectiveMinVmaf,$effectiveMinQuality,$MaxCrf,(Join-Path $LogDir $stdoutLogName),(Join-Path $LogDir $stderrLogName),$diagnostic,$abFailureTail)
            }
            if ($script:UseFixedCrf) {
                if ($script:UseNvencCq) {
                    throw ("ab-av1 encode a echoue avec le code {0} en mode CQ NVENC {1}. Logs : {2} ; {3}{4}" -f `
                        $abResult.ExitCode,$NvencCq,(Join-Path $LogDir $stdoutLogName),(Join-Path $LogDir $stderrLogName),$abFailureTail)
                }
                throw ("ab-av1 encode a echoue avec le code {0} en mode CRF fixe {1}. Logs : {2} ; {3}{4}" -f `
                    $abResult.ExitCode,$script:FixedCrf,(Join-Path $LogDir $stdoutLogName),(Join-Path $LogDir $stderrLogName),$abFailureTail)
            }
            throw "ab-av1 a echoue avec le code $($abResult.ExitCode). Logs : $(Join-Path $LogDir $stdoutLogName) ; $(Join-Path $LogDir $stderrLogName)$abFailureTail"
        }

        $selectedCrfInfo = Get-AbAv1EncodedVideoCrf -Path $tempEncodedVideo
        if ($null -eq $selectedCrfInfo.Crf) {
            if ($finalQuality -gt 0.0) {
                $selectedCrfInfo = [pscustomobject]@{ Crf = $finalQuality; Source = 'ab-av1 encode --crf' }
            } else {
                $selectedCrfInfo = Get-AbAv1SelectedCrf -UseFixedCrf $script:UseFixedCrf -FixedCrf ([double]$script:FixedCrf) -StdOut ([string]$abResult.StdOut) -StdErr ([string]$abResult.StdErr)
            }
        }
        $qualityPlan.SelectedCrf = $selectedCrfInfo.Crf
        if ($script:IsAv1Nvenc) {
            $qualityPlan.SelectedNvencCq = $selectedCrfInfo.Crf
        }
        $qualityPlan.SelectedCrfSource = $selectedCrfInfo.Source
        $qualityPlan | Add-Member -NotePropertyName VmafRetryAttempted -NotePropertyValue $retryAttempted -Force
        $qualityPlan | Add-Member -NotePropertyName VmafRetryAttemptsConfigured -NotePropertyValue $VmafRetryAttempts -Force
        $qualityPlan | Add-Member -NotePropertyName VmafRetryMinQuality -NotePropertyValue $(if ($script:UseNvencVmafSearch) { $NvencVmafRetryMinCq } elseif (-not $script:UseFixedCrf) { $VmafRetryMinCrf } else { $null }) -Force
        Write-JobJsonLog -LogDir $LogDir -FileName 'quality-plan.json' -Object $qualityPlan
        if ($null -ne $qualityPlan.SelectedCrf) {
            $selectedCrfText = ([double]$qualityPlan.SelectedCrf).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
            $selectedQualityLabel = if ($script:IsAv1Nvenc) { "CQ $selectedCrfText" } else { "CRF $selectedCrfText" }
            Update-ProgressState -Phase 'video encode OK' -Percent 100 -Status 'Running' -Quality $selectedQualityLabel -Message 'ab-av1 termine'
            if (-not [bool]$liveCrfState.Printed) {
                if ($script:UseFixedCrf) {
                    if ($script:IsAv1Nvenc) {
                        Write-Host ("  CQ NVENC retenu : {0} (fixe)" -f $selectedCrfText) -ForegroundColor Cyan
                    } else {
                        Write-Host ("  CRF retenu : {0} (fixe)" -f $selectedCrfText) -ForegroundColor Cyan
                    }
                } else {
                    if ($script:UseNvencVmafSearch) {
                        Write-Host ("  CQ NVENC retenu : {0} (recherche VMAF verifiee)" -f $selectedCrfText) -ForegroundColor Cyan
                    } else {
                        Write-Host ("  CRF retenu : {0} ({1})" -f $selectedCrfText,$qualityPlan.Command) -ForegroundColor Cyan
                    }
                }
            }
        } else {
            $missingQualityLabel = if ($script:IsAv1Nvenc) { 'CQ NVENC' } else { 'CRF' }
            Write-Warning ("{0} retenu non detecte dans les logs ab-av1. Voir : {1} ; {2}" -f $missingQualityLabel,(Join-Path $LogDir $stdoutLogName),(Join-Path $LogDir $stderrLogName))
        }

        if (-not (Test-Path -LiteralPath $tempEncodedVideo -PathType Leaf)) {
            throw "Video encodee temporaire absente : $tempEncodedVideo"
        }

        Update-ProgressState -Phase 'audio opus/loudnorm' -Status 'Running' -Message 'audio pass 2/2'
        $audioTempPath = New-NormalizedAudioTemp -SourcePath $audioInputPath -SelectedAudio $selAudio -AudioStreamIndex $audioInputIndex -AudioFilter $audioFilter -TempDir $jobTempDir -LogDir $LogDir -ProgressDurationSeconds $audioTrimReferenceDur

        # ── Probe et controle de duree du fichier audio normalise ──
        $audioNormProbe = Invoke-JsonCommand 'ffprobe' @('-v','error','-show_streams','-show_format','-of','json',$audioTempPath)
        Write-JobJsonLog -LogDir $LogDir -FileName 'probe-audio-normalized.json' -Object $audioNormProbe

        $audioNormFormat = Get-ObjectPropertyValue $audioNormProbe 'format' $null
        $audioNormDuration = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $audioNormFormat 'duration' $null)
        if ($null -eq $audioNormDuration) {
            $audioNormStreams = @(Get-ObjectPropertyValue $audioNormProbe 'streams' @())
            if ($audioNormStreams.Count -gt 0) {
                $audioNormDuration = Get-StreamDurationSeconds -Stream $audioNormStreams[0] -Format $audioNormFormat
            }
        }

        if ($null -ne $audioNormDuration -and $null -ne $audioTrimReferenceDur -and [double]$audioTrimReferenceDur -gt 0) {
            $audioReferenceDelay = 0.0
            $effectiveOffsetForReference = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $syncPlan 'EffectiveOffsetSeconds' $null)
            if ($null -ne $effectiveOffsetForReference -and [double]$effectiveOffsetForReference -gt 0) {
                $audioReferenceDelay = [double]$effectiveOffsetForReference
            }
            $audioEffectiveReferenceDur = [double]$audioTrimReferenceDur + $audioReferenceDelay
            $audioOvershoot = [Math]::Round([double]$audioNormDuration - $audioEffectiveReferenceDur, 3)
            $audioDurationMessage = ("  audio normalise : duree={0}s (reference sync={1}s, delai conserve={2}s, reference effective={3}s, ecart={4}s)" -f `
                (Format-SecondsInvariant ([double]$audioNormDuration)),`
                (Format-SecondsInvariant ([double]$audioTrimReferenceDur)),`
                (Format-SecondsInvariant $audioReferenceDelay),`
                (Format-SecondsInvariant $audioEffectiveReferenceDur),`
                (Format-SecondsInvariant $audioOvershoot))
            Write-Host $audioDurationMessage -ForegroundColor DarkCyan
            if ($audioOvershoot -gt 0.75) {
                throw ("Audio normalise trop long : {0}s depasse la reference effective {1}s de {2}s (reference source={3}s, delai conserve={4}s, max tolere : 0.75s). Le filtre atrim n'a pas suffi." -f `
                    (Format-SecondsInvariant ([double]$audioNormDuration)),`
                    (Format-SecondsInvariant $audioEffectiveReferenceDur),`
                    (Format-SecondsInvariant $audioOvershoot),`
                    (Format-SecondsInvariant ([double]$audioTrimReferenceDur)),`
                    (Format-SecondsInvariant $audioReferenceDelay))
            }
        } elseif ($null -eq $audioNormDuration) {
            Write-Warning "Duree audio normalise indisponible dans ffprobe. Controle de depassement ignore."
        }

        $ffMux = [System.Collections.Generic.List[string]]::new()
        $ffMux.AddRange([string[]]@(
            '-y', '-hide_banner', '-loglevel', 'warning',
            '-i', $SourcePath,
            '-i', $tempEncodedVideo,
            '-i', $audioTempPath,
            '-map', '1:v:0',
            '-map', '2:a:0'
        ))
        foreach ($sub in $selSubs) {
            $ffMux.AddRange([string[]]@('-map', "0:$($sub.Index)"))
        }
        $preparedAttachments = @(Export-MatroskaAttachmentsForMux -SourcePath $SourcePath -AttachmentStreams $attachmentStreams -JobTempDir $jobTempDir -LogDir $LogDir)
        $ffMux.AddRange([string[]]@(
            '-map_metadata', '0',
            '-map_chapters', '0',
            '-c:v', 'copy',
            '-c:a', 'copy',
            '-c:s', 'copy',
            '-disposition:a:0', 'default'
        ))
        for ($subtitleOutputIndex = 0; $subtitleOutputIndex -lt $selSubs.Count; $subtitleOutputIndex++) {
            $selectedSubtitle = $selSubs[$subtitleOutputIndex]
            if ([string]$selectedSubtitle.Codec -eq 'mov_text') {
                $ffMux.AddRange([string[]]@(("-c:s:{0}" -f $subtitleOutputIndex), 'subrip'))
                Write-Host ("  sous-titre #{0} -> s:{1} : mov_text -> subrip (compatibilite MKV)" -f $selectedSubtitle.Index,$subtitleOutputIndex) -ForegroundColor Cyan
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($selAudio.Language)) {
            $ffMux.AddRange([string[]]@('-metadata:s:a:0', "language=$($selAudio.Language)"))
        }
        if (-not [string]::IsNullOrWhiteSpace($selAudio.Title)) {
            $ffMux.AddRange([string[]]@('-metadata:s:a:0', "title=$($selAudio.Title)"))
        }
        for ($attachmentIndex = 0; $attachmentIndex -lt $preparedAttachments.Count; $attachmentIndex++) {
            $preparedAttachment = $preparedAttachments[$attachmentIndex]
            $ffMux.AddRange([string[]]@(
                '-attach', [string]$preparedAttachment.ExtractedPath,
                ("-metadata:s:t:{0}" -f $attachmentIndex), "filename=$($preparedAttachment.OriginalFileName)",
                ("-metadata:s:t:{0}" -f $attachmentIndex), "mimetype=$($preparedAttachment.MimeType)"
            ))
        }
        $muxTempPath = Join-Path $jobTempDir ('mux-final-' + [System.IO.Path]::GetRandomFileName() + '.mkv')
        $ffMux.Add($muxTempPath)

        Update-ProgressState -Phase 'mux final' -Status 'Running' -Message 'assemblage MKV'
        Write-Host '  mux final : video encodee + audio normalisee + sous-titres...' -ForegroundColor Yellow
        Write-CommandLog -LogDir $LogDir -FileName 'command-ffmpeg-mux.txt' -Command 'ffmpeg' -ArgumentList ($ffMux.ToArray())
        $muxMaxAttempts = 2
        for ($muxAttempt = 1; $muxAttempt -le $muxMaxAttempts; $muxAttempt++) {
            if ($muxAttempt -gt 1) {
                Write-Warning "Mux final : tentative $muxAttempt/$muxMaxAttempts..."
                if (Test-Path -LiteralPath $muxTempPath -PathType Leaf) {
                    Remove-Item -LiteralPath $muxTempPath -Force -ErrorAction SilentlyContinue
                }
            }
            $ffMuxOutput = & ffmpeg @($ffMux.ToArray()) 2>&1 | ForEach-Object { $_.ToString() }
            if ($LASTEXITCODE -eq 0) { break }
            $ffMuxText = $ffMuxOutput -join [Environment]::NewLine
            Write-JobTextLog -LogDir $LogDir -FileName "ffmpeg-mux-stderr-attempt$muxAttempt.txt" -Content $ffMuxText
            if ($muxAttempt -ge $muxMaxAttempts) {
                throw "Mux final echoue apres $muxMaxAttempts tentatives (code $LASTEXITCODE).`n$ffMuxText"
            }
            Write-Warning "Mux final echoue (code $LASTEXITCODE), nouvelle tentative..."
        }

        Update-ProgressState -Phase 'validation' -Status 'Running' -Message 'controle sortie temporaire'
        $validatedProbe = Assert-EncodedOutputValid -Path $muxTempPath -AudioExpected $true -ExpectedMaxWidth $script:MaxOutputWidth -ExpectedMaxHeight $script:MaxOutputHeight -LogDir $LogDir -AudioSyncPlan $syncPlan -ExpectedHdr $expectedHdr -FrameRatePlan $frameRatePlan
        Assert-FrameRatePlanMatchesOutput -FrameRatePlan $frameRatePlan -Probe $validatedProbe
        $validatedAttachmentStreams = @((Get-ObjectPropertyValue $validatedProbe 'streams' @()) | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'attachment' })
        Write-Host ("  attachements MKV copies : {0}/{1}" -f $validatedAttachmentStreams.Count,$attachmentStreams.Count) -ForegroundColor DarkCyan

        $muxSize = (Get-Item -LiteralPath $muxTempPath -ErrorAction Stop).Length
        if (Test-ShouldSkipFinalOutputWithoutSizeGain `
            -SourceSizeBytes $sizeSrc `
            -OutputSizeBytes $muxSize `
            -UseFixedQuality ([bool]$script:UseFixedCrf)) {
            $encodedPercent = ($muxSize / [double]$sizeSrc) * 100.0
            $skipMessage = ("SKIP sans gain : sortie finale estimee >= source. Fichier non publie. Source={0}, sortie={1}, taille sortie={2:0.##}% de la source." -f `
                (Format-FileSize $sizeSrc),(Format-FileSize $muxSize),$encodedPercent)
            Write-Host $skipMessage -ForegroundColor DarkYellow
            Write-JobTextLog -LogDir $LogDir -FileName 'skip-no-size-gain.txt' -Content $skipMessage
            $encodeOk = $true
            return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedNoSizeGain' -Error $skipMessage -SizeSrc $sizeSrc -SizeDst $muxSize -Ratio 'N/A' -QualityMode $qualityPlan.Mode -FixedCrf $qualityPlan.FixedCrf -NvencCq $qualityPlan.NvencCq -SelectedNvencCq $qualityPlan.SelectedNvencCq -SelectedCrf $qualityPlan.SelectedCrf -MinVmaf $qualityPlan.MinVmaf -FinalVmafEnabled ([bool]$ValidateFinalVmaf) -GopFrames $gopPlan.Frames -GopFps $gopPlan.Fps -GopTargetSeconds $gopPlan.TargetSeconds -AudioSyncPlan $syncPlan -LogDir $LogDir
        }

        # Le fichier doit satisfaire le controle VMAF avant toute publication.
        if ($ValidateFinalVmaf) {
            $finalVmafThreshold = $qualityPlan.MinVmaf
            Update-ProgressState -Phase 'VMAF final' -Status 'Running' -Message 'validation finale'
            # Meme piste, prefiltrage et cadence que la reference utilisee par ab-av1.
            # Le temporaire reste disponible jusqu'a la publication et au nettoyage.
            $finalVmafSummary = Invoke-FinalVmafValidation -SourcePath $videoOnlyPath -DistortedPath $muxTempPath -SourceFilterGraph $vfScale -LogDir $LogDir -Threshold $finalVmafThreshold
        }

        Update-ProgressState -Phase 'publication' -Status 'Running' -Message 'copie transactionnelle'
        $publication = Publish-LocalFileToTarget -LocalPath $muxTempPath -TargetPath $TargetPath -ValidateFinal -AllowReplaceExisting:$replaceExistingInvalid -LogDir $LogDir -AudioSyncPlan $syncPlan -ExpectedHdr $expectedHdr -FrameRatePlan $frameRatePlan
        if ($publication.Reused) {
            $encodeOk = $true
            return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedValidated' -SizeSrc $sizeSrc -SizeDst $publication.Size -LogDir $LogDir
        }
        if ($null -ne $publication.Probe) {
            $validatedProbe = $publication.Probe
            $publishedAttachmentStreams = @((Get-ObjectPropertyValue $validatedProbe 'streams' @()) | Where-Object { (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'attachment' })
            Write-Host ("  attachements MKV publication finale : {0}/{1}" -f $publishedAttachmentStreams.Count,$attachmentStreams.Count) -ForegroundColor DarkCyan
        }
        $encodeOk = $true
    } catch {
        $jobFailureText = $_.Exception.Message
        throw
    } finally {
        if ($encodeOk) {
            if (Test-Path -LiteralPath $jobTempDir -PathType Container) {
                Remove-Item -LiteralPath $jobTempDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        } elseif (Test-IsDiskSpaceFailureText -Text $jobFailureText) {
            if (Test-Path -LiteralPath $jobTempDir -PathType Container) {
                Write-Warning "Erreur disque detectee : suppression du dossier temporaire pour liberer l'espace : $jobTempDir"
                Remove-Item -LiteralPath $jobTempDir -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Warning "Aucune suppression de TargetPath en echec : la publication finale est transactionnelle."
        } else {
            Write-Warning "Dossier temporaire conserve pour diagnostic : $jobTempDir"
            Write-Warning "Aucune suppression de TargetPath en echec : la publication finale est transactionnelle."
        }
    }

    $sw.Stop()
    $elapsed = if ($sw.Elapsed.TotalHours -ge 1) {
        ('{0}:{1:00}:{2:00}' -f [math]::Floor($sw.Elapsed.TotalHours), $sw.Elapsed.Minutes, $sw.Elapsed.Seconds)
    } else {
        $sw.Elapsed.ToString('mm\:ss')
    }

    $sizeDst = (Get-Item -LiteralPath $TargetPath).Length
    $ratio = if ($sizeSrc -gt 0) { '{0:F1}%' -f (100.0 - ($sizeDst/$sizeSrc*100.0)) } else { 'N/A' }

    $summary = [pscustomobject]@{
        Source = $SourcePath
        Target = $TargetPath
        Duration = $elapsed
        SizeSrc = $sizeSrc
        SizeDst = $sizeDst
        Ratio = $ratio
        VideoInput = "${vidWidth}x${vidHeight}"
        VideoOutputMax = "$($script:MaxOutputWidth)x$($script:MaxOutputHeight)"
        FilterMethod = $filterPlan.Method
        HdrPolicy = $script:HdrPolicy
        SubtitlePolicy = $script:SubtitlePolicy
        AudioSyncPolicy = $script:AudioSyncPolicy
        AudioDelayMs = $AudioDelayMs
        QualityPlan = $qualityPlan
        QualityMode = $qualityPlan.Mode
        FixedCrf = $qualityPlan.FixedCrf
        NvencCq = $qualityPlan.NvencCq
        SelectedNvencCq = $qualityPlan.SelectedNvencCq
        SelectedCrf = $qualityPlan.SelectedCrf
        SelectedCrfSource = $qualityPlan.SelectedCrfSource
        MinVmaf = $qualityPlan.MinVmaf
        FinalVmaf = $finalVmafSummary
        FinalVmafEnabled = [bool]$ValidateFinalVmaf
        FinalVmafMean = if ($null -ne $finalVmafSummary) { $finalVmafSummary.VmafMean } else { $null }
        FinalVmafThreshold = if ($null -ne $finalVmafSummary) { $finalVmafSummary.Threshold } else { $null }
        FinalVmafPassed = if ($null -ne $finalVmafSummary) { $finalVmafSummary.Passed } else { $null }
        GopPlan = $gopPlan
        GopFrames = $gopPlan.Frames
        GopFps = $gopPlan.Fps
        GopTargetSeconds = $gopPlan.TargetSeconds
        AudioSyncPlan = $syncPlan
        ExpectedHdr = $expectedHdr
        AudioStream = $selAudio
        SubtitleStreams = $selSubs
        AttachmentCount = $attachmentStreams.Count
    }
    Write-JobJsonLog -LogDir $LogDir -FileName 'summary.json' -Object $summary

    Update-ProgressState -Phase 'termine' -Percent 100 -Status 'Completed' -Message ("gain {0}" -f $ratio)
    Write-Host ("  Termine [{0}] : {1} -> {2} (-{3})" -f $elapsed,(Format-FileSize $sizeSrc),(Format-FileSize $sizeDst),$ratio) -ForegroundColor Green
    Write-Host "  Sortie : $TargetPath" -ForegroundColor Green
    Write-Host "  Logs : $LogDir" -ForegroundColor DarkGreen

    return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'Encoded' -Duration $elapsed -SizeSrc $sizeSrc -SizeDst $sizeDst -Ratio $ratio -QualityMode $qualityPlan.Mode -FixedCrf $qualityPlan.FixedCrf -NvencCq $qualityPlan.NvencCq -SelectedNvencCq $qualityPlan.SelectedNvencCq -SelectedCrf $qualityPlan.SelectedCrf -MinVmaf $qualityPlan.MinVmaf -FinalVmafEnabled ([bool]$ValidateFinalVmaf) -FinalVmafMean $(if ($null -ne $finalVmafSummary) { $finalVmafSummary.VmafMean } else { $null }) -FinalVmafThreshold $(if ($null -ne $finalVmafSummary) { $finalVmafSummary.Threshold } else { $null }) -FinalVmafPassed $(if ($null -ne $finalVmafSummary) { $finalVmafSummary.Passed } else { $null }) -GopFrames $gopPlan.Frames -GopFps $gopPlan.Fps -GopTargetSeconds $gopPlan.TargetSeconds -AudioSyncPlan $syncPlan -FrameRatePlan $frameRatePlan -ExpectedHdr $expectedHdr -LogDir $LogDir
}


function Invoke-OneAbAv1EncodeWithLocalStaging {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$TargetPath,
        [int]$Index=1,
        [int]$Total=1
    )

    Assert-OutputContainerMkv -Path $TargetPath
    # Verifier les chemins d'origine avant que le staging les remplace par deux
    # temporaires distincts ; -Overwrite ne doit jamais autoriser la source.
    if (Test-SamePath $SourcePath $TargetPath) { throw "Sortie identique a la source interdite : $TargetPath" }

    $sourceIsNetwork = (Test-IsNetworkPath $SourcePath)
    $targetIsNetwork = (Test-IsNetworkPath $TargetPath)
    $mustStageSource = $ForceLocalStaging -or $sourceIsNetwork
    $mustStageTarget = $ForceLocalStaging -or $targetIsNetwork
    $useStaging      = $mustStageSource -or $mustStageTarget
    $jobLogDir       = Get-DefaultLogDirectory -TargetPath $TargetPath
    $targetDir       = Get-ParentDirectorySafe $TargetPath
    Remove-StaleAbAv1JobDirectories -Directory $targetDir
    Remove-OrphanedPublishArtifacts -Directory $targetDir

    if (-not $useStaging -or $DryRun) {
        if ($useStaging -and $DryRun) {
            Write-Host "  DRY-RUN staging local requis : sourceNetwork=$sourceIsNetwork targetNetwork=$targetIsNetwork force=$ForceLocalStaging" -ForegroundColor Magenta
        }
        return Invoke-OneAbAv1Encode -SourcePath $SourcePath -TargetPath $TargetPath -Index $Index -Total $Total -LogDir $jobLogDir
    }

    $replaceExistingInvalid = $false
    if (Test-Path -LiteralPath $TargetPath -PathType Leaf) {
        if (-not $Overwrite) {
            try {
                [void](Assert-EncodedOutputValid -Path $TargetPath -AudioExpected $true -ExpectedMaxWidth $script:MaxOutputWidth -ExpectedMaxHeight $script:MaxOutputHeight -LogDir $jobLogDir -AudioSyncPlan $null)
                Write-Host "[$Index/$Total] SKIP valide : $TargetPath" -ForegroundColor DarkGreen
                return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedValidated' -SizeDst (Get-Item -LiteralPath $TargetPath).Length -LogDir $jobLogDir
            } catch {
                $replaceExistingInvalid = $true
                Write-Warning "Fichier existant invalide, re-encodage autorise sans -Overwrite : $TargetPath"
                Write-Warning $_.Exception.Message
            }
        } else {
            Write-Warning "Sortie existante detectee. Elle sera remplacee uniquement apres validation complete : $TargetPath"
        }
    }

    if ($mustStageSource) {
        Assert-SourceReadableBeforeLocalStaging -SourcePath $SourcePath -LogDir $jobLogDir
    }

    $localWorkRoot = Get-EffectiveLocalWorkRoot
    $stagingRequiredBytes = Get-LocalStagingRequiredFreeBytes -SourcePath $SourcePath -MustStageSource $mustStageSource -MustStageTarget $mustStageTarget
    Assert-DiskSpaceAvailable -Path $localWorkRoot -MinimumBytes $stagingRequiredBytes
    Write-Host ("  precheck staging local : espace requis {0} sur {1}" -f (Format-FileSize $stagingRequiredBytes),$localWorkRoot) -ForegroundColor DarkCyan

    $stageDir = New-LocalStageDirectory
    $localSource = $SourcePath
    $localTarget = $TargetPath
    $preserveStageDir = $false

    try {
        Write-Host "  staging local actif : sourceNetwork=$sourceIsNetwork targetNetwork=$targetIsNetwork force=$ForceLocalStaging" -ForegroundColor DarkYellow
        Write-Host "  dossier staging : $stageDir" -ForegroundColor DarkYellow

        if ($mustStageSource) {
            $localSource = Copy-SourceToLocalStage -SourcePath $SourcePath -StageDir $stageDir -LogDir $jobLogDir
            Assert-LocalStagedSourceReadable -SourcePath $SourcePath -LocalSourcePath $localSource -LogDir $jobLogDir
        }

        if ($mustStageTarget) {
            $localTarget = Join-Path $stageDir 'encoded.mkv'
        }

        $result = Invoke-OneAbAv1Encode -SourcePath $localSource -TargetPath $localTarget -Index $Index -Total $Total -LogDir $jobLogDir
        # La validation de publication doit utiliser le meme plan de sync que la validation locale.
        $audioSyncPlan = Get-ObjectPropertyValue $result 'AudioSyncPlan' $null
        $frameRatePlan = Get-ObjectPropertyValue $result 'FrameRatePlan' $null
        $expectedHdr = Get-ObjectPropertyValue $result 'ExpectedHdr' $null

        if ($mustStageTarget -and $result.Status -eq 'Encoded') {
            Write-Host "  sync audio : AudioSyncPlan propage vers validation finale de publication" -ForegroundColor Cyan
            $publication = Publish-LocalFileToTarget -LocalPath $localTarget -TargetPath $TargetPath -ValidateFinal -AllowReplaceExisting:$replaceExistingInvalid -LogDir $jobLogDir -AudioSyncPlan $audioSyncPlan -ExpectedHdr $expectedHdr -FrameRatePlan $frameRatePlan
            if ($publication.Reused) {
                return New-EncodeResult -Source $SourcePath -Target $TargetPath -Status 'SkippedValidated' -SizeSrc $result.SizeSrc -SizeDst $publication.Size -LogDir $jobLogDir
            }
        }

        $sizeSrc = if (Test-Path -LiteralPath $SourcePath -PathType Leaf) { (Get-Item -LiteralPath $SourcePath).Length } else { $result.SizeSrc }
        $sizeDst = if (Test-Path -LiteralPath $TargetPath -PathType Leaf) { (Get-Item -LiteralPath $TargetPath).Length } else { $result.SizeDst }
        $ratio   = if ($sizeSrc -gt 0 -and $sizeDst -gt 0) { '{0:F1}%' -f (100.0 - ($sizeDst/$sizeSrc*100.0)) } else { $result.Ratio }

        return [pscustomobject]@{
            Source   = $SourcePath
            Target   = $TargetPath
            Status   = $result.Status
            Error    = $result.Error
            Duration = $result.Duration
            SizeSrc  = $sizeSrc
            SizeDst  = $sizeDst
            Ratio    = $ratio
            QualityMode = Get-ObjectPropertyValue $result 'QualityMode' ''
            FixedCrf = Get-ObjectPropertyValue $result 'FixedCrf' ''
            NvencCq = Get-ObjectPropertyValue $result 'NvencCq' ''
            SelectedNvencCq = Get-ObjectPropertyValue $result 'SelectedNvencCq' ''
            SelectedCrf = Get-ObjectPropertyValue $result 'SelectedCrf' ''
            MinVmaf = Get-ObjectPropertyValue $result 'MinVmaf' ''
            FinalVmafEnabled = Get-ObjectPropertyValue $result 'FinalVmafEnabled' ''
            FinalVmafMean = Get-ObjectPropertyValue $result 'FinalVmafMean' $null
            FinalVmafThreshold = Get-ObjectPropertyValue $result 'FinalVmafThreshold' $null
            FinalVmafPassed = Get-ObjectPropertyValue $result 'FinalVmafPassed' $null
            GopFrames = Get-ObjectPropertyValue $result 'GopFrames' $null
            GopFps = Get-ObjectPropertyValue $result 'GopFps' $null
            GopTargetSeconds = Get-ObjectPropertyValue $result 'GopTargetSeconds' $null
            AudioSyncPlan = $audioSyncPlan
            ExpectedHdr = Get-ObjectPropertyValue $result 'ExpectedHdr' $null
            LogDir   = $jobLogDir
        }
    } catch {
        $preserveStageDir = $true
        Write-Warning ("Echec traitement : dossier staging conserve jusqu'a purge stale > {0} h : {1}" -f $LocalWorkCleanupMaxAgeHours,$stageDir)
        # Si l'encodage local a reussi mais que la publication reseau echoue,
        # on conserve le dossier de staging pour ne pas perdre plusieurs heures de calcul.
        if ($mustStageTarget -and (Test-Path -LiteralPath $localTarget -PathType Leaf)) {
            $preserveStageDir = $true
            Write-Warning "Publication finale echouee. Fichier encode local conserve : $localTarget"
            Write-Warning "Dossier staging conserve : $stageDir"
        }
        $diagnosticJobDirs = @()
        if (Test-Path -LiteralPath $stageDir -PathType Container) {
            $diagnosticJobDirs = @(Get-ChildItem -LiteralPath $stageDir -Directory -Force -Filter '__abav1_job_*' -ErrorAction SilentlyContinue)
        }
        if ($diagnosticJobDirs.Count -gt 0) {
            $preserveStageDir = $true
            Write-Warning "Dossier staging conserve pour diagnostic ab-av1 : $stageDir"
            foreach ($diagDir in $diagnosticJobDirs) {
                Write-Warning "  diagnostic job : $($diagDir.FullName)"
            }
        }
        throw
    } finally {
        # Purge immediate apres succes. Un echec reste disponible jusqu'a la purge stale securisee.
        if (-not $preserveStageDir -and (Test-Path -LiteralPath $stageDir -PathType Container)) {
            [void](Remove-LocalStageDirectory -StageDir $stageDir -Root (Get-EffectiveLocalWorkRoot) -Reason 'fin traitement')
        }
    }
}


function Get-OutputForSource { param(
    [Parameter(Mandatory)][System.IO.FileInfo]$Source,
    [Parameter(Mandatory)][string]$InputRoot,
    [Parameter(Mandatory)][string]$OutputRoot,
    [Parameter(Mandatory)][string]$Suffix)

    $relative  = [System.IO.Path]::GetRelativePath($InputRoot,$Source.FullName)
    $relDir    = [System.IO.Path]::GetDirectoryName($relative)
    $name      = [System.IO.Path]::GetFileNameWithoutExtension($Source.Name)
    $targetName = "$name$Suffix.mkv"
    if ([string]::IsNullOrWhiteSpace($relDir)) { return (Join-Path $OutputRoot $targetName) }
    return (Join-Path (Join-Path $OutputRoot $relDir) $targetName)
}

function Get-WindowsPathComparisonKey {
    param([Parameter(Mandatory)][string]$Path)

    # Comparaison Windows : chemin absolu et insensible a la casse via le comparer du dictionnaire.
    return (Get-FullPathSafe $Path).TrimEnd([System.IO.Path]::DirectorySeparatorChar,[System.IO.Path]::AltDirectorySeparatorChar)
}

function Assert-NoRecursiveOutputCollisions {
    param(
        [Parameter(Mandatory)][System.IO.FileInfo[]]$Sources,
        [Parameter(Mandatory)][string]$InputRoot,
        [Parameter(Mandatory)][string]$OutputRoot,
        [Parameter(Mandatory)][string]$Suffix
    )

    # Preflight batch : toutes les sorties sont calculees avant le premier encodage.
    $plannedByTarget = [System.Collections.Generic.Dictionary[string,System.Collections.Generic.List[object]]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($source in $Sources) {
        $target = Get-OutputForSource $source $InputRoot $OutputRoot $Suffix
        $key = Get-WindowsPathComparisonKey -Path $target
        if (-not $plannedByTarget.ContainsKey($key)) {
            $plannedByTarget[$key] = [System.Collections.Generic.List[object]]::new()
        }
        [void]$plannedByTarget[$key].Add([pscustomobject]@{
            Source = $source.FullName
            Target = Get-FullPathSafe $target
        })
    }

    $collisions = @($plannedByTarget.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 })
    if ($collisions.Count -eq 0) { return }

    $lines = [System.Collections.Generic.List[string]]::new()
    [void]$lines.Add("Collision de sorties detectee avant encodage recursif : $($collisions.Count) sortie(s) cible(s) dupliquee(s).")
    foreach ($collision in $collisions) {
        $entries = @($collision.Value)
        $commonTarget = [string](Get-ObjectPropertyValue ($entries | Select-Object -First 1) 'Target' $collision.Key)
        [void]$lines.Add("Sortie commune : $commonTarget")
        foreach ($entry in $entries) {
            [void]$lines.Add("  Source en conflit : $($entry.Source)")
        }
    }
    [void]$lines.Add("Action requise : changer -OutputSuffix ou renommer les fichiers source en conflit.")

    $message = ($lines.ToArray() -join [Environment]::NewLine)
    Write-Host $message -ForegroundColor Red
    throw $message
}

# ── REUTILISATION QUALITE PAR SAISON ──────────────────────────

function Set-ObjectNoteProperty {
    param(
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()]$Value
    )

    $InputObject | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Get-MedianDouble {
    param([Parameter(Mandatory)][object[]]$Values)

    $numbers = @($Values | ForEach-Object { ConvertTo-NullableDoubleInvariant $_ } | Where-Object { $null -ne $_ } | Sort-Object)
    if ($numbers.Count -eq 0) { return $null }
    $middle = [int][Math]::Floor($numbers.Count / 2.0)
    if (($numbers.Count % 2) -eq 1) { return [double]$numbers[$middle] }
    return [double](( [double]$numbers[$middle - 1] + [double]$numbers[$middle] ) / 2.0)
}

function Get-GrainProfileAggregate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$ZoneScores,
        [Parameter(Mandatory)][ValidateRange(1,10)][int]$SampleCount
    )

    # Score heuristique, centralise et recalibrable. La priorite spatiale
    # legere limite les faux positifs temporels lies au mouvement.
    $spatialWeight = 0.55
    $temporalWeight = 0.45
    $validZones = [System.Collections.Generic.List[object]]::new()

    foreach ($zone in @($ZoneScores)) {
        if ($null -eq $zone) { continue }
        $spatial = ConvertTo-NullableDoubleInvariant $zone.SpatialScore
        $temporal = ConvertTo-NullableDoubleInvariant $zone.TemporalScore
        if ($null -eq $spatial -or $null -eq $temporal) { continue }
        if ([double]::IsNaN($spatial) -or [double]::IsInfinity($spatial) -or $spatial -lt 0.0) { continue }
        if ([double]::IsNaN($temporal) -or [double]::IsInfinity($temporal) -or $temporal -lt 0.0) { continue }

        $propertyNames = @($zone.PSObject.Properties.Name)
        $zoneIndex = if ($propertyNames -contains 'ZoneIndex') { [int]$zone.ZoneIndex } else { -1 }
        $startFrame = if ($propertyNames -contains 'StartFrame') { [int]$zone.StartFrame } else { -1 }
        $frameCount = if ($propertyNames -contains 'FrameCount') { [int]$zone.FrameCount } else { 0 }
        $backend = if ($propertyNames -contains 'Backend') { [string]$zone.Backend } else { 'Unknown' }
        $zoneGrain = ([double]$spatial * $spatialWeight) + ([double]$temporal * $temporalWeight)
        [void]$validZones.Add([pscustomobject]@{
            ZoneIndex     = [int]$zoneIndex
            StartFrame    = [int]$startFrame
            FrameCount    = [int]$frameCount
            Backend       = [string]$backend
            SpatialScore  = [double]$spatial
            TemporalScore = [double]$temporal
            GrainScore    = [double]$zoneGrain
        })
    }

    $validCount = $validZones.Count
    if ($validCount -eq 0) {
        return [pscustomobject]@{
            GrainScore         = [double]0.0
            SpatialScore       = [double]0.0
            TemporalScore      = [double]0.0
            CompressionScore   = $null
            Confidence         = [double]0.0
            SampleCount        = [int]$SampleCount
            ValidSampleCount   = [int]0
            MeasurementStatus  = 'Failed'
            ZoneScores         = @()
        }
    }

    $grainScore = [double](Get-MedianDouble -Values @($validZones | ForEach-Object { $_.GrainScore }))
    $spatialScore = [double](Get-MedianDouble -Values @($validZones | ForEach-Object { $_.SpatialScore }))
    $temporalScore = [double](Get-MedianDouble -Values @($validZones | ForEach-Object { $_.TemporalScore }))
    $absoluteDeviations = @($validZones | ForEach-Object { [Math]::Abs([double]$_.GrainScore - $grainScore) })
    $mad = [double](Get-MedianDouble -Values $absoluteDeviations)

    # SampleCount est deja adapte a la video : Coverage ne sanctionne que les
    # zones planifiees ayant echoue. Quantity porte seule la penalite de volume.
    $coverage = [double]$validCount / [double]$SampleCount
    $quantity = [Math]::Min(1.0, [double]$validCount / 5.0)
    $consistency = 1.0 - [Math]::Min(1.0, $mad / [Math]::Max($grainScore, 1.0))
    $confidence = $coverage * ((0.60 * $quantity) + (0.40 * $consistency))
    $confidence = [Math]::Max(0.0, [Math]::Min(1.0, $confidence))

    $status = if ($validCount -ge 3 -and $validCount -eq $SampleCount) {
        'Success'
    } else {
        'Partial'
    }

    return [pscustomobject]@{
        GrainScore         = [double]$grainScore
        SpatialScore       = [double]$spatialScore
        TemporalScore      = [double]$temporalScore
        CompressionScore   = $null
        Confidence         = [double]$confidence
        SampleCount        = [int]$SampleCount
        ValidSampleCount   = [int]$validCount
        MeasurementStatus  = $status
        ZoneScores         = @($validZones)
    }
}

function ConvertTo-SeriesCacheComparableText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return '' }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    $number = ConvertTo-NullableDoubleInvariant $Value
    if ($null -ne $number -and ([string]$Value) -match '^-?[0-9]+(?:[\.,][0-9]+)?$') {
        return ([double]$number).ToString('0.##########', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    return ([string]$Value).Trim()
}

function Get-SeriesVideoBitrateEstimate {
    param(
        [Parameter(Mandatory)][object]$Probe,
        [Parameter(Mandatory)][object]$VideoStream,
        [Parameter(Mandatory)][double]$DurationSeconds,
        [Parameter(Mandatory)][double]$SizeBytes
    )

    $streamBitrate = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $VideoStream 'bit_rate' $null)
    if ($null -ne $streamBitrate -and $streamBitrate -gt 0.0 -and -not [double]::IsNaN($streamBitrate) -and -not [double]::IsInfinity($streamBitrate)) {
        return [pscustomobject]@{ Value = [double]$streamBitrate; Source = 'stream.bit_rate' }
    }

    $tags = Get-ObjectPropertyValue $VideoStream 'tags' $null
    if ($null -ne $tags) {
        $bpsTag = Get-ObjectPropertyValue $tags 'BPS' $null
        $bpsVal = ConvertTo-NullableDoubleInvariant $bpsTag
        if ($null -ne $bpsVal -and $bpsVal -gt 0.0 -and -not [double]::IsNaN($bpsVal) -and -not [double]::IsInfinity($bpsVal)) {
            return [pscustomobject]@{ Value = [double]$bpsVal; Source = 'tags.BPS' }
        }

        $bpsEngTag = Get-ObjectPropertyValue $tags 'BPS-eng' $null
        $bpsEngVal = ConvertTo-NullableDoubleInvariant $bpsEngTag
        if ($null -ne $bpsEngVal -and $bpsEngVal -gt 0.0 -and -not [double]::IsNaN($bpsEngVal) -and -not [double]::IsInfinity($bpsEngVal)) {
            return [pscustomobject]@{ Value = [double]$bpsEngVal; Source = 'tags.BPS-eng' }
        }

        if ($tags -is [System.Management.Automation.PSCustomObject] -or $tags -is [System.Collections.IDictionary]) {
            $tagNames = if ($tags -is [System.Collections.IDictionary]) { $tags.Keys } else { $tags.psobject.Properties.Name }
            foreach ($tn in $tagNames) {
                if ($tn -match '^(?i)BPS') {
                    $v = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $tags $tn $null)
                    if ($null -ne $v -and $v -gt 0.0 -and -not [double]::IsNaN($v) -and -not [double]::IsInfinity($v)) {
                        return [pscustomobject]@{ Value = [double]$v; Source = "tags.$tn" }
                    }
                }
            }
        }

        if ($DurationSeconds -gt 0.0) {
            $nobTag = Get-ObjectPropertyValue $tags 'NUMBER_OF_BYTES' $null
            $nobVal = ConvertTo-NullableDoubleInvariant $nobTag
            if ($null -ne $nobVal -and $nobVal -gt 0.0 -and -not [double]::IsNaN($nobVal) -and -not [double]::IsInfinity($nobVal)) {
                $calcBps = ($nobVal * 8.0) / $DurationSeconds
                return [pscustomobject]@{ Value = [double]$calcBps; Source = 'tags.NUMBER_OF_BYTES' }
            }

            $nobEngTag = Get-ObjectPropertyValue $tags 'NUMBER_OF_BYTES-eng' $null
            $nobEngVal = ConvertTo-NullableDoubleInvariant $nobEngTag
            if ($null -ne $nobEngVal -and $nobEngVal -gt 0.0 -and -not [double]::IsNaN($nobEngVal) -and -not [double]::IsInfinity($nobEngVal)) {
                $calcBps = ($nobEngVal * 8.0) / $DurationSeconds
                return [pscustomobject]@{ Value = [double]$calcBps; Source = 'tags.NUMBER_OF_BYTES-eng' }
            }

            if ($tags -is [System.Management.Automation.PSCustomObject] -or $tags -is [System.Collections.IDictionary]) {
                $tagNames = if ($tags -is [System.Collections.IDictionary]) { $tags.Keys } else { $tags.psobject.Properties.Name }
                foreach ($tn in $tagNames) {
                    if ($tn -match '^(?i)NUMBER_OF_BYTES') {
                        $v = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $tags $tn $null)
                        if ($null -ne $v -and $v -gt 0.0 -and -not [double]::IsNaN($v) -and -not [double]::IsInfinity($v)) {
                            $calcBps = ($v * 8.0) / $DurationSeconds
                            return [pscustomobject]@{ Value = [double]$calcBps; Source = "tags.$tn" }
                        }
                    }
                }
            }
        }
    }

    if ($SizeBytes -gt 0.0 -and $DurationSeconds -gt 0.0) {
        $containerBps = ($SizeBytes * 8.0) / $DurationSeconds
        return [pscustomobject]@{ Value = [double]$containerBps; Source = 'container_size_fallback' }
    }

    return [pscustomobject]@{ Value = $null; Source = 'none' }
}

function ConvertTo-SeriesFrameRate {
    param([AllowNull()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $text = $Value.Trim()

    if ($text -match '^(?<Num>-?\d+(?:\.\d+)?)/(?<Den>-?\d+(?:\.\d+)?)$') {
        $num = 0.0
        $den = 0.0
        if ([double]::TryParse($Matches.Num, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num) -and
            [double]::TryParse($Matches.Den, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$den)) {
            if ($den -eq 0.0) { return $null }
            $res = $num / $den
            if ($res -gt 0.0 -and -not [double]::IsNaN($res) -and -not [double]::IsInfinity($res)) { return $res }
        }
        return $null
    }

    $parsed = 0.0
    if ([double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        if ($parsed -gt 0.0 -and -not [double]::IsNaN($parsed) -and -not [double]::IsInfinity($parsed)) { return $parsed }
    }
    return $null
}

function ConvertTo-SeriesCacheCanonicalValue {
    param([AllowNull()]$Value)

    if ($null -eq $Value) { return '' }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        return @($Value | ForEach-Object { ConvertTo-SeriesCacheCanonicalValue -Value $_ }) -join ';'
    }
    if ($Value -is [byte] -or $Value -is [sbyte] -or $Value -is [int16] -or $Value -is [uint16] -or
        $Value -is [int32] -or $Value -is [uint32] -or $Value -is [int64] -or $Value -is [uint64] -or
        $Value -is [single] -or $Value -is [double] -or $Value -is [decimal]) {
        return ([double]$Value).ToString('0.##########', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    return ([string]$Value).Trim()
}

function Get-SeriesQualityKind {
    if ($script:IsAv1Nvenc) { return 'NvencCq' }
    return 'Crf'
}

function Get-SeriesQualityCacheIdentity {
    param(
        [int]$SvtAutoMaxParallel = $script:Jobs,
        [AllowEmptyString()][string]$GroupPath = '',
        [AllowEmptyCollection()][object[]]$GroupJobs = @()
    )

    $minVmafText = if ([double]$MinVmaf -gt 0.0) { Format-NumberInvariant ([double]$MinVmaf) } else { '' }
    $svtParamsText = if ($script:SvtParamsClean.Count -gt 0) { ($script:SvtParamsClean.ToArray() -join ';') } else { '' }
    $sourceContext = @($GroupJobs | Sort-Object Source | ForEach-Object {
        $source = Get-FullPathSafe ([string]$_.Source)
        $item = Get-Item -LiteralPath $source -ErrorAction Stop
        [ordered]@{
            Path = $source.ToUpperInvariant()
            Size = $item.Length
            ModifiedUtcTicks = $item.LastWriteTimeUtc.Ticks
            Filters = Get-GrainFilterSettingsForSource -SourcePath $source
            Target = [double](Get-EffectiveMinVmafForSource -SourcePath $source).EffectiveTargetVmaf
        }
    })
    $contextJson = ConvertTo-Json -InputObject $sourceContext -Depth 10 -Compress
    $contextHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($contextJson)))

    $identity = [ordered]@{
        SchemaVersion                     = 4
        VideoFilterOrder                  = if ($null -ne $script:InteractiveSelectedFilters) { 'MenuV2' } else { 'Custom' }
        CacheGroupIdentity                = if ($GroupPath) { (Get-FullPathSafe $GroupPath).ToUpperInvariant() } else { '' }
        SourceContextHash                 = $contextHash
        EnableGrainVmafCompensation        = [bool]$script:EnableGrainVmafCompensation
        GrainAnalysisRequested            = [bool]$script:GrainAnalysisRequested
        GrainAnalysisVmafOnly             = [bool]$script:GrainAnalysisVmafOnly
        GrainAnalysisContentType          = $script:GrainAnalysisContentType
        VideoEncoder                      = $VideoEncoder
        Preset                            = $Preset
        PixFormat                         = $PixFormat
        MinVmaf                           = $minVmafText
        MinCrf                            = $MinCrf
        MaxCrf                            = $MaxCrf
        NvencMinCq                        = $NvencMinCq
        NvencMaxCq                        = $NvencMaxCq
        NvencCqIncrement                  = $NvencCqIncrement
        Samples                           = $Samples
        SampleEvery                       = $SampleEvery
        MinSamples                        = $MinSamples
        SampleDuration                    = $SampleDuration
        VmafRetryAttempts                 = $VmafRetryAttempts
        VmafRetryMinCrf                   = $VmafRetryMinCrf
        NvencVmafRetryMinCq               = $NvencVmafRetryMinCq
        VideoFilter                       = $VideoFilter
        VapourSynthFilter                 = $VapourSynthFilter
        VapourSynthSource                 = $VapourSynthSource
        KnlMeansH                         = $KnlMeansH
        KnlMeansD                         = $KnlMeansD
        KnlMeansA                         = $KnlMeansA
        KnlMeansDeviceType                = $KnlMeansDeviceType
        KnlMeansDeviceId                  = $KnlMeansDeviceId
        SmDegrainTr                       = $SmDegrainTr
        SmDegrainThSAD                    = $SmDegrainThSAD
        SmDegrainRefineMotion             = [bool]$SmDegrainRefineMotion
        SmDegrainAutoTune                 = $SmDegrainAutoTune
        DeinterlaceFilter                 = $DeinterlaceFilter
        ForceDeinterlace                  = [bool]$ForceDeinterlace
        QtgmcPreset                       = $QtgmcPreset
        QtgmcUltra                        = [bool]$QtgmcUltra
        MaxOutputWidth                    = $script:MaxOutputWidth
        MaxOutputHeight                   = $script:MaxOutputHeight
        HdrPolicy                         = $HdrPolicy
        QualityKind                       = Get-SeriesQualityKind
        NvencQualityMode                  = if ($script:IsAv1Nvenc) { $NvencQualityMode } else { '' }
        NvencTune                         = if ($script:IsAv1Nvenc) { $NvencTune } else { '' }
        NvencMultipass                    = if ($script:IsAv1Nvenc) { $NvencMultipass } else { '' }
        NvencRcLookahead                  = if ($script:IsAv1Nvenc) { $NvencRcLookahead } else { 0 }
        NvencSpatialAq                    = if ($script:IsAv1Nvenc) { [bool]$NvencSpatialAq } else { $false }
        NvencTemporalAq                   = if ($script:IsAv1Nvenc) { [bool]$NvencTemporalAq } else { $false }
        NvencAqStrength                   = if ($script:IsAv1Nvenc) { $NvencAqStrength } else { 0 }
        NvencSurfaces                     = if ($script:IsAv1Nvenc) { $NvencSurfaces } else { 0 }
        NvencBframes                      = if ($script:IsAv1Nvenc) { $NvencBframes } else { 0 }
        NvencBRefMode                     = if ($script:IsAv1Nvenc) { $NvencBRefMode } else { '' }
        NvencRcMode                       = if ($script:IsAv1Nvenc) { $NvencRcMode } else { '' }
        GopMode                           = $GopMode
        GopFrames                         = $GopFrames
        GopMinFrames                      = $GopMinFrames
        GopMaxFrames                      = $GopMaxFrames
        SvtParallelismMode                = if ($script:IsLibSvtAv1) { $SvtParallelismMode } else { '' }
        SvtLevelOfParallelism             = if ($script:IsLibSvtAv1) { [int](Get-ObjectPropertyValue (Get-SvtLevelOfParallelismPlan -MaxParallel $SvtAutoMaxParallel) 'Level' $SvtLevelOfParallelism) } else { 0 }
        SvtNvdecInput                     = if ($script:IsLibSvtAv1) { $SvtNvdecInput } else { '' }
        SvtParams                         = $svtParamsText
        SeriesPilotStrategy               = $SeriesPilotStrategy
        SeriesPilotCount                  = $SeriesPilotCount
        SeriesPilotMaxCount               = $SeriesPilotMaxCount
        SeriesPilotConsensusTolerance     = $SeriesPilotConsensusTolerance
        SeriesPilotAbortSpread            = $SeriesPilotAbortSpread
        SeriesHardPilotPercentile         = $SeriesHardPilotPercentile
        SeriesArbitrationPilotPercentile  = $SeriesArbitrationPilotPercentile
        SeriesVideoBitrateToleranceRatio = $SeriesVideoBitrateToleranceRatio
        SeriesDurationToleranceRatio     = $SeriesDurationToleranceRatio
        SeriesSizeToleranceRatio          = $SeriesSizeToleranceRatio
    }
    if ($script:IsLibSvtAv1) {
        $filterSettings = @($sourceContext | ForEach-Object { $_.Filters })
        if ($filterSettings.Count -eq 0) { $filterSettings = @(Get-CurrentGrainFilterSettings) }
        foreach ($settings in $filterSettings) {
            if (-not [string]::IsNullOrWhiteSpace($settings.VideoFilter) -and
                -not (Get-MenuVideoFilterLayout $settings.VideoFilter $settings.InteractiveSelectedFilters)) {
                $identity.CustomFilterGeometryVersion = 1
                break
            }
        }
    }
    if ($script:IsAv1Nvenc) {
        $identity.VmafTsSyncMode = 'nearest'
        $identity.NvencVmafProtocol = 2
    }
    if ($FrameRatePolicy -eq 'Limit30') {
        $identity.FrameRatePolicy = $FrameRatePolicy
    }
    return $identity
}

function Test-SeriesQualityCacheMatches {
    param(
        [Parameter(Mandatory)]$Cache,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Identity
    )

    $cacheSchemaVersion = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Cache 'SchemaVersion' $null)
    if ($null -eq $cacheSchemaVersion -or [int]$cacheSchemaVersion -ne 4) { return $false }
    $cachedFrameRatePolicy = [string](Get-ObjectPropertyValue $Cache 'FrameRatePolicy' '')
    if (-not $Identity.Contains('FrameRatePolicy') -and $cachedFrameRatePolicy -notin @('', 'Preserve')) { return $false }

    foreach ($key in $Identity.Keys) {
        $expected = ConvertTo-SeriesCacheCanonicalValue $Identity[$key]
        $actual = ConvertTo-SeriesCacheCanonicalValue (Get-ObjectPropertyValue $Cache $key $null)
        if ($actual -ne $expected) { return $false }
    }
    return $true
}

function Get-SeriesQualityCachePath {
    param([Parameter(Mandatory)][string]$TargetPath)

    $seasonOutputDir = Get-ParentDirectorySafe $TargetPath
    $seasonLogDir = Join-Path $seasonOutputDir '_abav1_logs'
    return (Join-Path $seasonLogDir 'series-quality-cache.json')
}

function Read-SeriesQualityCache {
    param(
        [Parameter(Mandatory)][string]$CachePath,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Identity
    )

    if (-not (Test-Path -LiteralPath $CachePath -PathType Leaf)) { return $null }
    try {
        $cache = Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Warning "Cache serie illisible ignore : $CachePath ($($_.Exception.Message))"
        return $null
    }

    if (-not (Test-SeriesQualityCacheMatches -Cache $cache -Identity $Identity)) {
        Write-Host "Cache serie invalide pour les parametres courants : $CachePath" -ForegroundColor DarkYellow
        return $null
    }

    $qualityValue = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $cache 'QualityValue' $null)
    if ($null -eq $qualityValue -or $qualityValue -lt 1.0 -or $qualityValue -gt 63.0) {
        Write-Warning "Cache serie ignore : QualityValue invalide dans $CachePath"
        return $null
    }
    if ($script:IsLibSvtAv1 -and $qualityValue -lt $script:SvtMinEncodeCrf) {
        Write-Warning "Cache serie ignore : CRF $qualityValue inferieur au minimum SVT-AV1 de $script:SvtMinEncodeCrf dans $CachePath"
        return $null
    }

    return $cache
}

function Get-SeriesQualityValueFromResult {
    param([Parameter(Mandatory)]$Result)

    $candidates = if ($script:IsAv1Nvenc) {
        @(
            (Get-ObjectPropertyValue $Result 'SelectedNvencCq' $null),
            (Get-ObjectPropertyValue $Result 'SelectedCrf' $null),
            (Get-ObjectPropertyValue $Result 'NvencCq' $null)
        )
    } else {
        @(
            (Get-ObjectPropertyValue $Result 'SelectedCrf' $null),
            (Get-ObjectPropertyValue $Result 'FixedCrf' $null)
        )
    }

    foreach ($candidate in $candidates) {
        $value = ConvertTo-NullableDoubleInvariant $candidate
        if ($null -ne $value -and $value -ge 1.0 -and $value -le 63.0) { return [double]$value }
    }
    return $null
}

function Save-SeriesQualityCache {
    param(
        [Parameter(Mandatory)][string]$CachePath,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Identity,
        [Parameter(Mandatory)][string]$GroupPath,
        [Parameter(Mandatory)][object[]]$PilotJobs,
        [Parameter(Mandatory)][object[]]$PilotResults,
        [Parameter(Mandatory)][double]$QualityValue,
        [Parameter(Mandatory)]$Consensus
    )

    $cacheDir = Get-ParentDirectorySafe $CachePath
    New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null

    $payload = [ordered]@{}
    foreach ($key in $Identity.Keys) { $payload[$key] = $Identity[$key] }
    $payload.CreatedAt = (Get-Date).ToString('o')
    $payload.GroupPath = $GroupPath

    $pilotSources = @($PilotJobs | ForEach-Object { Split-Path ([string](Get-ObjectPropertyValue $_ 'Source' '')) -Leaf }) -join ';'
    $payload.PilotSource = $pilotSources
    $payload.QualityValue = [Math]::Round($QualityValue, 6)
    $payload.AggregationMethod = 'MinimumValidatedPilots'
    $payload.PilotStrategy = $SeriesPilotStrategy
    $payload.PilotCount = $Consensus.PilotCount
    $payload.PilotQualitySpread = $Consensus.QualitySpread
    $payload.PilotConsensusTolerance = $SeriesPilotConsensusTolerance
    $payload.PilotAbortSpread = $SeriesPilotAbortSpread

    $structuredPilotResults = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $PilotResults.Count; $i++) {
        $r = $PilotResults[$i]
        $j = if ($i -lt $PilotJobs.Count) { $PilotJobs[$i] } else { $null }
        $qVal = Get-SeriesQualityValueFromResult -Result $r
        [void]$structuredPilotResults.Add([ordered]@{
            Source              = Split-Path ([string](Get-ObjectPropertyValue $r 'Source' '')) -Leaf
            Target              = Split-Path ([string](Get-ObjectPropertyValue $r 'Target' '')) -Leaf
            Role                = [string](Get-ObjectPropertyValue $j 'SeriesPilotRole' 'Pilot')
            Order               = [int](Get-ObjectPropertyValue $j 'SeriesPilotOrder' ($i + 1))
            RequestedPercentile = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $j 'SeriesPilotPercentile' $null)
            ComplexityValue     = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $j 'SeriesPilotComplexity' $null)
            ComplexitySource    = [string](Get-ObjectPropertyValue $j 'SeriesPilotComplexitySource' '')
            Status              = [string](Get-ObjectPropertyValue $r 'Status' '')
            SelectedQuality     = $qVal
        })
    }
    $payload.PilotResults = $structuredPilotResults

    Set-Content -LiteralPath $CachePath -Value (ConvertTo-Json -InputObject $payload -Depth 8) -Encoding UTF8 -Force
    Write-Host "Cache qualite serie ecrit (Schema 2) : $CachePath" -ForegroundColor DarkGreen
}

function Set-SeriesQualityOverrideOnJob {
    param(
        [Parameter(Mandatory)]$Job,
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][string]$QualityKind,
        [Parameter(Mandatory)][double]$QualityValue,
        [Parameter(Mandatory)][string]$CachePath,
        [Parameter(Mandatory)][string]$GroupPath,
        [AllowEmptyString()][string]$PilotSource = ''
    )

    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesQualityRole' -Value $Role
    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesQualityKind' -Value $QualityKind
    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesQualityValue' -Value $QualityValue
    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesQualityCachePath' -Value $CachePath
    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesGroupPath' -Value $GroupPath
    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesPilotSource' -Value $PilotSource
    Set-ObjectNoteProperty -InputObject $Job -Name 'SeriesQualityReused' -Value $true
}

function Add-SeriesMetadataToResult {
    param(
        [Parameter(Mandatory)]$Result,
        [AllowNull()]$Job
    )

    if ($null -eq $Job) { return $Result }
    foreach ($name in @(
        'SeriesQualityRole','SeriesQualityKind','SeriesQualityValue','SeriesQualityCachePath',
        'SeriesGroupPath','SeriesPilotSource','SeriesQualityReused','SeriesExceptionReason',
        'SeriesPilotRole','SeriesPilotOrder','SeriesPilotPercentile','SeriesPilotComplexity',
        'SeriesPilotComplexitySource','SeriesPilotCount','SeriesPilotQualitySpread',
        'SeriesPilotConsensusStatus','SeriesPilotAggregationMethod'
    )) {
        $value = Get-ObjectPropertyValue $Job $name ''
        Set-ObjectNoteProperty -InputObject $Result -Name $name -Value $value
    }
    return $Result
}

function Test-SeriesVideoBitrateReliable {
    [CmdletBinding()]
    param(
        [AllowNull()]$EpisodeInfo
    )

    if ($null -eq $EpisodeInfo) { return $false }
    $bitrate = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $EpisodeInfo 'VideoBitrate' $null)
    $source = [string](Get-ObjectPropertyValue $EpisodeInfo 'VideoBitrateSource' '')

    if ($null -eq $bitrate -or $bitrate -le 0.0) { return $false }
    return $source -notin @('', 'none', 'container_size_fallback')
}

function Update-SeriesPilotResultsMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$PilotJobs,
        [Parameter(Mandatory)][object[]]$PilotResults
    )

    foreach ($pilotJob in $PilotJobs) {
        $source = [string](Get-ObjectPropertyValue $pilotJob 'Source' '')
        $matchingResults = @(
            $PilotResults | Where-Object {
                [string](Get-ObjectPropertyValue $_ 'Source' '') -eq $source
            }
        )

        foreach ($result in $matchingResults) {
            [void](Add-SeriesMetadataToResult -Result $result -Job $pilotJob)
        }
    }
}

function Add-SeriesSyntheticPilotFailure {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IList]$Failures,
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Reason,
        [string]$PilotRole = ''
    )

    $alreadyRegistered = @(
        $Failures | Where-Object {
            $existingSource = [string](Get-ObjectPropertyValue $_ 'Source' '')
            $existingStatus = [string](Get-ObjectPropertyValue $_ 'Status' '')
            $existingSource -eq $Source -and $existingStatus -eq 'Failed'
        }
    ).Count -gt 0

    if ($alreadyRegistered) { return }

    [void]$Failures.Add([pscustomobject]@{
        Status              = 'Failed'
        Source              = $Source
        Error               = $Reason
        SeriesFailureReason = $Reason
        SeriesPilotRole     = $PilotRole
    })
}

function Get-SeriesEpisodeInfo {
    param([Parameter(Mandatory)]$Job)

    $sourcePath = [string](Get-ObjectPropertyValue $Job 'Source' '')
    $sourceItem = Get-Item -LiteralPath $sourcePath -ErrorAction Stop
    $probe = Get-FFprobeJsonCached -Path $sourcePath
    Set-ObjectNoteProperty -InputObject $Job -Name 'SourceProbeJson' -Value $probe
    $streams = @(Get-ObjectPropertyValue $probe 'streams' @())
    $video = @($streams | Where-Object {
        (Get-ObjectPropertyValue $_ 'codec_type' '') -eq 'video' -and
        [int](Get-ObjectPropertyValue (Get-ObjectPropertyValue $_ 'disposition' $null) 'attached_pic' 0) -eq 0
    } | Select-Object -First 1)
    if ($video.Count -eq 0) { throw "Aucun stream video principal pour analyse serie : $sourcePath" }

    $mainVideo = $video[0]
    $format = Get-ObjectPropertyValue $probe 'format' $null
    $durationInfo = Get-VideoDurationInfo -Stream $mainVideo -Format $format
    $durationSeconds = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $durationInfo 'Seconds' $null)
    if ($null -eq $durationSeconds -or $durationSeconds -le 0.0) {
        throw "Duree video indisponible pour analyse serie : $sourcePath"
    }

    $hdrInfo = Get-VideoDynamicRangeInfo -VideoStream $mainVideo
    $width = [int](Get-ObjectPropertyValue $mainVideo 'width' 0)
    $height = [int](Get-ObjectPropertyValue $mainVideo 'height' 0)
    $sar = [string](Get-ObjectPropertyValue $mainVideo 'sample_aspect_ratio' '1:1')
    $avgFrameRateText = [string](Get-ObjectPropertyValue $mainVideo 'avg_frame_rate' '')
    $fpsValue = ConvertTo-SeriesFrameRate -Value $avgFrameRateText
    if ($null -eq $fpsValue -or $fpsValue -le 0.0) {
        $rFrameRateText = [string](Get-ObjectPropertyValue $mainVideo 'r_frame_rate' '')
        $fpsValue = ConvertTo-SeriesFrameRate -Value $rFrameRateText
    }
    $fpsText = if ($null -ne $fpsValue) { $fpsValue.ToString([System.Globalization.CultureInfo]::InvariantCulture) } else { $avgFrameRateText }
    $codec = ConvertTo-LowerText (Get-ObjectPropertyValue $mainVideo 'codec_name' '')
    $hdrSignature = ('hdr={0};trc={1};pri={2};csp={3}' -f [bool]$hdrInfo.IsHdr,$hdrInfo.Transfer,$hdrInfo.Primaries,$hdrInfo.ColorSpace)
    $signature = ('codec={0};size={1}x{2};sar={3};fps={4};{5}' -f $codec,$width,$height,$sar,$fpsText,$hdrSignature)

    $bitrateEstimate = Get-SeriesVideoBitrateEstimate -Probe $probe -VideoStream $mainVideo -DurationSeconds $durationSeconds -SizeBytes ([double]$sourceItem.Length)
    $videoBitrate = ConvertTo-NullableDoubleInvariant $bitrateEstimate.Value
    $videoBitrateSource = [string]$bitrateEstimate.Source

    $bitrateReliabilityProbe = [pscustomobject]@{
        VideoBitrate       = $videoBitrate
        VideoBitrateSource = $videoBitrateSource
    }
    $bitrateReliable = Test-SeriesVideoBitrateReliable -EpisodeInfo $bitrateReliabilityProbe

    $bpp = $null
    if ($bitrateReliable -and $null -ne $videoBitrate -and $videoBitrate -gt 0.0 -and $width -gt 0 -and $height -gt 0 -and $null -ne $fpsValue -and $fpsValue -gt 0.0) {
        $bpp = [double]$videoBitrate / ([double]$width * [double]$height * [double]$fpsValue)
    }

    $complexityValue = $null
    $complexitySource = ''
    if ($null -ne $bpp -and $bpp -gt 0.0 -and -not [double]::IsNaN($bpp) -and -not [double]::IsInfinity($bpp)) {
        $complexityValue = [double]$bpp
        $complexitySource = 'BitsPerPixelPerFrame'
    } elseif ($bitrateReliable -and $null -ne $videoBitrate -and $videoBitrate -gt 0.0) {
        $complexityValue = [double]$videoBitrate
        $complexitySource = 'VideoBitrate'
    } elseif ($durationSeconds -gt 0.0) {
        $complexityValue = ([double]$sourceItem.Length * 8.0) / [double]$durationSeconds
        $complexitySource = 'ContainerBitsPerSecond'
    } else {
        $complexityValue = [double]$sourceItem.Length
        $complexitySource = 'ContainerSize'
    }

    return [pscustomobject]@{
        Job                  = $Job
        Source               = $sourcePath
        ParentPath           = [System.IO.Path]::GetDirectoryName($sourcePath)
        DurationSeconds      = [double]$durationSeconds
        SizeBytes            = [double]$sourceItem.Length
        Signature            = $signature
        DurationSource       = [string](Get-ObjectPropertyValue $durationInfo 'Source' '')
        VideoBitrate         = $videoBitrate
        VideoBitrateSource   = $videoBitrateSource
        BitsPerPixelPerFrame = $bpp
        Width                = $width
        Height               = $height
        FpsValue             = $fpsValue
        ComplexityValue      = $complexityValue
        ComplexitySource     = $complexitySource
    }
}

function Test-SeriesPilotExecutionEligible {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Job,

        [Parameter(Mandatory)]
        [bool]$OverwriteEnabled,

        [Parameter(Mandatory)]
        [bool]$ValidateExistingEnabled
    )

    $source = [string](Get-ObjectPropertyValue $Job 'Source' '')
    $target = [string](Get-ObjectPropertyValue $Job 'Target' '')

    if ([string]::IsNullOrWhiteSpace($source)) {
        return [pscustomobject]@{
            Eligible = $false
            Reason   = 'source pilote absente'
        }
    }

    if ([string]::IsNullOrWhiteSpace($target)) {
        return [pscustomobject]@{
            Eligible = $false
            Reason   = 'cible pilote absente'
        }
    }

    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        return [pscustomobject]@{
            Eligible = $false
            Reason   = 'source pilote introuvable'
        }
    }

    $targetExists = Test-Path -LiteralPath $target -PathType Leaf

    if (-not $targetExists) {
        return [pscustomobject]@{
            Eligible = $true
            Reason   = ''
        }
    }

    if ($OverwriteEnabled) {
        return [pscustomobject]@{
            Eligible = $true
            Reason   = 'sortie existante mais Overwrite actif'
        }
    }

    if ($ValidateExistingEnabled) {
        return [pscustomobject]@{
            Eligible = $false
            Reason   = 'sortie existante : validation sans nouvel encodage'
        }
    }

    return [pscustomobject]@{
        Eligible = $false
        Reason   = 'sortie existante et Overwrite desactive'
    }
}

function Select-SeriesQualityPilots {
    param(
        [Parameter(Mandatory)][object[]]$EligibleInfos,
        [string]$Strategy = $SeriesPilotStrategy,
        [int]$Count = $SeriesPilotCount,
        [int]$MaxCount = $SeriesPilotMaxCount,
        [double]$HardPercentile = $SeriesHardPilotPercentile,
        [double]$ArbitrationPercentile = $SeriesArbitrationPilotPercentile
    )

    $executableCandidates = [System.Collections.Generic.List[object]]::new()
    $excludedCandidates   = [System.Collections.Generic.List[object]]::new()

    foreach ($candidate in $EligibleInfos) {
        $job = Get-ObjectPropertyValue $candidate 'Job' $candidate

        $eligibility = Test-SeriesPilotExecutionEligible `
            -Job $job `
            -OverwriteEnabled ([bool]$script:Overwrite) `
            -ValidateExistingEnabled ([bool]$script:ValidateExisting)

        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotEligible' -Value ([bool]$eligibility.Eligible)
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotExclusionReason' -Value ([string]$eligibility.Reason)

        if ($eligibility.Eligible) {
            [void]$executableCandidates.Add($candidate)
        } else {
            [void]$excludedCandidates.Add([pscustomobject]@{
                Source = Get-ObjectPropertyValue $candidate 'Source' ''
                Target = Get-ObjectPropertyValue $job 'Target' ''
                Reason = $eligibility.Reason
            })
            Write-Host ("Pilote ignore : {0} -- {1}" -f (Split-Path ([string](Get-ObjectPropertyValue $candidate 'Source' '')) -Leaf), $eligibility.Reason) -ForegroundColor Yellow
        }
    }

    $sorted = @($executableCandidates | Sort-Object `
        @{ Expression = { ConvertTo-NullableDoubleInvariant $_.ComplexityValue }; Ascending = $true }, `
        @{ Expression = { ([string]$_.Source).ToUpperInvariant() }; Ascending = $true })

    $totalCount = $sorted.Count

    $requiredInitialCount = if ($Strategy -eq 'Single') { 1 } elseif ($Strategy -eq 'Fixed') { [Math]::Min($Count, $MaxCount) } else { [Math]::Min(2, $MaxCount) }

    if ($totalCount -lt $requiredInitialCount) {
        Write-Warning ("nombre insuffisant de pilotes executables ({0}/{1})" -f $totalCount, $requiredInitialCount)
        return [pscustomobject]@{
            InitialPilots    = @()
            ArbitrationPilot = $null
            SelectionDetails = @()
            Reason           = 'nombre insuffisant de pilotes executables'
        }
    }

    function Get-IndexForPercentile {
        param([double]$P)
        return [int][Math]::Round(($totalCount - 1) * $P, [System.MidpointRounding]::AwayFromZero)
    }

    function Find-ClosestUnusedIndex {
        param([int]$TargetIndex, [System.Collections.Generic.HashSet[int]]$UsedSet)
        if (-not $UsedSet.Contains($TargetIndex)) { return $TargetIndex }
        $offset = 1
        while ($true) {
            $up = $TargetIndex + $offset
            $down = $TargetIndex - $offset
            if ($up -lt $totalCount -and -not $UsedSet.Contains($up)) { return $up }
            if ($down -ge 0 -and -not $UsedSet.Contains($down)) { return $down }
            $offset++
            if ($offset -gt $totalCount) { break }
        }
        return $TargetIndex
    }

    $usedIndices = [System.Collections.Generic.HashSet[int]]::new()
    $initialPilots = [System.Collections.Generic.List[object]]::new()
    $selectionDetails = [System.Collections.Generic.List[object]]::new()
    $arbitrationPilotJob = $null

    if ($Strategy -eq 'Single') {
        $idealIdx = Get-IndexForPercentile 0.50
        $idx = Find-ClosestUnusedIndex -TargetIndex $idealIdx -UsedSet $usedIndices
        [void]$usedIndices.Add($idx)
        $info = $sorted[$idx]
        if ($idx -ne $idealIdx) {
            Write-Host ("Pilote de remplacement : {0} -- percentile proche de 50 (index {1} au lieu de {2})" -f (Split-Path ([string]$info.Source) -Leaf), $idx, $idealIdx) -ForegroundColor Cyan
        }
        Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesQualityRole' -Value 'Pilot'
        Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotRole' -Value 'Representative'
        Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotOrder' -Value 1
        Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotPercentile' -Value 0.50
        Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotComplexity' -Value $info.ComplexityValue
        Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotComplexitySource' -Value $info.ComplexitySource
        [void]$initialPilots.Add($info.Job)
        [void]$selectionDetails.Add([pscustomobject]@{ Role = 'Representative'; Order = 1; Percentile = 0.50; RequestedPercentile = 0.50; ResolvedIndex = $idx; Source = $info.Source })
    }
    elseif ($Strategy -eq 'Adaptive') {
        $initialPilotCount = [Math]::Min(2, [Math]::Min($MaxCount, $totalCount))

        if ($initialPilotCount -ge 1) {
            $idealIdx = Get-IndexForPercentile 0.50
            $idx1 = Find-ClosestUnusedIndex -TargetIndex $idealIdx -UsedSet $usedIndices
            [void]$usedIndices.Add($idx1)
            $info1 = $sorted[$idx1]
            if ($idx1 -ne $idealIdx) {
                Write-Host ("Pilote de remplacement : {0} -- percentile proche de 50 (index {1} au lieu de {2})" -f (Split-Path ([string]$info1.Source) -Leaf), $idx1, $idealIdx) -ForegroundColor Cyan
            }
            Set-ObjectNoteProperty -InputObject $info1.Job -Name 'SeriesQualityRole' -Value 'Pilot'
            Set-ObjectNoteProperty -InputObject $info1.Job -Name 'SeriesPilotRole' -Value 'Representative'
            Set-ObjectNoteProperty -InputObject $info1.Job -Name 'SeriesPilotOrder' -Value 1
            Set-ObjectNoteProperty -InputObject $info1.Job -Name 'SeriesPilotPercentile' -Value 0.50
            Set-ObjectNoteProperty -InputObject $info1.Job -Name 'SeriesPilotComplexity' -Value $info1.ComplexityValue
            Set-ObjectNoteProperty -InputObject $info1.Job -Name 'SeriesPilotComplexitySource' -Value $info1.ComplexitySource
            [void]$initialPilots.Add($info1.Job)
            [void]$selectionDetails.Add([pscustomobject]@{ Role = 'Representative'; Order = 1; Percentile = 0.50; RequestedPercentile = 0.50; ResolvedIndex = $idx1; Source = $info1.Source })
        }

        if ($initialPilotCount -ge 2) {
            $idealIdx = Get-IndexForPercentile $HardPercentile
            $idx2 = Find-ClosestUnusedIndex -TargetIndex $idealIdx -UsedSet $usedIndices
            [void]$usedIndices.Add($idx2)
            $info2 = $sorted[$idx2]
            if ($idx2 -ne $idealIdx) {
                Write-Host ("Pilote de remplacement : {0} -- percentile proche de {1} (index {2} au lieu de {3})" -f (Split-Path ([string]$info2.Source) -Leaf), ([int]($HardPercentile*100)), $idx2, $idealIdx) -ForegroundColor Cyan
            }
            Set-ObjectNoteProperty -InputObject $info2.Job -Name 'SeriesQualityRole' -Value 'Pilot'
            Set-ObjectNoteProperty -InputObject $info2.Job -Name 'SeriesPilotRole' -Value 'HighComplexity'
            Set-ObjectNoteProperty -InputObject $info2.Job -Name 'SeriesPilotOrder' -Value 2
            Set-ObjectNoteProperty -InputObject $info2.Job -Name 'SeriesPilotPercentile' -Value $HardPercentile
            Set-ObjectNoteProperty -InputObject $info2.Job -Name 'SeriesPilotComplexity' -Value $info2.ComplexityValue
            Set-ObjectNoteProperty -InputObject $info2.Job -Name 'SeriesPilotComplexitySource' -Value $info2.ComplexitySource
            [void]$initialPilots.Add($info2.Job)
            [void]$selectionDetails.Add([pscustomobject]@{ Role = 'HighComplexity'; Order = 2; Percentile = $HardPercentile; RequestedPercentile = $HardPercentile; ResolvedIndex = $idx2; Source = $info2.Source })
        }

        if ($MaxCount -ge 3 -and $totalCount -ge 3) {
            $idealIdx = Get-IndexForPercentile $ArbitrationPercentile
            $idx3 = Find-ClosestUnusedIndex -TargetIndex $idealIdx -UsedSet $usedIndices
            [void]$usedIndices.Add($idx3)
            $info3 = $sorted[$idx3]
            if ($idx3 -ne $idealIdx) {
                Write-Host ("Pilote de remplacement d'arbitrage : {0} -- percentile proche de {1} (index {2} au lieu de {3})" -f (Split-Path ([string]$info3.Source) -Leaf), ([int]($ArbitrationPercentile*100)), $idx3, $idealIdx) -ForegroundColor Cyan
            }
            Set-ObjectNoteProperty -InputObject $info3.Job -Name 'SeriesArbitrationCandidate' -Value $true
            Set-ObjectNoteProperty -InputObject $info3.Job -Name 'SeriesArbitrationPercentile' -Value $ArbitrationPercentile
            Set-ObjectNoteProperty -InputObject $info3.Job -Name 'SeriesPilotComplexity' -Value $info3.ComplexityValue
            Set-ObjectNoteProperty -InputObject $info3.Job -Name 'SeriesPilotComplexitySource' -Value $info3.ComplexitySource
            $arbitrationPilotJob = $info3.Job
            [void]$selectionDetails.Add([pscustomobject]@{ Role = 'ArbitrationCandidate'; Order = 3; Percentile = $ArbitrationPercentile; RequestedPercentile = $ArbitrationPercentile; ResolvedIndex = $idx3; Source = $info3.Source })
        }
    }
    else {
        # Fixed strategy
        $pilotCountToSelect = [Math]::Min($Count, [Math]::Min($MaxCount, $totalCount))
        for ($i = 0; $i -lt $pilotCountToSelect; $i++) {
            $p = if ($pilotCountToSelect -le 1) { 0.50 } else { $i / ($pilotCountToSelect - 1) }
            $idealIdx = Get-IndexForPercentile $p
            $idx = Find-ClosestUnusedIndex -TargetIndex $idealIdx -UsedSet $usedIndices
            [void]$usedIndices.Add($idx)
            $info = $sorted[$idx]
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesQualityRole' -Value 'Pilot'
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotRole' -Value "FixedPilot_$($i+1)"
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotOrder' -Value ($i + 1)
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotPercentile' -Value $p
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotComplexity' -Value $info.ComplexityValue
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotComplexitySource' -Value $info.ComplexitySource
            [void]$initialPilots.Add($info.Job)
            [void]$selectionDetails.Add([pscustomobject]@{ Role = "FixedPilot_$($i+1)"; Order = ($i + 1); Percentile = $p; RequestedPercentile = $p; ResolvedIndex = $idx; Source = $info.Source })
        }
    }

    return [pscustomobject]@{
        InitialPilots    = @($initialPilots)
        ArbitrationPilot = $arbitrationPilotJob
        SelectionDetails = @($selectionDetails)
    }
}

function Resolve-SeriesQualityPilotConsensus {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$PilotResults,
        [AllowEmptyCollection()][object[]]$ExpectedPilotJobs = @(),
        [int]$ExpectedCount = 2,
        [string]$Strategy = $SeriesPilotStrategy,
        [double]$ConsensusTolerance = $SeriesPilotConsensusTolerance,
        [double]$AbortSpread = $SeriesPilotAbortSpread,
        [bool]$HasArbitrationAvailable = $false
    )

    $resultsArray = @($PilotResults)
    if ($resultsArray.Count -ne $ExpectedCount) {
        return [pscustomobject]@{
            Status           = 'RejectedPilotFailure'
            QualityValue     = $null
            MinimumQuality   = $null
            MaximumQuality   = $null
            QualitySpread    = $null
            PilotCount       = $resultsArray.Count
            NeedsArbitration = $false
            ReuseAllowed     = $false
            Reason           = "resultat pilote manquant ou surnumeraire : $($resultsArray.Count)/$ExpectedCount"
            PilotResults     = $resultsArray
        }
    }

    $receivedSourcesSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($res in $resultsArray) {
        $receivedSource = [string](Get-ObjectPropertyValue $res 'Source' '')
        if ([string]::IsNullOrWhiteSpace($receivedSource)) {
            return [pscustomobject]@{
                Status           = 'RejectedPilotFailure'
                QualityValue     = $null
                MinimumQuality   = $null
                MaximumQuality   = $null
                QualitySpread    = $null
                PilotCount       = $resultsArray.Count
                NeedsArbitration = $false
                ReuseAllowed     = $false
                Reason           = 'resultat pilote sans source'
                PilotResults     = $resultsArray
            }
        }

        if (-not $receivedSourcesSet.Add($receivedSource)) {
            return [pscustomobject]@{
                Status           = 'RejectedPilotFailure'
                QualityValue     = $null
                MinimumQuality   = $null
                MaximumQuality   = $null
                QualitySpread    = $null
                PilotCount       = $resultsArray.Count
                NeedsArbitration = $false
                ReuseAllowed     = $false
                Reason           = 'source pilote en double detectee'
                PilotResults     = $resultsArray
            }
        }
    }

    if ($ExpectedPilotJobs.Count -gt 0) {
        $expectedSourcesSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($pj in $ExpectedPilotJobs) {
            $src = [string](Get-ObjectPropertyValue $pj 'Source' '')
            if (-not [string]::IsNullOrWhiteSpace($src)) { [void]$expectedSourcesSet.Add($src) }
        }

        foreach ($receivedSource in $receivedSourcesSet) {
            if (-not $expectedSourcesSet.Contains($receivedSource)) {
                return [pscustomobject]@{
                    Status           = 'RejectedPilotFailure'
                    QualityValue     = $null
                    MinimumQuality   = $null
                    MaximumQuality   = $null
                    QualitySpread    = $null
                    PilotCount       = $resultsArray.Count
                    NeedsArbitration = $false
                    ReuseAllowed     = $false
                    Reason           = "source pilote inattendue : $receivedSource"
                    PilotResults     = $resultsArray
                }
            }
        }

        foreach ($expectedSource in $expectedSourcesSet) {
            if (-not $receivedSourcesSet.Contains($expectedSource)) {
                return [pscustomobject]@{
                    Status           = 'RejectedPilotFailure'
                    QualityValue     = $null
                    MinimumQuality   = $null
                    MaximumQuality   = $null
                    QualitySpread    = $null
                    PilotCount       = $resultsArray.Count
                    NeedsArbitration = $false
                    ReuseAllowed     = $false
                    Reason           = "resultat pilote attendu absent : $expectedSource"
                    PilotResults     = $resultsArray
                }
            }
        }
    }

    $qualities = [System.Collections.Generic.List[double]]::new()
    foreach ($res in $resultsArray) {
        $status = [string](Get-ObjectPropertyValue $res 'Status' '')
        if ($status -ne 'Encoded') {
            return [pscustomobject]@{
                Status           = 'RejectedPilotFailure'
                QualityValue     = $null
                MinimumQuality   = $null
                MaximumQuality   = $null
                QualitySpread    = $null
                PilotCount       = $resultsArray.Count
                NeedsArbitration = $false
                ReuseAllowed     = $false
                Reason           = "statut pilote invalide : $status"
                PilotResults     = $resultsArray
            }
        }

        $qv = ConvertTo-NullableDoubleInvariant (Get-SeriesQualityValueFromResult -Result $res)
        if ($null -eq $qv -or [double]::IsNaN($qv) -or [double]::IsInfinity($qv) -or $qv -lt 1.0 -or $qv -gt 63.0) {
            return [pscustomobject]@{
                Status           = 'RejectedPilotFailure'
                QualityValue     = $null
                MinimumQuality   = $null
                MaximumQuality   = $null
                QualitySpread    = $null
                PilotCount       = $resultsArray.Count
                NeedsArbitration = $false
                ReuseAllowed     = $false
                Reason           = "qualite pilote invalide : $qv"
                PilotResults     = $resultsArray
            }
        }
        [void]$qualities.Add([double]$qv)
    }

    $minQ = ($qualities | Measure-Object -Minimum).Minimum
    $maxQ = ($qualities | Measure-Object -Maximum).Maximum
    $spread = $maxQ - $minQ

    if ($ExpectedCount -le 1 -or $Strategy -eq 'Single') {
        return [pscustomobject]@{
            Status           = 'AcceptedInitial'
            QualityValue     = [double]$minQ
            MinimumQuality   = [double]$minQ
            MaximumQuality   = [double]$maxQ
            QualitySpread    = [double]$spread
            PilotCount       = $qualities.Count
            NeedsArbitration = $false
            ReuseAllowed     = $true
            Reason           = ''
            PilotResults     = $resultsArray
        }
    }

    if ($ExpectedCount -eq 2 -and $Strategy -eq 'Adaptive') {
        if ($spread -le $ConsensusTolerance) {
            return [pscustomobject]@{
                Status           = 'AcceptedInitial'
                QualityValue     = [double]$minQ
                MinimumQuality   = [double]$minQ
                MaximumQuality   = [double]$maxQ
                QualitySpread    = [double]$spread
                PilotCount       = $qualities.Count
                NeedsArbitration = $false
                ReuseAllowed     = $true
                Reason           = ''
                PilotResults     = $resultsArray
            }
        } else {
            if ($HasArbitrationAvailable) {
                return [pscustomobject]@{
                    Status           = 'PendingArbitration'
                    QualityValue     = $null
                    MinimumQuality   = [double]$minQ
                    MaximumQuality   = [double]$maxQ
                    QualitySpread    = [double]$spread
                    PilotCount       = $qualities.Count
                    NeedsArbitration = $true
                    ReuseAllowed     = $false
                    Reason           = 'dispersion initiale > tolerance'
                    PilotResults     = $resultsArray
                }
            } else {
                return [pscustomobject]@{
                    Status           = 'RejectedHeterogeneous'
                    QualityValue     = $null
                    MinimumQuality   = [double]$minQ
                    MaximumQuality   = [double]$maxQ
                    QualitySpread    = [double]$spread
                    PilotCount       = $qualities.Count
                    NeedsArbitration = $false
                    ReuseAllowed     = $false
                    Reason           = 'arbitrage requis mais aucun troisieme pilote disponible'
                    PilotResults     = $resultsArray
                }
            }
        }
    }

    if ($spread -le $AbortSpread) {
        $statusText = if ($ExpectedCount -ge 3 -and $Strategy -eq 'Adaptive') { 'AcceptedAfterArbitration' } else { 'AcceptedInitial' }
        return [pscustomobject]@{
            Status           = $statusText
            QualityValue     = [double]$minQ
            MinimumQuality   = [double]$minQ
            MaximumQuality   = [double]$maxQ
            QualitySpread    = [double]$spread
            PilotCount       = $qualities.Count
            NeedsArbitration = $false
            ReuseAllowed     = $true
            Reason           = ''
            PilotResults     = $resultsArray
        }
    } else {
        return [pscustomobject]@{
            Status           = 'RejectedHeterogeneous'
            QualityValue     = $null
            MinimumQuality   = $null
            MaximumQuality   = $null
            QualitySpread    = [double]$spread
            PilotCount       = $qualities.Count
            NeedsArbitration = $false
            ReuseAllowed     = $false
            Reason           = 'dispersion qualite pilotes trop elevee'
            PilotResults     = $resultsArray
        }
    }
}

function Initialize-SeriesQualityReusePlan {
    param([Parameter(Mandatory)][object[]]$JobList)

    foreach ($job in $JobList) {
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesQualityRole' -Value 'NormalVmaf'
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesQualityKind' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesQualityValue' -Value $null
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesQualityCachePath' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesGroupPath' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotSource' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesQualityReused' -Value $false
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesExceptionReason' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotCompleted' -Value $false
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotRole' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotOrder' -Value 0
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotPercentile' -Value $null
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotComplexity' -Value $null
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotComplexitySource' -Value ''
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotCount' -Value 0
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotQualitySpread' -Value $null
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotConsensusStatus' -Value 'NotApplicable'
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotAggregationMethod' -Value ''
    }

    if ($SeriesQualityReuse -ne 'Auto' -or $script:UseFixedCrf) {
        return [pscustomobject]@{ Enabled = $false; PilotGroups = @(); PilotJobs = @(); Jobs = $JobList }
    }

    Write-Host ''
    Write-Host ("Analyse reutilisation qualite serie (Strategy={0}) : minEpisodes={1}, duree=±{2:P0}, debit=±{3:P0}, tol={4}, abort={5}" -f `
        $SeriesPilotStrategy,$SeriesMinEpisodes,$SeriesDurationToleranceRatio,$SeriesVideoBitrateToleranceRatio,$SeriesPilotConsensusTolerance,$SeriesPilotAbortSpread) -ForegroundColor Cyan

    $pilotGroups = [System.Collections.Generic.List[object]]::new()
    $allPilotJobs = [System.Collections.Generic.List[object]]::new()
    $groups = @($JobList | Group-Object { [System.IO.Path]::GetDirectoryName([string](Get-ObjectPropertyValue $_ 'Source' '')) } | Sort-Object Name)

    foreach ($group in $groups) {
        $groupJobs = @($group.Group)
        if ($groupJobs.Count -lt $SeriesMinEpisodes) { continue }

        $infos = [System.Collections.Generic.List[object]]::new()
        foreach ($job in $groupJobs) {
            try {
                [void]$infos.Add((Get-SeriesEpisodeInfo -Job $job))
            } catch {
                Set-ObjectNoteProperty -InputObject $job -Name 'SeriesExceptionReason' -Value 'metadonnees video insuffisantes'
                Write-Warning $_.Exception.Message
            }
        }
        if ($infos.Count -lt $SeriesMinEpisodes) { continue }

        $signatureGroups = @($infos | Group-Object Signature | Sort-Object Count -Descending)
        $mainSignatureGroup = $signatureGroups | Select-Object -First 1
        $signatureInfos = @($mainSignatureGroup.Group)

        $sigSources = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($info in $signatureInfos) { [void]$sigSources.Add([string]$info.Source) }
        foreach ($info in $infos) {
            if (-not $sigSources.Contains([string]$info.Source)) {
                Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesExceptionReason' -Value 'signature video differente'
            }
        }

        if ($signatureInfos.Count -lt $SeriesMinEpisodes) {
            Write-Host ("Serie ignoree ({0}) : signature majoritaire insuffisante ({1}/{2})." -f $group.Name,$signatureInfos.Count,$SeriesMinEpisodes) -ForegroundColor DarkYellow
            continue
        }

        $medianDuration = Get-MedianDouble -Values @($signatureInfos | ForEach-Object { $_.DurationSeconds })
        if ($null -eq $medianDuration -or $medianDuration -le 0.0) { continue }

        $validBitrateInfos = @($signatureInfos | Where-Object { Test-SeriesVideoBitrateReliable -EpisodeInfo $_ })
        $hasReliableBitrate = ($validBitrateInfos.Count -eq $signatureInfos.Count)
        $medianBitrate = if ($hasReliableBitrate) { Get-MedianDouble -Values @($validBitrateInfos | ForEach-Object { $_.VideoBitrate }) } else { $null }
        $medianSize = Get-MedianDouble -Values @($signatureInfos | ForEach-Object { $_.SizeBytes })

        $similarInfos = @($signatureInfos | Where-Object {
            $durationDiffRatio = [Math]::Abs(([double]$_.DurationSeconds - [double]$medianDuration) / [double]$medianDuration)
            $durationOk = ($durationDiffRatio -le $SeriesDurationToleranceRatio)
            if (-not $durationOk) {
                Set-ObjectNoteProperty -InputObject $_.Job -Name 'SeriesExceptionReason' -Value 'duree hors seuil saison'
                return $false
            }

            if ($hasReliableBitrate -and $null -ne $medianBitrate -and $medianBitrate -gt 0.0) {
                $bitrateDiffRatio = [Math]::Abs(([double]$_.VideoBitrate - [double]$medianBitrate) / [double]$medianBitrate)
                $bitrateOk = ($bitrateDiffRatio -le $SeriesVideoBitrateToleranceRatio)
                if (-not $bitrateOk) {
                    Set-ObjectNoteProperty -InputObject $_.Job -Name 'SeriesExceptionReason' -Value 'debit video hors seuil saison'
                    return $false
                }
            } else {
                if ($null -eq $medianSize -or $medianSize -le 0.0) { return $false }
                $sizeDiffRatio = [Math]::Abs(([double]$_.SizeBytes - [double]$medianSize) / [double]$medianSize)
                $sizeOk = ($sizeDiffRatio -le $SeriesSizeToleranceRatio)
                if (-not $sizeOk) {
                    Set-ObjectNoteProperty -InputObject $_.Job -Name 'SeriesExceptionReason' -Value 'taille conteneur hors seuil de secours'
                    return $false
                }
            }
            return $true
        })

        if ($similarInfos.Count -lt $SeriesMinEpisodes) {
            Write-Host ("Serie ignoree ({0}) : episodes similaires insuffisants ({1}/{2})." -f $group.Name,$similarInfos.Count,$SeriesMinEpisodes) -ForegroundColor DarkYellow
            continue
        }

        $sampleJob = $similarInfos[0].Job
        $identity = Get-SeriesQualityCacheIdentity -SvtAutoMaxParallel $script:Jobs -GroupPath $group.Name -GroupJobs @($similarInfos | ForEach-Object { $_.Job })
        $cachePath = Get-SeriesQualityCachePath -TargetPath ([string](Get-ObjectPropertyValue $sampleJob 'Target' ''))
        $cache = Read-SeriesQualityCache -CachePath $cachePath -Identity $identity
        $qualityKind = Get-SeriesQualityKind

        if ($null -ne $cache) {
            $qualityValue = [double](ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $cache 'QualityValue' $null))
            foreach ($info in $similarInfos) {
                Set-SeriesQualityOverrideOnJob -Job $info.Job -Role 'ReuseCached' -QualityKind $qualityKind -QualityValue $qualityValue -CachePath $cachePath -GroupPath $group.Name -PilotSource ([string](Get-ObjectPropertyValue $cache 'PilotSource' ''))
                Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotConsensusStatus' -Value 'Cached'
            }
            Write-Host ("Serie {0}: cache V3 reutilise {1}={2} pour {3} episode(s)." -f $group.Name,$qualityKind,(Format-NumberInvariant $qualityValue),$similarInfos.Count) -ForegroundColor Green
            continue
        }

        $selection = Select-SeriesQualityPilots -EligibleInfos $similarInfos -Strategy $SeriesPilotStrategy -Count $SeriesPilotCount -MaxCount $SeriesPilotMaxCount -HardPercentile $SeriesHardPilotPercentile -ArbitrationPercentile $SeriesArbitrationPilotPercentile

        $pilotJobSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($pj in $selection.InitialPilots) {
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesQualityKind' -Value $qualityKind
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesQualityCachePath' -Value $cachePath
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesGroupPath' -Value $group.Name
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesPilotConsensusStatus' -Value 'Pending'
            [void]$allPilotJobs.Add($pj)
            [void]$pilotJobSet.Add([string](Get-ObjectPropertyValue $pj 'Source' ''))
        }

        if ($null -ne $selection.ArbitrationPilot) {
            Set-ObjectNoteProperty -InputObject $selection.ArbitrationPilot -Name 'SeriesQualityKind' -Value $qualityKind
            Set-ObjectNoteProperty -InputObject $selection.ArbitrationPilot -Name 'SeriesQualityCachePath' -Value $cachePath
            Set-ObjectNoteProperty -InputObject $selection.ArbitrationPilot -Name 'SeriesGroupPath' -Value $group.Name
            Set-ObjectNoteProperty -InputObject $selection.ArbitrationPilot -Name 'SeriesPilotConsensusStatus' -Value 'Pending'
            # Note: ArbitrationPilot candidate is NOT added to $pilotJobSet so it stays in $pendingJobs until explicitly triggered
        }

        $pendingJobs = [System.Collections.Generic.List[object]]::new()
        foreach ($info in $similarInfos) {
            $src = [string]$info.Source
            if ($pilotJobSet.Contains($src)) { continue }
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesQualityRole' -Value 'PendingReuse'
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesQualityKind' -Value $qualityKind
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesQualityCachePath' -Value $cachePath
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesGroupPath' -Value $group.Name
            Set-ObjectNoteProperty -InputObject $info.Job -Name 'SeriesPilotConsensusStatus' -Value 'Pending'
            [void]$pendingJobs.Add($info.Job)
        }

        [void]$pilotGroups.Add([pscustomobject]@{
            GroupPath        = $group.Name
            CachePath        = $cachePath
            QualityKind      = $qualityKind
            InitialPilots    = @($selection.InitialPilots)
            ArbitrationPilot = $selection.ArbitrationPilot
            PendingJobs      = @($pendingJobs)
            EligibleJobs     = @($similarInfos | ForEach-Object { $_.Job })
            CacheIdentity    = $identity
            SelectionDetails = $selection.SelectionDetails
        })

        Write-Host ("Serie {0} : {1} episodes eligibles (Strategy={2})." -f $group.Name,$similarInfos.Count,$SeriesPilotStrategy) -ForegroundColor Cyan
        foreach ($detail in $selection.SelectionDetails) {
            $leaf = Split-Path $detail.Source -Leaf
            $pVal = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $detail 'Percentile' (Get-ObjectPropertyValue $detail 'RequestedPercentile' 0.0))
            Write-Host ("  Pilote {0,-14} : {1} - percentile {2:P0}" -f (Get-ObjectPropertyValue $detail 'Role' ''),$leaf,$pVal) -ForegroundColor DarkCyan
        }
    }

    return [pscustomobject]@{
        Enabled     = ($pilotGroups.Count -gt 0)
        PilotGroups = @($pilotGroups)
        PilotJobs   = @($allPilotJobs)
        Jobs        = $JobList
    }
}

function Set-SeriesPendingJobsFromPilot {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$JobList,
        [Parameter(Mandatory)][string]$GroupPath,
        [Parameter(Mandatory)][double]$QualityValue,
        [Parameter(Mandatory)][string]$CachePath,
        [Parameter(Mandatory)][string]$QualityKind,
        [Parameter(Mandatory)][string]$PilotSource,
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)]$Consensus
    )

    foreach ($job in $JobList) {
        if ([string](Get-ObjectPropertyValue $job 'SeriesQualityRole' '') -ne 'PendingReuse') { continue }
        if ([string](Get-ObjectPropertyValue $job 'SeriesGroupPath' '') -ne $GroupPath) { continue }
        Set-SeriesQualityOverrideOnJob -Job $job -Role 'ReuseFromPilots' -QualityKind $QualityKind -QualityValue $QualityValue -CachePath $CachePath -GroupPath $GroupPath -PilotSource $PilotSource
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotConsensusStatus' -Value $Status
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotCount' -Value $Consensus.PilotCount
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotQualitySpread' -Value $Consensus.QualitySpread
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotAggregationMethod' -Value 'MinimumValidatedPilots'
    }
}

function Clear-SeriesPendingJobsForPilot {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$JobList,
        [Parameter(Mandatory)][string]$GroupPath,
        [Parameter(Mandatory)][string]$Reason,
        [Parameter(Mandatory)][string]$Status,
        [AllowNull()]$Consensus = $null
    )

    foreach ($job in $JobList) {
        if ([string](Get-ObjectPropertyValue $job 'SeriesQualityRole' '') -ne 'PendingReuse') { continue }
        if ([string](Get-ObjectPropertyValue $job 'SeriesGroupPath' '') -ne $GroupPath) { continue }
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesQualityRole' -Value 'NormalVmaf'
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesExceptionReason' -Value $Reason
        Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotConsensusStatus' -Value $Status
        if ($null -ne $Consensus) {
            Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotCount' -Value $Consensus.PilotCount
            Set-ObjectNoteProperty -InputObject $job -Name 'SeriesPilotQualitySpread' -Value $Consensus.QualitySpread
        }
    }
}

function Register-SeriesQualityPilotResult {
    param(
        [Parameter(Mandatory)][object[]]$JobList,
        [Parameter(Mandatory)]$PilotJob,
        [Parameter(Mandatory)]$PilotResult,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Results,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Failures,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Identity
    )

    [void](Add-SeriesMetadataToResult -Result $PilotResult -Job $PilotJob)
    $Results.Add($PilotResult) | Out-Null
    Set-ObjectNoteProperty -InputObject $PilotJob -Name 'SeriesPilotCompleted' -Value $true

    if ([string](Get-ObjectPropertyValue $PilotResult 'Status' '') -eq 'Failed') {
        $Failures.Add($PilotResult) | Out-Null
    }
}

function Invoke-SeriesQualityPilotJobs {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$JobList,
        [Parameter(Mandatory)][AllowEmptyCollection()]$PilotJobs,
        [Parameter(Mandatory)][ValidateNotNull()]$PilotReusePlan,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Results,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Failures,
        [Parameter(Mandatory)][int]$Total,
        [int]$MaxParallel = 1,
        [AllowEmptyString()][string]$ScriptPath = ''
    )

    $pilotGroups = @(Get-ObjectPropertyValue $PilotReusePlan 'PilotGroups' @())

    if ($pilotGroups.Count -eq 0) {
        Write-Warning "Aucun groupe multipilote n'a été fourni à l'orchestrateur."
        return
    }

    foreach ($groupObj in $pilotGroups) {
        if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) {
            Write-Warning "Arret MaxFailures avant consensus saisonnier pour le groupe : $($groupObj.GroupPath)"
            Clear-SeriesPendingJobsForPilot -JobList $JobList -GroupPath $groupObj.GroupPath -Reason 'arret MaxFailures avant consensus saisonnier' -Status 'RejectedPilotFailure'
            break
        }

        $groupPath = [string]$groupObj.GroupPath
        $identity = $groupObj.CacheIdentity
        $cachePath = [string]$groupObj.CachePath
        $qualityKind = [string]$groupObj.QualityKind
        $initialPilots = @($groupObj.InitialPilots)
        $arbitrationPilot = $groupObj.ArbitrationPilot
        $pendingJobs = @($groupObj.PendingJobs)

        if ($initialPilots.Count -eq 0) { continue }

        if ($DryRun) {
            Write-Host ''
            Write-Host ("DRY-RUN serie [{0}] : simulation planifiee avec {1} pilote(s) initial(aux)." -f $groupPath,$initialPilots.Count) -ForegroundColor Magenta
            foreach ($pj in $initialPilots) {
                Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesPilotConsensusStatus' -Value 'DryRunPlanned'
                Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesQualityReused' -Value $false
            }
            if ($null -ne $arbitrationPilot) {
                Set-ObjectNoteProperty -InputObject $arbitrationPilot -Name 'SeriesPilotConsensusStatus' -Value 'DryRunPlanned'
                Set-ObjectNoteProperty -InputObject $arbitrationPilot -Name 'SeriesQualityReused' -Value $false
            }
            Clear-SeriesPendingJobsForPilot -JobList $JobList -GroupPath $groupPath -Reason 'simulation DryRun' -Status 'DryRunPlanned'
            continue
        }

        $groupResults = [System.Collections.Generic.List[object]]::new()
        $executedInitialJobs = [System.Collections.Generic.List[object]]::new()
        $parallelSourceValidationFailed = $false

        # Run initial pilots
        $parallelSlots = [Math]::Min([Math]::Max(1, $MaxParallel), $initialPilots.Count)
        if ($parallelSlots -gt 1 -and -not [string]::IsNullOrWhiteSpace($ScriptPath)) {
            Write-Host ''
            Write-Host ("Pilotes qualite serie en parallele ({0}) : {1} pilote(s), {2} slots" -f $groupPath,$initialPilots.Count,$parallelSlots) -ForegroundColor Magenta
            $pilotBySource = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($pj in $initialPilots) {
                $src = [string](Get-ObjectPropertyValue $pj 'Source' '')
                if (-not [string]::IsNullOrWhiteSpace($src)) {
                    $pilotBySource[$src] = $pj
                    [void]$executedInitialJobs.Add($pj)
                }
            }

            $batchResults = @(Invoke-ParallelBatchEncoding -JobList @($initialPilots) -ScriptPath $ScriptPath -MaxParallel $parallelSlots -ExistingFailureCount $Failures.Count)
            $receivedBatchSources = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

            foreach ($batchResult in $batchResults) {
                $src = [string](Get-ObjectPropertyValue $batchResult 'Source' '')

                if ([string]::IsNullOrWhiteSpace($src)) {
                    Add-SeriesSyntheticPilotFailure -Failures $Failures -Source '<source-vide>' -Reason 'resultat pilote sans source' -PilotRole ''
                    $parallelSourceValidationFailed = $true
                    if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) { break }
                    continue
                }

                if (-not $pilotBySource.ContainsKey($src)) {
                    Add-SeriesSyntheticPilotFailure -Failures $Failures -Source $src -Reason 'source pilote inattendue' -PilotRole ''
                    $parallelSourceValidationFailed = $true
                    if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) { break }
                    continue
                }

                if (-not $receivedBatchSources.Add($src)) {
                    $pilotJob = $pilotBySource[$src]
                    $pilotRole = [string](Get-ObjectPropertyValue $pilotJob 'SeriesPilotRole' '')
                    Add-SeriesSyntheticPilotFailure -Failures $Failures -Source $src -Reason 'source pilote en double detectee' -PilotRole $pilotRole
                    $parallelSourceValidationFailed = $true
                    if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) { break }
                    continue
                }

                $pilotJob = $pilotBySource[$src]
                Register-SeriesQualityPilotResult -JobList $JobList -PilotJob $pilotJob -PilotResult $batchResult -Results $Results -Failures $Failures -Identity $identity
                [void]$groupResults.Add($batchResult)

                $status = [string](Get-ObjectPropertyValue $batchResult 'Status' '')
                if ($status -ne 'Encoded' -and $status -ne 'Failed') {
                    $pilotRole = [string](Get-ObjectPropertyValue $pilotJob 'SeriesPilotRole' '')
                    Add-SeriesSyntheticPilotFailure -Failures $Failures -Source $src -Reason "Statut pilote non encodé : $status" -PilotRole $pilotRole
                    if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) { break }
                }
            }

            # Check if any initial pilot failed to return a result
            foreach ($pj in $initialPilots) {
                $src = [string](Get-ObjectPropertyValue $pj 'Source' '')
                $hasResult = @($groupResults | Where-Object { [string]::Equals([string](Get-ObjectPropertyValue $_ 'Source' ''), $src, [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
                if (-not $hasResult) {
                    Add-SeriesSyntheticPilotFailure -Failures $Failures -Source $src -Reason 'resultat pilote manquant' -PilotRole ([string](Get-ObjectPropertyValue $pj 'SeriesPilotRole' ''))
                    if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) { break }
                }
            }
        } else {
            foreach ($pj in $initialPilots) {
                if ($MaxFailures -gt 0 -and $Failures.Count -ge $MaxFailures) { break }
                $source = [string](Get-ObjectPropertyValue $pj 'Source' '')
                $target = [string](Get-ObjectPropertyValue $pj 'Target' '')
                $index = [int](Get-ObjectPropertyValue $pj 'Index' 1)
                $roleName = [string](Get-ObjectPropertyValue $pj 'SeriesPilotRole' 'Pilot')
                Write-Host ''
                Write-Host ("Pilote qualite serie [{0}] [{1}/{2}] ({3}) : {4}" -f $groupPath,$index,$Total,$roleName,(Split-Path $source -Leaf)) -ForegroundColor Magenta

                [void]$executedInitialJobs.Add($pj)
                try {
                    $result = Invoke-EncodingJobWithSeriesOverride -Job $pj -Index $index -Total $Total
                    Register-SeriesQualityPilotResult -JobList $JobList -PilotJob $pj -PilotResult $result -Results $Results -Failures $Failures -Identity $identity
                    [void]$groupResults.Add($result)

                    $status = [string](Get-ObjectPropertyValue $result 'Status' '')
                    if ($status -ne 'Failed' -and $status -ne 'Encoded') {
                        Add-SeriesSyntheticPilotFailure -Failures $Failures -Source $source -Reason "Statut pilote non encodé : $status" -PilotRole $roleName
                    }
                } catch {
                    $err = $_.Exception.Message
                    if ($null -ne $_.InvocationInfo -and -not [string]::IsNullOrWhiteSpace($_.InvocationInfo.PositionMessage)) { $err = "$err`n$($_.InvocationInfo.PositionMessage)" }
                    $failure = Register-EncodeFailure -SourcePath $source -TargetPath $target -ErrorText $err -DisplayLabel "[$index/$Total]"
                    Register-SeriesQualityPilotResult -JobList $JobList -PilotJob $pj -PilotResult $failure -Results $Results -Failures $Failures -Identity $identity
                    [void]$groupResults.Add($failure)
                }
            }
        }

        # Sort groupResults deterministically by SeriesPilotOrder
        $sortedGroupResults = @($groupResults | Sort-Object {
            $src = [string](Get-ObjectPropertyValue $_ 'Source' '')
            $matchingJob = @($executedInitialJobs | Where-Object { [string]::Equals([string](Get-ObjectPropertyValue $_ 'Source' ''), $src, [System.StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
            if ($null -ne $matchingJob) { return [int](Get-ObjectPropertyValue $matchingJob 'SeriesPilotOrder' 99) }
            return 99
        })

        $consensus = if ($parallelSourceValidationFailed) {
            [pscustomobject]@{
                Status           = 'RejectedPilotFailure'
                QualityValue     = $null
                MinimumQuality   = $null
                MaximumQuality   = $null
                QualitySpread    = $null
                PilotCount       = $groupResults.Count
                NeedsArbitration = $false
                ReuseAllowed     = $false
                Reason           = 'validation des sources pilotes paralleles echouee'
                PilotResults     = @($sortedGroupResults)
            }
        } else {
            Resolve-SeriesQualityPilotConsensus -PilotResults $sortedGroupResults -ExpectedPilotJobs $executedInitialJobs -ExpectedCount $initialPilots.Count -Strategy $SeriesPilotStrategy -ConsensusTolerance $SeriesPilotConsensusTolerance -AbortSpread $SeriesPilotAbortSpread -HasArbitrationAvailable ($null -ne $arbitrationPilot)
        }

        if ($consensus.NeedsArbitration) {
            $arbEligibility = if ($null -ne $arbitrationPilot) { Test-SeriesPilotExecutionEligible -Job $arbitrationPilot -OverwriteEnabled ([bool]$script:Overwrite) -ValidateExistingEnabled ([bool]$script:ValidateExisting) } else { [pscustomobject]@{ Eligible = $false; Reason = 'aucun troisieme pilote executable' } }

            if (-not $arbEligibility.Eligible) {
                Write-Warning ("Arbitrage requis mais aucun troisieme pilote executable ({0})." -f $arbEligibility.Reason)
                $consensus = [pscustomobject]@{
                    Status           = 'RejectedHeterogeneous'
                    QualityValue     = $null
                    MinimumQuality   = $null
                    MaximumQuality   = $null
                    QualitySpread    = $consensus.QualitySpread
                    PilotCount       = $consensus.PilotCount
                    NeedsArbitration = $false
                    ReuseAllowed     = $false
                    Reason           = 'arbitrage requis mais aucun troisieme pilote executable'
                    PilotResults     = @($sortedGroupResults)
                }
            } else {
                Write-Host ''
                Write-Host ("Dispersion initiale ({0}) : {1} > tolerance {2}. Lancement du pilote d'arbitrage." -f $groupPath,$consensus.QualitySpread,$SeriesPilotConsensusTolerance) -ForegroundColor Yellow

            $arbPercentile = Get-ObjectPropertyValue $arbitrationPilot 'SeriesArbitrationPercentile' $SeriesArbitrationPilotPercentile
            Set-ObjectNoteProperty -InputObject $arbitrationPilot -Name 'SeriesQualityRole' -Value 'Pilot'
            Set-ObjectNoteProperty -InputObject $arbitrationPilot -Name 'SeriesPilotRole' -Value 'Arbitration'
            Set-ObjectNoteProperty -InputObject $arbitrationPilot -Name 'SeriesPilotOrder' -Value 3
            Set-ObjectNoteProperty -InputObject $arbitrationPilot -Name 'SeriesPilotPercentile' -Value $arbPercentile

            $source = [string](Get-ObjectPropertyValue $arbitrationPilot 'Source' '')
            $target = [string](Get-ObjectPropertyValue $arbitrationPilot 'Target' '')
            $index = [int](Get-ObjectPropertyValue $arbitrationPilot 'Index' 1)

            [void]$executedInitialJobs.Add($arbitrationPilot)
            try {
                $arbResult = Invoke-EncodingJobWithSeriesOverride -Job $arbitrationPilot -Index $index -Total $Total
                Register-SeriesQualityPilotResult -JobList $JobList -PilotJob $arbitrationPilot -PilotResult $arbResult -Results $Results -Failures $Failures -Identity $identity
                [void]$groupResults.Add($arbResult)

                $status = [string](Get-ObjectPropertyValue $arbResult 'Status' '')
                if ($status -ne 'Failed' -and $status -ne 'Encoded') {
                    Add-SeriesSyntheticPilotFailure -Failures $Failures -Source $source -Reason "Statut pilote non encodé : $status" -PilotRole 'Arbitration'
                }
            } catch {
                $err = $_.Exception.Message
                if ($null -ne $_.InvocationInfo -and -not [string]::IsNullOrWhiteSpace($_.InvocationInfo.PositionMessage)) { $err = "$err`n$($_.InvocationInfo.PositionMessage)" }
                $failure = Register-EncodeFailure -SourcePath $source -TargetPath $target -ErrorText $err -DisplayLabel "[$index/$Total]"
                Register-SeriesQualityPilotResult -JobList $JobList -PilotJob $arbitrationPilot -PilotResult $failure -Results $Results -Failures $Failures -Identity $identity
                [void]$groupResults.Add($failure)
            }

            $sortedGroupResults = @($groupResults | Sort-Object {
                $src = [string](Get-ObjectPropertyValue $_ 'Source' '')
                $matchingJob = @($executedInitialJobs | Where-Object { [string]::Equals([string](Get-ObjectPropertyValue $_ 'Source' ''), $src, [System.StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
                if ($null -ne $matchingJob) { return [int](Get-ObjectPropertyValue $matchingJob 'SeriesPilotOrder' 99) }
                return 99
            })

            $expectedPostArbCount = $initialPilots.Count + 1
            $consensus = Resolve-SeriesQualityPilotConsensus -PilotResults $sortedGroupResults -ExpectedPilotJobs $executedInitialJobs -ExpectedCount $expectedPostArbCount -Strategy $SeriesPilotStrategy -ConsensusTolerance $SeriesPilotConsensusTolerance -AbortSpread $SeriesPilotAbortSpread -HasArbitrationAvailable $false
            }
        }

        foreach ($pj in $executedInitialJobs) {
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesPilotConsensusStatus' -Value $consensus.Status
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesPilotCount' -Value $consensus.PilotCount
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesPilotQualitySpread' -Value $consensus.QualitySpread
            Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesPilotAggregationMethod' -Value 'MinimumValidatedPilots'
            $pjRes = @($groupResults | Where-Object { [string](Get-ObjectPropertyValue $_ 'Source' '') -eq [string](Get-ObjectPropertyValue $pj 'Source' '') }) | Select-Object -First 1
            if ($null -ne $pjRes) {
                $pjQ = Get-SeriesQualityValueFromResult -Result $pjRes
                Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesQualityValue' -Value $pjQ
                Set-ObjectNoteProperty -InputObject $pj -Name 'SeriesQualityReused' -Value $false
            }
        }

        Update-SeriesPilotResultsMetadata -PilotJobs @($executedInitialJobs) -PilotResults @($groupResults)

        if ($consensus.ReuseAllowed) {
            $qualityVal = [double]$consensus.QualityValue
            $pilotSources = @($executedInitialJobs | ForEach-Object { Split-Path ([string](Get-ObjectPropertyValue $_ 'Source' '')) -Leaf }) -join ';'
            Save-SeriesQualityCache -CachePath $cachePath -Identity $identity -GroupPath $groupPath -PilotJobs @($executedInitialJobs) -PilotResults $sortedGroupResults -QualityValue $qualityVal -Consensus $consensus
            Set-SeriesPendingJobsFromPilot -JobList $JobList -GroupPath $groupPath -QualityValue $qualityVal -CachePath $cachePath -QualityKind $qualityKind -PilotSource $pilotSources -Status $consensus.Status -Consensus $consensus

            $reuseCount = @($JobList | Where-Object {
                [string](Get-ObjectPropertyValue $_ 'SeriesGroupPath' '') -eq $groupPath -and
                [string](Get-ObjectPropertyValue $_ 'SeriesQualityRole' '') -eq 'ReuseFromPilots'
            }).Count

            Write-Host ("Consensus accepte ({0}) : {1}={2} (dispersion={3}) reutilise pour {4} episode(s)." -f `
                $groupPath,$qualityKind,(Format-NumberInvariant $qualityVal),$consensus.QualitySpread,$reuseCount) -ForegroundColor Green
        } else {
            Clear-SeriesPendingJobsForPilot -JobList $JobList -GroupPath $groupPath -Reason $consensus.Reason -Status $consensus.Status -Consensus $consensus
            Write-Warning ("Reutilisation serie abandonnee pour {0} ({1}) ; les episodes restants effectueront une recherche VMAF individuelle." -f $groupPath,$consensus.Reason)
        }
    }
}


function Invoke-EncodingJobWithSeriesOverride {
    param(
        [Parameter(Mandatory)]$Job,
        [Parameter(Mandatory)][int]$Index,
        [Parameter(Mandatory)][int]$Total
    )

    $sourcePath = [string]$Job.Source
    $filterSnapshot = Get-CurrentGrainFilterSettings
    $oldUseFixedCrf = $script:UseFixedCrf
    $oldUseNvencCq = $script:UseNvencCq
    $oldUseNvencVmafSearch = $script:UseNvencVmafSearch
    $oldFixedCrf = $script:FixedCrf
    $oldNvencCq = $NvencCq
    $oldNvencQualityMode = $NvencQualityMode
    $oldSeriesValidationMinVmaf = $script:_SeriesValidationMinVmaf

    try {
        Set-CurrentGrainFilterSettings -Settings (Get-GrainFilterSettingsForSource -SourcePath $sourcePath)
        $qualityKind = [string](Get-ObjectPropertyValue $Job 'SeriesQualityKind' '')
        $qualityValue = ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Job 'SeriesQualityValue' $null)
        if ($null -eq $qualityValue -or [string]::IsNullOrWhiteSpace($qualityKind)) {
            $result = Invoke-OneAbAv1EncodeWithLocalStaging -SourcePath $sourcePath -TargetPath ([string]$Job.Target) -Index $Index -Total $Total
            return (Add-SeriesMetadataToResult -Result $result -Job $Job)
        }

        # La qualite reutilisee provient de pilotes VMAF : garder leur contrat
        # de validation, avec la compensation effective de l'episode courant.
        $script:_SeriesValidationMinVmaf = [double](Get-EffectiveMinVmafForSource -SourcePath $sourcePath).EffectiveTargetVmaf
        $script:UseFixedCrf = $true
        $script:UseNvencVmafSearch = $false
        if ($qualityKind -eq 'NvencCq') {
            $script:UseNvencCq = $true
            $script:FixedCrf = [double]$qualityValue
            $NvencCq = [int][Math]::Round([double]$qualityValue)
            $NvencQualityMode = 'fixedcq'
        } else {
            $script:UseNvencCq = $false
            $script:FixedCrf = [double]$qualityValue
        }
        $result = Invoke-OneAbAv1EncodeWithLocalStaging -SourcePath $sourcePath -TargetPath ([string]$Job.Target) -Index $Index -Total $Total
        return (Add-SeriesMetadataToResult -Result $result -Job $Job)
    } finally {
        $script:UseFixedCrf = $oldUseFixedCrf
        $script:UseNvencCq = $oldUseNvencCq
        $script:UseNvencVmafSearch = $oldUseNvencVmafSearch
        $script:FixedCrf = $oldFixedCrf
        $NvencCq = $oldNvencCq
        $NvencQualityMode = $oldNvencQualityMode
        $script:_SeriesValidationMinVmaf = $oldSeriesValidationMinVmaf
        Set-CurrentGrainFilterSettings -Settings $filterSnapshot
    }
}

# ── ENCODAGE PARALLELE (2 JOBS SIMULTANES) ───────────────────

function Get-SvtLevelOfParallelismPlan {
    param([Parameter(Mandatory)][int]$MaxParallel)

    if (-not $script:IsLibSvtAv1) {
        return [pscustomobject]@{ Level = $SvtLevelOfParallelism; AutoApplied = $false; Reason = 'encodeur non SVT' }
    }
    if ($SvtParallelismMode -eq 'Manual') {
        return [pscustomobject]@{ Level = $SvtLevelOfParallelism; AutoApplied = $false; Reason = 'mode manuel' }
    }
    if ($SvtLevelOfParallelism -ne 0) {
        return [pscustomobject]@{ Level = $SvtLevelOfParallelism; AutoApplied = $false; Reason = "SvtLevelOfParallelism=$SvtLevelOfParallelism" }
    }
    if ($script:SvtParamsHasLp) {
        return [pscustomobject]@{ Level = $SvtLevelOfParallelism; AutoApplied = $false; Reason = 'SvtParams lp explicite' }
    }
    if ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
        return [pscustomobject]@{ Level = $SvtLevelOfParallelism; AutoApplied = $false; Reason = "VapourSynth=$($script:VapourSynthFilter)" }
    }

    if ($MaxParallel -eq 1) {
        return [pscustomobject]@{ Level = 0; AutoApplied = $true; Reason = 'Jobs=1' }
    }
    if ($MaxParallel -eq 2) {
        return [pscustomobject]@{ Level = 4; AutoApplied = $true; Reason = 'Jobs=2' }
    }

    return [pscustomobject]@{ Level = $SvtLevelOfParallelism; AutoApplied = $false; Reason = "Jobs=$MaxParallel" }
}

function Write-SvtLevelOfParallelismPlan {
    param([Parameter(Mandatory)][object]$Plan)

    if (-not $script:IsLibSvtAv1) { return }
    if ([bool](Get-ObjectPropertyValue $Plan 'AutoApplied' $false)) {
        $reason = [string](Get-ObjectPropertyValue $Plan 'Reason' '')
        if ($reason -eq 'Jobs=2') {
            Write-Host ("  SVT lp auto batch : Jobs=2 -> lp={0} par job" -f [int](Get-ObjectPropertyValue $Plan 'Level' 0)) -ForegroundColor DarkGreen
        } else {
            Write-Host ("  SVT lp auto : {0} -> lp={1}" -f $reason,[int](Get-ObjectPropertyValue $Plan 'Level' 0)) -ForegroundColor DarkGreen
        }
    } else {
        Write-Host ("  SVT lp auto : ignore ({0})" -f [string](Get-ObjectPropertyValue $Plan 'Reason' '')) -ForegroundColor DarkGray
    }
}

function Get-ParallelChildSvtLevelOfParallelism {
    param([Parameter(Mandatory)][int]$MaxParallel)

    return Get-SvtLevelOfParallelismPlan -MaxParallel $MaxParallel
}

function Write-ParallelChildSvtLevelPlan {
    param([Parameter(Mandatory)][object]$Plan)

    Write-SvtLevelOfParallelismPlan -Plan $Plan
}

function Add-DeinterlaceSettingsToChildParameters {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Parameters,
        [Parameter(Mandatory)][ValidateSet('off','bwdif','yadif','qtgmc')][string]$Filter,
        [bool]$Force = $false,
        [ValidateSet('placebo','very slow','slower','slow','medium','fast','faster','very fast','super fast','ultra fast','draft')][string]$QtgmcPreset = 'slow',
        [bool]$QtgmcUltra = $false
    )

    if ($Filter -eq 'off') { return $Parameters }

    $Parameters.DeinterlaceFilter = $Filter
    if ($Force) { $Parameters.ForceDeinterlace = $true }
    if ($Filter -eq 'qtgmc') {
        $Parameters.VapourSynthSource = $VapourSynthSource
        $Parameters.QtgmcPreset = $QtgmcPreset
        if ($QtgmcUltra) { $Parameters.QtgmcUltra = $true }
    }

    return $Parameters
}

function Get-ParallelChildParameters {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$TargetPath,
        [Parameter(Mandatory)][string]$JobTag,
        [Parameter(Mandatory)][string]$ResultFile,
        [Parameter(Mandatory)][int]$MaxParallel,
        [AllowNull()][object]$Job = $null,
        [ValidateRange(1,2147483647)][int]$SampleCacheMaxParallel = $MaxParallel
    )

    $svtChildLevelPlan = Get-ParallelChildSvtLevelOfParallelism -MaxParallel $MaxParallel
    $svtChildLevel = [int](Get-ObjectPropertyValue $svtChildLevelPlan 'Level' $SvtLevelOfParallelism)

    $p = [ordered]@{
        InputFile                       = $SourcePath
        OutputFile                      = $TargetPath
        VideoEncoder                    = $VideoEncoder
        Preset                          = $Preset
        PixFormat                       = $PixFormat
        SvtLevelOfParallelism           = $svtChildLevel
        SvtParallelismMode              = 'Manual'
        SvtNvdecInput                   = $SvtNvdecInput
        GopMode                         = $GopMode
        FrameRatePolicy                  = $FrameRatePolicy
        GopFrames                       = $GopFrames
        GopMinFrames                    = $GopMinFrames
        GopMaxFrames                    = $GopMaxFrames
        AudioLang                       = $AudioLang
        AudioBitrate                    = $AudioBitrate
        LoudnormI                       = $LoudnormI
        LoudnormLRA                     = $LoudnormLRA
        LoudnormTP                      = $LoudnormTP
        MinFileSizeBytes                = $MinFileSizeBytes
        LocalWorkCleanupMaxAgeHours     = $LocalWorkCleanupMaxAgeHours
        PublishArtifactMaxAgeHours      = $PublishArtifactMaxAgeHours
        HdrPolicy                       = $HdrPolicy
        SubtitlePolicy                  = $SubtitlePolicy
        AudioSyncPolicy                 = $AudioSyncPolicy
        SyncToleranceSeconds            = $SyncToleranceSeconds
        MaxAllowedSourceAvOffsetSeconds = $MaxAllowedSourceAvOffsetSeconds
        AudioDelayMs                    = $AudioDelayMs
        VmafRetryAttempts               = $VmafRetryAttempts
        VmafRetryMinCrf                 = $VmafRetryMinCrf
        NvencVmafRetryMinCq             = $NvencVmafRetryMinCq
        MinAbAv1Version                 = $MinAbAv1Version
        MaxOutputWidth                  = $script:MaxOutputWidth
        MaxOutputHeight                 = $script:MaxOutputHeight
        MinCrf                          = $MinCrf
        MaxCrf                          = $MaxCrf
        MaxFailures                     = 0
        OutputReport                    = ''
        VmafQuarantineReport            = ''
        SeriesQualityReuse              = 'Off'
        ProgressDisplay                 = $ProgressDisplay
        ProgressRefreshMs               = $ProgressRefreshMs
        AbAv1InactivityTimeoutMinutes   = $AbAv1InactivityTimeoutMinutes
        # Le plafond cache depend du lot reel, sans changer le budget CPU SVT.
        # Ne pas reactiver le cache en fin d'un lot qui autorisait deux jobs.
        AbAv1SampleCache                = if ($AbAv1SampleCache -eq 'Auto' -and $SampleCacheMaxParallel -eq 1) { 'On' } else { $AbAv1SampleCache }
        _ParallelJobTag                 = $JobTag
        _ParallelResultFile             = $ResultFile
    }

    $jobQualityKind = if ($null -ne $Job) { [string](Get-ObjectPropertyValue $Job 'SeriesQualityKind' '') } else { '' }
    $jobQualityValue = if ($null -ne $Job) { ConvertTo-NullableDoubleInvariant (Get-ObjectPropertyValue $Job 'SeriesQualityValue' $null) } else { $null }

    # Qualite VMAF. La compensation du grain est calculee ICI, dans le processus
    # racine qui detient les scores par source : l'enfant recoit une cible deja
    # compensee et ne refait aucune analyse (Get-EffectiveMinVmafForSource sort
    # immediatement cote enfant, ce qui exclut toute double minoration).
    if ([double]$MinVmaf -gt 0) {
        $childVmafPlan = Get-EffectiveMinVmafForSource -SourcePath $SourcePath
        $p.MinVmaf = [double]$childVmafPlan.EffectiveTargetVmaf
        if ([bool]$childVmafPlan.Applied) {
            Write-Host ("  [{0}] compensation grain : cible VMAF {1:0.##} -> {2:0.##}" -f `
                $JobTag, [double]$childVmafPlan.NominalTargetVmaf, [double]$childVmafPlan.EffectiveTargetVmaf) -ForegroundColor DarkGreen
        }
    }

    # Qualite fixe (CRF SVT)
    if ($script:UseFixedCrf -and -not $script:IsAv1Nvenc -and [double]$script:FixedCrf -gt 0) {
        $p.FixedCrf = [double]$script:FixedCrf
    }

    # Parametres NVENC
    if ($script:IsAv1Nvenc) {
        $p.NvencCq          = $NvencCq
        $p.NvencQualityMode = $NvencQualityMode
        $p.NvencMinCq       = $NvencMinCq
        $p.NvencMaxCq       = $NvencMaxCq
        $p.NvencCqIncrement = $NvencCqIncrement
        $p.NvencTune        = $NvencTune
        $p.NvencMultipass   = $NvencMultipass
        $p.NvencRcLookahead = $NvencRcLookahead
        $p.NvencSpatialAq   = [bool]$NvencSpatialAq
        $p.NvencTemporalAq  = [bool]$NvencTemporalAq
        $p.NvencAqStrength  = $NvencAqStrength
        $p.NvencSurfaces    = $NvencSurfaces
        $p.NvencBframes     = $NvencBframes
        $p.NvencBRefMode    = $NvencBRefMode
        $p.NvencRcMode      = $NvencRcMode
        if ($script:UseNvencVmafSearch) { $p.ValidateFinalVmaf = [bool]$ValidateFinalVmaf }
    }

    # Propager uniquement les filtres effectifs du film courant. Le mode
    # d'analyse reste dans le processus racine et n'est jamais serialise.
    [void](Add-GrainFilterSettingsToChildParameters -Parameters $p -SourcePath $SourcePath)

    [void](Add-DeinterlaceSettingsToChildParameters `
        -Parameters $p `
        -Filter $script:DeinterlaceFilter `
        -Force ([bool]$script:ForceDeinterlace) `
        -QtgmcPreset $script:QtgmcPreset `
        -QtgmcUltra ([bool]$script:QtgmcUltra))

    # Parametres SVT
    if ($script:IsLibSvtAv1 -and $script:SvtParamsClean.Count -gt 0) {
        $p.SvtParams = @($script:SvtParamsClean)
    }

    # Echantillonnage VMAF
    if (-not $script:UseFixedCrf) {
        $p.Samples        = $Samples
        $p.MinSamples     = $MinSamples
        $p.SampleDuration = $SampleDuration
        if ($script:SampleEveryExplicit) { $p.SampleEvery = $SampleEvery }
    }

    if ($null -ne $jobQualityValue -and -not [string]::IsNullOrWhiteSpace($jobQualityKind)) {
        $p._SeriesValidationMinVmaf = [double](Get-EffectiveMinVmafForSource -SourcePath $SourcePath).EffectiveTargetVmaf
        foreach ($removeName in @('MinVmaf','MinCrf','MaxCrf','Samples','SampleEvery','MinSamples','SampleDuration','NvencMinCq','NvencMaxCq','NvencCqIncrement')) {
            if ($p.Contains($removeName)) { $p.Remove($removeName) }
        }
        if ($jobQualityKind -eq 'NvencCq') {
            $p.NvencQualityMode = 'FixedCq'
            $p.NvencCq = [int][Math]::Round([double]$jobQualityValue)
        } else {
            $p.FixedCrf = [double]$jobQualityValue
        }
    }

    # Switches
    if ($Overwrite)         { $p.Overwrite = $true }
    if ($ValidateExisting)  { $p.ValidateExisting = $true }
    if ($DryRun)            { $p.DryRun = $true }
    if ($ValidateFinalVmaf) { $p.ValidateFinalVmaf = $true }
    if ($ForceLocalStaging) { $p.ForceLocalStaging = $true }

    # Chemins optionnels
    if (-not [string]::IsNullOrWhiteSpace($LocalWorkRoot)) { $p.LocalWorkRoot = $LocalWorkRoot }
    if (-not [string]::IsNullOrWhiteSpace($LogRoot))       { $p.LogRoot = $LogRoot }
    if ($PSBoundParameters.ContainsKey('Job') -and $null -ne $Job) {
        $sourceProbeJson = Get-ObjectPropertyValue $Job 'SourceProbeJson' $null
        if ($null -ne $sourceProbeJson) { $p._SourceProbeJson = $sourceProbeJson }

        $progressFile = [string](Get-ObjectPropertyValue $Job 'ProgressFile' '')
        $progressConsoleLog = [string](Get-ObjectPropertyValue $Job 'ProgressConsoleLog' '')
        if (-not [string]::IsNullOrWhiteSpace($progressFile)) { $p._ProgressStateFile = $progressFile }
        if (-not [string]::IsNullOrWhiteSpace($progressConsoleLog)) { $p._ProgressConsoleLog = $progressConsoleLog }
    }

    return $p
}

function New-ParallelChildLauncher {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Parameters,
        [Parameter(Mandatory)][string]$LauncherPath,
        [Parameter(Mandatory)][string]$ParamsFilePath
    )

    # Sérialisation des paramètres en JSON
    $paramsJson = ConvertTo-Json -InputObject $Parameters -Depth 32
    Set-Content -LiteralPath $ParamsFilePath -Value $paramsJson -Encoding UTF8 -Force

    # Génération du script de lancement statique et universel
    $sb = [System.Text.StringBuilder]::new(512)
    [void]$sb.AppendLine("Set-StrictMode -Version Latest")
    [void]$sb.AppendLine("`$ErrorActionPreference = 'Stop'")
    [void]$sb.AppendLine("try {")
    [void]$sb.AppendLine("`$json = Get-Content -LiteralPath `$args[0] -Raw -Encoding UTF8 | ConvertFrom-Json")
    [void]$sb.AppendLine("`$p = [ordered]@{}")
    [void]$sb.AppendLine("foreach (`$prop in `$json.PSObject.Properties) {")
    [void]$sb.AppendLine("    `$p[`$prop.Name] = `$prop.Value")
    [void]$sb.AppendLine("}")
    [void]$sb.AppendLine("& `$args[1] @p")
    # Un exit du script appele fixe LASTEXITCODE, mais ne termine pas ce lanceur.
    [void]$sb.AppendLine("exit `$LASTEXITCODE")
    [void]$sb.AppendLine("} catch { [Console]::Error.WriteLine(`$_.Exception.Message); exit 1 }")

    Set-Content -LiteralPath $LauncherPath -Value $sb.ToString() -Encoding UTF8 -Force
}

function Save-ParallelConsoleLog {
    param(
        [AllowEmptyString()][string]$ConsoleLogPath,
        [AllowNull()][object[]]$Results
    )

    if ([string]::IsNullOrWhiteSpace($ConsoleLogPath) -or -not (Test-Path -LiteralPath $ConsoleLogPath -PathType Leaf)) { return }

    $targetLogDir = ''
    foreach ($result in @($Results)) {
        $candidate = [string](Get-ObjectPropertyValue $result 'LogDir' '')
        if (-not [string]::IsNullOrWhiteSpace($candidate)) {
            $targetLogDir = $candidate
            break
        }
    }
    if ([string]::IsNullOrWhiteSpace($targetLogDir)) { return }

    try {
        New-Item -ItemType Directory -Path $targetLogDir -Force | Out-Null
        Copy-Item -LiteralPath $ConsoleLogPath -Destination (Join-Path $targetLogDir 'parallel-console.log') -Force
    } catch {
        Write-Warning "Impossible de conserver le log console parallele '$ConsoleLogPath' : $($_.Exception.Message)"
    }
}

function Save-ParallelFailureLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Result,
        [Parameter(Mandatory)][int]$ExitCode,
        [Parameter(Mandatory)][string]$JobTag,
        [AllowEmptyString()][string]$ConsoleLogPath,
        [AllowEmptyString()][string]$ResultFilePath
    )

    try {
        $base = if ([string]::IsNullOrWhiteSpace($script:LogRoot)) { Get-DefaultProgramDataLogRoot } else { Get-FullPathSafe $script:LogRoot }
        $failureDir = Join-Path (Join-Path $base 'failures') $script:LogRunId
        [void](New-Item -ItemType Directory -Path $failureDir -Force -ErrorAction Stop)
        $id = [guid]::NewGuid().ToString('N')
        $consoleCopy = ''
        $resultCopy = ''
        if (-not [string]::IsNullOrWhiteSpace($ConsoleLogPath) -and (Test-Path -LiteralPath $ConsoleLogPath -PathType Leaf)) {
            $consoleCopy = Join-Path $failureDir "console-$id.log"
            Copy-Item -LiteralPath $ConsoleLogPath -Destination $consoleCopy -ErrorAction Stop
        }
        if (-not [string]::IsNullOrWhiteSpace($ResultFilePath) -and (Test-Path -LiteralPath $ResultFilePath -PathType Leaf)) {
            $resultCopy = Join-Path $failureDir "worker-$id.json"
            Copy-Item -LiteralPath $ResultFilePath -Destination $resultCopy -ErrorAction Stop
        }
        $errorPath = Join-Path $failureDir "error-$id.json"
        $originalLogDir = [string](Get-ObjectPropertyValue $Result 'LogDir' '')
        [ordered]@{
            CreatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
            JobTag = $JobTag
            Source = [string]$Result.Source
            Target = [string]$Result.Target
            ExitCode = $ExitCode
            Error = [string]$Result.Error
            OriginalLogDir = $originalLogDir
            ConsoleLogPath = $consoleCopy
            WorkerResultPath = $resultCopy
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $errorPath -Encoding UTF8 -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($originalLogDir)) { $Result.LogDir = $failureDir }
        Write-Warning ("{0} ECHEC : {1}`n{2}`nJournal conserve : {3}" -f $JobTag,$Result.Source,$Result.Error,$errorPath)
        return $true
    } catch {
        Write-Warning "Journalisation de l'echec impossible : $($_.Exception.Message). Les diagnostics temporaires seront conserves."
        return $false
    }
}

function Invoke-ParallelBatchEncoding {
    param(
        [Parameter(Mandatory)][object[]]$JobList,
        [Parameter(Mandatory)][string]$ScriptPath,
        [int]$MaxParallel = 2,
        [ValidateRange(0,2147483647)][int]$ExistingFailureCount = 0
    )

    $totalJobs = $JobList.Count
    Write-Host '' -ForegroundColor Cyan
    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Magenta
    Write-Host (' ENCODAGE PARALLELE : {0} fichier(s), {1} slots' -f $totalJobs, $MaxParallel) -ForegroundColor Magenta
    Write-Host '═══════════════════════════════════════════════' -ForegroundColor Magenta
    Write-ParallelChildSvtLevelPlan -Plan (Get-ParallelChildSvtLevelOfParallelism -MaxParallel $MaxParallel)

    $pwshExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $jobQueue = [System.Collections.Queue]::new()
    foreach ($j in $JobList) { $jobQueue.Enqueue($j) }

    $activeSlots = @{}
    $completedResults = [System.Collections.Generic.List[object]]::new()
    $collectedQuarantineRows = [System.Collections.Generic.List[object]]::new()
    $batchFailureCount = 0
    $preserveLauncherDiagnostics = $false
    $launcherDir = Join-Path ([System.IO.Path]::GetTempPath()) ('abav1-parallel-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $launcherDir -Force | Out-Null
    $dashboard = New-ProgressDashboard -TotalJobs $totalJobs -MaxSlots $MaxParallel
    $batchStartTime = Get-Date

    try {
        while ($jobQueue.Count -gt 0 -or $activeSlots.Count -gt 0) {

            # ── Remplir les slots disponibles ──
            while ($activeSlots.Count -lt $MaxParallel -and $jobQueue.Count -gt 0) {
                if ($MaxFailures -gt 0 -and ($ExistingFailureCount + $batchFailureCount) -ge $MaxFailures) { break }

                $slotNumber = 1
                while ($activeSlots.ContainsKey($slotNumber)) { $slotNumber++ }

                $job = $jobQueue.Dequeue()
                $jobTag = "Job $slotNumber"
                $uid = [guid]::NewGuid().ToString('N').Substring(0, 8)
                $resultFile = Join-Path $launcherDir "result-$uid.json"
                $launcherFile = Join-Path $launcherDir "launcher-$uid.ps1"
                $paramsFile = Join-Path $launcherDir "params-$uid.json"
                $progressFile = Join-Path $launcherDir "progress-$uid.json"
                $progressConsoleLog = if ([bool]$dashboard.Enabled) { Join-Path $launcherDir "console-$uid.log" } else { '' }
                Set-ObjectNoteProperty -InputObject $job -Name 'ProgressFile' -Value $progressFile
                Set-ObjectNoteProperty -InputObject $job -Name 'ProgressConsoleLog' -Value $progressConsoleLog
                $progressStartedAt = (Get-Date).ToString('o')
                Write-ProgressStateFile -Path $progressFile -State @{
                    JobTag         = $jobTag
                    SourceName     = (Split-Path $job.Source -Leaf)
                    Phase          = 'file attente'
                    Percent        = -1
                    PhasePercent   = -1
                    Fps            = ''
                    Eta            = ''
                    PhaseEta       = ''
                    Quality        = ''
                    Vmaf           = ''
                    Sample         = ''
                    Status         = 'Starting'
                    Message        = ''
                    StartedAt      = $progressStartedAt
                    PhaseStartedAt = $progressStartedAt
                    UpdatedAt      = ''
                }

                $childParams = Get-ParallelChildParameters `
                    -SourcePath $job.Source `
                    -TargetPath $job.Target `
                    -JobTag $jobTag `
                    -ResultFile $resultFile `
                    -MaxParallel $MaxParallel `
                    -Job $job `
                    -SampleCacheMaxParallel ([Math]::Min($MaxParallel, $totalJobs))

                New-ParallelChildLauncher -Parameters $childParams -LauncherPath $launcherFile -ParamsFilePath $paramsFile

                if (-not [bool]$dashboard.Enabled) {
                    Write-Host ''
                    Write-Host ('═══ LANCEMENT {0} : [{1}/{2}] {3} ═══' -f $jobTag, $job.Index, $totalJobs, (Split-Path $job.Source -Leaf)) -ForegroundColor Magenta
                }

                $childStart = [Diagnostics.ProcessStartInfo]::new()
                $childStart.FileName = $pwshExe
                $childStart.UseShellExecute = $false
                $childStart.CreateNoWindow = $true
                foreach ($argument in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $launcherFile, $paramsFile, $ScriptPath)) {
                    [void]$childStart.ArgumentList.Add($argument)
                }
                $process = [Diagnostics.Process]::Start($childStart)

                $activeSlots[$slotNumber] = @{
                    Process      = $process
                    Job          = $job
                    ResultFile   = $resultFile
                    LauncherFile = $launcherFile
                    ParamsFile   = $paramsFile
                    ProgressFile = $progressFile
                    ProgressConsoleLog = $progressConsoleLog
                    JobTag       = $jobTag
                    StartTime    = Get-Date
                }
            }

            if ($activeSlots.Count -eq 0) { break }

            # ── Attente et collecte ──
            Start-Sleep -Milliseconds 500
            Render-ProgressDashboard -Dashboard $dashboard -ActiveSlots $activeSlots -CompletedCount $completedResults.Count -FailureCount $batchFailureCount -StartTime $batchStartTime

            foreach ($slot in @($activeSlots.Keys)) {
                $info = $activeSlots[$slot]
                if (-not $info.Process.HasExited) { continue }

                $elapsed = (Get-Date) - $info.StartTime
                $elapsedText = if ($elapsed.TotalHours -ge 1) {
                    '{0}:{1:00}:{2:00}' -f [math]::Floor($elapsed.TotalHours), $elapsed.Minutes, $elapsed.Seconds
                } else {
                    $elapsed.ToString('mm\:ss')
                }

                $exitCode = $info.Process.ExitCode
                $job = $info.Job

                if (-not [bool]$dashboard.Enabled) {
                    Write-Host ''
                    if ($exitCode -eq 0) {
                        Write-Host ('═══ {0} TERMINE [{1}/{2}] ({3}) : {4} ═══' -f $info.JobTag, $job.Index, $totalJobs, $elapsedText, (Split-Path $job.Source -Leaf)) -ForegroundColor Green
                    } else {
                        Write-Host ('═══ {0} ECHEC [{1}/{2}] (code {3}, {4}) : {5} ═══' -f $info.JobTag, $job.Index, $totalJobs, $exitCode, $elapsedText, (Split-Path $job.Source -Leaf)) -ForegroundColor Red
                    }
                }

                # ── Lecture du resultat JSON ──
                if (Test-Path -LiteralPath $info.ResultFile -PathType Leaf) {
                    try {
                        $childResult = Get-Content -LiteralPath $info.ResultFile -Raw | ConvertFrom-Json
                        $childResultRows = @(Get-ObjectPropertyValue $childResult 'Results' @())
                        $childFatalError = [string](Get-ObjectPropertyValue $childResult 'FatalError' '')
                        $reportedExitCode = [int](Get-ObjectPropertyValue $childResult 'ExitCode' $exitCode)
                        # Un enfant traite un seul fichier. Un JSON present n'est pas
                        # une preuve de succes (le finally peut ecrire Results=[]).
                        if ($childResultRows.Count -ne 1) {
                            throw "Un resultat attendu, $($childResultRows.Count) recu. $childFatalError"
                        }
                        $childRow = $childResultRows[0]
                        if (-not (Test-SamePath ([string](Get-ObjectPropertyValue $childRow 'Source' '')) ([string]$job.Source)) -or
                            -not (Test-SamePath ([string](Get-ObjectPropertyValue $childRow 'Target' '')) ([string]$job.Target))) {
                            throw 'Le resultat enfant ne correspond pas a la source/destination du job.'
                        }
                        $childStatus = [string](Get-ObjectPropertyValue $childRow 'Status' '')
                        if ($childStatus -notin @('Encoded','Skipped','SkippedValidated','SkippedNoSizeGain','DryRun','Failed')) {
                            throw "Statut enfant inconnu : '$childStatus'."
                        }
                        if ($childStatus -ne 'Failed' -and ($exitCode -ne 0 -or $reportedExitCode -ne 0 -or
                            -not [string]::IsNullOrWhiteSpace($childFatalError) -or @(Get-ObjectPropertyValue $childResult 'Failures' @()).Count -gt 0)) {
                            throw "Statut $childStatus incompatible avec l'echec du processus enfant. $childFatalError"
                        }
                        Save-ParallelConsoleLog -ConsoleLogPath ([string]$info.ProgressConsoleLog) -Results $childResultRows
                        foreach ($cr in $childResultRows) {
                            [void](Add-SeriesMetadataToResult -Result $cr -Job $job)
                            $completedResults.Add($cr)
                        }
                        foreach ($cq in @(Get-ObjectPropertyValue $childResult 'VmafQuarantineRows' @())) {
                            $collectedQuarantineRows.Add($cq)
                        }
                        $childFailures = @($childResultRows | Where-Object { $_.Status -eq 'Failed' })
                        $batchFailureCount += $childFailures.Count
                    } catch {
                        Write-Warning "Impossible de lire le resultat du $($info.JobTag) : $($_.Exception.Message)"
                        $fallback = New-EncodeResult -Source $job.Source -Target $job.Target -Status 'Failed' -Error "Processus enfant termine avec code $exitCode, resultat invalide : $($_.Exception.Message)"
                        [void](Add-SeriesMetadataToResult -Result $fallback -Job $job)
                        $completedResults.Add($fallback)
                        $batchFailureCount++
                    }
                } else {
                    $fallback = New-EncodeResult -Source $job.Source -Target $job.Target -Status 'Failed' -Error "Processus enfant termine avec code $exitCode, fichier resultat absent"
                    [void](Add-SeriesMetadataToResult -Result $fallback -Job $job)
                    $completedResults.Add($fallback)
                    $batchFailureCount++
                }

                $keepSlotDiagnostics = $false
                $completedRow = $completedResults[$completedResults.Count - 1]
                if ($completedRow.Status -eq 'Failed') {
                    $saved = Save-ParallelFailureLog -Result $completedRow -ExitCode $exitCode -JobTag $info.JobTag -ConsoleLogPath ([string]$info.ProgressConsoleLog) -ResultFilePath ([string]$info.ResultFile)
                    if (-not $saved) {
                        $keepSlotDiagnostics = $true
                        $preserveLauncherDiagnostics = $true
                    }
                }

                # Les preuves d'echec sont copiees avant de liberer les fichiers du slot.
                Remove-Item -LiteralPath $info.LauncherFile -Force -ErrorAction SilentlyContinue
                if (-not $keepSlotDiagnostics) { Remove-Item -LiteralPath $info.ResultFile -Force -ErrorAction SilentlyContinue }
                Remove-Item -LiteralPath $info.ParamsFile -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $info.ProgressFile -Force -ErrorAction SilentlyContinue
                if (-not $keepSlotDiagnostics -and -not [string]::IsNullOrWhiteSpace([string]$info.ProgressConsoleLog)) { Remove-Item -LiteralPath $info.ProgressConsoleLog -Force -ErrorAction SilentlyContinue }
                $activeSlots.Remove($slot)
                Render-ProgressDashboard -Dashboard $dashboard -ActiveSlots $activeSlots -CompletedCount $completedResults.Count -FailureCount $batchFailureCount -StartTime $batchStartTime -Force

                # Verifier MaxFailures
                if ($MaxFailures -gt 0 -and ($ExistingFailureCount + $batchFailureCount) -ge $MaxFailures) {
                    Write-Warning "MaxFailures ($MaxFailures) atteint en mode parallele. Nouveaux encodages stoppes."
                    $jobQueue.Clear()
                }
            }
        }

        # ── Attente finale des slots encore actifs (cas MaxFailures) ──
        foreach ($slot in @($activeSlots.Keys)) {
            $info = $activeSlots[$slot]
            if (-not $info.Process.HasExited) {
                Write-Host "  attente fin de $($info.JobTag)..." -ForegroundColor Yellow
                $info.Process.WaitForExit()
            }
            if (Test-Path -LiteralPath $info.ResultFile -PathType Leaf) {
                try {
                    $remainingResult = Get-Content -LiteralPath $info.ResultFile -Raw | ConvertFrom-Json
                    foreach ($cr in @(Get-ObjectPropertyValue $remainingResult 'Results' @())) {
                        [void](Add-SeriesMetadataToResult -Result $cr -Job $info.Job)
                        $completedResults.Add($cr)
                    }
                    foreach ($cq in @(Get-ObjectPropertyValue $remainingResult 'VmafQuarantineRows' @())) { $collectedQuarantineRows.Add($cq) }
                } catch {}
            }
            Remove-Item -LiteralPath $info.LauncherFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $info.ResultFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $info.ParamsFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $info.ProgressFile -Force -ErrorAction SilentlyContinue
            if (-not [string]::IsNullOrWhiteSpace([string]$info.ProgressConsoleLog)) { Remove-Item -LiteralPath $info.ProgressConsoleLog -Force -ErrorAction SilentlyContinue }
        }
        $activeSlots.Clear()

    } finally {
        # ── Arret force des processus restants ──
        foreach ($slot in @($activeSlots.Keys)) {
            $info = $activeSlots[$slot]
            if (-not $info.Process.HasExited) {
                Write-Warning "Arret force du $($info.JobTag)..."
                try { $info.Process.Kill($true) } catch {}
            }
        }
        if ($preserveLauncherDiagnostics) {
            Write-Warning "Diagnostics paralleles conserves : $launcherDir"
        } elseif (Test-Path -LiteralPath $launcherDir -PathType Container) {
            Remove-Item -LiteralPath $launcherDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        Complete-ProgressDashboard -Dashboard $dashboard
    }

    # Fusionner les lignes de quarantaine dans le scope parent
    foreach ($qr in $collectedQuarantineRows) {
        $script:VmafQuarantineRows.Add($qr)
    }

    Write-Host ''
    Write-Host ('Encodage parallele termine : {0} resultat(s) collecte(s), {1} echec(s)' -f $completedResults.Count, $batchFailureCount) -ForegroundColor Magenta

    return @($completedResults)
}

# ── CORPS PRINCIPAL ──────────────────────────────────────────
$InputFile  = Normalize-UserPath $InputFile
$OutputFile = Normalize-UserPath $OutputFile
if (-not [string]::IsNullOrWhiteSpace($LocalWorkRoot)) { $LocalWorkRoot = Normalize-UserPath $LocalWorkRoot }
if (-not [string]::IsNullOrWhiteSpace($LogRoot)) { $LogRoot = Normalize-UserPath $LogRoot }
if (-not [string]::IsNullOrWhiteSpace($OutputReport)) {
    $OutputReport = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath((Normalize-UserPath $OutputReport))
}
if (-not [string]::IsNullOrWhiteSpace($VmafQuarantineReport)) {
    $VmafQuarantineReport = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath((Normalize-UserPath $VmafQuarantineReport))
}
if (-not [string]::IsNullOrWhiteSpace($SubfolderName)) { $SubfolderName = $SubfolderName.Trim() }
if (-not [string]::IsNullOrWhiteSpace($SubfolderName) -and -not $ProcessBySubfolder) {
    throw "-SubfolderName necessite -ProcessBySubfolder"
}

Assert-QualifiedDriveVisible -Path $InputFile -Role 'source'
Assert-QualifiedDriveVisible -Path $OutputFile -Role 'sortie'
if (-not [string]::IsNullOrWhiteSpace($LocalWorkRoot)) { Assert-QualifiedDriveVisible -Path $LocalWorkRoot -Role 'LocalWorkRoot' }
if (-not [string]::IsNullOrWhiteSpace($LogRoot)) { Assert-QualifiedDriveVisible -Path $LogRoot -Role 'LogRoot' }
if (-not [string]::IsNullOrWhiteSpace($OutputReport)) { Assert-QualifiedDriveVisible -Path $OutputReport -Role 'OutputReport' }
if (-not [string]::IsNullOrWhiteSpace($VmafQuarantineReport)) { Assert-QualifiedDriveVisible -Path $VmafQuarantineReport -Role 'VmafQuarantineReport' }

$inputIsNetwork = Test-IsNetworkPath $InputFile
$outputIsNetwork = Test-IsNetworkPath $OutputFile
if ([string]::IsNullOrWhiteSpace($OutputReport) -and -not (Test-InitialParameterBound 'OutputReport') -and $outputIsNetwork) {
    $OutputReport = Get-DefaultProgramDataReportPath
}

$effectiveWorkRoot = Get-EffectiveLocalWorkRoot
if (Test-IsNetworkPath $effectiveWorkRoot) { throw "LocalWorkRoot doit etre un disque local, pas un chemin reseau : $effectiveWorkRoot" }
New-Item -ItemType Directory -Path $effectiveWorkRoot -Force | Out-Null
if (([string]::IsNullOrWhiteSpace($LogRoot) -and $outputIsNetwork) -or -not [string]::IsNullOrWhiteSpace($LogRoot)) {
    $logBaseToCreate = if (-not [string]::IsNullOrWhiteSpace($LogRoot)) { Get-FullPathSafe $LogRoot } else { Get-DefaultProgramDataLogRoot }
    New-Item -ItemType Directory -Path $logBaseToCreate -Force | Out-Null
}
Write-Host ("Detection chemins : sourceNetwork={0} ; outputNetwork={1}" -f $inputIsNetwork,$outputIsNetwork) -ForegroundColor Cyan
$inputMappedRoot = Get-MappedDriveDisplayRoot -Path $InputFile
if (-not [string]::IsNullOrWhiteSpace($inputMappedRoot)) { Write-Host ("Lecteur source mappe : {0}: -> {1}" -f (Get-QualifiedPathDriveName -Path $InputFile),$inputMappedRoot) -ForegroundColor Cyan }
$outputMappedRoot = Get-MappedDriveDisplayRoot -Path $OutputFile
if (-not [string]::IsNullOrWhiteSpace($outputMappedRoot)) { Write-Host ("Lecteur sortie mappe : {0}: -> {1}" -f (Get-QualifiedPathDriveName -Path $OutputFile),$outputMappedRoot) -ForegroundColor Cyan }
Write-Host "LocalWorkRoot effectif : $effectiveWorkRoot" -ForegroundColor Cyan
$effectiveLogRoot = if (-not [string]::IsNullOrWhiteSpace($LogRoot)) { Get-FullPathSafe $LogRoot } elseif ($outputIsNetwork) { Get-DefaultProgramDataLogRoot } else { '<par fichier sous la destination>' }
Write-Host "LogRoot effectif : $effectiveLogRoot" -ForegroundColor Cyan
$effectiveOutputReport = if (-not [string]::IsNullOrWhiteSpace($OutputReport)) { $OutputReport } else { '<non genere>' }
Write-Host "OutputReport effectif : $effectiveOutputReport" -ForegroundColor Cyan

if (-not (Test-Path -LiteralPath $InputFile)) { throw "Chemin source introuvable : $InputFile" }
$inputItem  = Get-Item -LiteralPath $InputFile -ErrorAction Stop
if (Test-IsAbAv1InternalPath -Path $inputItem.FullName) {
    throw "InputFile pointe dans un dossier interne ab-av1 conserve pour diagnostic : $($inputItem.FullName). Choisir la source originale, pas __abav1_job_* / __abav1_publish_* / __abav1_backup_* / _abav1_logs."
}
if ($ProcessBySubfolder -and -not $inputItem.PSIsContainer) {
    throw "-ProcessBySubfolder necessite un InputFile de type dossier : $InputFile"
}
if (-not $inputItem.PSIsContainer) {
    $singleTarget = Get-FullPathSafe $OutputFile
    if ((Test-Path -LiteralPath $OutputFile -PathType Container) -or -not [IO.Path]::HasExtension($OutputFile)) {
        $singleTarget = Join-Path $singleTarget "$($inputItem.BaseName)$OutputSuffix.mkv"
    }
}
if (-not [string]::IsNullOrWhiteSpace($VmafQuarantineReport)) {
    $script:VmafQuarantineReportPath = Get-FullPathSafe $VmafQuarantineReport
} elseif (-not [string]::IsNullOrWhiteSpace($OutputReport)) {
    $reportDir = Get-ParentDirectorySafe $OutputReport
    $reportBase = [System.IO.Path]::GetFileNameWithoutExtension($OutputReport)
    if ([string]::IsNullOrWhiteSpace($reportBase)) { $reportBase = 'rapport' }
    $script:VmafQuarantineReportPath = Join-Path $reportDir ("$reportBase.vmaf-quarantine.csv")
} elseif ($inputItem.PSIsContainer) {
    $quarantineStamp = $script:ScriptStartTime.ToString('yyyyMMdd-HHmmss')
    $script:VmafQuarantineReportPath = Join-Path (Join-Path (Get-FullPathSafe $inputItem.FullName) '_abav1_logs') ("vmaf-quarantine-$quarantineStamp.csv")
} else {
    $script:VmafQuarantineReportPath = Join-Path (Get-DefaultLogDirectory -TargetPath $singleTarget) 'vmaf-quarantine.csv'
}
$normExts   = @($VideoExtensions | ForEach-Object { if ($_.StartsWith('.')) { $_.ToLowerInvariant() } else { ".$($_.ToLowerInvariant())" } })
$script:ReportVideoExtensions = $normExts + @('.mkv','.mp4','.m4v','.mov','.avi','.ts','.m2ts','.mts','.webm','.wmv','.mpg','.mpeg','.vob','.flv','.mxf','.3gp','.m2v','.ogv','.asf')
$sourcesByFolder = @{}
$plannedSources = @(Get-EncodingSourceFiles -InputItem $inputItem -NormalizedExtensions $normExts -OutputPath $OutputFile -OutputSuffix $OutputSuffix -ProcessSubfolders ([bool]$ProcessBySubfolder) -RequestedSubfolderName $SubfolderName -SourcesByFolder $sourcesByFolder)
$script:ReportMediaPaths = foreach ($source in $plannedSources) {
    $source.FullName
    if ($inputItem.PSIsContainer) {
        Get-OutputForSource $source $inputItem.FullName (Get-FullPathSafe $OutputFile) $OutputSuffix
    } else { $singleTarget }
}
Assert-ReportDestinations

Assert-NativeCommand 'ffmpeg'
Assert-NativeCommand 'ffprobe'
Assert-NativeCommand 'ab-av1'
Assert-AbAv1MinimumVersion -Minimum $MinAbAv1Version
if (-not (Test-FFmpegEncoderAvailable -EncoderName $VideoEncoder)) {
    throw "FFmpeg ne declare pas l'encodeur video demande : $VideoEncoder"
}
if (-not (Test-FFmpegFilterAvailable -FilterName 'loudnorm')) {
    throw "FFmpeg ne declare pas le filtre audio requis : loudnorm"
}
if ($ValidateFinalVmaf -and -not (Test-FFmpegFilterAvailable -FilterName 'libvmaf')) {
    throw "ValidateFinalVmaf demande le filtre FFmpeg libvmaf, mais cette build FFmpeg ne l'expose pas."
}
if ($script:VapourSynthFilter -in @('KNLMeansCL','SMDegrain')) {
    Write-Host '' -ForegroundColor Cyan
    Write-Host "Verification prerequis VapourSynth $($script:VapourSynthFilter)..." -ForegroundColor Cyan
    Assert-VapourSynthPrerequisites -SourcePlugin $VapourSynthSource -VapourSynthFilter $script:VapourSynthFilter `
        -KnlMeansH $KnlMeansH -KnlMeansD $KnlMeansD -KnlMeansA $KnlMeansA `
        -KnlMeansDeviceType $KnlMeansDeviceType -KnlMeansDeviceId $KnlMeansDeviceId `
        -SmDegrainTr $script:SmDegrainTr -SmDegrainThSAD $script:SmDegrainThSAD -SmDegrainRefineMotion $script:SmDegrainRefineMotion
}
if ($script:IsAv1Nvenc) {
    if ($DryRun) {
        Write-Host "  av1_nvenc : preflight runtime ignore en DryRun (carte/driver NVIDIA non requis)." -ForegroundColor DarkYellow
    } else {
        Assert-NvencRuntimeAvailable
    }
}
Remove-StaleLocalWorkDirectories -Root $effectiveWorkRoot -MaxAgeHours $LocalWorkCleanupMaxAgeHours
$results    = $script:Results
$failures   = $script:Failures

# Mode non interactif : -GrainVmafAnalysis Auto declenche la mesure du grain a la
# seule fin d'adapter la cible VMAF. Aucun filtre de debruitage n'est applique, et
# le mode est ignore en CRF fixe (aucune recherche VMAF a compenser) comme dans un
# processus enfant parallele (la racine a deja transmis une cible compensee).
if ($GrainVmafAnalysis -eq 'Auto' -and -not $script:GrainAnalysisRequested -and
    -not $script:UseFixedCrf -and $script:EnableGrainVmafCompensation -and
    -not $script:_IsParallelChild -and ([double]$script:MinVmaf) -gt 0.0) {
    $script:GrainAnalysisRequested = $true
    $script:GrainAnalysisVmafOnly = $true
    $script:GrainAnalysisContentType = 'LiveAction'
    Write-Host 'GrainVmafAnalysis=Auto : mesure du grain pour adapter la cible VMAF (aucun filtre applique).' -ForegroundColor Cyan
}

if ($script:GrainAnalysisRequested -and -not $script:GrainAnalysisCompleted) {
    try {
        $grainCandidates = $plannedSources
        if ($grainCandidates.Count -eq 0) {
            Write-Warning 'Analyse automatique du grain impossible : aucun film a analyser.'
            Write-Warning 'Aucun filtre automatique ne sera applique.'
            $script:GrainAnalysisCompleted = $true
        } else {
            $grainLogDirectoryResolver = if ($inputItem.PSIsContainer) {
                $grainInputRoot = Get-FullPathSafe $inputItem.FullName
                $grainOutputRoot = Get-FullPathSafe $OutputFile
                {
                    param([System.IO.FileInfo]$Source)
                    $grainTarget = Get-OutputForSource `
                        -Source $Source `
                        -InputRoot $grainInputRoot `
                        -OutputRoot $grainOutputRoot `
                        -Suffix $OutputSuffix
                    return (Get-DefaultLogDirectory -TargetPath $grainTarget)
                }.GetNewClosure()
            } else {
                {
                    param([System.IO.FileInfo]$Source)
                    return (Get-DefaultLogDirectory -TargetPath $singleTarget)
                }.GetNewClosure()
            }
            [void](Invoke-PendingGrainAnalysisForSources `
                -Sources $grainCandidates `
                -SourcePlugin $VapourSynthSource `
                -JobTempDir $effectiveWorkRoot `
                -LogDirectoryResolver $grainLogDirectoryResolver)
        }
    } catch {
        $script:GrainAnalysisCompleted = $true
        Write-Warning "Analyse automatique du grain impossible : $($_.Exception.Message)"
        Write-Warning 'Aucun filtre automatique ne sera applique. Encodage poursuivi.'
    }
}

if ($inputItem.PSIsContainer) {
    $inputRoot  = Get-FullPathSafe $inputItem.FullName
    $outputRoot = Get-FullPathSafe $OutputFile

    if (Test-Path -LiteralPath $outputRoot -PathType Leaf) {
        throw "En mode dossier recursif, OutputFile doit etre un dossier, pas un fichier : $OutputFile"
    }

    New-Item -ItemType Directory -Path $outputRoot -Force | Out-Null
    Remove-StaleAbAv1JobDirectories -Directory $outputRoot

    if ($ProcessBySubfolder) {
        $subfolders = @($sourcesByFolder.Keys | Sort-Object)

        if ($subfolders.Count -eq 0) { throw "Aucun sous-dossier direct trouve dans : $inputRoot" }

        Write-Host "Mode sous-dossiers directs : $($subfolders.Count) sous-dossier(s)" -ForegroundColor Green
        Write-Host "Source racine : $inputRoot" -ForegroundColor Green
        Write-Host "Sortie : $outputRoot" -ForegroundColor Green

        $totalVideoFound = 0
        foreach ($subfolder in $subfolders) {
            if ($MaxFailures -gt 0 -and $failures.Count -ge $MaxFailures) { break }

            Write-Host ""
            Write-Host "Sous-dossier : $subfolder" -ForegroundColor Cyan
            $relativeSubfolder = [System.IO.Path]::GetRelativePath($inputRoot,$subfolder)
            $outputSubfolder = if ([string]::IsNullOrWhiteSpace($relativeSubfolder) -or $relativeSubfolder -eq '.') { $outputRoot } else { Join-Path $outputRoot $relativeSubfolder }
            Remove-StaleAbAv1JobDirectories -Directory $outputSubfolder
            $sources = $sourcesByFolder[$subfolder]
            $totalVideoFound += $sources.Count
            Write-Host "Fichiers video trouves dans ce sous-dossier : $($sources.Count)" -ForegroundColor Cyan
            if ($sources.Count -eq 0) { continue }

            Assert-NoRecursiveOutputCollisions -Sources $sources -InputRoot $inputRoot -OutputRoot $outputRoot -Suffix $OutputSuffix

            $subResultStart = $results.Count
            $subFailureStart = $failures.Count

            $jobsList = [System.Collections.Generic.List[object]]::new()
            for ($i = 0; $i -lt $sources.Count; $i++) {
                $src = $sources[$i]
                $dst = Get-OutputForSource $src $inputRoot $outputRoot $OutputSuffix
                [void]$jobsList.Add([pscustomobject]@{
                    Source = $src.FullName
                    Target = $dst
                    Index  = $i + 1
                })
            }

            Assert-VapourSynthBatchDiskSpace -JobList @($jobsList) -OutputRoot $outputSubfolder

            $seriesPlan = Initialize-SeriesQualityReusePlan -JobList @($jobsList)
            $seriesPilotJobs = @($seriesPlan.PilotJobs)
            if ([bool](Get-ObjectPropertyValue $seriesPlan 'Enabled' $false) -and $seriesPilotJobs.Count -gt 0) {
                Invoke-SeriesQualityPilotJobs -JobList @($jobsList) -PilotJobs $seriesPilotJobs -PilotReusePlan $seriesPlan -Results $results -Failures $failures -Total $sources.Count -MaxParallel $Jobs -ScriptPath $PSCommandPath
            }
            $remainingJobs = @($jobsList | Where-Object { -not [bool](Get-ObjectPropertyValue $_ 'SeriesPilotCompleted' $false) })

            if ($MaxFailures -gt 0 -and $failures.Count -ge $MaxFailures) {
                Write-Warning "MaxFailures ($MaxFailures) atteint apres pilote serie. Sous-dossier interrompu."
                break
            }

            if ($Jobs -eq 2) {
                $subResults = if ($remainingJobs.Count -gt 0) { Invoke-ParallelBatchEncoding -JobList $remainingJobs -ScriptPath $PSCommandPath -ExistingFailureCount $failures.Count } else { @() }
                foreach ($r in $subResults) {
                    $results.Add($r) | Out-Null
                    if ($r.Status -eq 'Failed') {
                        $failures.Add($r) | Out-Null
                    }
                }
                if ($MaxFailures -gt 0 -and $failures.Count -ge $MaxFailures) { break }
            } else {
                foreach ($job in $remainingJobs) {
                    try {
                        $r = Invoke-EncodingJobWithSeriesOverride -Job $job -Index ([int]$job.Index) -Total $sources.Count
                        $results.Add($r) | Out-Null
                    } catch {
                        $err = $_.Exception.Message
                        if ($null -ne $_.InvocationInfo -and -not [string]::IsNullOrWhiteSpace($_.InvocationInfo.PositionMessage)) { $err = "$err`n$($_.InvocationInfo.PositionMessage)" }
                        $f = Register-EncodeFailure -SourcePath ([string]$job.Source) -TargetPath ([string]$job.Target) -ErrorText $err -DisplayLabel "[$($job.Index)/$($sources.Count)]"
                        [void](Add-SeriesMetadataToResult -Result $f -Job $job)
                        $failures.Add($f) | Out-Null
                        $results.Add($f)  | Out-Null
                        if ($MaxFailures -gt 0 -and $failures.Count -ge $MaxFailures) { break }
                    }
                }
            }

            $subRows = @($results | Select-Object -Skip $subResultStart)
            $subFailed = $failures.Count - $subFailureStart
            $subSkipped = @($subRows | Where-Object { $_.Status -like 'Skipped*' }).Count
            $subEncoded = @($subRows | Where-Object { $_.Status -eq 'Encoded' }).Count
            Write-Host ("Resume sous-dossier : encodes={0} ; ignores={1} ; erreurs={2}" -f $subEncoded,$subSkipped,$subFailed) -ForegroundColor Cyan
        }

        if ($totalVideoFound -eq 0) { throw "Aucun fichier video trouve dans les sous-dossiers directs de : $inputRoot" }
    } else {
        $sources = $plannedSources

        if ($sources.Count -eq 0) { throw "Aucun fichier video trouve dans : $inputRoot" }

        Assert-NoRecursiveOutputCollisions -Sources $sources -InputRoot $inputRoot -OutputRoot $outputRoot -Suffix $OutputSuffix

        Write-Host "Mode recursif : $($sources.Count) fichier(s)" -ForegroundColor Green
        Write-Host "Source : $inputRoot" -ForegroundColor Green
        Write-Host "Sortie : $outputRoot" -ForegroundColor Green

        $jobsList = [System.Collections.Generic.List[object]]::new()
        for ($i = 0; $i -lt $sources.Count; $i++) {
            $src = $sources[$i]
            $dst = Get-OutputForSource $src $inputRoot $outputRoot $OutputSuffix
            [void]$jobsList.Add([pscustomobject]@{
                Source = $src.FullName
                Target = $dst
                Index  = $i + 1
            })
        }

        Assert-VapourSynthBatchDiskSpace -JobList @($jobsList) -OutputRoot $outputRoot

        $seriesPlan = Initialize-SeriesQualityReusePlan -JobList @($jobsList)
        $seriesPilotJobs = @($seriesPlan.PilotJobs)
        if ([bool](Get-ObjectPropertyValue $seriesPlan 'Enabled' $false) -and $seriesPilotJobs.Count -gt 0) {
            Invoke-SeriesQualityPilotJobs -JobList @($jobsList) -PilotJobs $seriesPilotJobs -PilotReusePlan $seriesPlan -Results $results -Failures $failures -Total $sources.Count -MaxParallel $Jobs -ScriptPath $PSCommandPath
        }
        $remainingJobs = @($jobsList | Where-Object { -not [bool](Get-ObjectPropertyValue $_ 'SeriesPilotCompleted' $false) })
        if ($MaxFailures -gt 0 -and $failures.Count -ge $MaxFailures) {
            Write-Warning "MaxFailures ($MaxFailures) atteint apres pilote serie. Nouveaux encodages stoppes."
            $remainingJobs = @()
        }

        if ($Jobs -eq 2) {
            $subResults = if ($remainingJobs.Count -gt 0) { Invoke-ParallelBatchEncoding -JobList $remainingJobs -ScriptPath $PSCommandPath -ExistingFailureCount $failures.Count } else { @() }
            foreach ($r in $subResults) {
                $results.Add($r) | Out-Null
                if ($r.Status -eq 'Failed') {
                    $failures.Add($r) | Out-Null
                }
            }
        } else {
            foreach ($job in $remainingJobs) {
                try {
                    $r = Invoke-EncodingJobWithSeriesOverride -Job $job -Index ([int]$job.Index) -Total $sources.Count
                    $results.Add($r) | Out-Null
                } catch {
                    $err = $_.Exception.Message
                    if ($null -ne $_.InvocationInfo -and -not [string]::IsNullOrWhiteSpace($_.InvocationInfo.PositionMessage)) { $err = "$err`n$($_.InvocationInfo.PositionMessage)" }
                    $f = Register-EncodeFailure -SourcePath ([string]$job.Source) -TargetPath ([string]$job.Target) -ErrorText $err -DisplayLabel "[$($job.Index)/$($sources.Count)]"
                    [void](Add-SeriesMetadataToResult -Result $f -Job $job)
                    $failures.Add($f) | Out-Null
                    $results.Add($f)  | Out-Null
                    if ($MaxFailures -gt 0 -and $failures.Count -ge $MaxFailures) { break }
                }
            }
        }
    }
} else {
    $sourceFile  = [System.IO.FileInfo]$inputItem
    $targetPath = $singleTarget
    [void][IO.Directory]::CreateDirectory((Get-ParentDirectorySafe $targetPath))

    try {
        $singleJob = [pscustomobject]@{
            Source = $sourceFile.FullName
            Target = $targetPath
            Index = 1
        }
        $r = Invoke-EncodingJobWithSeriesOverride -Job $singleJob -Index 1 -Total 1
        $results.Add($r) | Out-Null
    } catch {
        $err = $_.Exception.Message
        if ($null -ne $_.InvocationInfo -and -not [string]::IsNullOrWhiteSpace($_.InvocationInfo.PositionMessage)) { $err = "$err`n$($_.InvocationInfo.PositionMessage)" }
        $f = Register-EncodeFailure -SourcePath $sourceFile.FullName -TargetPath $targetPath -ErrorText $err
        $failures.Add($f) | Out-Null
        $results.Add($f)  | Out-Null
    }
}

# ── RESUME ───────────────────────────────────────────────────
Write-Host ''
Write-Host 'Resume :' -ForegroundColor Green
$results | Group-Object Status | Sort-Object Name | ForEach-Object {
    Write-Host ('  {0}: {1}' -f $_.Name, $_.Count) -ForegroundColor Green
}

# ── RAPPORT CSV ──────────────────────────────────────────────
if (-not [string]::IsNullOrWhiteSpace($OutputReport)) {
    $reportRows = @($results | Select-Object Source,Target,Status,Duration,
        @{N='SizeSrc';E={Format-FileSize $_.SizeSrc}},
        @{N='SizeDst';E={Format-FileSize $_.SizeDst}},
        Ratio,QualityMode,FixedCrf,NvencCq,SelectedNvencCq,SelectedCrf,MinVmaf,SeriesQualityRole,SeriesQualityKind,SeriesQualityValue,SeriesQualityReused,SeriesGroupPath,SeriesPilotSource,SeriesQualityCachePath,SeriesExceptionReason,SeriesPilotRole,SeriesPilotOrder,SeriesPilotPercentile,SeriesPilotComplexity,SeriesPilotComplexitySource,SeriesPilotCount,SeriesPilotQualitySpread,SeriesPilotConsensusStatus,SeriesPilotAggregationMethod,FinalVmafEnabled,FinalVmafMean,FinalVmafThreshold,FinalVmafPassed,GopFrames,GopFps,GopTargetSeconds,LogDir,Error)
    Export-EncodeCsvReport -Path $OutputReport -Rows $reportRows
    Write-Host "Rapport exporte : $OutputReport" -ForegroundColor Cyan
}

Export-VmafQuarantineReport

# ── ECHECS ───────────────────────────────────────────────────
if ($failures.Count -gt 0) {
    Write-Host ''
    Write-Host 'Fichiers en echec :' -ForegroundColor Red
    foreach ($f in $failures) {
        Write-Host "  - $($f.Source)" -ForegroundColor Red
        Write-Host "    $($f.Error)"  -ForegroundColor Red
    }
    $script:ExitCode = 1
}
} catch {
    $script:ExitCode = 1
    $script:FatalErrorRecord = $_

    Write-Host ''
    Write-Host 'ERREUR FATALE DU SCRIPT' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red

    if ($null -ne $_.InvocationInfo -and -not [string]::IsNullOrWhiteSpace($_.InvocationInfo.PositionMessage)) {
        Write-Host ''
        Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkRed
    }
} finally {
    try {
        if ($script:_IsParallelChild) {
            if (-not [string]::IsNullOrWhiteSpace($script:_ParallelResultFilePath)) {
                $payload = @{
                    Results             = @($script:Results)
                    Failures            = @($script:Failures)
                    VmafQuarantineRows  = @($script:VmafQuarantineRows)
                    ExitCode            = $script:ExitCode
                    FatalError          = if ($null -ne $script:FatalErrorRecord) { $script:FatalErrorRecord.Exception.Message } else { '' }
                }
                $payloadJson = ConvertTo-Json -InputObject $payload -Depth 10
                Set-Content -LiteralPath $script:_ParallelResultFilePath -Value $payloadJson -Encoding UTF8 -Force
            }
        } else {
            if (Get-Variable -Scope Script -Name 'LocalProgressDashboard' -ErrorAction SilentlyContinue) {
                Complete-LocalProgressDashboard
            }
            Show-FinalReport -Results @($script:Results) -Failures @($script:Failures) -StartTime $script:ScriptStartTime -ExitCode $script:ExitCode -OutputReport $OutputReport -FatalErrorRecord $script:FatalErrorRecord
        }
    } catch {
        $script:ExitCode = 1
        Write-Host ''
        Write-Host 'ERREUR LORS DU RAPPORT FINAL' -ForegroundColor Red
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
    Wait-BeforeScriptExit
    exit $script:ExitCode
}
