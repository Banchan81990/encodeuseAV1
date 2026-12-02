#Requires -Version 7.0
<#
.SYNOPSIS
    Waifu2x-EXT Upscale Batch — Pipeline frames : preprocess + upscale IA + reencodage NVENC.
    Version optimisee pour NVIDIA RTX 5060 Ti (8 Go VRAM) + Ryzen 5950X.

.DESCRIPTION
    Pipeline en 3 etapes par fichier :
      1. Preprocessing + extraction directe des frames via FFmpeg ou VapourSynth
      2. Upscale IA frame-par-frame via RealESRGAN, RealCUGAN ou Waifu2x
      3. Reassemblage + encodage NVENC via FFmpeg

    Utilise les outils CLI de waifu2x-extension-gui (C:\waifu2x-extension-gui).
    Ideal pour les DVD PAL/NTSC (720x576i / 720x480i) d'anime vintage.

.PARAMETER InputDir
    Dossier contenant les videos sources.

.PARAMETER Engine
    Moteur d'upscale IA :
      'realesrgan'  - RealESRGAN (Omni-TurboV1.5-W2xEX, defaut)
      'realcugan'   - RealCUGAN (models-se, meilleur pour anime)

.PARAMETER CuganModel
    Modele RealCUGAN : models-se (defaut), models-pro, models-nose

.PARAMETER CuganNoiseLevel
    Niveau de debruitage RealCUGAN : -1=auto, 0=off, 1=light, 2=medium, 3=heavy. Defaut : -1

.PARAMETER EsrganModel
    Modele RealESRGAN. Defaut : Omni-TurboV1.5-W2xEX
    AnimeVideo-MiniV1.8-W2xEX : vieux fichiers qualite moyenne/basse avec bruit numerique.
    Omni-Smallv2-W2xEX : qualite video x2, reconstruction des details et deblur ameliores.

.PARAMETER OneXProfile
    Profil RealESRGAN 1x : fast utilise AnimeVideo-MiniV1.8-W2xEX ; hq utilise EsrganModel.

.PARAMETER TargetHeight
    Hauteur finale paire. Si superieure a 0, elle remplace TargetScale au reassemblage final.

.PARAMETER ParallelInstances
    Nombre de pipelines complets. Defaut : 1. La valeur 2 augmente la charge GPU, NVENC et disque.

.PARAMETER OverlapEncode
    Chevauche l'encodage NVENC du fichier N avec l'extraction et l'upscale du fichier N+1.
    Disponible uniquement avec une instance ; desactive par defaut et force MaxJobs=1.

.PARAMETER AddTempDirDefenderExclusion
    Ajoute automatiquement une exclusion Defender persistante pour TempDir. Peut provoquer une elevation UAC.

.PARAMETER FrameFormat
    Format des frames intermediaires : jpg haute qualite et rapide (defaut), ou png sans perte.

.EXAMPLE
    .\waifu2x-qtgmc-nvidia.ps1 -InputDir "D:\Anime\DVD"
    .\waifu2x-qtgmc-nvidia.ps1 -InputDir "D:\Anime\DVD" -Engine realcugan -CuganNoiseLevel 2
    .\waifu2x-qtgmc-nvidia.ps1 -InputDir "D:\Anime\DVD" -Engine realesrgan -EsrganModel Anime-HQ-W4xEX -ScaleFactor 4 -TargetScale 4
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [string]$InputDir = "",

    [string]$OutputDir = "",

    [string]$TempDir = "",

    [string]$Extension = 'mkv,mp4,avi,webm,ts',

    [ValidateSet('realesrgan', 'realcugan', 'waifu2x')]
    [string]$Engine = 'realesrgan',

    [ValidateSet('models-se', 'models-pro', 'models-nose')]
    [string]$CuganModel = 'models-se',

    [ValidateRange(-1, 3)]
    [int]$CuganNoiseLevel = -1,

    [string]$EsrganModel = 'Omni-TurboV1.5-W2xEX',

    [ValidateSet('models-cunet', 'models-upconv_7_anime_style_art_rgb', 'models-upconv_7_photo')]
    [string]$Waifu2xModel = 'models-cunet',

    [ValidateRange(-1, 3)]
    [int]$Waifu2xNoiseLevel = 1,

    [ValidateSet('fast', 'hq')]
    [string]$OneXProfile = 'fast',

    [ValidateSet('auto', 'ivtc', 'bob', 'off')]
    [string]$CadenceMode = 'auto',

    [ValidateSet('off', 'bwdif', 'yadif', 'qtgmc')]
    [string]$DeinterlaceFilter = 'qtgmc',

    [switch]$ForceDeinterlace,

    [ValidateSet('off', 'light', 'medium', 'heavy')]
    [string]$DenoiseStrength = 'off',

    [int[]]$GpuDevices = @(0),

    [ValidateRange(1, 4)]
    [int]$ScaleFactor = 2,
    [ValidateRange(1, 4)]
    [int]$TargetScale = 1,

    [ValidateScript({ $_ -eq 0 -or ($_ -ge 144 -and $_ -le 4320 -and ($_ % 2) -eq 0) })]
    [int]$TargetHeight = 0,

    [ValidateSet('av1_nvenc', 'hevc_nvenc', 'h264_nvenc')]
    [string]$Codec = 'hevc_nvenc',

    [ValidateRange(0, 51)]
    [int]$GlobalQuality = 22,

    [ValidateSet('p1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7')]
    [string]$NvencPreset = 'p6',

    [ValidateRange(0, 32)]
    [int]$RcLookahead = 32,

    [ValidateRange(0, 168)]
    [int]$TimeoutHours = 8,

    [ValidateRange(0, 4)]
    [int]$MaxBFrames = 3,

    [ValidateRange(1, 32)]
    [int]$ThreadCount = 8,

    [ValidateRange(1, 2)]
    [int]$MaxJobs = 1,

    [ValidateRange(1, 2)]
    [int]$ParallelInstances = 1,

    [switch]$OverlapEncode,

    [ValidateRange(1, 2)]
    [int]$EncodeSlots = 2,

    [bool]$AddTempDirDefenderExclusion = $true,

    [bool]$Recurse = $true,

    [bool]$PostProcess = $false,

    [bool]$AutoCrop = $true,

    [bool]$GateWeaveFix = $false,

    [ValidateSet('placebo', 'very slow', 'slower', 'slow', 'medium', 'fast', 'faster', 'very fast', 'super fast', 'ultra fast')]
    [string]$QtgmcPreset = 'slow',

    [bool]$QtgmcUltra = $false,

    [ValidateSet('jpg', 'png')]
    [string]$FrameFormat = 'jpg',

    [ValidatePattern('^\d+:\d+:\d+$')]
    [ValidateScript({
        $parts = @($_ -split ':' | ForEach-Object { [int]$_ })
        $parts.Count -eq 3 -and @($parts | Where-Object { $_ -lt 1 -or $_ -gt 8 }).Count -eq 0
    })]
    [string]$AiJobs = '1:2:3',

    [ValidateRange(2, 60)]
    [int]$MonitorIntervalSeconds = 10,

    [ValidateRange(10, 600)]
    [int]$SizeProbeIntervalSeconds = 60,

    [switch]$WorkerMode,

    [ValidateRange(0, 1)]
    [int]$WorkerIndex = 0,

    [ValidateRange(1, 2)]
    [int]$WorkerCount = 1,

    [switch]$CleanupOnly,

    [switch]$ConfirmCleanup,

    [switch]$DisableAutoElevate,

    [switch]$AlreadyElevatedRelaunch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($WorkerIndex -ge $WorkerCount) {
    throw "WorkerIndex invalide ($WorkerIndex) pour WorkerCount=$WorkerCount"
}

function Test-IsAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Convert-ValueToCommandArgument {
    param($Value)

    if ($null -eq $Value) { return $null }
    if ($Value -is [switch]) {
        return if ($Value.IsPresent) { 'true' } else { 'false' }
    }
    if ($Value -is [bool]) {
        return if ($Value) { 'true' } else { 'false' }
    }
    if ($Value -is [array]) {
        return ($Value -join ',')
    }
    return [string]$Value
}

function Get-RelaunchArgumentList {
    param(
        [hashtable]$BoundParameters,
        [string]$ScriptPath
    )

    $args = [System.Collections.Generic.List[string]]::new()
    $args.AddRange([string[]]@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath))

    foreach ($key in ($BoundParameters.Keys | Sort-Object)) {
        if ($key -in @('AlreadyElevatedRelaunch')) { continue }
        $value = $BoundParameters[$key]

        if ($value -is [switch]) {
            if ($value.IsPresent) { $args.Add("-$key") }
            continue
        }

        if ($value -is [bool]) {
            $args.Add("-${key}:$(if ($value) { 'true' } else { 'false' })")
            continue
        }

        $argValue = Convert-ValueToCommandArgument -Value $value
        if ($null -ne $argValue) {
            $args.Add("-$key")
            $args.Add($argValue)
        }
    }

    $args.Add('-AlreadyElevatedRelaunch')
    return $args.ToArray()
}

function Invoke-SelfElevationIfNeeded {
    param(
        [hashtable]$BoundParameters
    )

    if ($DisableAutoElevate -or $WorkerMode -or $CleanupOnly -or $AlreadyElevatedRelaunch) { return }
    if (-not $AddTempDirDefenderExclusion) { return }
    if (Test-IsAdministrator) { return }

    $scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
    if (-not $scriptPath -or -not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        Write-Host "WARN : auto-elevation impossible, chemin du script introuvable." -ForegroundColor Yellow
        return
    }

    $pwshExe = Join-Path $PSHOME 'pwsh.exe'
    if (-not (Test-Path -LiteralPath $pwshExe -PathType Leaf)) {
        $pwshExe = (Get-Command pwsh -ErrorAction Stop).Source
    }

    $args = Get-RelaunchArgumentList -BoundParameters $BoundParameters -ScriptPath $scriptPath
    Write-Host "INFO : relance en administrateur pour l'exclusion Defender persistante de TempDir et les controles systeme..." -ForegroundColor Cyan
    try {
        $proc = Start-Process -FilePath $pwshExe -ArgumentList $args -Verb RunAs -PassThru
        if ($proc) {
            Write-Host "INFO : instance administrateur lancee, fermeture de l'instance non admin." -ForegroundColor Cyan
            exit 0
        }
    } catch {
        Write-Host "WARN : auto-elevation refusee ou impossible : $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "WARN : poursuite sans elevation ; l'exclusion Defender automatique peut echouer." -ForegroundColor Yellow
    }
}

# ── Configuration outils ─────────────────────────────────────────────────────
$Waifu2xRoot      = "C:\waifu2x-extension-gui"
$EsrganExe        = Join-Path $Waifu2xRoot "realesrgan-ncnn-vulkan\realesrgan-ncnn-vulkan_waifu2xEX.exe"
$CuganExe         = Join-Path $Waifu2xRoot "realcugan-ncnn-vulkan\realcugan-ncnn-vulkan_W2xEX.exe"
$Waifu2xExe       = Join-Path $Waifu2xRoot "waifu2x-ncnn-vulkan\waifu2x-ncnn-vulkan_waifu2xEX.exe"
$EsrganModels     = Join-Path $Waifu2xRoot "realesrgan-ncnn-vulkan\models"
$CuganModelsDir   = Join-Path $Waifu2xRoot "realcugan-ncnn-vulkan"
$Waifu2xModelsDir = Join-Path $Waifu2xRoot "waifu2x-ncnn-vulkan"
$FfmpegExe        = "C:\ffmpeg\ffmpeg.exe"
$FfprobeExe       = "C:\ffmpeg\ffprobe.exe"
$MkvmergeExe      = "C:\Program Files\MKVToolNix\mkvmerge.exe"
$MkvpropeditExe   = "C:\Program Files\MKVToolNix\mkvpropedit.exe"

function Invoke-NativeProcessCapture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowEmptyCollection()][string[]]$ArgumentList = @(),
        [string]$WorkingDirectory = ''
    )

    if ([string]::IsNullOrWhiteSpace($FilePath)) {
        throw 'Le chemin du processus natif est vide.'
    }

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.WorkingDirectory = if ([string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        (Get-Location).ProviderPath
    } else {
        [System.IO.Path]::GetFullPath($WorkingDirectory)
    }
    foreach ($argument in $ArgumentList) {
        $startInfo.ArgumentList.Add([string]$argument)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            throw "Le processus n'a pas demarre : $FilePath"
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        return [pscustomobject]@{
            ExitCode = [int]$process.ExitCode
            StdOut   = [string]$stdout
            StdErr   = [string]$stderr
        }
    } catch {
        throw "Capture du processus natif impossible ($FilePath) : $($_.Exception.Message)"
    } finally {
        $process.Dispose()
    }
}

function Read-MenuChoice {
    param(
        [Parameter(Mandatory)]
        [string]$Prompt,

        [Parameter(Mandatory)]
        [string[]]$Allowed,

        [Parameter(Mandatory)]
        [string]$Default
    )

    while ($true) {
        $value = Read-Host $Prompt
        if ([string]::IsNullOrWhiteSpace($value)) { return $Default }
        $value = $value.Trim()
        if ($Allowed -contains $value) { return $value }
        Write-Host "  ERREUR : choix invalide. Valeurs autorisees : $($Allowed -join ', ')." -ForegroundColor Red
    }
}

function Resolve-RealEsrganModelAlias {
    param([Parameter(Mandatory)][string]$Model)

    if ($Model -eq '2x_AnimeJaNai_V2') {
        $replacement = 'Omni-Smallv2-W2xEX'
        return [pscustomobject]@{
            Model    = $replacement
            Migrated = $true
            Warning  = "Le modele historique '2x_AnimeJaNai_V2' est absent ; migration automatique vers '$replacement'."
        }
    }

    return [pscustomobject]@{ Model=$Model; Migrated=$false; Warning='' }
}

function Get-Waifu2xExtensionVersion {
    param([Parameter(Mandatory)][string]$RootPath)

    $versionFile = Join-Path $RootPath 'current_version.txt'
    if (-not (Test-Path -LiteralPath $versionFile -PathType Leaf)) {
        return [pscustomobject]@{ Success=$false; Version=''; Error="fichier de version absent : $versionFile" }
    }

    try {
        $version = (Get-Content -LiteralPath $versionFile -Raw -ErrorAction Stop).Trim()
        if ([string]::IsNullOrWhiteSpace($version)) {
            return [pscustomobject]@{ Success=$false; Version=''; Error="fichier de version vide : $versionFile" }
        }
        return [pscustomobject]@{ Success=$true; Version=$version; Error='' }
    } catch {
        return [pscustomobject]@{ Success=$false; Version=''; Error="lecture de version impossible : $($_.Exception.Message)" }
    }
}

function Get-AiModelFilePairInfo {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ParamPath)

    $binPath = [System.IO.Path]::ChangeExtension($ParamPath, '.bin')
    $currentPath = $ParamPath
    try {
        foreach ($currentPath in @($ParamPath, $binPath)) {
            if (-not (Test-Path -LiteralPath $currentPath -PathType Leaf)) {
                return [pscustomobject]@{ Success=$false; Error="Fichier modele requis absent ou non regulier : $currentPath" }
            }
            $item = Get-Item -LiteralPath $currentPath -ErrorAction Stop
            if ($item.Length -le 0) {
                return [pscustomobject]@{ Success=$false; Error="Fichier modele requis vide : $currentPath" }
            }
        }
        $currentPath = $ParamPath
        $paramHash = (Get-FileHash -LiteralPath $ParamPath -Algorithm SHA256 -ErrorAction Stop).Hash
        $currentPath = $binPath
        $binHash = (Get-FileHash -LiteralPath $binPath -Algorithm SHA256 -ErrorAction Stop).Hash
        return [pscustomobject]@{
            Success=$true; Error=''; ParamPath=$ParamPath; BinPath=$binPath;
            ParamSha256=$paramHash; BinSha256=$binHash
        }
    } catch {
        return [pscustomobject]@{ Success=$false; Error="Lecture du fichier modele impossible ($currentPath) : $($_.Exception.Message)" }
    }
}

function Get-RealEsrganSupportedScales {
    param([Parameter(Mandatory)][string]$Model)

    switch -Regex ($Model) {
        '^realesr-animevideov3$'                         { return [int[]]@(2, 3, 4) }
        '(W2x|MiniV1\.8)'                               { return [int[]]@(2) }
        '(^realesrgan-x4plus(-anime)?$|W4x|(?:^|-)x4$)' { return [int[]]@(4) }
    }

    $detected = [System.Collections.Generic.List[int]]::new()
    foreach ($scale in 2..4) {
        if (Test-Path -LiteralPath (Join-Path $EsrganModels "${Model}-x${scale}.param") -PathType Leaf) {
            [void]$detected.Add($scale)
        }
    }
    return $detected.ToArray()
}

function Resolve-AiScaleConfiguration {
    param(
        [string]$SelectedEngine,
        [int]$RequestedScaleFactor,
        [int]$RequestedTargetScale,
        [int]$RequestedTargetHeight,
        [string]$SelectedOneXProfile,
        [string]$SelectedEsrganModel,
        [string]$SelectedCuganModel,
        [int]$SelectedCuganNoiseLevel,
        [string]$SelectedWaifu2xModel,
        [int]$SelectedWaifu2xNoiseLevel
    )

    $resolvedScale = $RequestedScaleFactor
    $effectiveModel = $SelectedEsrganModel
    $resolvedCuganNoiseLevel = $SelectedCuganNoiseLevel

    switch ($SelectedEngine) {
        'realesrgan' {
            if ($RequestedTargetHeight -eq 0 -and $RequestedTargetScale -eq 1 -and $SelectedOneXProfile -eq 'fast') {
                $effectiveModel = 'AnimeVideo-MiniV1.8-W2xEX'
                $resolvedScale = 2
                break
            }

            $supported = @(Get-RealEsrganSupportedScales -Model $effectiveModel)
            $minimumScale = if ($RequestedTargetHeight -gt 0) { 1 } else { [math]::Max(2, $RequestedTargetScale) }
            if ($supported.Count -eq 0) {
                if ($RequestedScaleFactor -notin 2, 3, 4) {
                    throw "Echelle IA RealESRGAN invalide pour le modele personnalise '$effectiveModel' : x$RequestedScaleFactor."
                }
                $resolvedScale = $RequestedScaleFactor
                break
            }

            if ($RequestedScaleFactor -in $supported -and $RequestedScaleFactor -ge $minimumScale) {
                $resolvedScale = $RequestedScaleFactor
                break
            }

            $candidate = @($supported | Where-Object { $_ -ge $minimumScale } | Sort-Object | Select-Object -First 1)
            if ($candidate.Count -eq 0) {
                throw "Combinaison RealESRGAN incompatible : modele '$effectiveModel' (echelles $([string]::Join(', ', @($supported | ForEach-Object { "x$_" })))) pour une cible x$RequestedTargetScale."
            }
            $resolvedScale = [int]$candidate[0]
        }
        'realcugan' {
            $resolvedScale = if ($RequestedTargetHeight -gt 0) {
                $RequestedScaleFactor
            } elseif ($RequestedTargetScale -eq 1) {
                2
            } else {
                $RequestedTargetScale
            }
            if ($SelectedCuganModel -eq 'models-nose' -and $resolvedScale -ne 2) {
                throw "RealCUGAN models-nose est disponible uniquement en x2."
            }
            if ($SelectedCuganModel -eq 'models-nose') {
                $resolvedCuganNoiseLevel = 0
            }
            if ($resolvedScale -in 3, 4 -and $SelectedCuganNoiseLevel -in 1, 2) {
                throw "RealCUGAN noise=$SelectedCuganNoiseLevel n'est disponible qu'en x2 ; utiliser noise=-1, 0 ou 3 en x$resolvedScale."
            }
        }
        'waifu2x' {
            $resolvedScale = if ($RequestedTargetHeight -gt 0) {
                $RequestedScaleFactor
            } else {
                switch ($RequestedTargetScale) {
                    1 {
                        if ($SelectedWaifu2xModel -eq 'models-cunet' -and $SelectedWaifu2xNoiseLevel -ge 0) { 1 } else { 2 }
                    }
                    2 { 2 }
                    3 { 4 }
                    4 { 4 }
                }
            }
            if ($resolvedScale -notin 1, 2, 4) {
                throw "Waifu2x accepte uniquement les echelles IA x1, x2 ou x4 dans ce pipeline."
            }
        }
    }

    return [pscustomobject]@{
        ScaleFactor           = $resolvedScale
        EffectiveEsrganModel  = $effectiveModel
        CuganNoiseLevel       = $resolvedCuganNoiseLevel
    }
}

# ── Gestion centralisee des processus externes ───────────────────────────────
function Resolve-RealCuganParallelConfiguration {
    param(
        [Parameter(Mandatory)][string]$EngineName,
        [Parameter(Mandatory)][string]$ModelName,
        [ValidateRange(1, 2)][int]$RequestedInstances
    )

    if ($EngineName -eq 'realcugan' -and $ModelName -eq 'models-pro' -and $RequestedInstances -gt 1) {
        return [pscustomobject]@{
            EffectiveInstances = 1
            Adjusted           = $true
            Warning            = 'RealCUGAN models-pro sur RTX 5060 Ti 8 Go est force a 1 instance : deux processus partagent la VRAM sans gain mesure et peuvent echouer.'
        }
    }

    return [pscustomobject]@{
        EffectiveInstances = $RequestedInstances
        Adjusted           = $false
        Warning            = ''
    }
}

function Enter-PipelineInstanceLock {
    param([string]$MutexName = 'Local\Waifu2xQtgmcNvidiaPipeline')

    $mutex = $null
    try {
        $mutex = [System.Threading.Mutex]::new($false, $MutexName)
        $acquired = $false
        try {
            $acquired = $mutex.WaitOne(0)
        } catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }

        if (-not $acquired) {
            $mutex.Dispose()
            return [pscustomobject]@{ Acquired=$false; Error='une autre instance detient deja le verrou du pipeline' }
        }

        $script:PipelineInstanceMutex = $mutex
        $script:PipelineInstanceMutexOwned = $true
        return [pscustomobject]@{ Acquired=$true; Error='' }
    } catch {
        if ($mutex) { try { $mutex.Dispose() } catch {} }
        return [pscustomobject]@{ Acquired=$false; Error=$_.Exception.Message }
    }
}

function Exit-PipelineInstanceLock {
    $mutexVariable = Get-Variable -Name PipelineInstanceMutex -Scope Script -ErrorAction SilentlyContinue
    $ownedVariable = Get-Variable -Name PipelineInstanceMutexOwned -Scope Script -ErrorAction SilentlyContinue
    if (-not $mutexVariable -or -not $ownedVariable -or -not [bool]$ownedVariable.Value) { return }

    $mutex = $mutexVariable.Value
    try { $mutex.ReleaseMutex() } catch {}
    try { $mutex.Dispose() } catch {}
    $script:PipelineInstanceMutexOwned = $false
    $script:PipelineInstanceMutex = $null
}

$script:PipelineInstanceMutex = $null
$script:PipelineInstanceMutexOwned = $false
$script:ManagedProcesses = [hashtable]::Synchronized(@{})
$script:PendingEncodeArtifacts = [hashtable]::Synchronized(@{})
$script:CleanupStarted = $false
$script:CleanupHandlersRegistered = $false
$script:JobHandle = [IntPtr]::Zero
$script:JobObjectReady = $false
$script:LastDiagnosticWrite = [datetime]::MinValue
$script:PreferredGpuScaleFilter = ''
$script:CancelHandler = $null
$script:ManagedFrameCachePath = ''
$script:ManagedFrameCacheRoot = ''
$script:ManagedFrameCaches = @()
$script:ManagedFrameCachePurged = $true

function Write-CleanupLog {
    param(
        [string]$Message,
        [string]$Level = 'INFO'
    )
    try {
        if (Get-Command Write-Log -CommandType Function -ErrorAction SilentlyContinue) {
            Write-Log $Message $Level
        } else {
            $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
            $line = "[$ts][$Level] $Message"
            switch ($Level) {
                'ERROR' { Write-Host $line -ForegroundColor Red }
                'WARN'  { Write-Host $line -ForegroundColor Yellow }
                'DEBUG' { Write-Host $line -ForegroundColor DarkGray }
                'OK'    { Write-Host $line -ForegroundColor Green }
                default { Write-Host $line }
            }
        }
    } catch {
        Write-Host "[CLEANUP][$Level] $Message"
    }
}

function Remove-ManagedFrameCache {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CachePath,
        [Parameter(Mandatory)][string]$AllowedRoot,
        [string]$Phase = 'cleanup'
    )

    $result = [ordered]@{
        Success   = $false
        Removed   = $false
        CachePath = ''
        FileCount = [int64]0
        Bytes     = [int64]0
        Error     = ''
        Phase     = $Phase
    }

    try {
        if ([string]::IsNullOrWhiteSpace($CachePath) -or [string]::IsNullOrWhiteSpace($AllowedRoot)) {
            throw 'chemin de cache ou racine autorisee vide'
        }

        $cacheFull = [System.IO.Path]::GetFullPath($CachePath).TrimEnd('\')
        $rootFull = [System.IO.Path]::GetFullPath($AllowedRoot).TrimEnd('\')
        $result.CachePath = $cacheFull
        $leaf = [System.IO.Path]::GetFileName($cacheFull)
        $parent = [System.IO.Path]::GetDirectoryName($cacheFull)
        if ([string]::IsNullOrWhiteSpace($parent)) {
            throw "parent du cache introuvable : $cacheFull"
        }
        $parent = $parent.TrimEnd('\')

        if (-not [string]::Equals($parent, $rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "cache hors racine autorisee : $cacheFull"
        }
        if ($leaf -notmatch '^_(?:waifu2x_)?tmp_frames(?:_w\d+)?$') {
            throw "nom de cache non gere : $leaf"
        }

        if (-not (Test-Path -LiteralPath $cacheFull)) {
            $result.Success = $true
            return [pscustomobject]$result
        }

        $cacheItem = Get-Item -LiteralPath $cacheFull -Force -ErrorAction Stop
        if (-not $cacheItem.PSIsContainer) {
            throw 'le cache gere n''est pas un dossier'
        }
        if (($cacheItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'le cache gere est un reparse point'
        }

        foreach ($entry in Get-ChildItem -LiteralPath $cacheFull -Force -Recurse -ErrorAction Stop) {
            if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "reparse point refuse dans le cache : $($entry.FullName)"
            }
            if (-not $entry.PSIsContainer) {
                $result.FileCount++
                $result.Bytes += [int64]$entry.Length
            }
        }

        Remove-Item -LiteralPath $cacheFull -Recurse -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $cacheFull) {
            throw 'suppression incomplete du cache'
        }
        $result.Success = $true
        $result.Removed = $true
    } catch {
        $result.Error = $_.Exception.Message
    }

    return [pscustomobject]$result
}

function Get-ManagedFrameCacheDescriptors {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CurrentCachePath,
        [Parameter(Mandatory)][string]$AllowedRoot,
        [ValidateRange(1, 2)][int]$ParallelInstances = 1,
        [switch]$WorkerMode,
        [switch]$CustomTempDirRequested
    )

    $rootFull = [System.IO.Path]::GetFullPath($AllowedRoot)
    $descriptors = [System.Collections.Generic.List[object]]::new()
    $descriptors.Add([pscustomobject]@{
        CachePath   = [System.IO.Path]::GetFullPath($CurrentCachePath)
        AllowedRoot = $rootFull
    })

    if (-not $WorkerMode -and $ParallelInstances -gt 1) {
        for ($workerCacheIndex = 0; $workerCacheIndex -lt $ParallelInstances; $workerCacheIndex++) {
            $workerLeaf = if ($CustomTempDirRequested) {
                "_waifu2x_tmp_frames_w$workerCacheIndex"
            } else {
                "_tmp_frames_w$workerCacheIndex"
            }
            $descriptors.Add([pscustomobject]@{
                CachePath   = Join-Path $rootFull $workerLeaf
                AllowedRoot = $rootFull
            })
        }
    }

    return $descriptors.ToArray()
}

function Initialize-ProcessJobObject {
    try {
        if (-not ('NativeJobApi' -as [type])) {
            $nativeJobCode = @"
using System;
using System.Runtime.InteropServices;

[StructLayout(LayoutKind.Sequential)]
public struct JOBOBJECT_BASIC_LIMIT_INFORMATION {
    public long PerProcessUserTimeLimit;
    public long PerJobUserTimeLimit;
    public uint LimitFlags;
    public UIntPtr MinimumWorkingSetSize;
    public UIntPtr MaximumWorkingSetSize;
    public uint ActiveProcessLimit;
    public long Affinity;
    public uint PriorityClass;
    public uint SchedulingClass;
}

[StructLayout(LayoutKind.Sequential)]
public struct IO_COUNTERS {
    public ulong ReadOperationCount;
    public ulong WriteOperationCount;
    public ulong OtherOperationCount;
    public ulong ReadTransferCount;
    public ulong WriteTransferCount;
    public ulong OtherTransferCount;
}

[StructLayout(LayoutKind.Sequential)]
public struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
    public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
    public IO_COUNTERS IoInfo;
    public UIntPtr ProcessMemoryLimit;
    public UIntPtr JobMemoryLimit;
    public UIntPtr PeakProcessMemoryUsed;
    public UIntPtr PeakJobMemoryUsed;
}

public static class NativeJobApi {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr CreateJobObject(IntPtr lpJobAttributes, string lpName);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetInformationJobObject(IntPtr hJob, int jobObjectInfoClass, IntPtr lpJobObjectInfo, uint cbJobObjectInfoLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool AssignProcessToJobObject(IntPtr hJob, IntPtr hProcess);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr hObject);
}
"@
            Add-Type -TypeDefinition $nativeJobCode -Language CSharp -ErrorAction Stop
        }

        $jobName = "waifu2x_qtgmc_$PID"
        $script:JobHandle = [NativeJobApi]::CreateJobObject([IntPtr]::Zero, $jobName)
        if ($script:JobHandle -eq [IntPtr]::Zero) {
            Write-CleanupLog "CLEANUP : Job Object indisponible ; fallback cleanup recursif actif." WARN
            return
        }

        $limitInfo = [JOBOBJECT_EXTENDED_LIMIT_INFORMATION]::new()
        $limitInfo.BasicLimitInformation.LimitFlags = 0x00002000 # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        $length = [Runtime.InteropServices.Marshal]::SizeOf($limitInfo)
        $ptr = [Runtime.InteropServices.Marshal]::AllocHGlobal($length)
        try {
            [Runtime.InteropServices.Marshal]::StructureToPtr($limitInfo, $ptr, $false)
            $ok = [NativeJobApi]::SetInformationJobObject($script:JobHandle, 9, $ptr, [uint32]$length)
            if (-not $ok) {
                Write-CleanupLog "CLEANUP : configuration KillOnJobClose refusee ; fallback cleanup recursif actif." WARN
                [void][NativeJobApi]::CloseHandle($script:JobHandle)
                $script:JobHandle = [IntPtr]::Zero
                return
            }
        } finally {
            [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)
        }

        $script:JobObjectReady = $true
        Write-CleanupLog "CLEANUP : Job Object KillOnJobClose actif." DEBUG
    } catch {
        Write-CleanupLog "CLEANUP : Job Object indisponible ($($_.Exception.Message)) ; fallback cleanup recursif actif." WARN
        $script:JobObjectReady = $false
        $script:JobHandle = [IntPtr]::Zero
    }
}

function Add-ProcessToJobObject {
    param([System.Diagnostics.Process]$Process)
    if (-not $script:JobObjectReady -or $script:JobHandle -eq [IntPtr]::Zero -or -not $Process) { return }
    try {
        if (-not $Process.HasExited) {
            $ok = [NativeJobApi]::AssignProcessToJobObject($script:JobHandle, $Process.Handle)
            if (-not $ok) {
                Write-CleanupLog "CLEANUP : assignation Job Object refusee pour PID $($Process.Id), fallback registre actif." WARN
            }
        }
    } catch {
        Write-CleanupLog "CLEANUP : assignation Job Object impossible pour PID $($Process.Id) : $($_.Exception.Message)" WARN
    }
}

function Register-ManagedProcess {
    param(
        [System.Diagnostics.Process]$Process,
        [string]$Label
    )
    if (-not $Process) { return $null }
    try {
        $script:ManagedProcesses[[int]$Process.Id] = [pscustomobject]@{
            Process   = $Process
            Label     = $Label
            StartedAt = Get-Date
        }
        Add-ProcessToJobObject -Process $Process
        Write-CleanupLog "PROCESS REG : $Label PID=$($Process.Id)" DEBUG
    } catch {
        Write-CleanupLog "PROCESS REG WARN : $Label PID=$($Process.Id) non enregistre : $($_.Exception.Message)" WARN
    }
    return $Process
}

function Unregister-ManagedProcess {
    param([System.Diagnostics.Process]$Process)
    if (-not $Process) { return }
    try {
        if ($script:ManagedProcesses.ContainsKey([int]$Process.Id)) {
            $script:ManagedProcesses.Remove([int]$Process.Id)
            Write-CleanupLog "PROCESS UNREG : PID=$($Process.Id)" DEBUG
        }
    } catch {}
}

function Register-PendingEncodeArtifact {
    param([psobject]$Context)

    if (-not $Context -or -not $Context.Process) { return }
    try {
        $script:PendingEncodeArtifacts[[int]$Context.Process.Id] = $Context
        Write-CleanupLog "ENCODE ARTIFACT REG : PID=$($Context.Process.Id) | $($Context.FileName)" DEBUG
    } catch {
        Write-CleanupLog "ENCODE ARTIFACT WARN : enregistrement impossible pour $($Context.FileName) : $($_.Exception.Message)" WARN
    }
}

function Unregister-PendingEncodeArtifact {
    param([psobject]$Context)

    if (-not $Context -or -not $Context.Process) { return }
    try {
        $processId = [int]$Context.Process.Id
        if ($script:PendingEncodeArtifacts.ContainsKey($processId)) {
            $script:PendingEncodeArtifacts.Remove($processId)
            Write-CleanupLog "ENCODE ARTIFACT UNREG : PID=$processId" DEBUG
        }
    } catch {}
}

function Get-ChildProcessIds {
    param(
        [int]$RootPid,
        [switch]$PassThruStatus
    )
    $result = [System.Collections.Generic.List[int]]::new()
    $visited = [System.Collections.Generic.HashSet[int]]::new()
    $enumerationErrors = [System.Collections.Generic.List[string]]::new()

    function Add-Children {
        param([int]$ParentPid)
        try {
            $children = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $ParentPid" -ErrorAction Stop)
            foreach ($child in $children) {
                $childPid = [int]$child.ProcessId
                if ($visited.Add($childPid)) {
                    Add-Children -ParentPid $childPid
                    [void]$result.Add($childPid)
                }
            }
        } catch {
            $enumerationErrors.Add("PID parent $ParentPid : $($_.Exception.Message)")
        }
    }

    Add-Children -ParentPid $RootPid
    if ($PassThruStatus) {
        return [pscustomobject]@{
            Success    = ($enumerationErrors.Count -eq 0)
            ProcessIds = @($result.ToArray())
            Error      = ($enumerationErrors -join ' | ')
        }
    }
    return $result.ToArray()
}

function Stop-ManagedProcessTree {
    param(
        [System.Diagnostics.Process]$Process = $null,
        [int]$ProcessId = 0,
        [string]$Label = 'process',
        [string]$Reason = 'cleanup',
        [ValidateRange(100, 30000)][int]$WaitTimeoutMilliseconds = 5000,
        [switch]$PassThru
    )

    $targetPid = if ($Process) { [int]$Process.Id } else { [int]$ProcessId }
    if ($targetPid -le 0) {
        if ($PassThru) {
            return [pscustomobject]@{ Stopped=$true; EnumerationReliable=$true; TargetPid=$targetPid; ProcessIds=@(); RemainingPids=@() }
        }
        return
    }

    $initialEnumeration = Get-ChildProcessIds -RootPid $targetPid -PassThruStatus
    $enumerationReliable = [bool]$initialEnumeration.Success
    if (-not $enumerationReliable) {
        Write-CleanupLog "CLEANUP : enumeration descendants non fiable pour $Label : $($initialEnumeration.Error)" ERROR
    }
    $allPids = [System.Collections.Generic.List[int]]::new()
    foreach ($knownPid in @($initialEnumeration.ProcessIds) + $targetPid) {
        if (-not $allPids.Contains([int]$knownPid)) {
            $allPids.Add([int]$knownPid)
        }
    }

    foreach ($pidToStop in @($allPids.ToArray())) {
        if ($pidToStop -eq $PID) { continue }
        try {
            $proc = Get-Process -Id $pidToStop -ErrorAction SilentlyContinue
            if ($proc) {
                Write-CleanupLog "CLEANUP : arret $($proc.ProcessName) PID=$pidToStop ($Label, raison=$Reason)" WARN
                Stop-Process -Id $pidToStop -Force -ErrorAction Stop
            }
        } catch {
            Write-CleanupLog "CLEANUP : arret PID=$pidToStop impossible ($Label) : $($_.Exception.Message)" ERROR
        }

    }

    $deadline = [datetime]::UtcNow.AddMilliseconds($WaitTimeoutMilliseconds)
    $remainingPids = @()
    $stableEmptyScans = 0
    do {
        $rescan = Get-ChildProcessIds -RootPid $targetPid -PassThruStatus
        if (-not $rescan.Success) {
            $enumerationReliable = $false
            Write-CleanupLog "CLEANUP : recontrole descendants non fiable pour $Label : $($rescan.Error)" ERROR
        } else {
            foreach ($discoveredPid in @($rescan.ProcessIds)) {
                $discoveredPid = [int]$discoveredPid
                if (-not $allPids.Contains($discoveredPid)) {
                    $allPids.Add($discoveredPid)
                    try {
                        $discoveredProcess = Get-Process -Id $discoveredPid -ErrorAction SilentlyContinue
                        if ($discoveredProcess) {
                            Write-CleanupLog "CLEANUP : arret descendant tardif $($discoveredProcess.ProcessName) PID=$discoveredPid ($Label)" WARN
                            Stop-Process -Id $discoveredPid -Force -ErrorAction Stop
                        }
                    } catch {
                        Write-CleanupLog "CLEANUP : arret descendant tardif PID=$discoveredPid impossible ($Label) : $($_.Exception.Message)" ERROR
                    }
                }
            }
        }

        $remainingPids = @(
            foreach ($candidatePid in @($allPids.ToArray())) {
                if ($candidatePid -ne $PID -and (Get-Process -Id $candidatePid -ErrorAction SilentlyContinue)) {
                    [int]$candidatePid
                }
            }
        )
        if ($rescan.Success -and $remainingPids.Count -eq 0 -and @($rescan.ProcessIds).Count -eq 0) {
            $stableEmptyScans++
        } else {
            $stableEmptyScans = 0
        }
        if ($stableEmptyScans -ge 2 -or [datetime]::UtcNow -ge $deadline) { break }
        Start-Sleep -Milliseconds 100
    } while ($true)

    $stopped = $enumerationReliable -and $remainingPids.Count -eq 0 -and $stableEmptyScans -ge 2
    if (-not $stopped) {
        Write-CleanupLog "CLEANUP : arbre encore actif pour $Label : PID=$($remainingPids -join ',')" ERROR
    } else {
        foreach ($stoppedPid in $allPids) {
            try { [void]$script:ManagedProcesses.Remove($stoppedPid) } catch {}
        }
    }
    if ($PassThru) {
        return [pscustomobject]@{
            Stopped             = $stopped
            EnumerationReliable = $enumerationReliable
            TargetPid           = $targetPid
            ProcessIds          = @($allPids.ToArray())
            RemainingPids       = @($remainingPids)
        }
    }
}

function Invoke-ScriptCleanup {
    param(
        [string]$Reason = 'cleanup',
        [int]$ExitCode = 0
    )
    if ($script:CleanupStarted) { return }
    $script:CleanupStarted = $true

    Write-CleanupLog "CLEANUP : debut ($Reason, exit=$ExitCode)" WARN
    $cleanupProcessesStopped = -not (Get-Variable -Name StorageStopUnconfirmed -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    $entries = @($script:ManagedProcesses.GetEnumerator())
    foreach ($entry in $entries) {
        $info = $entry.Value
        $stopResult = Stop-ManagedProcessTree -Process $info.Process -Label $info.Label -Reason $Reason -PassThru
        if (-not $stopResult.Stopped) {
            $cleanupProcessesStopped = $false
        }
        try {
            if ((Get-Command Complete-LiteralRedirectProcess -CommandType Function -ErrorAction SilentlyContinue) -and
                $info.Process -and $info.Process.HasExited) {
                Complete-LiteralRedirectProcess -Process $info.Process
            }
        } catch {
            $cleanupProcessesStopped = $false
            Write-CleanupLog "CLEANUP : finalisation journal PID=$($info.Process.Id) impossible : $($_.Exception.Message)" WARN
        }
    }
    $script:ManagedProcesses.Clear()

    if ($script:JobHandle -ne [IntPtr]::Zero) {
        try {
            [void][NativeJobApi]::CloseHandle($script:JobHandle)
            Write-CleanupLog "CLEANUP : Job Object ferme." DEBUG
        } catch {}
        $script:JobHandle = [IntPtr]::Zero
        $script:JobObjectReady = $false
    }

    $artifactEntries = @($script:PendingEncodeArtifacts.GetEnumerator())
    foreach ($entry in $artifactEntries) {
        $context = $entry.Value
        $processExited = $true
        try {
            if ($context.Process -and -not $context.Process.HasExited) {
                $stopResult = Stop-ManagedProcessTree -Process $context.Process -Label "ffmpeg encode $($context.FileName)" -Reason $Reason -PassThru
                if (-not $stopResult.Stopped) {
                    $cleanupProcessesStopped = $false
                }
            }
            $processExited = -not $context.Process -or $context.Process.HasExited
            if ($processExited -and $context.Process -and
                (Get-Command Complete-LiteralRedirectProcess -CommandType Function -ErrorAction SilentlyContinue)) {
                Complete-LiteralRedirectProcess -Process $context.Process
            }
        } catch {
            $processExited = $false
        }

        if ($processExited) {
            if (-not $context.OutputValidated) {
                if ($context.OutputFile -and (Test-Path -LiteralPath $context.OutputFile)) {
                    Write-CleanupLog "CLEANUP : sortie partielle non validee conservee : $($context.OutputFile)" WARN
                }
                if ($context.FrameDir -and (Test-Path -LiteralPath $context.FrameDir)) {
                    Write-CleanupLog "CLEANUP : frames non validees incluses dans la purge du cache gere : $($context.FrameDir)" WARN
                }
            } elseif ($context.FinalOutputFile) {
                Write-CleanupLog "CLEANUP : sortie validee conservee : $($context.FinalOutputFile)" DEBUG
                if ($context.FrameDir -and (Test-Path -LiteralPath $context.FrameDir)) {
                    Remove-Item -LiteralPath $context.FrameDir -Recurse -Force -ErrorAction SilentlyContinue
                    Write-CleanupLog "CLEANUP : frames encode supprimees apres validation : $($context.FrameDir)" DEBUG
                }
            }
        } else {
            $cleanupProcessesStopped = $false
            Write-CleanupLog "CLEANUP : PID encode toujours actif ; artefacts conserves pour eviter une suppression pendant lecture : $($context.FileName)" ERROR
        }

        if ($context.Semaphore) {
            try { [void]$context.Semaphore.Release() } catch {}
            try { $context.Semaphore.Dispose() } catch {}
            $context.Semaphore = $null
        }
        try { if ($context.Process) { $context.Process.Dispose() } } catch {}
    }
    $script:PendingEncodeArtifacts.Clear()
    if ($cleanupProcessesStopped -and -not $script:ManagedFrameCachePurged) {
        $registeredFrameCaches = @($script:ManagedFrameCaches)
        if ($registeredFrameCaches.Count -eq 0 -and
            -not [string]::IsNullOrWhiteSpace($script:ManagedFrameCachePath) -and
            -not [string]::IsNullOrWhiteSpace($script:ManagedFrameCacheRoot)) {
            $registeredFrameCaches = @([pscustomobject]@{
                CachePath   = $script:ManagedFrameCachePath
                AllowedRoot = $script:ManagedFrameCacheRoot
            })
        }

        $allFrameCachesPurged = $registeredFrameCaches.Count -gt 0
        foreach ($cacheDescriptor in $registeredFrameCaches) {
            $cleanupPurge = Remove-ManagedFrameCache `
                -CachePath $cacheDescriptor.CachePath `
                -AllowedRoot $cacheDescriptor.AllowedRoot `
                -Phase 'CLEANUP'
            if ($cleanupPurge.Success) {
                Write-CleanupLog ("TEMP PURGE CLEANUP : {0} fichier(s), {1:N2} Gio liberes | {2}" -f `
                    $cleanupPurge.FileCount,($cleanupPurge.Bytes / 1GB),$cleanupPurge.CachePath) OK
            } else {
                $allFrameCachesPurged = $false
                Write-CleanupLog "TEMP PURGE CLEANUP ERR : $($cleanupPurge.Error)" ERROR
            }
        }
        if ($allFrameCachesPurged) {
            $script:ManagedFrameCachePurged = $true
        }
    } elseif (-not $cleanupProcessesStopped -and -not $script:ManagedFrameCachePurged) {
        Write-CleanupLog 'TEMP PURGE CLEANUP differee : au moins un processus gere est toujours actif.' ERROR
    }
    Exit-PipelineInstanceLock
}

function Register-CleanupHandlers {
    if ($script:CleanupHandlersRegistered) { return }
    Initialize-ProcessJobObject

    try {
        $script:CancelHandler = [System.ConsoleCancelEventHandler]{
            param($sender, $eventArgs)
            $eventArgs.Cancel = $true
            Invoke-ScriptCleanup -Reason 'Ctrl+C' -ExitCode 130
            [Environment]::Exit(130)
        }
        [System.Console]::add_CancelKeyPress($script:CancelHandler)
        Write-CleanupLog "CLEANUP : handler Ctrl+C actif." DEBUG
    } catch {
        Write-CleanupLog "CLEANUP : handler Ctrl+C indisponible : $($_.Exception.Message)" WARN
    }

    try {
        Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
            Invoke-ScriptCleanup -Reason 'PowerShell.Exiting' -ExitCode 0
        } | Out-Null
        Write-CleanupLog "CLEANUP : handler PowerShell.Exiting actif." DEBUG
    } catch {
        Write-CleanupLog "CLEANUP : handler PowerShell.Exiting indisponible : $($_.Exception.Message)" WARN
    }

    $script:CleanupHandlersRegistered = $true
}

function Get-CleanupCandidateProcesses {
    $externalNames = @(
        'ffmpeg.exe',
        'ffprobe.exe',
        'vspipe.exe',
        'realesrgan-ncnn-vulkan_waifu2xEX.exe',
        'realcugan-ncnn-vulkan_W2xEX.exe',
        'waifu2x-ncnn-vulkan_waifu2xEX.exe'
    )
    $toolPattern = '(_tmp_frames|_waifu2x_tmp_frames|waifu2x_transforms_|realesrgan-ncnn-vulkan|realcugan-ncnn-vulkan|waifu2x-ncnn-vulkan)'
    $scriptPattern = '(?i)(^|[\s"''])-File[\s"'']+.*waifu2x-qtgmc-nvidia\.ps1'

    @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        [int]$_.ProcessId -ne $PID -and (
            ($_.Name -eq 'pwsh.exe' -and $_.CommandLine -match $scriptPattern -and $_.CommandLine -notmatch '\brtk(?:\.exe)?\s+pwsh\b') -or
            ($externalNames -contains $_.Name -and $_.CommandLine -match $toolPattern)
        )
    } | Select-Object ProcessId,ParentProcessId,Name,CommandLine)
}

function Get-GpuWorkloadConflicts {
    param(
        [AllowEmptyCollection()][object[]]$Processes,
        [int]$CurrentProcessId = $PID,
        [switch]$WorkerMode
    )

    if ($WorkerMode) { return }

    if (-not $PSBoundParameters.ContainsKey('Processes')) {
        try {
            $Processes = @(Get-CimInstance Win32_Process -ErrorAction Stop)
        } catch {
            return [pscustomobject]@{
                ProcessId       = 0
                ParentProcessId = 0
                Name            = 'Win32_Process'
                Kind            = 'inspection'
                Reason          = "inspection des processus impossible : $($_.Exception.Message)"
                CommandLine     = ''
            }
        }
    }

    $ncnnNames = @(
        'realcugan-ncnn-vulkan_W2xEX.exe',
        'realesrgan-ncnn-vulkan_waifu2xEX.exe',
        'waifu2x-ncnn-vulkan_waifu2xEX.exe'
    )
    $topazExecutablePattern = '(?i)Topaz Labs LLC[\\/]+Topaz Video(?: AI)?[\\/]+ffmpeg(?:\.exe)?$'
    $topazCommandExecutablePattern = '(?i)^\s*"?C:[\\/]+Program Files[\\/]+Topaz Labs LLC[\\/]+Topaz Video(?: AI)?[\\/]+ffmpeg(?:\.exe)?"?(?:\s|$)'
    $topazFilterPattern = '(?i)(?:-filter_complex|-vf|-lavfi)\s+(?:"[^"]*?|''[^'']*?''|[^\r\n]*?)\btvai_[a-z0-9_]+\s*='

    foreach ($processInfo in @($Processes)) {
        if ($null -eq $processInfo) { continue }
        $processIdProperty = $processInfo.PSObject.Properties['ProcessId']
        $nameProperty = $processInfo.PSObject.Properties['Name']
        if ($null -eq $processIdProperty -or $null -eq $nameProperty) { continue }

        $processId = [int]$processIdProperty.Value
        if ($processId -eq $CurrentProcessId) { continue }
        $name = [string]$nameProperty.Value
        $parentProperty = $processInfo.PSObject.Properties['ParentProcessId']
        $commandProperty = $processInfo.PSObject.Properties['CommandLine']
        $executableProperty = $processInfo.PSObject.Properties['ExecutablePath']
        $parentProcessId = if ($parentProperty) { [int]$parentProperty.Value } else { 0 }
        $commandLine = if ($commandProperty -and $null -ne $commandProperty.Value) { [string]$commandProperty.Value } else { '' }
        $executablePath = if ($executableProperty -and $null -ne $executableProperty.Value) { [string]$executableProperty.Value } else { '' }

        $kind = ''
        $reason = ''
        if ($ncnnNames -contains $name) {
            $kind = 'ncnn'
            $reason = "moteur NCNN actif : $name"
        } elseif ($name -eq 'ffmpeg.exe' -and (
            $executablePath -match $topazExecutablePattern -or
            $commandLine -match $topazCommandExecutablePattern -or
            $commandLine -match $topazFilterPattern
        )) {
            $kind = 'topaz'
            $reason = 'traitement Topaz Video tvai actif'
        }

        if ($kind) {
            [pscustomobject]@{
                ProcessId       = $processId
                ParentProcessId = $parentProcessId
                Name            = $name
                Kind            = $kind
                Reason          = $reason
                CommandLine     = $commandLine
            }
        }
    }
}

function Write-GpuWorkloadConflictError {
    param(
        [Parameter(Mandatory)][object[]]$Conflicts,
        [string]$Context = 'demarrage'
    )

    $inspectionFailures = @($Conflicts | Where-Object Kind -eq 'inspection')
    if ($inspectionFailures.Count -gt 0) {
        Write-Host "ERREUR : controle des processus impossible avant $Context." -ForegroundColor Red
        foreach ($failure in $inspectionFailures) {
            Write-Host "  $($failure.Reason)" -ForegroundColor Yellow
        }
        return
    }

    Write-Host "ERREUR : un traitement GPU concurrent empeche un lancement fiable avant $Context." -ForegroundColor Red
    foreach ($conflict in $Conflicts) {
        Write-Host ("  PID={0} | {1} | {2}" -f $conflict.ProcessId,$conflict.Name,$conflict.Reason) -ForegroundColor Yellow
    }
    Write-Host 'Aucun processus n''a ete arrete. Terminez le traitement indique puis relancez le script.' -ForegroundColor Yellow
}

function Invoke-CleanupOnlyMode {
    param([bool]$DoCleanup)
    $candidates = @(Get-CleanupCandidateProcesses)
    if ($candidates.Count -eq 0) {
        Write-CleanupLog "CLEANUPONLY : aucun processus candidat trouve." OK
        return
    }

    Write-CleanupLog "CLEANUPONLY : $($candidates.Count) processus candidat(s) detecte(s)." WARN
    $candidates | Sort-Object ParentProcessId,ProcessId | Format-Table ProcessId,ParentProcessId,Name,CommandLine -AutoSize -Wrap

    if (-not $DoCleanup) {
        Write-CleanupLog "CLEANUPONLY : mode liste uniquement. Relancer avec -ConfirmCleanup pour arreter ces processus." WARN
        return
    }

    $stopped = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($candidate in $candidates) {
        $candidatePid = [int]$candidate.ProcessId
        if ($stopped.Add($candidatePid)) {
            Stop-ManagedProcessTree -ProcessId $candidatePid -Label $candidate.Name -Reason 'CleanupOnly'
        }
    }
}

if ($CleanupOnly) {
    Invoke-CleanupOnlyMode -DoCleanup:$ConfirmCleanup.IsPresent
    exit 0
}

Invoke-SelfElevationIfNeeded -BoundParameters $MyInvocation.BoundParameters

$startupInstanceLock = [pscustomobject]@{ Acquired=$true; Error='' }
if (-not $WorkerMode) {
    $startupInstanceLock = Enter-PipelineInstanceLock
}
if (-not $startupInstanceLock.Acquired) {
    Write-Host "ERREUR : une autre instance de waifu2x-qtgmc-nvidia.ps1 est active ou le verrou est indisponible : $($startupInstanceLock.Error)" -ForegroundColor Red
    exit 1
}

$startupGpuConflicts = @(Get-GpuWorkloadConflicts -WorkerMode:$WorkerMode)
if ($startupGpuConflicts.Count -gt 0) {
    Write-GpuWorkloadConflictError -Conflicts $startupGpuConflicts -Context 'le menu interactif'
    Exit-PipelineInstanceLock
    exit 1
}

# ── Mode interactif (lancement au clic) ──────────────────────────────────────
if (-not $InputDir) {
    Clear-Host
    Write-Host ""
    Write-Host "  ╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "  ║   WAIFU2X-EXT  -  Deinterlace + Denoise + Upscale (Frames) ║" -ForegroundColor Cyan
    Write-Host "  ║           NVIDIA RTX 5060 Ti  ·  Ryzen 5950X               ║" -ForegroundColor Cyan
    Write-Host "  ╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
    Write-Host ""

    # 1. Dossier source
    while (-not $InputDir -or -not (Test-Path -LiteralPath $InputDir -PathType Container)) {
        Write-Host "  ── Dossier source ───────────────────────────────────────────" -ForegroundColor DarkGray
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $fb = [System.Windows.Forms.FolderBrowserDialog]::new()
            $fb.Description = "Selectionnez le DOSSIER SOURCE (contenant les videos a traiter)"
            $fb.ShowNewFolderButton = $false
            $fb.RootFolder = 'MyComputer'
            if ($fb.ShowDialog() -eq 'OK') {
                $InputDir = $fb.SelectedPath
            } else {
                Write-Host "  Annule." -ForegroundColor Yellow
                Read-Host "  Appuyez sur Entree pour quitter"
                exit 0
            }
        } catch {
            $InputDir = Read-Host "  Chemin du dossier source"
        }

        $InputDir = $InputDir.Trim('"').Trim("'")
        if (-not $InputDir -or -not (Test-Path -LiteralPath $InputDir -PathType Container)) {
            Write-Host "  ERREUR : le dossier '$InputDir' n'existe pas. Veuillez reessayer." -ForegroundColor Red
            $InputDir = ""
        }
    }
    Write-Host "  → $InputDir" -ForegroundColor Green
    Write-Host "  → Extensions recherchees : $Extension" -ForegroundColor DarkGray
    Write-Host ""

    # 2. Moteur IA
    Write-Host "  ── Moteur d'upscale IA ──────────────────────────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] RealESRGAN  - Modeles anime rapides et polyvalents " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    Write-Host "    [2] RealCUGAN   - models-se, meilleur traits anime"
    Write-Host "    [3] Waifu2x     - models-cunet, classique et robuste pour l'anime vintage" -ForegroundColor Cyan
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=1)" -Allowed @('1', '2', '3') -Default '1'
    switch ($choice) {
        '2' { $Engine = 'realcugan'; Write-Host "  → RealCUGAN" -ForegroundColor Green }
        '3' { $Engine = 'waifu2x';   Write-Host "  → Waifu2x" -ForegroundColor Green }
        default { $Engine = 'realesrgan'; Write-Host "  → RealESRGAN" -ForegroundColor Green }
    }
    Write-Host ""

    # 2.5 Echelle cible : le menu interactif privilegie le x2 DVD.
    Write-Host "  ── Facteur d'upscale ────────────────────────────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] 1x - Nettoyage IA, dimensions source apres crop"
    Write-Host "    [2] 2x - Agrandissement recommande pour une source DVD " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    Write-Host "    [3] 3x - Agrandissement triple"
    Write-Host "    [4] 4x - Agrandissement quadruple"
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-4, defaut=2)" -Allowed @('1', '2', '3', '4') -Default '2'
    switch ($choice) {
        '2' { $TargetScale = 2; $ScaleFactor = 2; Write-Host "  → 2x" -ForegroundColor Green }
        '3' {
            $TargetScale = 3
            $ScaleFactor = if ($Engine -eq 'waifu2x') { 4 } else { 3 }
            Write-Host "  → 3x" -ForegroundColor Green
        }
        '4' { $TargetScale = 4; $ScaleFactor = 4; Write-Host "  → 4x" -ForegroundColor Green }
        default { 
            $TargetScale = 1
            $ScaleFactor = if ($Engine -eq 'waifu2x') { 1 } else { 2 }
            Write-Host "  → 1x (Nettoyage uniquement)" -ForegroundColor Green 
        }
    }
    Write-Host ""

    # 2.6 Modele : les options dependent maintenant de l'echelle cible.
    if ($Engine -eq 'realesrgan') {
        $selectHqModel = $true
        if ($TargetScale -eq 1) {
            Write-Host "  ── Profil 1x RealESRGAN ─────────────────────────────────────" -ForegroundColor DarkGray
            Write-Host "    [1] Rapide - MiniV1.8 x2 puis reduction x1 " -NoNewline
            Write-Host "(recommande)" -ForegroundColor Green
            Write-Host "    [2] HQ     - Choisir un modele puis reduction x1"
            Write-Host ""
            $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=1)" -Allowed @('1', '2') -Default '1'
            if ($choice -eq '1') {
                $OneXProfile = 'fast'
                $selectHqModel = $false
                Write-Host "  → 1x rapide (AnimeVideo-MiniV1.8-W2xEX)" -ForegroundColor Green
            } else {
                $OneXProfile = 'hq'
                Write-Host "  → 1x HQ" -ForegroundColor Yellow
            }
            Write-Host ""
        }

        if ($selectHqModel) {
            Write-Host "  ── Modele RealESRGAN ────────────────────────────────────────" -ForegroundColor DarkGray
            if ($TargetScale -le 2) {
                Write-Host "    [1] animevideov3 x2 - Nettoyage marque pour source bruitee"
                Write-Host "    [2] Omni-Small v2 x2 - Qualite video, detail et deblur"
                Write-Host "    [3] x4plus-anime x4 - Tres doux, puis reduction vers la cible (plus lent)"
                Write-Host "    [4] x4plus x4 - Images realistes/3D, puis reduction (plus lent)"
                Write-Host "    [5] Omni-Turbo v1.5 x2 - Compromis vitesse / qualite video" -NoNewline
                Write-Host " (recommande)" -ForegroundColor Green
                Write-Host "    [6] AnimeVideo-Mini v1.8 x2 - Modele leger pour anime"
                $mChoice = Read-MenuChoice -Prompt "  Choix (1-6, defaut=5)" -Allowed @('1', '2', '3', '4', '5', '6') -Default '5'
                switch ($mChoice) {
                    '1' { $EsrganModel = 'realesr-animevideov3' }
                    '2' { $EsrganModel = 'Omni-Smallv2-W2xEX' }
                    '3' { $EsrganModel = 'realesrgan-x4plus-anime' }
                    '4' { $EsrganModel = 'realesrgan-x4plus' }
                    '5' { $EsrganModel = 'Omni-TurboV1.5-W2xEX' }
                    '6' { $EsrganModel = 'AnimeVideo-MiniV1.8-W2xEX' }
                }
            } else {
                $targetLabel = if ($TargetScale -eq 3) { 'x3 direct' } else { 'x4 direct' }
                Write-Host "    [1] animevideov3 $targetLabel - Nettoyage marque " -NoNewline
                Write-Host "(recommande)" -ForegroundColor Green
                $x4Suffix = if ($TargetScale -eq 3) { ', puis reduction x3' } else { '' }
                Write-Host "    [2] x4plus-anime x4 - Tres doux$x4Suffix"
                Write-Host "    [3] x4plus x4 - Images realistes/3D$x4Suffix"
                $mChoice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=1)" -Allowed @('1', '2', '3') -Default '1'
                switch ($mChoice) {
                    '1' { $EsrganModel = 'realesr-animevideov3' }
                    '2' { $EsrganModel = 'realesrgan-x4plus-anime' }
                    '3' { $EsrganModel = 'realesrgan-x4plus' }
                }
            }
            Write-Host "  → $EsrganModel" -ForegroundColor Green
            Write-Host ""
        }
    }

    if ($Engine -eq 'realcugan') {
        Write-Host "  ── Modele RealCUGAN ─────────────────────────────────────────" -ForegroundColor DarkGray
        Write-Host "    [1] models-se  - Plus rapide, charge contenue " -NoNewline
        Write-Host "(recommande)" -ForegroundColor Green
        Write-Host "    [2] models-pro - Qualite maximale du line-art, plus lent"
        $allowedModels = @('1', '2')
        if ($TargetScale -le 2) {
            Write-Host "    [3] models-nose - Sans denoise, x2 uniquement"
            $allowedModels += '3'
        }
        $modelChoiceRange = if ($allowedModels.Count -eq 3) { '1-3' } else { '1-2' }
        $mChoice = Read-MenuChoice -Prompt "  Choix ($modelChoiceRange, defaut=1)" -Allowed $allowedModels -Default '1'
        switch ($mChoice) {
            '2' { $CuganModel = 'models-pro' }
            '3' { $CuganModel = 'models-nose' }
            default { $CuganModel = 'models-se' }
        }
        Write-Host "  → $CuganModel" -ForegroundColor Green
        Write-Host ""
    }

    if ($Engine -eq 'waifu2x') {
        Write-Host "  ── Modele Waifu2x ───────────────────────────────────────────" -ForegroundColor DarkGray
        Write-Host "    [1] models-cunet - Dessin/anime " -NoNewline
        Write-Host "(recommande)" -ForegroundColor Green
        Write-Host "    [2] models-upconv_7_anime_style_art_rgb - Art/dessin"
        Write-Host "    [3] models-upconv_7_photo - Photo/image realiste"
        $mChoice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=1)" -Allowed @('1', '2', '3') -Default '1'
        switch ($mChoice) {
            '2' { $Waifu2xModel = 'models-upconv_7_anime_style_art_rgb' }
            '3' { $Waifu2xModel = 'models-upconv_7_photo' }
            default { $Waifu2xModel = 'models-cunet' }
        }
        Write-Host "  → $Waifu2xModel" -ForegroundColor Green
        Write-Host ""

        Write-Host "  ── Niveau de debruitage Waifu2x ─────────────────────────────" -ForegroundColor DarkGray
        Write-Host "    [1] Aucun (noise=-1)"
        Write-Host "    [2] Minime (noise=0)"
        Write-Host "    [3] Leger  (noise=1) " -NoNewline
        Write-Host "(recommande)" -ForegroundColor Green
        Write-Host "    [4] Moyen  (noise=2)"
        Write-Host "    [5] Fort   (noise=3)"
        $nChoice = Read-MenuChoice -Prompt "  Choix (1-5, defaut=3)" -Allowed @('1', '2', '3', '4', '5') -Default '3'
        switch ($nChoice) {
            '1' { $Waifu2xNoiseLevel = -1 }
            '2' { $Waifu2xNoiseLevel = 0 }
            '3' { $Waifu2xNoiseLevel = 1 }
            '4' { $Waifu2xNoiseLevel = 2 }
            '5' { $Waifu2xNoiseLevel = 3 }
        }
        Write-Host "  → noise=$Waifu2xNoiseLevel" -ForegroundColor Green
        Write-Host ""
    }

    # 2.7 Format de travail
    Write-Host "  ── Format de travail (Qualite, espace & vitesse) ────────────" -ForegroundColor DarkGray
    Write-Host "    [1] JPG haute qualite - rapide, pertes minimes (recommande)" -ForegroundColor Green
    Write-Host "    [2] PNG - sans perte"
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=1)" -Allowed @('1', '2') -Default '1'
    switch ($choice) {
        '2' { $FrameFormat = 'png'; Write-Host "  → PNG lossless (sans perte)" -ForegroundColor Green }
        default { $FrameFormat = 'jpg'; Write-Host "  → JPG haute qualite (rapide, qscale 1)" -ForegroundColor Green }
    }
    Write-Host ""

    # 2.7 Profil vitesse IA
    $engineLabel = if ($Engine -eq 'realcugan') { 'RealCUGAN' } elseif ($Engine -eq 'waifu2x') { 'Waifu2x' } else { 'RealESRGAN' }
    Write-Host "  ── Profil vitesse IA $engineLabel ─────────────────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] Stable     - 1:2:3, limite VRAM/CPU stricte " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    Write-Host "    [2] Equilibre  - 1:3:3, plus rapide sans changer le rendu"
    Write-Host "    [3] Rapide     - 2:3:3, plus agressif mais reste borne"
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=1)" -Allowed @('1', '2', '3') -Default '1'
    switch ($choice) {
        '1' { $AiJobs = '1:2:3'; Write-Host "  → Stable (1:2:3)" -ForegroundColor Green }
        '2' { $AiJobs = '1:3:3'; Write-Host "  → Equilibre (1:3:3)" -ForegroundColor Green }
        '3' { $AiJobs = '2:3:3'; Write-Host "  → Rapide (2:3:3)" -ForegroundColor Yellow }
        default { $AiJobs = '1:2:3'; Write-Host "  → Stable (1:2:3)" -ForegroundColor Green }
    }
    Write-Host ""

    # 2.8 Nombre d'instances pipeline
    Write-Host "  ── Instances de traitement ──────────────────────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] 1 instance  - Pipeline sequentiel stable " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    if ($Engine -eq 'realcugan' -and $CuganModel -eq 'models-pro') {
        $ParallelInstances = 1
        Write-Host "    [2] Indisponible - models-pro est limite a 1 instance sur 8 Go VRAM" -ForegroundColor DarkGray
        Write-Host "  → 1 instance obligatoire pour RealCUGAN models-pro" -ForegroundColor Green
    } else {
        Write-Host "    [2] 2 instances - Deux pipelines complets; GPU, NVENC et disque partages"
        Write-Host ""
        $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=1)" -Allowed @('1', '2') -Default '1'
        switch ($choice) {
            '1' {
                $ParallelInstances = 1
                Write-Host "  → 1 instance stable" -ForegroundColor Green
            }
            '2' {
                $ParallelInstances = 2
                $MaxJobs = 1
                Write-Host "  → 2 pipelines paralleles (MaxJobs=1, EncodeSlots=$EncodeSlots)" -ForegroundColor Yellow
                if ($AiJobs -ne '1:2:3') {
                    Write-Host "  WARN : avec 2 instances, 1:2:3 est plus stable que $AiJobs sur 8 Go VRAM." -ForegroundColor Yellow
                }
            }
        }
    }
    Write-Host ""

    # 2.9 Chevauchement encodage/upscale en mode mono-instance
    Write-Host "  ── Chevauchement encodage / upscale ─────────────────────────" -ForegroundColor DarkGray
    if ($ParallelInstances -eq 1) {
        Write-Host "    [1] Non - Pipeline strictement sequentiel " -NoNewline
        Write-Host "(recommande/stable)" -ForegroundColor Green
        Write-Host "    [2] Oui - Encode N pendant extraction/upscale N+1; MaxJobs force a 1"
        Write-Host ""
        $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=1)" -Allowed @('1', '2') -Default '1'
        if ($choice -eq '2') {
            $OverlapEncode = $true
            $MaxJobs = 1
            Write-Host "  → Chevauchement actif (un encodage differe maximum)" -ForegroundColor Yellow
        } else {
            $OverlapEncode = $false
            Write-Host "  → Chevauchement desactive" -ForegroundColor Green
        }
    } else {
        $OverlapEncode = $false
        Write-Host "  → Indisponible avec 2 instances; chaque worker reste sequentiel." -ForegroundColor DarkGray
    }
    Write-Host ""

    # 1.5 Auto-detection entrelacement
    $hasInterlaced = $false
    if (-not (Test-Path -LiteralPath $FfprobeExe -PathType Leaf)) {
        Write-Host "  ERREUR : ffprobe introuvable avant l'analyse : $FfprobeExe" -ForegroundColor Red
        exit 1
    }
    Write-Host "  ── Analyse de l'entrelacement... " -NoNewline -ForegroundColor DarkGray
    $exts = ($Extension -split ',') | ForEach-Object { "*.$($_.Trim())" }
    $files = if ($Recurse) {
        @(Get-ChildItem -LiteralPath $InputDir -File -Include $exts -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.DirectoryName -notmatch '(?i)[\\\/]_upscaled|[\\\/]_denoised|[\\\/]_deinterlaced|[\\\/]_logs|[\\\/]_tmp|[\\\/]_waifu2x|[\\\/]_realcugan' })
    } else {
        @(Get-ChildItem -LiteralPath $InputDir -File -Include $exts -ErrorAction SilentlyContinue)
    }
    foreach ($f in $files) {
        $fieldOrder = & $FfprobeExe -v error -select_streams v:0 -show_entries stream=field_order -of default=noprint_wrappers=1:nokey=1 $f.FullName 2>$null | Select-Object -First 1
        if ($fieldOrder -match '^(tt|bb|tb|bt)$') {
            $hasInterlaced = $true
            break
        }
    }
    
    if ($hasInterlaced) {
        Write-Host "Entrelacement detecte (Source DVD)." -ForegroundColor Cyan
        Write-Host ""
        # 3. Desentrelacement
        Write-Host "  ── Desentrelacement ─────────────────────────────────────────" -ForegroundColor DarkGray
        Write-Host "    [1] bwdif   - Bob Weaver, meilleure qualite"
        Write-Host "    [2] yadif   - Plus rapide, bonne qualite"
        Write-Host "    [3] qtgmc   - Anime/line-art, meilleure qualite " -NoNewline -ForegroundColor Cyan
        Write-Host "(recommande)" -ForegroundColor Green
        Write-Host "    [4] Off     - Pas de desentrelacement"
        Write-Host ""
        $choice = Read-MenuChoice -Prompt "  Choix (1-4, defaut=3)" -Allowed @('1', '2', '3', '4') -Default '3'
        switch ($choice) {
            '2' { $DeinterlaceFilter = 'yadif'; Write-Host "  → yadif" -ForegroundColor Green }
            '3' {
                $DeinterlaceFilter = 'qtgmc'
                Write-Host "  → qtgmc (VapourSynth)" -ForegroundColor Cyan
                Write-Host ""
                # Menu profil QTGMC
                Write-Host "  ── Profil QTGMC ─────────────────────────────────────────────" -ForegroundColor DarkGray
                Write-Host "    [1] Rapide   - Preset Fast"
                Write-Host "    [2] Anime    - Preset Slow, Sharpness 0.2, sans denoise " -NoNewline
                Write-Host "(recommande)" -ForegroundColor Green
                Write-Host "    [3] Ultra    - Preset Slow + SourceMatch + Lossless (Très lent)"
                Write-Host ""
                $qChoice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=2)" -Allowed @('1', '2', '3') -Default '2'
                switch ($qChoice) {
                    '2' {
                        $QtgmcPreset = 'slow'
                        $QtgmcUltra = $false
                        Write-Host "  → QTGMC Standard (Slow)" -ForegroundColor Green
                    }
                    '3' {
                        $QtgmcPreset = 'slow'
                        $QtgmcUltra = $true
                        Write-Host "  → QTGMC Ultra (Slow + SourceMatch/Lossless)" -ForegroundColor Yellow
                    }
                    default {
                        $QtgmcPreset = 'fast'
                        $QtgmcUltra = $false
                        Write-Host "  → QTGMC Rapide (Fast)" -ForegroundColor Green
                    }
                }
            }
            '4' { $DeinterlaceFilter = 'off';   Write-Host "  → desactive" -ForegroundColor Yellow }
            default { $DeinterlaceFilter = 'bwdif'; Write-Host "  → bwdif" -ForegroundColor Green }
        }
    } else {
        Write-Host "Aucun entrelacement signale; detection automatique par fichier conservee avec QTGMC." -ForegroundColor Green
        $DeinterlaceFilter = 'qtgmc'
        $QtgmcPreset = 'slow'
    }
    Write-Host ""

    # 4. Debruitage IA (integre au moteur d'upscale)
    Write-Host "  ── Debruitage IA (integre a l'upscale) ──────────────────────" -ForegroundColor DarkGray
    if ($Engine -eq 'realcugan') {
        if ($CuganModel -eq 'models-nose') {
            $CuganNoiseLevel = 0
            Write-Host "    models-nose impose noise=0 (aucun denoise)." -ForegroundColor DarkGray
        } elseif ($TargetScale -ge 3) {
            Write-Host "    [1] Auto - Le modele decide (noise=-1) " -NoNewline
            Write-Host "(recommande)" -ForegroundColor Green
            Write-Host "    [2] Heavy - Debruitage fort (noise=3)"
            Write-Host "    [3] Off   - Pas de denoise IA (noise=0)"
            $choice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=1)" -Allowed @('1', '2', '3') -Default '1'
            switch ($choice) {
                '2' { $CuganNoiseLevel = 3 }
                '3' { $CuganNoiseLevel = 0 }
                default { $CuganNoiseLevel = -1 }
            }
        } else {
            Write-Host "    [1] Auto - Le modele decide (noise=-1) " -NoNewline
            Write-Host "(recommande)" -ForegroundColor Green
            Write-Host "    [2] Light  - Debruitage leger (noise=1)"
            Write-Host "    [3] Medium - Debruitage moyen (noise=2)"
            Write-Host "    [4] Heavy  - Debruitage fort (noise=3)"
            Write-Host "    [5] Off    - Pas de denoise IA (noise=0)"
            $choice = Read-MenuChoice -Prompt "  Choix (1-5, defaut=1)" -Allowed @('1', '2', '3', '4', '5') -Default '1'
            switch ($choice) {
                '2' { $CuganNoiseLevel = 1 }
                '3' { $CuganNoiseLevel = 2 }
                '4' { $CuganNoiseLevel = 3 }
                '5' { $CuganNoiseLevel = 0 }
                default { $CuganNoiseLevel = -1 }
            }
        }
        Write-Host "  Niveau retenu : noise=$CuganNoiseLevel" -ForegroundColor Green
    } elseif ($Engine -eq 'waifu2x') {
        Write-Host "    Waifu2x : noise=$Waifu2xNoiseLevel configure avec le modele $Waifu2xModel." -ForegroundColor DarkGray
    } else {
        $displayModel = if ($TargetScale -eq 1 -and $OneXProfile -eq 'fast') { 'AnimeVideo-MiniV1.8-W2xEX' } else { $EsrganModel }
        Write-Host "    RealESRGAN : denoise integre au modele $displayModel." -ForegroundColor DarkGray
    }
    Write-Host ""

    # 5. hqdn3d optionnel (pre-upscale)
    Write-Host "  ── hqdn3d supplementaire (pre-upscale, optionnel) ───────────" -ForegroundColor DarkGray
    Write-Host "    [1] Off     - L'IA gere le denoise " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    Write-Host "    [2] Light   - Temporal leger (coherence inter-frames)"
    Write-Host "    [3] Medium  - Spatial + temporal (sources tres bruitees)"
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-3, defaut=1)" -Allowed @('1', '2', '3') -Default '1'
    switch ($choice) {
        '2' { $DenoiseStrength = 'light';  Write-Host "  → hqdn3d light" -ForegroundColor Green }
        '3' { $DenoiseStrength = 'medium'; Write-Host "  → hqdn3d medium" -ForegroundColor Green }
        default { $DenoiseStrength = 'off'; Write-Host "  → desactive (IA seule)" -ForegroundColor Green }
    }
    Write-Host ""

    # 5. Autocrop
    Write-Host "  ── Suppression des bandes noires (autocrop) ─────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] Oui - Applique seulement un crop stable detecte par fichier " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    Write-Host "    [2] Non"
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=1)" -Allowed @('1', '2') -Default '1'
    switch ($choice) {
        '2' { $AutoCrop = $false; Write-Host "  → desactive" -ForegroundColor Yellow }
        default { $AutoCrop = $true;  Write-Host "  → active" -ForegroundColor Green }
    }
    Write-Host ""

    # 6. Post-process denoise
    Write-Host "  ── Denoise final (post-traitement hqdn3d) ───────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] Oui - Filtre hqdn3d integre au reassemblage final, sans second encodage"
    Write-Host "    [2] Non " -NoNewline
    Write-Host "(recommande)" -ForegroundColor Green
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=2)" -Allowed @('1', '2') -Default '2'
    switch ($choice) {
        '1' { $PostProcess = $true;  Write-Host "  → denoise final actif" -ForegroundColor Yellow }
        default { $PostProcess = $false; Write-Host "  → desactive" -ForegroundColor Green }
    }
    Write-Host ""
    # 7. Gate Weave Fix
    Write-Host "  ── Stabilisation Gate Weave (Anime ancien) ──────────────────" -ForegroundColor DarkGray
    Write-Host "    [1] Oui - FFmpeg VidStab en deux passes CPU avec recadrage automatique" -ForegroundColor Cyan
    Write-Host "    [2] Non " -NoNewline
    Write-Host "(recommande sauf tremblement visible)" -ForegroundColor Green
    Write-Host ""
    $choice = Read-MenuChoice -Prompt "  Choix (1-2, defaut=2)" -Allowed @('1', '2') -Default '2'
    switch ($choice) {
        '1' {
            $GateWeaveFix = $true
            Write-Host "  → active" -ForegroundColor Cyan
            if (-not $hasInterlaced) {
                Write-Host "  WARN : source progressive detectee ; Gate Weave coute plusieurs minutes par episode." -ForegroundColor Yellow
                Write-Host "  Recommandation vitesse : desactiver sauf tremblement visible." -ForegroundColor Yellow
            }
        }
        default { $GateWeaveFix = $false;  Write-Host "  → desactive" -ForegroundColor Green }
    }
    Write-Host ""

    Write-Host "  ─────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
    Write-Host ""
}

# Nettoyage InputDir
$realCuganParallelConfiguration = Resolve-RealCuganParallelConfiguration `
    -EngineName $Engine `
    -ModelName $CuganModel `
    -RequestedInstances $ParallelInstances
$realCuganParallelWarning = [string]$realCuganParallelConfiguration.Warning
$ParallelInstances = [int]$realCuganParallelConfiguration.EffectiveInstances
if ($realCuganParallelConfiguration.Adjusted) {
    Write-Host "WARN : $realCuganParallelWarning" -ForegroundColor Yellow
}

$InputDir = $InputDir.Trim('"').Trim("'")
if (-not $InputDir -or -not (Test-Path -LiteralPath $InputDir -PathType Container)) {
    Write-Host "ERREUR : le dossier '$InputDir' n'existe pas." -ForegroundColor Red
    exit 1
}
$InputDir = (Resolve-Path -LiteralPath $InputDir).Path.TrimEnd('\')
$customTempDirRequested = -not [string]::IsNullOrWhiteSpace($TempDir)
$tempDirRoot = $null

# ── Dossiers de sortie ───────────────────────────────────────────────────────
$heightSuffix = if ($TargetHeight -gt 0) { "${TargetHeight}p" } else { "${TargetScale}x" }
if (-not $OutputDir) { $OutputDir = Join-Path $InputDir "_waifu2x_${Engine}_$heightSuffix" }

New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
$LogDir  = Join-Path $OutputDir "_logs"
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
if ($customTempDirRequested) {
    $tempDirRoot = [System.IO.Path]::GetFullPath($TempDir)
    New-Item -ItemType Directory -Path $tempDirRoot -Force | Out-Null
    $tempLeaf = if ($WorkerMode) { "_waifu2x_tmp_frames_w$WorkerIndex" } else { "_waifu2x_tmp_frames" }
    $TempDir = Join-Path $tempDirRoot $tempLeaf
} else {
    $tempDirRoot = $OutputDir
    $TempDir = if ($WorkerMode) { Join-Path $OutputDir "_tmp_frames_w$WorkerIndex" } else { Join-Path $OutputDir "_tmp_frames" }
}
$managedFrameCacheDescriptors = @(Get-ManagedFrameCacheDescriptors `
    -CurrentCachePath $TempDir `
    -AllowedRoot $tempDirRoot `
    -ParallelInstances $ParallelInstances `
    -WorkerMode:$WorkerMode `
    -CustomTempDirRequested:$customTempDirRequested)
$startupTempPurgeResults = [System.Collections.Generic.List[object]]::new()
foreach ($cacheDescriptor in $managedFrameCacheDescriptors) {
    $startupTempPurgeResult = Remove-ManagedFrameCache `
        -CachePath $cacheDescriptor.CachePath `
        -AllowedRoot $cacheDescriptor.AllowedRoot `
        -Phase 'START'
    if (-not $startupTempPurgeResult.Success) {
        throw "TEMP PURGE START refusee pour $($cacheDescriptor.CachePath) : $($startupTempPurgeResult.Error)"
    }
    $startupTempPurgeResults.Add($startupTempPurgeResult)
}
New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
$script:ManagedFrameCachePath = [System.IO.Path]::GetFullPath($TempDir)
$script:ManagedFrameCacheRoot = [System.IO.Path]::GetFullPath($tempDirRoot)
$script:ManagedFrameCaches = @($managedFrameCacheDescriptors)
$script:ManagedFrameCachePurged = $false

# ── Filtre debruitage ────────────────────────────────────────────────────────
$denoiseVf = switch ($DenoiseStrength) {
    'off'    { '' }
    'light'  { 'hqdn3d=2:1.5:4:3' }
    'medium' { 'hqdn3d=4:3:8:6' }
    'heavy'  { 'hqdn3d=6:4:12:8' }
}
$denoiseEnabled = $DenoiseStrength -ne 'off'

# ── Resolution du modele et de l'echelle IA ──────────────────────────────────
$legacyEsrganModelWarning = ''
if ($Engine -eq 'realesrgan') {
    $modelAlias = Resolve-RealEsrganModelAlias -Model $EsrganModel
    $EsrganModel = [string]$modelAlias.Model
    if ($modelAlias.Migrated) {
        $legacyEsrganModelWarning = [string]$modelAlias.Warning
        Write-Warning $legacyEsrganModelWarning
    }
}
try {
    $aiScaleConfig = Resolve-AiScaleConfiguration `
        -SelectedEngine $Engine `
        -RequestedScaleFactor $ScaleFactor `
        -RequestedTargetScale $TargetScale `
        -RequestedTargetHeight $TargetHeight `
        -SelectedOneXProfile $OneXProfile `
        -SelectedEsrganModel $EsrganModel `
        -SelectedCuganModel $CuganModel `
        -SelectedCuganNoiseLevel $CuganNoiseLevel `
        -SelectedWaifu2xModel $Waifu2xModel `
        -SelectedWaifu2xNoiseLevel $Waifu2xNoiseLevel
    $ScaleFactor = [int]$aiScaleConfig.ScaleFactor
    $EffectiveEsrganModel = [string]$aiScaleConfig.EffectiveEsrganModel
    $CuganNoiseLevel = [int]$aiScaleConfig.CuganNoiseLevel
} catch {
    Write-Host "ERREUR : configuration moteur/echelle invalide : $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# ── Log ──────────────────────────────────────────────────────────────────────
$logSuffix = if ($WorkerMode) { "_w${WorkerIndex}_pid${PID}" } else { "" }
$script:GlobalLogFile = Join-Path $LogDir "waifu2x-upscale${logSuffix}_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $ts   = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$ts][$Level] $Message"
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'DEBUG' { Write-Host $line -ForegroundColor DarkGray }
        'OK'    { Write-Host $line -ForegroundColor Green }
        default { Write-Host $line }
    }
    if ($script:GlobalLogFile) {
        try {
            Add-Content -LiteralPath $script:GlobalLogFile -Value $line -Encoding utf8BOM -ErrorAction Stop
        } catch {
            Write-Host "Journal principal inaccessible : $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

foreach ($startupTempPurgeResult in $startupTempPurgeResults) {
    Write-Log ("TEMP PURGE START : {0} fichier(s), {1:N2} Gio liberes | {2}" -f `
        $startupTempPurgeResult.FileCount,($startupTempPurgeResult.Bytes / 1GB),$startupTempPurgeResult.CachePath) OK
}

if ($legacyEsrganModelWarning) {
    Write-Log $legacyEsrganModelWarning WARN
}
if ($realCuganParallelWarning) {
    Write-Log $realCuganParallelWarning WARN
}

Register-CleanupHandlers

trap {
    $cleanupMessage = if ($_.Exception) { $_.Exception.Message } else { [string]$_ }
    Invoke-ScriptCleanup -Reason "Erreur non geree : $cleanupMessage" -ExitCode 1
    throw
}

function Format-ByteSize {
    param([int64]$Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    return "$Bytes B"
}

function Get-FrameEncodingArguments {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('jpg', 'png')]
        [string]$Format
    )

    switch ($Format.ToLowerInvariant()) {
        'jpg'  { return [string[]]@('-qscale:v', '1') }
        default { return [string[]]@() }
    }
}

function Get-FrameWorkspacePaths {
    param(
        [Parameter(Mandatory)][string]$TempDir,
        [Parameter(Mandatory)][string]$ShortBase,
        [Parameter(Mandatory)][string]$FileHash,
        [Parameter(Mandatory)]
        [ValidateSet('jpg', 'png')]
        [string]$Format
    )

    $workspaceBase = '{0}_{1}' -f $ShortBase,$FileHash
    return [pscustomobject]@{
        InputDir  = Join-Path $TempDir "${workspaceBase}_in"
        OutputDir = Join-Path $TempDir "${workspaceBase}_out"
    }
}

function Get-FrameFileCount {
    param(
        [string]$Path,
        [string]$Filter
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return 0 }

    try {
        [int64]$count = 0
        foreach ($unused in [System.IO.Directory]::EnumerateFiles($Path, $Filter)) {
            $count++
        }
        return $count
    } catch {
        return @(Get-ChildItem -LiteralPath $Path -File -Filter $Filter -ErrorAction SilentlyContinue).Count
    }
}

function Get-FrameDirectoryStats {
    param(
        [string]$Path,
        [string]$Filter
    )

    [int64]$count = 0
    [int64]$bytes = 0

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return [pscustomobject]@{ Count = 0; Bytes = 0 }
    }

    try {
        foreach ($framePath in [System.IO.Directory]::EnumerateFiles($Path, $Filter)) {
            $count++
            try { $bytes += [System.IO.FileInfo]::new($framePath).Length } catch {}
        }
    } catch {
        $items = @(Get-ChildItem -LiteralPath $Path -File -Filter $Filter -ErrorAction SilentlyContinue)
        $count = $items.Count
        $size = $items | Measure-Object Length -Sum -ErrorAction SilentlyContinue
        $bytes = if ($size -and $size.Count -gt 0) { [int64]$size.Sum } else { 0 }
    }

    return [pscustomobject]@{ Count = $count; Bytes = $bytes }
}

function Test-IsPathUnder {
    param(
        [string]$ChildPath,
        [string]$ParentPath
    )

    if ([string]::IsNullOrWhiteSpace($ChildPath) -or [string]::IsNullOrWhiteSpace($ParentPath)) {
        return $false
    }

    try {
        $childFull = [System.IO.Path]::GetFullPath($ChildPath).TrimEnd('\')
        $parentFull = [System.IO.Path]::GetFullPath($ParentPath).TrimEnd('\')
        return ($childFull.Equals($parentFull, [System.StringComparison]::OrdinalIgnoreCase) -or
            $childFull.StartsWith($parentFull + '\', [System.StringComparison]::OrdinalIgnoreCase))
    } catch {
        return $false
    }
}

function Test-DefenderPathExcluded {
    param([string]$Path)

    try {
        $pref = Get-MpPreference -ErrorAction Stop
        $exclusionPaths = @($pref.ExclusionPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($exclusionPaths.Count -eq 0) { return $false }

        foreach ($exclusion in $exclusionPaths) {
            if ((Test-IsPathUnder -ChildPath $Path -ParentPath $exclusion) -or
                (Test-IsPathUnder -ChildPath $exclusion -ParentPath $Path)) {
                return $true
            }
        }
        return $false
    } catch {
        return $null
    }
}

function Get-MicrosoftDefenderAvailability {
    try {
        $service = Get-Service -Name 'WinDefend' -ErrorAction SilentlyContinue
        if (-not $service) {
            return [pscustomobject]@{ Available=$false; Reason='service WinDefend absent' }
        }
        if ($service.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Running) {
            return [pscustomobject]@{ Available=$false; Reason="service WinDefend $($service.Status)" }
        }
        if (-not (Get-Command Get-MpPreference -ErrorAction SilentlyContinue) -or
            -not (Get-Command Add-MpPreference -ErrorAction SilentlyContinue)) {
            return [pscustomobject]@{ Available=$false; Reason='cmdlets MpPreference indisponibles' }
        }
        return [pscustomobject]@{ Available=$true; Reason='disponible' }
    } catch {
        return [pscustomobject]@{ Available=$false; Reason=$_.Exception.Message }
    }
}

function Add-DefenderPathExclusionSafe {
    param([string]$Path)

    try {
        $fullPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
        $root = [System.IO.Path]::GetPathRoot($fullPath).TrimEnd('\')
        if ([string]::IsNullOrWhiteSpace($fullPath) -or $fullPath.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Log "WARN : exclusion Defender refusee pour chemin trop large : $fullPath" WARN
            return $false
        }

        if (Test-DefenderPathExcluded -Path $fullPath) {
            Write-Log "Preflight : exclusion Defender deja presente pour TempDir : $fullPath"
            return $true
        }

        $addMpPreference = Get-Command Add-MpPreference -ErrorAction SilentlyContinue
        if (-not $addMpPreference) {
            Write-Log "WARN : Add-MpPreference introuvable ; exclusion Defender TempDir impossible." WARN
            return $false
        }

        Add-MpPreference -ExclusionPath $fullPath -ErrorAction Stop
        Write-Log "Preflight : exclusion Defender persistante ajoutee pour TempDir : $fullPath (non retiree automatiquement)." OK
        return $true
    } catch {
        Write-Log "WARN : exclusion Defender TempDir non ajoutee ($($_.Exception.Message)). Relancer PowerShell en administrateur si necessaire." WARN
        return $false
    }
}

function Get-PreferredGpuScaleFilter {
    param([string[]]$Filters)

    $hasHwUploadCuda = $Filters | Select-String -SimpleMatch 'hwupload_cuda' -Quiet
    if (-not $hasHwUploadCuda) { return '' }
    if ($Filters | Select-String -SimpleMatch 'scale_cuda' -Quiet) { return 'scale_cuda' }
    if ($Filters | Select-String -SimpleMatch 'scale_npp' -Quiet) { return 'scale_npp' }
    return ''
}

function Get-GpuTelemetry {
    try {
        $smi = Get-Command nvidia-smi.exe -ErrorAction Stop
        $line = & $smi.Source --query-gpu=utilization.gpu,utilization.encoder,utilization.memory,memory.used,memory.total,power.draw,temperature.gpu --format=csv,noheader,nounits 2>$null | Select-Object -First 1
        if (-not $line) { return $null }

        $parts = @($line -split ',' | ForEach-Object { $_.Trim() })
        if ($parts.Count -lt 7) { return $null }

        return [pscustomobject]@{
            GpuUtil     = $parts[0]
            EncoderUtil = $parts[1]
            MemoryUtil  = $parts[2]
            MemoryUsed  = $parts[3]
            MemoryTotal = $parts[4]
            PowerDraw   = $parts[5]
            Temperature = $parts[6]
        }
    } catch {
        return $null
    }
}

function Write-LightDiagnostics {
    param(
        [string]$Phase,
        [string]$Detail = '',
        [int]$IntervalSeconds = 60,
        [switch]$Force
    )

    $now = Get-Date
    if (-not $Force -and (($now - $script:LastDiagnosticWrite).TotalSeconds -lt $IntervalSeconds)) {
        return
    }
    $script:LastDiagnosticWrite = $now

    $gpu = Get-GpuTelemetry
    $detailText = if ([string]::IsNullOrWhiteSpace($Detail)) { '' } else { " | $Detail" }
    if ($gpu) {
        Write-Log ("DIAG : phase={0}{1} | GPU={2}% | NVENC={3}% | VRAM={4}/{5} MiB | power={6} W | temp={7} C" -f `
            $Phase, $detailText, $gpu.GpuUtil, $gpu.EncoderUtil, $gpu.MemoryUsed, $gpu.MemoryTotal, $gpu.PowerDraw, $gpu.Temperature) DEBUG
    } else {
        Write-Log "DIAG : phase=$Phase$detailText | GPU telemetry indisponible" DEBUG
    }
}

function Enter-EncodeSlot {
    param(
        [string]$ScopePath,
        [int]$Slots,
        [string]$FileName
    )

    if ($Slots -ge 2) { return $null }

    $safeScope = [System.IO.Path]::GetFullPath($ScopePath)
    $semaphoreName = "Local\Waifu2xEncodeSlots_$(Get-StablePathHash $safeScope)"
    $created = $false
    try {
        $semaphore = [System.Threading.Semaphore]::new($Slots, $Slots, $semaphoreName, [ref]$created)
        Write-Log "  ENCODE SLOT : attente slot reassemblage ($Slots) pour $FileName" INFO
        [void]$semaphore.WaitOne()
        Write-Log "  ENCODE SLOT : acquis pour $FileName" DEBUG
        return $semaphore
    } catch {
        Write-Log "WARN : semaphore EncodeSlots indisponible ($($_.Exception.Message)) ; encodage sans limitation." WARN
        return $null
    }
}

function Exit-EncodeSlot {
    param($Semaphore)

    if ($null -eq $Semaphore) { return }
    try { [void]$Semaphore.Release() } catch {}
    try { $Semaphore.Dispose() } catch {}
}

function Get-TempStorageInfo {
    param([string]$Path)

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetPathRoot($fullPath)
    $info = [ordered]@{
        Path        = $fullPath
        Root        = $root
        DriveType   = 'Unknown'
        TotalBytes  = [int64]0
        FreeBytes   = [int64]0
        MediaType   = 'Unknown'
        BusType     = 'Unknown'
        IsFastLocal = $false
    }

    $normalizeStorageValue = {
        param($Value)

        $text = [string]$Value
        if ([string]::IsNullOrWhiteSpace($text) -or $text -in @('Unknown', 'Unspecified')) {
            return 'Unknown'
        }
        return $text.Trim()
    }

    try {
        $drive = [System.IO.DriveInfo]::new($root)
        $info.DriveType = [string]$drive.DriveType
        if ($drive.IsReady) {
            $info.TotalBytes = [int64]$drive.TotalSize
            $info.FreeBytes = [int64]$drive.AvailableFreeSpace
        }

        if ($root -match '^[A-Za-z]:\\$') {
            $driveLetter = $root.Substring(0, 1)
            $diskNumber = $null
            $diskFriendlyName = ''
            try {
                $partition = Get-Partition -DriveLetter $driveLetter -ErrorAction Stop | Select-Object -First 1
                $diskNumber = [int]$partition.DiskNumber
                $disk = $partition | Get-Disk -ErrorAction Stop
                $diskFriendlyName = [string]$disk.FriendlyName
                $diskMediaTypeProperty = $disk.PSObject.Properties['MediaType']
                $diskBusTypeProperty = $disk.PSObject.Properties['BusType']
                if ($diskMediaTypeProperty) { $info.MediaType = & $normalizeStorageValue $diskMediaTypeProperty.Value }
                if ($diskBusTypeProperty) { $info.BusType = & $normalizeStorageValue $diskBusTypeProperty.Value }
            } catch {
                Write-Log "Preflight : Get-Disk non exploitable pour ${driveLetter}: ($($_.Exception.Message))." DEBUG
            }

            if (($info.MediaType -eq 'Unknown' -or $info.BusType -eq 'Unknown') -and $null -ne $diskNumber) {
                try {
                    $physicalDisk = Get-PhysicalDisk -ErrorAction Stop |
                        Where-Object {
                            ([string]$_.DeviceId -eq [string]$diskNumber) -or
                            ($diskFriendlyName -and $_.FriendlyName -eq $diskFriendlyName)
                        } |
                        Select-Object -First 1

                    if ($physicalDisk) {
                        if ($info.MediaType -eq 'Unknown') {
                            $info.MediaType = & $normalizeStorageValue $physicalDisk.MediaType
                        }
                        if ($info.BusType -eq 'Unknown') {
                            $info.BusType = & $normalizeStorageValue $physicalDisk.BusType
                        }
                        Write-Log "Preflight : stockage complete via Get-PhysicalDisk : media=$($info.MediaType) | bus=$($info.BusType)." DEBUG
                    }
                } catch {
                    Write-Log "Preflight : Get-PhysicalDisk non exploitable pour disque $diskNumber ($($_.Exception.Message))." DEBUG
                }
            }
        }

        $isFixed = $info.DriveType -eq 'Fixed'
        $isFastBus = $info.BusType -eq 'NVMe' -or ($info.MediaType -eq 'SSD' -and $info.BusType -ne 'USB')
        $info.IsFastLocal = [bool]($isFixed -and $isFastBus)

        $needsIoProbe = $isFixed -and $info.MediaType -eq 'Unknown' -and $info.BusType -eq 'Unknown'
        if ($needsIoProbe) {
            $probeSizeBytes = [int](64MB)
            $probeThresholdMiBps = 250.0
            $minimumProbeFreeBytes = [int64](128MB)
            $probeFile = Join-Path $fullPath ('.waifu2x_storage_probe_{0}_{1}.bin' -f $PID, [guid]::NewGuid().ToString('N'))

            if (-not (Test-Path -LiteralPath $fullPath -PathType Container)) {
                Write-Log "WARN : mesure I/O ignoree, TempDir inexistant : $fullPath" WARN
            } elseif ($info.FreeBytes -lt $minimumProbeFreeBytes) {
                Write-Log "WARN : mesure I/O ignoree, espace libre insuffisant dans TempDir." WARN
            } else {
                try {
                    $probeData = [byte[]]::new($probeSizeBytes)
                    [System.Security.Cryptography.RandomNumberGenerator]::Fill($probeData)

                    $writeOptions = [System.IO.FileOptions]::SequentialScan -bor [System.IO.FileOptions]::WriteThrough
                    $writeStream = $null
                    $writeSw = [System.Diagnostics.Stopwatch]::StartNew()
                    try {
                        $writeStream = [System.IO.FileStream]::new(
                            $probeFile,
                            [System.IO.FileMode]::CreateNew,
                            [System.IO.FileAccess]::Write,
                            [System.IO.FileShare]::None,
                            1MB,
                            $writeOptions
                        )
                        $writeStream.Write($probeData, 0, $probeData.Length)
                        $writeStream.Flush($true)
                    } finally {
                        $writeSw.Stop()
                        if ($writeStream) { $writeStream.Dispose() }
                    }

                    $probeData = $null
                    $readBuffer = [byte[]]::new(4MB)
                    [int64]$totalRead = 0
                    $readStream = $null
                    $readSw = [System.Diagnostics.Stopwatch]::StartNew()
                    try {
                        $readStream = [System.IO.FileStream]::new(
                            $probeFile,
                            [System.IO.FileMode]::Open,
                            [System.IO.FileAccess]::Read,
                            [System.IO.FileShare]::Read,
                            1MB,
                            [System.IO.FileOptions]::SequentialScan
                        )
                        while (($readCount = $readStream.Read($readBuffer, 0, $readBuffer.Length)) -gt 0) {
                            $totalRead += $readCount
                        }
                    } finally {
                        $readSw.Stop()
                        if ($readStream) { $readStream.Dispose() }
                    }

                    $writeSeconds = [math]::Max(0.001, $writeSw.Elapsed.TotalSeconds)
                    $readSeconds = [math]::Max(0.001, $readSw.Elapsed.TotalSeconds)
                    $writeMiBps = [math]::Round(($probeSizeBytes / 1MB) / $writeSeconds, 1)
                    $readMiBps = [math]::Round(($totalRead / 1MB) / $readSeconds, 1)

                    if ($writeMiBps -ge $probeThresholdMiBps -and $readMiBps -ge $probeThresholdMiBps) {
                        $info.MediaType = 'SSD (mesure)'
                        $info.BusType = 'Probable-NVMe (mesure)'
                        $info.IsFastLocal = $true
                        Write-Log "Preflight : mesure I/O rapide confirmee : ecriture=$writeMiBps MiB/s | lecture=$readMiBps MiB/s | seuil=$probeThresholdMiBps MiB/s." OK
                    } else {
                        Write-Log "WARN : mesure I/O sous le seuil rapide : ecriture=$writeMiBps MiB/s | lecture=$readMiBps MiB/s | seuil=$probeThresholdMiBps MiB/s." WARN
                    }
                } catch {
                    Write-Log "WARN : mesure I/O TempDir impossible, stockage laisse non confirme ($($_.Exception.Message))." WARN
                } finally {
                    Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue
                }
            }
        }
    } catch {
        $info.Path = $fullPath
        Write-Log "WARN : informations de stockage TempDir incompletes ($($_.Exception.Message))." WARN
    }

    return [pscustomobject]$info
}

$minTempFreeBytesForPipeline = [int64](100GB)
$tempStorageInfo = Get-TempStorageInfo -Path $TempDir
Write-Log "Preflight : TempDir frames : $TempDir"
Write-Log "Preflight : TempDir volume : root=$($tempStorageInfo.Root) | libre=$(Format-ByteSize $tempStorageInfo.FreeBytes) / total=$(Format-ByteSize $tempStorageInfo.TotalBytes) | type=$($tempStorageInfo.DriveType) | media=$($tempStorageInfo.MediaType) | bus=$($tempStorageInfo.BusType)"
$downloadsDir = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
if (Test-IsPathUnder -ChildPath $TempDir -ParentPath $downloadsDir) {
    Write-Log "WARN : TempDir est sous Downloads ; un dossier temporaire dedie et exclu Defender limite les scans metadata sur 30k+ JPG." WARN
}
$defenderAvailability = Get-MicrosoftDefenderAvailability
if ($AddTempDirDefenderExclusion -and $defenderAvailability.Available) {
    [void](Add-DefenderPathExclusionSafe -Path $TempDir)
} elseif ($AddTempDirDefenderExclusion) {
    Write-Log "WARN : exclusion Defender ignoree car Microsoft Defender est indisponible ($($defenderAvailability.Reason))." WARN
} else {
    Write-Log "Preflight : ajout automatique exclusion Defender TempDir desactive."
}
$defenderExcluded = if ($defenderAvailability.Available) { Test-DefenderPathExcluded -Path $TempDir } else { $null }
if (-not $defenderAvailability.Available) {
    Write-Log "Preflight : controle exclusion Defender non applicable ($($defenderAvailability.Reason))." DEBUG
} elseif ($null -eq $defenderExcluded) {
    Write-Log "Preflight : statut exclusion Defender TempDir non verifiable." DEBUG
} elseif (-not $defenderExcluded) {
    Write-Log "WARN : TempDir non detecte dans les exclusions Microsoft Defender ; le scan temps reel peut ralentir les lots de frames." WARN
} else {
    Write-Log "Preflight : TempDir detecte dans les exclusions Microsoft Defender."
}
if ($tempStorageInfo.FreeBytes -lt $minTempFreeBytesForPipeline) {
    Write-Log "WARN : espace libre TempDir inferieur a $(Format-ByteSize $minTempFreeBytesForPipeline) ; pre-extraction N+1 desactivee si demandee." WARN
}
if (-not $tempStorageInfo.IsFastLocal) {
    Write-Log "WARN : TempDir non confirme comme disque local rapide (NVMe/SSD non USB) ; pre-extraction N+1 desactivee si demandee." WARN
}
if ($MaxJobs -gt 1 -and (-not $tempStorageInfo.IsFastLocal -or $tempStorageInfo.FreeBytes -lt $minTempFreeBytesForPipeline)) {
    Write-Log "WARN : MaxJobs=$MaxJobs refuse pour proteger I/O/espace disque ; retour a MaxJobs=1." WARN
    $MaxJobs = 1
}

$effectiveOverlapEncode = [bool]$OverlapEncode -and -not $WorkerMode -and $ParallelInstances -eq 1
if ([bool]$OverlapEncode -and -not $effectiveOverlapEncode) {
    Write-Log "WARN : OverlapEncode est limite au mode mono-instance non-worker ; option desactivee." WARN
}
if ($effectiveOverlapEncode -and $MaxJobs -ne 1) {
    Write-Log "WARN : OverlapEncode force MaxJobs=1 pour limiter le pipeline a encode(N) + extraction/upscale(N+1)." WARN
    $MaxJobs = 1
}

if (($ParallelInstances -gt 1 -or $WorkerMode) -and $MaxJobs -ne 1) {
    Write-Log "WARN : ParallelInstances=$ParallelInstances force MaxJobs=1 pour eviter pre-extraction N+1 en parallele." WARN
    $MaxJobs = 1
}

if ($ParallelInstances -gt 1 -and $AiJobs -ne '1:2:3') {
    Write-Log "WARN : ParallelInstances=2 avec AiJobs=$AiJobs augmente la charge GPU/VRAM ; 1:2:3 reste le profil stable." WARN
}
Write-Log "Preflight : EncodeSlots=$EncodeSlots (2=encodages paralleles autorises, 1=encodage final serialise)."

# ── Verification des outils ──────────────────────────────────────────────────
Write-Log "Preflight : PowerShell $($PSVersionTable.PSVersion)"
$waifu2xExtensionVersion = Get-Waifu2xExtensionVersion -RootPath $Waifu2xRoot
if ($waifu2xExtensionVersion.Success) {
    Write-Log "Preflight : Waifu2x-Extension-GUI $($waifu2xExtensionVersion.Version)"
} else {
    Write-Log "Preflight : version Waifu2x-Extension-GUI indisponible ($($waifu2xExtensionVersion.Error))" WARN
}

$upscaleExe = switch ($Engine) {
    'realcugan' { $CuganExe }
    'waifu2x'   { $Waifu2xExe }
    default     { $EsrganExe }
}
if (-not (Test-Path $upscaleExe -PathType Leaf)) {
    Write-Log "ERREUR : $upscaleExe introuvable." ERROR
    exit 1
}
Write-Log "Preflight : $Engine detecte : $upscaleExe"

foreach ($tool in @($FfmpegExe, $FfprobeExe, $MkvmergeExe, $MkvpropeditExe)) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        Write-Log "ERREUR : $tool introuvable." ERROR
        exit 1
    }
}
Write-Log "Preflight : ffmpeg + ffprobe + mkvmerge + mkvpropedit detectes"

$mkvmergeVersionCapture = Invoke-NativeProcessCapture -FilePath $MkvmergeExe -ArgumentList @('--version')
if ($mkvmergeVersionCapture.ExitCode -ne 0) {
    $mkvmergeDiagnostic = if (-not [string]::IsNullOrWhiteSpace($mkvmergeVersionCapture.StdErr)) {
        $mkvmergeVersionCapture.StdErr.Trim()
    } else {
        $mkvmergeVersionCapture.StdOut.Trim()
    }
    Write-Log "ERREUR : mkvmerge inutilisable (exit=$($mkvmergeVersionCapture.ExitCode)) : $mkvmergeDiagnostic" ERROR
    exit 1
}
$mkvmergeVersion = @($mkvmergeVersionCapture.StdOut -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
if ($mkvmergeVersion.Count -eq 1) { Write-Log "Preflight : $($mkvmergeVersion[0].Trim())" }
foreach ($warning in @($mkvmergeVersionCapture.StdErr -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
    Write-Log "Preflight mkvmerge : $($warning.Trim())" WARN
}

$mkvpropeditVersionCapture = Invoke-NativeProcessCapture -FilePath $MkvpropeditExe -ArgumentList @('--version')
if ($mkvpropeditVersionCapture.ExitCode -ne 0) {
    $mkvpropeditDiagnostic = if (-not [string]::IsNullOrWhiteSpace($mkvpropeditVersionCapture.StdErr)) {
        $mkvpropeditVersionCapture.StdErr.Trim()
    } else {
        $mkvpropeditVersionCapture.StdOut.Trim()
    }
    Write-Log "ERREUR : mkvpropedit inutilisable (exit=$($mkvpropeditVersionCapture.ExitCode)) : $mkvpropeditDiagnostic" ERROR
    exit 1
}
$mkvpropeditVersion = @($mkvpropeditVersionCapture.StdOut -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
if ($mkvpropeditVersion.Count -eq 1) { Write-Log "Preflight : $($mkvpropeditVersion[0].Trim())" }
foreach ($warning in @($mkvpropeditVersionCapture.StdErr -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
    Write-Log "Preflight mkvpropedit : $($warning.Trim())" WARN
}

$ffmpegVersion = & $FfmpegExe -hide_banner -version 2>$null | Select-Object -First 1
if ($ffmpegVersion) { Write-Log "Preflight : $ffmpegVersion" }

$ffmpegEncoders = @(& $FfmpegExe -hide_banner -encoders 2>$null)
$requiredEncoders = @('av1_nvenc', 'hevc_nvenc', 'h264_nvenc')
foreach ($encoder in $requiredEncoders) {
    if (-not ($ffmpegEncoders | Select-String -SimpleMatch $encoder -Quiet)) {
        Write-Log "ERREUR : encodeur FFmpeg requis absent : $encoder" ERROR
        exit 1
    }
    Write-Log "Preflight : encodeur detecte : $encoder"
}

if (-not ($ffmpegEncoders | Select-String -SimpleMatch $Codec -Quiet)) {
    Write-Log "ERREUR : encodeur demande indisponible dans ce build FFmpeg : $Codec" ERROR
    exit 1
}

$ffmpegHwaccels = @(& $FfmpegExe -hide_banner -hwaccels 2>$null)
if (-not ($ffmpegHwaccels | Where-Object { $_.Trim() -eq 'cuda' })) {
    Write-Log "ERREUR : acceleration FFmpeg CUDA absente." ERROR
    exit 1
}
Write-Log "Preflight : acceleration FFmpeg CUDA detectee"

$ffmpegFilters = @(& $FfmpegExe -hide_banner -filters 2>$null)
$script:PreferredGpuScaleFilter = Get-PreferredGpuScaleFilter -Filters $ffmpegFilters
$requiredFilters = [System.Collections.Generic.List[string]]::new()
$requiredFilters.AddRange([string[]]@('idet', 'fieldmatch', 'decimate'))
if ($DeinterlaceFilter -in @('bwdif', 'yadif')) {
    $requiredFilters.Add($DeinterlaceFilter)
}
if ($DenoiseStrength -ne 'off' -or $PostProcess) {
    $requiredFilters.Add('hqdn3d')
}
if ($GateWeaveFix) {
    $requiredFilters.AddRange([string[]]@('vidstabdetect', 'vidstabtransform'))
    if ($DeinterlaceFilter -eq 'qtgmc') { $requiredFilters.Add('bwdif') }
}
foreach ($filter in @($requiredFilters | Select-Object -Unique)) {
    if (-not ($ffmpegFilters | Select-String -SimpleMatch $filter -Quiet)) {
        Write-Log "ERREUR : filtre FFmpeg requis absent : $filter" ERROR
        exit 1
    }
    Write-Log "Preflight : filtre detecte : $filter"
}
foreach ($filter in @('zscale', 'libplacebo', 'loudnorm')) {
    if ($ffmpegFilters | Select-String -SimpleMatch $filter -Quiet) {
        Write-Log "Preflight : capacite optionnelle detectee : $filter"
    } else {
        Write-Log "Preflight : capacite optionnelle absente et non utilisee : $filter" DEBUG
    }
}
if ($ffmpegFilters | Select-String -SimpleMatch 'scale_npp' -Quiet) {
    Write-Log "Preflight : scale_npp detecte comme fallback facultatif apres scale_cuda."
} else {
    Write-Log "Preflight : scale_npp absent (non bloquant) ; scale_cuda est le chemin NVIDIA prioritaire." DEBUG
}
if ($script:PreferredGpuScaleFilter) {
    Write-Log "Preflight : downscale GPU disponible : $script:PreferredGpuScaleFilter"
} else {
    Write-Log "Preflight : scale_cuda/hwupload_cuda indisponible ; fallback CPU conserve. scale_npp reste facultatif." DEBUG
}

$nvidiaSmi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
if (-not $nvidiaSmi) {
    Write-Log "ERREUR : nvidia-smi.exe introuvable, driver NVIDIA non verifiable." ERROR
    exit 1
}
$gpuInfo = & $nvidiaSmi.Source --query-gpu=name,driver_version,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1
if (-not $gpuInfo) {
    Write-Log "ERREUR : nvidia-smi ne retourne aucune information GPU exploitable." ERROR
    exit 1
}
$gpuParts = @($gpuInfo -split ',' | ForEach-Object { $_.Trim() })
if ($gpuParts.Count -ge 3) {
    Write-Log "Preflight : GPU NVIDIA : $($gpuParts[0]) | driver $($gpuParts[1]) | VRAM $($gpuParts[2]) MiB"
} else {
    Write-Log "Preflight : GPU NVIDIA : $gpuInfo"
}

# Lister les modeles
if ($Engine -eq 'realesrgan') {
    $availModels = @(Get-ChildItem -LiteralPath $EsrganModels -Filter "*.param" | ForEach-Object { $_.BaseName })
    Write-Log "Preflight : modeles RealESRGAN : $($availModels -join ', ')"
    $modelFile = Join-Path $EsrganModels "$EffectiveEsrganModel.param"
    $modelBase = Join-Path $EsrganModels "${EffectiveEsrganModel}-x${ScaleFactor}.param"
    if (-not (Test-Path -LiteralPath $modelFile -PathType Leaf) -and -not (Test-Path -LiteralPath $modelBase -PathType Leaf)) {
        Write-Log "ERREUR : modele RealESRGAN '$EffectiveEsrganModel' x$ScaleFactor absent de $EsrganModels." ERROR
        exit 1
    }
    $modelParamPath = if (Test-Path -LiteralPath $modelFile -PathType Leaf) { $modelFile } else { $modelBase }
} elseif ($Engine -eq 'waifu2x') {
    Write-Log "Preflight : modele Waifu2x : $Waifu2xModel (noise=$Waifu2xNoiseLevel, IA=x$ScaleFactor)"
    $modelDir = Join-Path $Waifu2xModelsDir $Waifu2xModel
    if (-not (Test-Path -LiteralPath $modelDir -PathType Container)) {
        Write-Log "ERREUR : modele Waifu2x '$Waifu2xModel' introuvable dans $Waifu2xModelsDir" ERROR
        exit 1
    }
    $waifuParamName = if ($ScaleFactor -eq 1) {
        "noise${Waifu2xNoiseLevel}_model.param"
    } elseif ($Waifu2xNoiseLevel -ge 0) {
        "noise${Waifu2xNoiseLevel}_scale2.0x_model.param"
    } else {
        'scale2.0x_model.param'
    }
    $modelParamPath = Join-Path $modelDir $waifuParamName
} else {
    Write-Log "Preflight : modele RealCUGAN : $CuganModel (noise=$CuganNoiseLevel, IA=x$ScaleFactor)"
    $modelDir = Join-Path $CuganModelsDir $CuganModel
    if (-not (Test-Path -LiteralPath $modelDir -PathType Container)) {
        Write-Log "ERREUR : dossier modele RealCUGAN absent : $modelDir" ERROR
        exit 1
    }
    $cuganParamName = if ($CuganModel -eq 'models-nose' -or $CuganNoiseLevel -eq 0) {
        "up${ScaleFactor}x-no-denoise.param"
    } elseif ($CuganNoiseLevel -eq -1) {
        "up${ScaleFactor}x-conservative.param"
    } else {
        "up${ScaleFactor}x-denoise${CuganNoiseLevel}x.param"
    }
    $modelParamPath = Join-Path $modelDir $cuganParamName
}
$modelPair = Get-AiModelFilePairInfo -ParamPath $modelParamPath
if (-not $modelPair.Success) {
    Write-Log "ERREUR : $($modelPair.Error)" ERROR
    exit 1
}
Write-Log "Preflight : modele PARAM : $($modelPair.ParamPath) | SHA256=$($modelPair.ParamSha256)" DEBUG
Write-Log "Preflight : modele BIN : $($modelPair.BinPath) | SHA256=$($modelPair.BinSha256)" DEBUG
try {
    $upscaleExeHash = (Get-FileHash -LiteralPath $upscaleExe -Algorithm SHA256 -ErrorAction Stop).Hash
    Write-Log "Preflight : moteur IA : $upscaleExe | SHA256=$upscaleExeHash" DEBUG
} catch {
    Write-Log "ERREUR : lecture du moteur IA impossible ($upscaleExe) : $($_.Exception.Message)" ERROR
    exit 1
}

# Verification QTGMC (VapourSynth)
if ($DeinterlaceFilter -eq 'qtgmc') {
    $vspipeCommand = Get-Command vspipe.exe -ErrorAction SilentlyContinue
    if (-not $vspipeCommand) {
        Write-Log "ERREUR : 'vspipe' introuvable dans le PATH." ERROR
        Write-Log "  QTGMC necessite VapourSynth installe sur votre PC." ERROR
        Write-Log "  1. Installez Python et VapourSynth (https://github.com/vapoursynth/vapoursynth)" ERROR
        Write-Log "  2. Installez havsfunc (QTGMC) via : vsrepo install havsfunc lsmas" ERROR
        exit 1
    }
    $qtgmcProbeFile = Join-Path ([System.IO.Path]::GetTempPath()) ("waifu2x_qtgmc_probe_{0}.vpy" -f [guid]::NewGuid().ToString('N'))
    $qtgmcProbeContent = @'
import vapoursynth as vs
import havsfunc as haf
core = vs.core
if not hasattr(core, "lsmas"):
    raise RuntimeError("plugin lsmas absent")
clip = core.std.BlankClip(width=320, height=240, format=vs.YUV420P8, length=4, fpsnum=25, fpsden=1)
clip = core.std.SetFieldBased(clip, 2)
clip = haf.QTGMC(clip, Preset="Slow", TFF=True, Sharpness=0.2, NoiseProcess=0)
clip.set_output()
'@
    try {
        Set-Content -LiteralPath $qtgmcProbeFile -Value $qtgmcProbeContent -Encoding utf8
        $qtgmcProbeOutput = @(& $vspipeCommand.Source --info $qtgmcProbeFile -- 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "vspipe QTGMC exit=$LASTEXITCODE : $(@($qtgmcProbeOutput | Select-Object -Last 5) -join ' | ')" }
        Write-Log "Preflight : VapourSynth, havsfunc, lsmas et QTGMC detectes"
    } catch {
        Write-Log "ERREUR : environnement QTGMC inutilisable : $($_.Exception.Message)" ERROR
        exit 1
    } finally {
        Remove-Item -LiteralPath $qtgmcProbeFile -Force -ErrorAction SilentlyContinue
    }
}

# GPU info
try {
    $gpuInfo = & nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>$null
    if ($gpuInfo) { Write-Log "Preflight : GPU : $($gpuInfo.Trim())" }
} catch {}

# ── Fonctions utilitaires ────────────────────────────────────────────────────
function Get-SubtitleCodecArgs {
    param([string]$FilePath)
    try {
        $codecs = @(& $FfprobeExe -v error -select_streams s `
            -show_entries stream=codec_name `
            -of default=noprint_wrappers=1:nokey=1 `
            $FilePath 2>$null)
        
        $args = [System.Collections.Generic.List[string]]::new()
        if ($codecs.Count -eq 0) {
            $args.AddRange([string[]]@('-c:s', 'copy'))
            return $args
        }

        for ($i = 0; $i -lt $codecs.Count; $i++) {
            $codec = $codecs[$i].Trim()
            if ($codec -eq 'mov_text') {
                $args.AddRange([string[]]@("-c:s:$i", 'subrip'))
            } else {
                $args.AddRange([string[]]@("-c:s:$i", 'copy'))
            }
        }
        return $args
    } catch {
        return @('-c:s', 'copy')
    }
}

function Get-OutputFile {
    param([System.IO.FileInfo]$File)
    $relPath = $File.FullName.Substring($InputDir.Length).TrimStart('\')
    return Join-Path $OutputDir ([System.IO.Path]::ChangeExtension($relPath, '.mkv'))
}

function Get-LogFile {
    param([System.IO.FileInfo]$File)
    return Join-Path $LogDir "$($File.BaseName).log"
}

function Get-VideoFps {
    param([string]$FilePath)
    try {
        $rateLines = @(& $FfprobeExe -v error -select_streams v:0 `
            -show_entries stream=avg_frame_rate,r_frame_rate `
            -of default=noprint_wrappers=1 `
            $FilePath 2>$null)

        $rates = @{}
        foreach ($line in $rateLines) {
            if ($line -match '^(avg_frame_rate|r_frame_rate)=(.+)$') {
                $rates[$matches[1]] = $matches[2].Trim()
            }
        }

        foreach ($key in @('avg_frame_rate', 'r_frame_rate')) {
            if (-not $rates.ContainsKey($key)) { continue }
            $fpsStr = $rates[$key]
            if (-not $fpsStr -or $fpsStr -eq '0/0') { continue }
            $parts = $fpsStr -split '/'
            if ($parts.Count -eq 2 -and [double]$parts[1] -gt 0) {
                return [double]([double]$parts[0] / [double]$parts[1])
            } elseif ($parts.Count -eq 1 -and [double]$parts[0] -gt 0) {
                return [double]$parts[0]
            }
        }
    } catch {}
    return 25.0
}

function Get-VideoSAR {
    param([string]$FilePath)
    try {
        $sar = & $FfprobeExe -v error -select_streams v:0 `
            -show_entries stream=sample_aspect_ratio -of default=noprint_wrappers=1:nokey=1 `
            $FilePath 2>$null | Select-Object -First 1
        if ($sar) { return $sar.Trim() }
    } catch {}
    return $null
}


function Get-FrameCount {
    param([string]$FilePath)
    try {
        $dur = & $FfprobeExe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $FilePath 2>$null
        $fps = Get-VideoFps $FilePath
        return [int]([math]::Ceiling([double]$dur * $fps))
    } catch { return 0 }
}

function Get-BobFilterExpression {
    param([ValidateSet('bwdif', 'yadif')][string]$FilterName, [bool]$ForceAllFrames = $false)
    $deintMode = if ($ForceAllFrames) { 'all' } else { 'interlaced' }
    return "${FilterName}=mode=send_field:parity=auto:deint=$deintMode"
}

function Test-IsGeneratedMediaArtifact {
    param([Parameter(Mandatory)][System.IO.FileInfo]$File)

    if ($File.Name -match '(?i)\.(?:partial|retimed)\.[^.]+\.[0-9a-f-]{32,36}\.mkv$' -or
        $File.Name -match '(?i)\.invalid\.[0-9]{8}[_-][0-9]{6}(?:_[0-9]{3})?\.mkv$' -or
        $File.Name -match '(?i)^qtgmc\.ffv1\.mkv$' -or
        $File.Name -match '(?i)^video2x-upscaled\.partial\.mkv$') {
        return $true
    }

    $generatedDirectoryPattern = '(?i)[\\/](?:Video2X_Output|\.video2x-work[^\\/]*|_waifu2x[^\\/]*|_realcugan[^\\/]*|_rtx[^\\/]*|_upscaled[^\\/]*|_denoised[^\\/]*|_deinterlaced[^\\/]*|_logs|_tmp[^\\/]*)(?:[\\/]|$)'
    return [bool]($File.DirectoryName -match $generatedDirectoryPattern)
}

function Convert-RationalToDouble {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value -eq '0/0') { return 0.0 }
    if ($Value -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -gt 0) { return [double]$Matches[1] / [double]$Matches[2] }
    $result = 0.0
    if ([double]::TryParse($Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$result)) { return $result }
    return 0.0
}

function Get-OptionalPropertyValue {
    param([object]$InputObject, [string]$Name)
    if ($null -eq $InputObject) { return '' }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return '' }
    return [string]$property.Value
}

function Get-VideoCadenceMetadata {
    param([string]$FilePath)
    $warnings = @()
    try {
        $capture = Invoke-NativeProcessCapture -FilePath $FfprobeExe -ArgumentList @(
            '-v', 'error',
            '-select_streams', 'v:0',
            '-show_entries', 'stream=codec_name,width,height,avg_frame_rate,r_frame_rate,field_order:format=duration',
            '-of', 'json',
            '--', $FilePath
        )
        if ($capture.ExitCode -ne 0) {
            $diagnostic = if (-not [string]::IsNullOrWhiteSpace($capture.StdErr)) { $capture.StdErr.Trim() } else { $capture.StdOut.Trim() }
            throw "ffprobe metadata exit=$($capture.ExitCode) : $diagnostic"
        }
        $warnings = @($capture.StdErr -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        try {
            $probe = $capture.StdOut | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "JSON FFprobe metadata invalide : $($_.Exception.Message)"
        }
        $streamsProperty = $probe.PSObject.Properties['streams']
        if (-not $streamsProperty -or $null -eq $streamsProperty.Value) { throw 'section streams absente' }
        $stream = @($streamsProperty.Value | Select-Object -First 1)[0]
        if (-not $stream) { throw 'aucun flux video principal' }
        $fps = Convert-RationalToDouble (Get-OptionalPropertyValue $stream 'avg_frame_rate')
        if ($fps -le 0) { $fps = Convert-RationalToDouble (Get-OptionalPropertyValue $stream 'r_frame_rate') }
        if ($fps -le 0) { throw 'cadence video absente ou invalide' }

        $formatProperty = $probe.PSObject.Properties['format']
        if (-not $formatProperty -or $null -eq $formatProperty.Value) { throw 'section format absente' }
        $durationText = Get-OptionalPropertyValue $formatProperty.Value 'duration'
        $duration = 0.0
        $durationParsed = [double]::TryParse($durationText, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$duration)
        if (-not $durationParsed -or $duration -le 0) { throw "duree absente ou invalide ('$durationText')" }
        return [pscustomobject]@{ Success=$true; CodecName=(Get-OptionalPropertyValue $stream 'codec_name'); Width=[int](Get-OptionalPropertyValue $stream 'width'); Height=[int](Get-OptionalPropertyValue $stream 'height'); Fps=$fps; Duration=$duration; FieldOrder=(Get-OptionalPropertyValue $stream 'field_order').ToLowerInvariant(); Warnings=@($warnings); Error='' }
    } catch {
        return [pscustomobject]@{ Success=$false; CodecName=''; Width=0; Height=0; Fps=0.0; Duration=0.0; FieldOrder='unknown'; Warnings=@($warnings); Error=$_.Exception.Message }
    }
}

function Get-AnalysisOffsets {
    param([double]$Duration, [int]$WindowSeconds = 12)
    $maxStart = [math]::Max(0.0, $Duration - $WindowSeconds)
    if ($maxStart -le 0.25) { return @(0.0, 0.0, 0.0) }
    if ($maxStart -lt $WindowSeconds) { return @(0.10, 0.50, 0.90 | ForEach-Object { [math]::Round($maxStart * $_, 3) }) }
    return @(0.10, 0.50, 0.90 | ForEach-Object { [math]::Round([math]::Min($maxStart, $Duration * $_), 3) })
}

function Get-IdetCountsFromText {
    param([string[]]$Lines)
    $line = @($Lines | Where-Object { $_ -match 'Multi frame detection:' } | Select-Object -Last 1)
    if ($line.Count -eq 0 -or $line[0] -notmatch 'TFF:\s*(\d+)\s+BFF:\s*(\d+)\s+Progressive:\s*(\d+)\s+Undetermined:\s*(\d+)') { return $null }
    return [pscustomobject]@{ Tff=[int64]$Matches[1]; Bff=[int64]$Matches[2]; Progressive=[int64]$Matches[3]; Undetermined=[int64]$Matches[4] }
}

function Get-IdetAnalysis {
    param([string]$FilePath, [psobject]$Metadata)
    $tff=[int64]0; $bff=[int64]0; $progressive=[int64]0; $undetermined=[int64]0
    foreach ($offset in @(Get-AnalysisOffsets -Duration $Metadata.Duration)) {
        $offsetText = ([double]$offset).ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
        $output = @(& $FfmpegExe -hide_banner -nostdin -ss $offsetText -t 12 -threads 1 -i $FilePath -map '0:v:0' -an -sn -vf 'idet' -f null 'NUL' 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "idet FFmpeg exit=$LASTEXITCODE a ${offsetText}s : $(@($output | Select-Object -Last 3) -join ' | ')" }
        $counts = Get-IdetCountsFromText $output
        if (-not $counts) { throw "sortie idet non analysable a ${offsetText}s" }
        $tff += $counts.Tff; $bff += $counts.Bff; $progressive += $counts.Progressive; $undetermined += $counts.Undetermined
    }
    $classified=$tff+$bff+$progressive; $interlaced=$tff+$bff
    $ratio=if($classified -gt 0){[double]$interlaced/$classified}else{0.0}
    return [pscustomobject]@{ Tff=$tff; Bff=$bff; Progressive=$progressive; Undetermined=$undetermined; InterlacedRatio=$ratio; IsInterlaced=($interlaced -ge 20 -and $ratio -ge 0.10); TopFieldFirst=($tff -ge $bff) }
}

function Get-IvtcAnalysis {
    param([string]$FilePath, [psobject]$Metadata)
    $isNtsc=[math]::Abs($Metadata.Fps-(30000.0/1001.0)) -lt 0.05 -or [math]::Abs($Metadata.Fps-(60000.0/1001.0)) -lt 0.05
    if(-not $isNtsc){return [pscustomobject]@{IsTelecine=$false;Windows=@();Reason='cadence non NTSC';ProbeDegraded=$false}}
    $windows=[System.Collections.Generic.List[object]]::new()
    foreach($offset in @(Get-AnalysisOffsets -Duration $Metadata.Duration)){
        $offsetText=([double]$offset).ToString('0.###',[System.Globalization.CultureInfo]::InvariantCulture);$output=@();$exitCode=-1
        for($attempt=1;$attempt -le 5;$attempt++){
            $output=@(& $FfmpegExe -hide_banner -nostdin -ss $offsetText -t 12 -threads 1 -i $FilePath -map '0:v:0' -an -sn -vf 'fieldmatch=order=auto:mode=pc_n,idet,decimate=cycle=5:mixed=1' -f null 'NUL' 2>&1);$exitCode=$LASTEXITCODE
            if($exitCode -eq 0 -or $exitCode -ne -1073741819){break};Start-Sleep -Milliseconds (100*$attempt)
        }
        if($exitCode -eq -1073741819){
            return [pscustomobject]@{
                IsTelecine=$false
                Windows=$windows.ToArray()
                Reason="probe IVTC degrade : violation d'acces FFmpeg (0xC0000005) a ${offsetText}s"
                ProbeDegraded=$true
            }
        }
        if($exitCode -ne 0){throw "probe IVTC FFmpeg exit=$exitCode a ${offsetText}s"}
        $counts=Get-IdetCountsFromText $output;$frameLine=@($output|Where-Object{$_ -match 'frame=\s*(\d+)'}|Select-Object -Last 1)
        $outFrames=if($frameLine.Count -gt 0 -and $frameLine[0] -match 'frame=\s*(\d+)'){[int]$Matches[1]}else{0}
        $drop=[math]::Max(0.0,1.0-($outFrames/[math]::Max(1.0,$Metadata.Fps*12.0)));$total=if($counts){$counts.Tff+$counts.Bff+$counts.Progressive+$counts.Undetermined}else{0}
        $residual=if($total -gt 0){[double]($counts.Tff+$counts.Bff)/$total}else{1.0};$windows.Add([pscustomobject]@{Offset=$offset;DropRatio=$drop;ResidualCombedRatio=$residual;Frames=$outFrames})
    }
    $stable=@($windows|Where-Object{$_.DropRatio -ge 0.19 -and $_.DropRatio -le 0.21 -and $_.ResidualCombedRatio -le 0.01}).Count -eq $windows.Count
    return [pscustomobject]@{IsTelecine=$stable;Windows=$windows.ToArray();Reason=$(if($stable){'cadence 3:2 stable'}else{'cadence 3:2 non confirmee'});ProbeDegraded=$false}
}

function Resolve-ExtractedCadence {
    param([ValidateSet('off','ivtc','bob')][string]$CadenceAction,[double]$PlannedFps,[double]$SourceFps,[double]$SourceDuration,[int64]$ExtractedFrames,[bool]$RequireQtgmcGraph=$false,[int64]$QtgmcInputFrames=0,[int64]$QtgmcOutputFrames=0)
    $result=[ordered]@{Success=$false;Error='';EffectiveFps=0.0;ObservedFps=0.0;GraphRatio=0.0;Adjusted=$false;Reason=''}
    if($PlannedFps -le 0 -or $SourceDuration -le 0 -or $ExtractedFrames -le 0){$result.Error='donnees de cadence invalides';return [pscustomobject]$result}
    $observed=[double]$ExtractedFrames/$SourceDuration;$result.ObservedFps=$observed
    if($RequireQtgmcGraph){
        if($QtgmcInputFrames -le 0 -or $QtgmcOutputFrames -le 0){$result.Error='rapport QTGMC absent ou compteurs invalides';return [pscustomobject]$result}
        $ratio=[double]$QtgmcOutputFrames/$QtgmcInputFrames;$result.GraphRatio=$ratio
        if([math]::Abs($QtgmcOutputFrames-$ExtractedFrames)/[math]::Max(1.0,$ExtractedFrames) -gt 0.001){$result.Error='rapport QTGMC incoherent';return [pscustomobject]$result}
        if($CadenceAction -eq 'bob' -and [math]::Abs($ratio-2.0) -gt 0.01){$result.Error='bob QTGMC incomplet';return [pscustomobject]$result}
    }
    $rates=@((24000.0/1001.0),24.0,25.0,(30000.0/1001.0),30.0,(48000.0/1001.0),48.0,50.0,(60000.0/1001.0),60.0)
    $nearest=$rates|Sort-Object{[math]::Abs($_-$observed)}|Select-Object -First 1
    $canonicalMatch=[math]::Abs($nearest-$observed)/$nearest -le 0.005
    $effectiveFps=0.0
    $successReason=''
    if($canonicalMatch){
        $effectiveFps=[double]$nearest
        $successReason='cadence extraite conforme'
    } else {
        $plannedPlausible=$PlannedFps -ge 1.0 -and $PlannedFps -le 240.0
        $plannedObservedMatch=$plannedPlausible -and [math]::Abs($observed-$PlannedFps)/$PlannedFps -le 0.005
        $sourcePlausible=$SourceFps -ge 1.0 -and $SourceFps -le 240.0
        $sourceObservedMatch=$sourcePlausible -and [math]::Abs($observed-$SourceFps)/$SourceFps -le 0.005
        if($plannedObservedMatch){
            $effectiveFps=[double]$PlannedFps
            $successReason='cadence planifiee coherente non canonique'
        } elseif($CadenceAction -eq 'bob' -and $RequireQtgmcGraph -and $sourceObservedMatch){
            $effectiveFps=[double]$SourceFps
            $successReason='source a champs codes separement'
        } else {
            $result.Error='cadence observee non normalisable'
            return [pscustomobject]$result
        }
    }
    $plannedMatch=[math]::Abs($effectiveFps-$PlannedFps)/$PlannedFps -le 0.005;$sourceMatch=$SourceFps -gt 0 -and [math]::Abs($effectiveFps-$SourceFps)/$SourceFps -le 0.005
    if(-not $plannedMatch -and -not($CadenceAction -eq 'bob' -and $sourceMatch -and $RequireQtgmcGraph)){$result.Error='cadence extraite incompatible';return [pscustomobject]$result}
    $result.Success=$true;$result.EffectiveFps=[double]$effectiveFps;$result.Adjusted=-not $plannedMatch;$result.Reason=if($plannedMatch){$successReason}else{'source a champs codes separement'}
    return [pscustomobject]$result
}

function Get-CropValues {
    param([string]$FilePath)
    try {
        $srcW = [int](& $FfprobeExe -v error -select_streams v:0 `
            -show_entries stream=width -of default=noprint_wrappers=1:nokey=1 $FilePath 2>$null)
        $srcH = [int](& $FfprobeExe -v error -select_streams v:0 `
            -show_entries stream=height -of default=noprint_wrappers=1:nokey=1 $FilePath 2>$null)

        # Analyse 20s a 2 offsets ; un 3e scan est ajoute seulement si le crop est instable.
        $dur = [double](& $FfprobeExe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $FilePath 2>$null)
        $validOffsets = [System.Collections.Generic.List[int]]::new()
        if ($dur -gt 20) {
            foreach ($candidate in @([int]($dur * 0.35), [int]($dur * 0.70), 90, 0)) {
                if ($candidate -ge 0 -and $candidate -lt ($dur - 20) -and -not $validOffsets.Contains($candidate)) {
                    $validOffsets.Add($candidate)
                }
            }
        }
        if ($validOffsets.Count -eq 0) { $validOffsets.Add(0) }

        $primaryOffsets = @($validOffsets | Select-Object -First 2)
        $fallbackOffsets = @($validOffsets | Select-Object -Skip 2 -First 1)

        $allCrops = [System.Collections.Generic.List[string]]::new()
        $addCropSamples = {
            param(
                [int[]]$Offsets,
                [System.Collections.Generic.List[string]]$CropList
            )
            foreach ($offset in $Offsets) {
                $raw = & $FfmpegExe -hide_banner -nostdin -ss $offset -i $FilePath -t 20 `
                    -vf 'cropdetect=24:16:0' -an -sn -f null - 2>&1
                $ms = [regex]::Matches(($raw -join "`n"), 'crop=(\d+:\d+:\d+:\d+)')
                foreach ($m in $ms) { $CropList.Add($m.Groups[1].Value) }
            }
        }

        $getBestCrop = {
            param([System.Collections.Generic.List[string]]$CropList)
            if ($CropList.Count -eq 0) { return $null }
            $bestGroup = $CropList | Group-Object | Sort-Object Count -Descending | Select-Object -First 1
            return [pscustomobject]@{
                Name      = $bestGroup.Name
                Stability = [double]$bestGroup.Count / $CropList.Count
            }
        }

        & $addCropSamples -Offsets $primaryOffsets -CropList $allCrops
        if ($allCrops.Count -eq 0) { return $null }

        $best = & $getBestCrop -CropList $allCrops
        if ($best.Stability -lt 0.55 -and $fallbackOffsets.Count -gt 0) {
            & $addCropSamples -Offsets $fallbackOffsets -CropList $allCrops
            $best = & $getBestCrop -CropList $allCrops
        }
        if (-not $best -or $best.Stability -lt 0.55) { return $null }

        $parts = $best.Name -split ':'
        $cW = [math]::Floor([int]$parts[0] / 2) * 2
        $cH = [math]::Floor([int]$parts[1] / 2) * 2
        $cX = [math]::Floor([int]$parts[2] / 2) * 2
        $cY = [math]::Floor([int]$parts[3] / 2) * 2

        if (($srcW - $cW) -ge 4 -or ($srcH - $cH) -ge 4) {
            return "$cW`:$cH`:$cX`:$cY"
        }
        return $null
    } catch { return $null }
}

# ── Helper : construire une ligne de commande avec echappement correct ───────
function Build-CmdLine {
    param([string[]]$ArgList)
    return ($ArgList | ForEach-Object {
        if ($_ -match '[\s()\[\]]') { "`"$_`"" } else { $_ }
    }) -join ' '
}

function Start-LiteralRedirectProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowEmptyCollection()][string[]]$ArgumentList = @(),
        [string]$RedirectStandardOutput = '',
        [string]$RedirectStandardError = '',
        [switch]$NoNewWindow,
        [switch]$HiddenWindow,
        [string]$WorkingDirectory = ''
    )

    if ([string]::IsNullOrWhiteSpace($RedirectStandardOutput) -and
        [string]::IsNullOrWhiteSpace($RedirectStandardError)) {
        throw 'Au moins un chemin de redirection est requis.'
    }

    $launchWorkingDirectory = if ([string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        (Get-Location).ProviderPath
    } else {
        [System.IO.Path]::GetFullPath($WorkingDirectory)
    }

    $redirects = [ordered]@{}
    if (-not [string]::IsNullOrWhiteSpace($RedirectStandardOutput)) {
        $redirects['RedirectStandardOutput'] = [System.IO.Path]::GetFullPath($RedirectStandardOutput)
    }
    if (-not [string]::IsNullOrWhiteSpace($RedirectStandardError)) {
        $redirects['RedirectStandardError'] = [System.IO.Path]::GetFullPath($RedirectStandardError)
    }

    foreach ($redirectPath in $redirects.Values) {
        $redirectDirectory = [System.IO.Path]::GetDirectoryName($redirectPath)
        if (-not [System.IO.Directory]::Exists($redirectDirectory)) {
            throw "Dossier de redirection absent : $redirectDirectory"
        }
    }
    if ($redirects.Count -eq 2 -and
        $redirects['RedirectStandardOutput'].Equals($redirects['RedirectStandardError'], [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'Les journaux stdout et stderr doivent etre distincts.'
    }

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath
    $startInfo.WorkingDirectory = $launchWorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = [bool]($NoNewWindow -or $HiddenWindow)
    if ($HiddenWindow) { $startInfo.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden }
    foreach ($argument in $ArgumentList) { [void]$startInfo.ArgumentList.Add($argument) }
    $startInfo.RedirectStandardOutput = $redirects.Contains('RedirectStandardOutput')
    $startInfo.RedirectStandardError = $redirects.Contains('RedirectStandardError')

    $shareMode = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
    $fileOptions = [System.IO.FileOptions]::Asynchronous -bor [System.IO.FileOptions]::WriteThrough
    $streams = [System.Collections.Generic.List[System.IO.FileStream]]::new()
    $copyTasks = [System.Collections.Generic.List[System.Threading.Tasks.Task]]::new()
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        $stdoutStream = $null
        $stderrStream = $null
        if ($startInfo.RedirectStandardOutput) {
            $stdoutStream = [System.IO.FileStream]::new(
                $redirects['RedirectStandardOutput'], [System.IO.FileMode]::Create,
                [System.IO.FileAccess]::Write, $shareMode, 1, $fileOptions)
            $streams.Add($stdoutStream)
        }
        if ($startInfo.RedirectStandardError) {
            $stderrStream = [System.IO.FileStream]::new(
                $redirects['RedirectStandardError'], [System.IO.FileMode]::Create,
                [System.IO.FileAccess]::Write, $shareMode, 1, $fileOptions)
            $streams.Add($stderrStream)
        }
        if (-not $process.Start()) { throw "le processus '$FilePath' n'a pas demarre" }
        if ($stdoutStream) { $copyTasks.Add($process.StandardOutput.BaseStream.CopyToAsync($stdoutStream, 256)) }
        if ($stderrStream) { $copyTasks.Add($process.StandardError.BaseStream.CopyToAsync($stderrStream, 256)) }
        Add-Member -InputObject $process -MemberType NoteProperty -Name LiteralRedirectContext -Value ([pscustomobject]@{
            Streams = $streams
            Tasks = $copyTasks
            Completed = $false
        }) -Force
        return $process
    } catch {
        foreach ($stream in $streams) { try { $stream.Dispose() } catch {} }
        try { $process.Dispose() } catch {}
        throw "Lancement avec redirection litterale impossible pour '$FilePath' : $($_.Exception.Message)"
    }
}

function Complete-LiteralRedirectProcess {
    [CmdletBinding()]
    param([AllowNull()][System.Diagnostics.Process]$Process)

    if (-not $Process) { return }
    $contextProperty = $Process.PSObject.Properties['LiteralRedirectContext']
    if (-not $contextProperty -or -not $contextProperty.Value -or $contextProperty.Value.Completed) { return }
    if (-not $Process.HasExited) { throw "Le processus PID=$($Process.Id) est encore actif ; redirections non finalisees." }

    $context = $contextProperty.Value
    $copyError = $null
    try {
        foreach ($task in $context.Tasks) {
            try { $task.GetAwaiter().GetResult() | Out-Null } catch { if (-not $copyError) { $copyError = $_ } }
        }
        foreach ($stream in $context.Streams) {
            try { $stream.Flush() } catch { if (-not $copyError) { $copyError = $_ } }
        }
    } finally {
        foreach ($stream in $context.Streams) { try { $stream.Dispose() } catch {} }
        $context.Completed = $true
    }
    if ($copyError) { throw "Finalisation des journaux impossible : $($copyError.Exception.Message)" }
}

function Get-StablePathHash {
    param([string]$Path)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Path.ToLowerInvariant())
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $hashBytes = $md5.ComputeHash($bytes)
        return (-join ($hashBytes[0..3] | ForEach-Object { $_.ToString('x2') }))
    } finally {
        $md5.Dispose()
    }
}

function Format-Eta {
    param(
        [double]$Seconds,
        [switch]$Approximate
    )

    $prefix = if ($Approximate) { '~' } else { '' }
    if ([double]::IsNaN($Seconds) -or [double]::IsInfinity($Seconds) -or $Seconds -lt 0) {
        return "${prefix}??:??:??"
    }

    $maxSeconds = (999 * 3600) + (59 * 60) + 59
    if ($Seconds -gt $maxSeconds) {
        return "${prefix}>999:59:59"
    }

    $ts = [timespan]::FromSeconds([int][math]::Round($Seconds))
    $hours = [int][math]::Floor($ts.TotalHours)
    return ("{0}{1:D2}:{2:D2}:{3:D2}" -f $prefix, $hours, $ts.Minutes, $ts.Seconds)
}

function Get-WorkerProgressFromLog {
    param(
        [string[]]$Lines,
        [bool]$IsExited,
        [int]$ExitCode,
        [int]$FallbackTotal = 0
    )

    $logLines = @($Lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $workerFile = 'En attente...'
    $doneCount = 0
    $totalCount = 0
    $phase = 'demarrage'
    $status = 'Demarrage...'
    $percent = 0
    $currentFraction = 0.0

    for ($i = $logLines.Count - 1; $i -ge 0; $i--) {
        if ($logLines[$i] -match 'Fichier\s*:\s*(.+)') {
            $workerFile = $Matches[1].Trim()
            break
        }
    }

    for ($i = $logLines.Count - 1; $i -ge 0; $i--) {
        if ($logLines[$i] -match '(?:Traites|Termines)\s*:\s*(\d+)\s*/\s*(\d+)') {
            $doneCount = [int]$Matches[1]
            $totalCount = [int]$Matches[2]
            break
        }
    }

    if ($totalCount -eq 0 -and $FallbackTotal -gt 0) {
        $totalCount = $FallbackTotal
    }

    if ($IsExited) {
        if ($ExitCode -eq 0) {
            if ($totalCount -gt 0) { $doneCount = $totalCount }
            $phase = 'termine'
            $status = "Termine ($doneCount/$totalCount)"
            $percent = 100
            $currentFraction = 0.0
        } else {
            $phase = 'erreur'
            $status = "Erreur (Exit $ExitCode)"
            $percent = 0
            $currentFraction = 0.0
        }

        return [pscustomobject]@{
            File          = $workerFile
            Status        = $status
            Percent       = $percent
            DoneCount     = $doneCount
            TotalCount    = $totalCount
            Phase         = $phase
            ProgressUnits = [double]$doneCount
        }
    }

    $idxStr = if ($totalCount -gt 0) {
        "[{0}/{1}]" -f ([math]::Min($totalCount, $doneCount + 1)), $totalCount
    } else {
        ''
    }

    for ($i = $logLines.Count - 1; $i -ge 0; $i--) {
        $line = $logLines[$i]

        if ($line -match 'CLEANUP|RESUME') {
            $phase = 'termine'
            $status = 'Finalisation worker...'
            $percent = 100
            $currentFraction = 1.0
            break
        }

        if ($line -match 'TERMINE\s*:') {
            $phase = 'termine'
            $status = "$idxStr Fichier termine"
            $percent = 100
            $currentFraction = 1.0
            break
        }

        if ($line -match 'ENCODE OK') {
            $phase = 'encode_ok'
            $status = "$idxStr Phase [3/3] : Encodage termine"
            $percent = 99
            $currentFraction = 0.99
            break
        }

        if ($line -match 'PROCESS UNREG') {
            $hasEncodeContext = $false
            $scanStart = [math]::Max(0, $i - 40)
            for ($j = $i; $j -ge $scanStart; $j--) {
                if ($logLines[$j] -match 'DIAG\s*:\s*phase=encode|\[3/3\]\s*(Reassemblage|Encodage)|ENCODE CMD') {
                    $hasEncodeContext = $true
                    break
                }
            }
            if ($hasEncodeContext) {
                $phase = 'encode_ok'
                $status = "$idxStr Phase [3/3] : Encodage termine"
                $percent = 99
                $currentFraction = 0.99
                break
            }
        }

        if ($line -match 'DIAG\s*:\s*phase=encode|\[3/3\]\s*(Reassemblage|Encodage)|ENCODE CMD') {
            $phase = 'encode'
            $status = "$idxStr Phase [3/3] : Encodage NVENC..."
            $percent = 90
            $currentFraction = 0.90
            break
        }

        if ($line -match 'IA\s*:\s*([\d,.]+)%\s*\(([^)]+)\)\s*\|\s*([\d,.]+)\s*fps\s*\|\s*([\d:]+)\s*\|\s*ETA\s*([^|]+)') {
            $pctNumber = [double]::Parse(($Matches[1] -replace ',', '.'), [System.Globalization.CultureInfo]::InvariantCulture)
            $fpsVal = $Matches[3].Trim()
            $etaVal = $Matches[5].Trim()
            $percent = [int][math]::Round($pctNumber)
            $currentFraction = 0.25 + (0.60 * ([math]::Min(100.0, [math]::Max(0.0, $pctNumber)) / 100.0))
            $phase = 'upscale'
            $status = "$idxStr Upscale IA : $percent% | $fpsVal fps | ETA: $etaVal"
            break
        }

        if ($line -match '\[2/3\]\s*Upscale') {
            $phase = 'upscale'
            $status = "$idxStr Phase [2/3] : Demarrage upscale..."
            $percent = 30
            $currentFraction = 0.30
            break
        }

        if ($line -match 'EXTRACT\s*:\s*\d+\s*frames') {
            $phase = 'extraction_ok'
            $status = "$idxStr Phase [1/3] : Extraction terminee"
            $percent = 25
            $currentFraction = 0.25
            break
        }

        if ($line -match '\[1/3\]\s*Extraction|Cropdetect') {
            $phase = 'extraction'
            $status = "$idxStr Phase [1/3] : Extraction..."
            $percent = 10
            $currentFraction = 0.10
            break
        }
    }

    $progressUnits = [double]$doneCount
    if ($totalCount -eq 0 -or $doneCount -lt $totalCount) {
        $progressUnits += $currentFraction
    }
    if ($totalCount -gt 0) {
        $progressUnits = [math]::Min([double]$totalCount, $progressUnits)
    }

    return [pscustomobject]@{
        File          = $workerFile
        Status        = $status
        Percent       = $percent
        DoneCount     = $doneCount
        TotalCount    = $totalCount
        Phase         = $phase
        ProgressUnits = $progressUnits
    }
}

function Test-ProcessingDiskReserve {
    param([string[]]$Paths, [long]$MinimumFreeBytes = 8GB)

    if (-not ('Waifu2xStorageSpace' -as [type])) {
        Add-Type -TypeDefinition @"
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class Waifu2xStorageSpace {
    [DllImport("kernel32.dll", EntryPoint = "GetDiskFreeSpaceExW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetDiskFreeSpace(string directory, out ulong available, out ulong total, out ulong free);

    public static ulong AvailableBytes(string directory) {
        ulong available, total, free;
        if (!GetDiskFreeSpace(directory, out available, out total, out free))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        return available;
    }
}
"@
    }

    $checkedDirectories = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $Paths) {
        try {
            $directory = [System.IO.Path]::GetFullPath($path)
            while ($directory -and -not (Test-Path -LiteralPath $directory -PathType Container)) {
                $directory = [System.IO.Path]::GetDirectoryName($directory)
            }
            if (-not $directory) { throw 'aucun dossier parent accessible' }
            if (-not $checkedDirectories.Add($directory)) { continue }
            $freeBytes = [Waifu2xStorageSpace]::AvailableBytes($directory.TrimEnd('\') + '\')
        } catch {
            Write-Log "  DISQUE : espace non verifiable pour $path ($($_.Exception.Message))." ERROR
            return $false
        }
        if ($freeBytes -lt $MinimumFreeBytes) {
            Write-Log ("  DISQUE : {0} libre {1:N2} Gio, minimum {2:N2} Gio." -f $directory,($freeBytes / 1GB),($MinimumFreeBytes / 1GB)) ERROR
            return $false
        }
    }
    return $true
}

function Stop-PhaseForStorageFailure {
    param([string[]]$Paths, [string]$Activity, [System.Diagnostics.Process[]]$Processes)

    $reason = ''
    if (-not (Test-ProcessingDiskReserve -Paths $Paths)) { $reason = 'Reserve disque' }
    foreach ($process in $Processes) {
        if ($reason -or -not $process -or $process.HasExited) { continue }
        $redirect = $process.PSObject.Properties['LiteralRedirectContext']
        if (-not $redirect -or -not $redirect.Value) { continue }
        foreach ($task in $redirect.Value.Tasks) {
            if ($task.IsFaulted) {
                $reason = 'Ecriture du journal'
                Write-Log "  LOG ERR : $Activity : $($task.Exception.GetBaseException().Message)" ERROR
                break
            }
        }
    }
    if (-not $reason) { return $false }
    foreach ($process in $Processes) {
        if ($process) {
            $stop = Stop-ManagedProcessTree -Process $process -Label $Activity -Reason $reason -PassThru
            if (-not $stop.Stopped) {
                $script:StorageStopUnconfirmed = $true
                throw "Arret non confirme apres defaillance de stockage : $Activity"
            }
        }
    }
    return $true
}

function Clear-FileFrameDirectories {
    param([string[]]$Paths)

    foreach ($frameDirectory in ($Paths | Where-Object { $_ } | Select-Object -Unique)) {
        try {
            if (Test-Path -LiteralPath $frameDirectory) {
                $directory = Get-Item -LiteralPath $frameDirectory -Force -ErrorAction Stop
                if (-not $directory.PSIsContainer -or ($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                    throw 'dossier de frames non ordinaire'
                }
                Remove-Item -LiteralPath $frameDirectory -Recurse -Force -ErrorAction Stop
            }
            Write-Log "  TEMP PURGE FILE OK : $frameDirectory" OK
        } catch {
            Write-Log "  WARN : nettoyage frames incomplet : $frameDirectory ($($_.Exception.Message)) ; nouvelle tentative au nettoyage final." WARN
        }
    }
}

function Test-TimeoutExceeded {
    param(
        [System.Diagnostics.Stopwatch]$Stopwatch,
        [string]$Activity,
        [System.Diagnostics.Process[]]$Processes
    )

    if ($TimeoutHours -le 0) { return $false }
    if ($Stopwatch.Elapsed.TotalHours -lt $TimeoutHours) { return $false }

    Write-Log "  TIMEOUT : $Activity depasse la limite de ${TimeoutHours}h" ERROR
    foreach ($proc in $Processes) {
        if ($proc) {
            try {
                Stop-ManagedProcessTree -Process $proc -Label $Activity -Reason 'Timeout'
            } catch {
                Write-Log "  TIMEOUT CLEANUP WARN : $($_.Exception.Message)" WARN
            }
        }
    }
    return $true
}

# ── Etape 1+2 fusionnees : Preprocess + Extraction frames en 1 pass ──────────
# Optimisation : supprime le fichier intermediaire lossless (~3 GB et ~50s par fichier)
function Get-FrameExtractionFpsMode {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('off','ivtc','bob')]
        [string]$CadenceAction,

        [Parameter(Mandatory)]
        [bool]$DoDeinterlace
    )

    if ($CadenceAction -eq 'off' -and -not $DoDeinterlace) {
        return 'passthrough'
    }
    return 'cfr'
}

function Get-FrameExtractionTimingPlan {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('off','ivtc','bob')]
        [string]$CadenceAction,

        [Parameter(Mandatory)]
        [bool]$DoDeinterlace,

        [Parameter(Mandatory)]
        [double]$PlannedFps
    )

    $fpsMode = Get-FrameExtractionFpsMode -CadenceAction $CadenceAction -DoDeinterlace $DoDeinterlace
    if ($fpsMode -ne 'passthrough') {
        return [pscustomobject]@{
            FpsMode         = $fpsMode
            TimestampFilter = ''
            EncoderTimeBase = ''
        }
    }

    if ([double]::IsNaN($PlannedFps) -or [double]::IsInfinity($PlannedFps) -or $PlannedFps -le 0.0) {
        throw "Cadence planifiee invalide pour l'extraction progressive : $PlannedFps"
    }

    $fpsText = $PlannedFps.ToString('0.###############', [System.Globalization.CultureInfo]::InvariantCulture)
    return [pscustomobject]@{
        FpsMode         = $fpsMode
        TimestampFilter = "setpts=N/($fpsText*TB)"
        EncoderTimeBase = 'filter'
    }
}

function Invoke-ExtractFrames {
    param(
        [string]$InputFile,
        [string]$FrameDir,
        [string]$Format,
        [Parameter(Mandatory)]
        [double]$PlannedFps,
        [bool]  $DoDeinterlace = $false,
        [bool]  $ForceAllFrames = $false,
        [string]$DeintFilter = 'bwdif',
        [ValidateSet('off', 'ivtc', 'bob')]
        [string]$CadenceAction = 'off',
        [bool]  $TopFieldFirst = $true,
        [string]$DenoiseFilter = '',
        [string]$CropValue = '',
        [bool]  $DoStabilize = $false,
        [string]$LogFile = '',
        [int]   $FileIndex = 1,
        [int]   $TotalFiles = 1
    )
    New-Item -ItemType Directory -Path $FrameDir -Force | Out-Null
    $safeAsciiPath = $null
    $qtgmcReportFile = $null
    $qtgmcReport = $null

    # Stabilisation VidStab Passe 1/2
    $trfFile = $null
    if ($DoStabilize) {
        $trfFile = Join-Path $env:TEMP "waifu2x_transforms_$(Get-Random).trf"
        $trfFileEscaped = ($trfFile -replace '\\', '/') -replace ':', '\:'
        
        # Passe 1 : Analyse des secousses (Détection rapide sur CPU)
        $detectFilters = [System.Collections.Generic.List[string]]::new()
        if ($CropValue)     { $detectFilters.Add("crop=$CropValue") }
        if ($DoDeinterlace) {
            $detectName = if ($DeintFilter -eq 'qtgmc') { 'bwdif' } else { $DeintFilter }
            $vf = Get-BobFilterExpression -FilterName $detectName -ForceAllFrames $ForceAllFrames
            $detectFilters.Add($vf)
        }
        $detectFilters.Add("vidstabdetect=shakiness=10:accuracy=15:result='$trfFileEscaped'")
        
        $detectArgs = [System.Collections.Generic.List[string]]::new()
        $detectArgs.AddRange([string[]]@('-hide_banner', '-nostdin', '-y', '-threads', [string]$ThreadCount, '-hwaccel', 'cuda', '-i', $InputFile, '-vf', ($detectFilters -join ','), '-f', 'null', '-'))
        
        $detectCmdLine = Build-CmdLine $detectArgs
        Write-Log "  STABILIZATION (Pass 1/2) : Analyse des secousses..." INFO
        Write-Log "  STAB CMD : $FfmpegExe $detectCmdLine" DEBUG
        
        $detectLog = Join-Path $LogDir "$([System.IO.Path]::GetFileNameWithoutExtension($InputFile))_stab_detect.log"
        $pDetect = Start-LiteralRedirectProcess -FilePath $FfmpegExe -ArgumentList $detectArgs.ToArray() `
            -RedirectStandardError $detectLog -NoNewWindow
        Register-ManagedProcess -Process $pDetect -Label "ffmpeg vidstabdetect $(Split-Path $InputFile -Leaf)" | Out-Null
        
        $detectSw = [System.Diagnostics.Stopwatch]::StartNew()
        $expectedStabFrames = Get-FrameCount $InputFile
        $lastMonCount = 0
        $lastMonTime = 0.0
        $smoothFps = 0.0
        
        while (-not $pDetect.HasExited) {
            Start-Sleep -Milliseconds 1000
            if (Test-TimeoutExceeded -Stopwatch $detectSw -Activity "Stabilisation Pass 1 $($InputFile)" -Processes @($pDetect)) {
                break
            }
            
            $tail = @(Get-Content -LiteralPath $detectLog -Tail 5 -ErrorAction SilentlyContinue | Where-Object { $_ -match "frame=\s*(\d+).*fps=\s*([\d\.]+).*time=([\d:\.]+)" })
            if ($tail.Count -gt 0) {
                $lastLine = $tail[-1]
                if ($lastLine -match "frame=\s*(\d+).*fps=\s*([\d\.]+).*time=([\d:\.]+).*speed=\s*([\d\.]+)x") {
                    $f = [int]$matches[1]
                    $fpsVal = [double]$matches[2]
                    $t = $matches[3]
                    $spd = $matches[4]
                    
                    if ($fpsVal -gt 0) {
                        if ($smoothFps -eq 0) { $smoothFps = $fpsVal } else { $smoothFps = ($smoothFps * 0.7) + ($fpsVal * 0.3) }
                    }
                    
                    $pct = if ($expectedStabFrames -gt 0) { [math]::Min(100, [math]::Max(0, ($f / $expectedStabFrames) * 100)) } else { 0 }
                    $etaStr = "calcul..."
                    if ($smoothFps -gt 0 -and $expectedStabFrames -gt $f) {
                        $etaSec = ($expectedStabFrames - $f) / $smoothFps
                        $etaStr = Format-Eta -Seconds $etaSec
                    }
                    
                    $shortName = Split-Path $InputFile -Leaf
                    if ($shortName.Length -gt 40) { $shortName = $shortName.Substring(0, 37) + "..." }
                    
                    $statusText = "[$FileIndex/$TotalFiles] $([math]::Round($pct, 1))% | ETA: $etaStr | $([math]::Round($smoothFps, 1)) fps | $shortName (Analyse)"
                    Write-Progress -Activity "Étape 1/3 (Passe 1/2) : Analyse de Stabilisation" `
                        -Status $statusText -PercentComplete $pct
                }
            } else {
                Write-Progress -Activity "Étape 1/3 (Passe 1/2) : Analyse de Stabilisation" -Status "Démarrage de l'analyse..."
            }
        }
        Write-Progress -Activity "Étape 1/3 (Passe 1/2) : Analyse de Stabilisation" -Completed
        if (-not $pDetect.HasExited) { [void]$pDetect.WaitForExit(5000) }
        Complete-LiteralRedirectProcess -Process $pDetect
        Unregister-ManagedProcess -Process $pDetect
        
        if ($pDetect.ExitCode -eq 0) {
            Remove-Item -LiteralPath $detectLog -Force -ErrorAction SilentlyContinue
        } else {
            Write-Log "  WARN : Echec de la detection de stabilisation (exit=$($pDetect.ExitCode)). Le traitement continuera sans stabilisation. Voir $detectLog" WARN
            $trfFile = $null
        }
    }

    # Construction de la chaine de filtres
    $filters = [System.Collections.Generic.List[string]]::new()
    if ($CropValue)     { $filters.Add("crop=$CropValue") }
    if ($CadenceAction -eq 'ivtc') {
        $fieldOrder = if ($TopFieldFirst) { 'tff' } else { 'bff' }
        $filters.Add("fieldmatch=order=${fieldOrder}:mode=pc_n")
        $filters.Add('decimate=cycle=5:mixed=0')
    } elseif ($DoDeinterlace) {
        if ($DeintFilter -eq 'qtgmc') {
            # Géré par VapourSynth, aucun filtre FFmpeg
        } else {
            $vf = Get-BobFilterExpression -FilterName $DeintFilter -ForceAllFrames $ForceAllFrames
            $filters.Add($vf)
        }
    }
    if ($DenoiseFilter) { $filters.Add($DenoiseFilter) }

    if ($trfFile) {
        $trfFileEscaped = ($trfFile -replace '\\', '/') -replace ':', '\:'
        $filters.Add("vidstabtransform=interpol=bicubic:optzoom=1:input='$trfFileEscaped'")
    }

    $frameTimingPlan = Get-FrameExtractionTimingPlan -CadenceAction $CadenceAction `
        -DoDeinterlace $DoDeinterlace -PlannedFps $PlannedFps
    if (-not [string]::IsNullOrWhiteSpace([string]$frameTimingPlan.TimestampFilter)) {
        $filters.Add([string]$frameTimingPlan.TimestampFilter)
    }

    $rawArgs = [System.Collections.Generic.List[string]]::new()

    if ($DoDeinterlace -and $DeintFilter -eq 'qtgmc') {
        # Generation du script VapourSynth
        $vpyFile = Join-Path $LogDir "qtgmc_extract_$([System.IO.Path]::GetFileNameWithoutExtension($InputFile))_$(Get-Random).vpy"
        $qtgmcReportFile = Join-Path $LogDir "qtgmc_graph_$([System.IO.Path]::GetFileNameWithoutExtension($InputFile))_$(Get-Random).json"
        
        # Contournement L-SMASH : plante si le chemin contient des accents. On cree un hardlink ASCII.
        $safeAsciiPath = Join-Path $env:TEMP "waifu2x_vpy_input_$(Get-Random).mkv"
        if (Test-Path -LiteralPath $safeAsciiPath) { Remove-Item -LiteralPath $safeAsciiPath -Force -ErrorAction SilentlyContinue }
        try {
            New-Item -ItemType HardLink -Path $safeAsciiPath -Value $InputFile -Force -ErrorAction Stop | Out-Null
        } catch {
            Copy-Item -LiteralPath $InputFile -Destination $safeAsciiPath -Force
        }
        $InputEscaped = $safeAsciiPath -replace '\\', '\\'

        $vpyContent = @"
import vapoursynth as vs
from vapoursynth import core
import havsfunc as haf
import json

# Charger la video (utilise lsmas)
clip = core.lsmas.LWLibavSource(source=r"$InputEscaped")
qtgmc_input_frames = clip.num_frames
qtgmc_input_fps_num = clip.fps_num
qtgmc_input_fps_den = clip.fps_den
qtgmc_input_width = clip.width
qtgmc_input_height = clip.height

# SeparateFields exige une hauteur paire dans le plus petit plan sous-echantillonne.
if clip.format is None:
    raise RuntimeError("format video variable non supporte avant QTGMC")
qtgmc_height_mod = 2 << clip.format.subsampling_h
qtgmc_crop_bottom = clip.height % qtgmc_height_mod
if qtgmc_crop_bottom:
    clip = core.std.CropRel(clip, bottom=qtgmc_crop_bottom)
qtgmc_work_width = clip.width
qtgmc_work_height = clip.height

"@
        $qtgmcTff = if ($TopFieldFirst) { 'True' } else { 'False' }
        Write-Log "  QTGMC PARITY : idet TFF=$qtgmcTff" DEBUG
        $qtgmcOpts = "Preset=`"$QtgmcPreset`", TFF=$qtgmcTff, Sharpness=0.2, NoiseProcess=0"
        if ($QtgmcUltra) {
            $qtgmcOpts += ", SourceMatch=3, Lossless=2"
        }
        $vpyContent += "clip = haf.QTGMC(clip, $qtgmcOpts)`n`n"

        $vpyContent += @"
qtgmc_report = {
    "input_frames": qtgmc_input_frames,
    "input_fps_num": qtgmc_input_fps_num,
    "input_fps_den": qtgmc_input_fps_den,
    "input_width": qtgmc_input_width,
    "input_height": qtgmc_input_height,
    "work_width": qtgmc_work_width,
    "work_height": qtgmc_work_height,
    "crop_bottom": qtgmc_crop_bottom,
    "output_frames": clip.num_frames,
    "output_fps_num": clip.fps_num,
    "output_fps_den": clip.fps_den,
    "top_field_first": $qtgmcTff
}
with open(r"$qtgmcReportFile", "w", encoding="utf-8") as report_file:
    json.dump(qtgmc_report, report_file, ensure_ascii=True)

# Format compatible YUV4MPEG
if clip.format.id != vs.YUV420P8:
    clip = core.resize.Point(clip, format=vs.YUV420P8)

clip.set_output()
"@
        Set-Content -LiteralPath $vpyFile -Value $vpyContent -Encoding utf8

        # Lecture depuis stdin (vspipe) -> pas de HWACCEL car CPU decode
        $rawArgs.AddRange([string[]]@('-hide_banner', '-nostdin', '-y', '-threads', [string]$ThreadCount, '-f', 'yuv4mpegpipe', '-i', '-'))
    } else {
        # NVDEC hardware decoding habituel
        $rawArgs.AddRange([string[]]@('-hide_banner', '-nostdin', '-y', '-threads', [string]$ThreadCount, '-hwaccel', 'cuda', '-i', $InputFile))
    }

    if ($filters.Count -gt 0) {
        $rawArgs.AddRange([string[]]@('-vf', ($filters -join ',')))
    }
    $framePath = Join-Path $FrameDir "frame_%08d.$Format"
    if (-not [string]::IsNullOrWhiteSpace([string]$frameTimingPlan.EncoderTimeBase)) {
        $rawArgs.AddRange([string[]]@('-enc_time_base:v', [string]$frameTimingPlan.EncoderTimeBase))
    }
    $rawArgs.AddRange([string[]]@('-fps_mode', [string]$frameTimingPlan.FpsMode, '-start_number', '0'))
    $frameEncodingArgs = @(Get-FrameEncodingArguments -Format $Format)
    if ($frameEncodingArgs.Count -gt 0) {
        $rawArgs.AddRange([string[]]$frameEncodingArgs)
    }
    $rawArgs.Add($framePath)

    $cmdLine = Build-CmdLine $rawArgs
    $errFile = if ($LogFile) { $LogFile } else { Join-Path $LogDir "_extract.log" }

    $baseFrames = Get-FrameCount $InputFile
    $ExpectedFrames = if ($CadenceAction -eq 'ivtc') { [int]([math]::Round($baseFrames * 0.8)) } elseif ($DoDeinterlace) { $baseFrames * 2 } else { $baseFrames }

    $vspipeProc = $null
    $pipeCopyTask = $null
    $ffmpegErrTask = $null
    $vspipeErrTask = $null
    $vspipeErrFile = $null
    $stdinClosed = $false
    $pipeOk = $true

    if ($DoDeinterlace -and $DeintFilter -eq 'qtgmc') {
        # Piping natif PowerShell/.NET : vspipe stdout -> ffmpeg stdin.
        $vspipeCmd = Get-Command vspipe.exe -ErrorAction Stop
        $vspipeErrFile = "$errFile.vspipe.log"
        Write-Log "  VAPOURSYNTH : $($vspipeCmd.Source) -c y4m $vpyFile - | $FfmpegExe $cmdLine" DEBUG

        $ffmpegStart = [System.Diagnostics.ProcessStartInfo]::new()
        $ffmpegStart.FileName = $FfmpegExe
        $ffmpegStart.UseShellExecute = $false
        $ffmpegStart.CreateNoWindow = $true
        $ffmpegStart.RedirectStandardInput = $true
        $ffmpegStart.RedirectStandardError = $true
        foreach ($arg in $rawArgs) { [void]$ffmpegStart.ArgumentList.Add($arg) }

        $vspipeStart = [System.Diagnostics.ProcessStartInfo]::new()
        $vspipeStart.FileName = $vspipeCmd.Source
        $vspipeStart.UseShellExecute = $false
        $vspipeStart.CreateNoWindow = $true
        $vspipeStart.RedirectStandardOutput = $true
        $vspipeStart.RedirectStandardError = $true
        foreach ($arg in @('-c', 'y4m', $vpyFile, '-')) { [void]$vspipeStart.ArgumentList.Add($arg) }

        $p = [System.Diagnostics.Process]::new()
        $p.StartInfo = $ffmpegStart
        if (-not $p.Start()) { throw "Impossible de lancer FFmpeg : $FfmpegExe" }
        Register-ManagedProcess -Process $p -Label "ffmpeg extract $(Split-Path $InputFile -Leaf)" | Out-Null
        $ffmpegErrTask = $p.StandardError.ReadToEndAsync()

        $vspipeProc = [System.Diagnostics.Process]::new()
        $vspipeProc.StartInfo = $vspipeStart
        if (-not $vspipeProc.Start()) { throw "Impossible de lancer vspipe : $($vspipeCmd.Source)" }
        Register-ManagedProcess -Process $vspipeProc -Label "vspipe qtgmc $(Split-Path $InputFile -Leaf)" | Out-Null
        $vspipeErrTask = $vspipeProc.StandardError.ReadToEndAsync()
        $pipeCopyTask = $vspipeProc.StandardOutput.BaseStream.CopyToAsync($p.StandardInput.BaseStream)
    } else {
        $p = Start-LiteralRedirectProcess -FilePath $FfmpegExe -ArgumentList $rawArgs.ToArray() `
            -RedirectStandardError $errFile -NoNewWindow
        Register-ManagedProcess -Process $p -Label "ffmpeg extract $(Split-Path $InputFile -Leaf)" | Out-Null
    }

    # Monitoring de l'extraction
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastCount = 0
    $lastTime = 0.0
    $smoothFps = 0.0
    $countProbeInterval = [math]::Max(5, [math]::Min(15, $MonitorIntervalSeconds))

    $diskStopped = $false
    while (-not $p.HasExited) {
        Start-Sleep -Milliseconds 1000
        if (-not $p.HasExited) {
            $diskStopped = Stop-PhaseForStorageFailure -Paths @($FrameDir,$errFile) -Activity "Extraction $(Split-Path $InputFile -Leaf)" -Processes @($p,$vspipeProc)
        }
        if ($diskStopped -or (Test-TimeoutExceeded -Stopwatch $sw -Activity "Extraction $(Split-Path $InputFile -Leaf)" -Processes @($p, $vspipeProc))) {
            break
        }
        if ($pipeCopyTask -and $pipeCopyTask.IsCompleted -and -not $stdinClosed) {
            try { $p.StandardInput.Close() } catch {}
            $stdinClosed = $true
        }

        $elapsed = $sw.Elapsed.TotalSeconds
        Write-LightDiagnostics -Phase 'extract' -Detail "$(Split-Path $InputFile -Leaf) | elapsed=$($sw.Elapsed.ToString('hh\:mm\:ss'))"

        if ($elapsed - $lastTime -ge $countProbeInterval) {
            $currentCount = Get-FrameFileCount -Path $FrameDir -Filter "frame_*.$Format"
            $intervalSec = $elapsed - $lastTime
            $intervalFrames = $currentCount - $lastCount
            $instFps = if ($intervalSec -gt 0 -and $intervalFrames -gt 0) { $intervalFrames / $intervalSec } else { 0 }
            if ($instFps -gt 0) {
                if ($smoothFps -eq 0) { $smoothFps = $instFps } else { $smoothFps = ($smoothFps * 0.7) + ($instFps * 0.3) }
            }

            $pct = 0
            $etaStr = "calcul..."
            if ($ExpectedFrames -gt 0) {
                $pct = [math]::Min(100, [math]::Max(0, ($currentCount / $ExpectedFrames) * 100))
                $closeEnough = $currentCount -ge [math]::Floor($ExpectedFrames * 0.995)
                $avgFps = if ($elapsed -gt 1 -and $currentCount -gt 0) { $currentCount / $elapsed } else { 0 }
                $displayFps = if ($smoothFps -gt 0) { $smoothFps } elseif ($avgFps -gt 0) { $avgFps } else { 0 }
                if ($closeEnough) {
                    $pct = 100
                    $etaStr = "finalisation..."
                } elseif ($displayFps -gt 0) {
                    $remFrames = [math]::Max(0, $ExpectedFrames - $currentCount)
                    $etaSec = [math]::Max(0.0, [double]($remFrames / $displayFps))
                    $etaStr = Format-Eta -Seconds $etaSec
                }
            }
            
            $actionParts = [System.Collections.Generic.List[string]]::new()
            $actionParts.Add("Extraction")
            if ($DoDeinterlace) { [void]$actionParts.Add($DeintFilter.ToUpper()) }
            if ($DoStabilize) { [void]$actionParts.Add("VidStab") }
            $actionName = $actionParts -join " + "
            
            $shortName = Split-Path $InputFile -Leaf
            if ($shortName.Length -gt 40) { $shortName = $shortName.Substring(0, 37) + "..." }
            
            $statusText = "[$FileIndex/$TotalFiles] $([math]::Round($pct, 1))% | "
            if ($ExpectedFrames -gt 0 -and $displayFps -gt 0 -and -not $closeEnough) {
                $statusText += "ETA: $etaStr | $([math]::Round($displayFps, 1)) fps | "
            } elseif ($closeEnough) {
                $statusText += "finalisation... | "
            } else {
                $statusText += "calcul... | "
            }
            $statusText += "$shortName ($actionName)"
            
            $lastCount = $currentCount
            $lastTime = $elapsed
            Write-Progress -Activity "Étape 1/3 (Passe 2/2) : Extraction des frames" -Status $statusText -PercentComplete $pct
        }
    }
    Write-Progress -Activity "Étape 1/3 (Passe 2/2) : Extraction des frames" -Completed
    if (-not $p.HasExited) { [void]$p.WaitForExit(5000) }
    if (-not $p.HasExited) { throw 'Arret FFmpeg extraction non confirme.' }
    try {
        Complete-LiteralRedirectProcess -Process $p
    } catch {
        Write-Log "  EXTRACT LOG ERR : $($_.Exception.Message)" ERROR
        $pipeOk = $false
    }
    $ffmpegExitCode = $p.ExitCode

    if ($pipeCopyTask) {
        try {
            $pipeCopyTask.GetAwaiter().GetResult()
        } catch {
            $pipeOk = $false
            Write-Log "  VAPOURSYNTH PIPE ERR : $($_.Exception.Message)" WARN
        }
        if (-not $stdinClosed) {
            try { $p.StandardInput.Close() } catch {}
            $stdinClosed = $true
        }
    }

    if ($vspipeProc) {
        if (-not $vspipeProc.HasExited) { $vspipeProc.WaitForExit() }
        if ($vspipeErrTask) {
            $vspipeErr = $vspipeErrTask.GetAwaiter().GetResult()
            try { Set-Content -LiteralPath $vspipeErrFile -Value $vspipeErr -Encoding utf8 }
            catch { Write-Log "  VAPOURSYNTH LOG ERR : $($_.Exception.Message)" ERROR; $pipeOk = $false }
        }
        if ($ffmpegErrTask) {
            $ffmpegErr = $ffmpegErrTask.GetAwaiter().GetResult()
            try { Set-Content -LiteralPath $errFile -Value $ffmpegErr -Encoding utf8 }
            catch { Write-Log "  EXTRACT LOG ERR : $($_.Exception.Message)" ERROR; $pipeOk = $false }
        }
        if ($vspipeProc.ExitCode -ne 0) {
            $pipeOk = $false
            Write-Log "  VAPOURSYNTH ERR : vspipe exit=$($vspipeProc.ExitCode). Voir $vspipeErrFile" WARN
        }
        Unregister-ManagedProcess -Process $vspipeProc
        Unregister-ManagedProcess -Process $p
        $vspipeProc.Dispose()
        $p.Dispose()
    } elseif ($p) {
        Unregister-ManagedProcess -Process $p
        $p.Dispose()
    }

    if ($safeAsciiPath -and (Test-Path -LiteralPath $safeAsciiPath)) {
        Remove-Item -LiteralPath $safeAsciiPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath "$safeAsciiPath.lwi" -Force -ErrorAction SilentlyContinue
    }

    if ($trfFile -and (Test-Path -LiteralPath $trfFile)) {
        Remove-Item -LiteralPath $trfFile -Force -ErrorAction SilentlyContinue
    }

    if ($diskStopped) { Clear-FileFrameDirectories -Paths @($FrameDir) }
    $producedFrameCount = Get-FrameFileCount -Path $FrameDir -Filter "frame_*.$Format"
    $extractSucceeded = [bool](-not $diskStopped -and $pipeOk -and ($ffmpegExitCode -eq 0) -and ($producedFrameCount -gt 0))
    if ($DoDeinterlace -and $DeintFilter -eq 'qtgmc') {
        if (-not $qtgmcReportFile -or -not (Test-Path -LiteralPath $qtgmcReportFile -PathType Leaf)) {
            $extractSucceeded = $false
            Write-Log "  QTGMC REPORT ERR : rapport de graphe absent ; frames temporaires a purger dans $FrameDir" ERROR
        } else {
            try {
                $qtgmcReport = Get-Content -LiteralPath $qtgmcReportFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                Write-Log ("  QTGMC GRAPH : input={0} @ {1}/{2} | output={3} @ {4}/{5} | TFF={6}" -f $qtgmcReport.input_frames,$qtgmcReport.input_fps_num,$qtgmcReport.input_fps_den,$qtgmcReport.output_frames,$qtgmcReport.output_fps_num,$qtgmcReport.output_fps_den,$qtgmcReport.top_field_first) DEBUG
                Write-Log ("  QTGMC GEOMETRY : source={0}x{1} | travail={2}x{3} | crop_bottom={4}" -f $qtgmcReport.input_width,$qtgmcReport.input_height,$qtgmcReport.work_width,$qtgmcReport.work_height,$qtgmcReport.crop_bottom) DEBUG
            } catch {
                $extractSucceeded = $false
                Write-Log "  QTGMC REPORT ERR : rapport illisible ($($_.Exception.Message)) ; frames temporaires a purger dans $FrameDir" ERROR
            }
        }
    }
    return [pscustomobject]@{ Success=$extractSucceeded; ProducedFrames=$producedFrameCount; QtgmcReportFile=$qtgmcReportFile; QtgmcReport=$qtgmcReport }
}

# ── Reprise sure des frames IA ───────────────────────────────────────────────
function Get-TextSha256 {
    param([Parameter(Mandatory)][string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return [Convert]::ToHexString($hash)
}

function Get-AiResumeDescriptor {
    param(
        [Parameter(Mandatory)][string]$SourceFile,
        [Parameter(Mandatory)][string]$InputDir,
        [Parameter(Mandatory)][int64]$ExpectedFrames,
        [Parameter(Mandatory)][string]$EngineName,
        [Parameter(Mandatory)][string]$ModelName,
        [Parameter(Mandatory)][int]$NoiseLevel,
        [Parameter(Mandatory)][int]$Scale,
        [Parameter(Mandatory)][string]$Format
    )

    $sourceItem = Get-Item -LiteralPath $SourceFile -ErrorAction Stop
    $frames = @(Get-ChildItem -LiteralPath $InputDir -File -Filter "frame_*.$Format" -ErrorAction Stop | Sort-Object Name)
    if ($frames.Count -ne $ExpectedFrames -or $frames.Count -eq 0) {
        throw "Sequence d'entree IA incoherente : $($frames.Count) frames, attendu=$ExpectedFrames."
    }

    $sampleIndexes = @([int]0, [int][math]::Floor(($frames.Count - 1) / 2), [int]($frames.Count - 1)) | Select-Object -Unique
    $sampleParts = foreach ($sampleIndex in $sampleIndexes) {
        $sample = $frames[$sampleIndex]
        '{0}|{1}|{2}' -f $sample.Name,$sample.Length,(Get-FileHash -LiteralPath $sample.FullName -Algorithm SHA256).Hash
    }
    $inputSignature = Get-TextSha256 -Text ($sampleParts -join ';')
    $payload = [ordered]@{
        SchemaVersion      = 1
        SourcePath         = $sourceItem.FullName
        SourceLength       = [int64]$sourceItem.Length
        SourceLastWriteUtc = $sourceItem.LastWriteTimeUtc.ToString('O')
        InputFrameCount    = [int64]$ExpectedFrames
        InputSignature     = $inputSignature
        Engine             = $EngineName
        Model              = $ModelName
        NoiseLevel         = $NoiseLevel
        Scale              = $Scale
        FrameFormat        = $Format.ToLowerInvariant()
    }
    $fingerprint = Get-TextSha256 -Text ($payload | ConvertTo-Json -Compress)
    return [pscustomobject]@{ Fingerprint=$fingerprint; Payload=[pscustomobject]$payload }
}

function Test-FrameContainerSignature {
    param(
        [Parameter(Mandatory)][System.IO.FileInfo]$File,
        [Parameter(Mandatory)][string]$Format
    )

    if ($File.Length -lt 4) { return $false }
    try {
        $stream = [System.IO.File]::Open($File.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        try {
            if ($Format -eq 'jpg') {
                $head = New-Object byte[] 2
                [void]$stream.Read($head, 0, 2)
                [void]$stream.Seek(-2, [System.IO.SeekOrigin]::End)
                $tail = New-Object byte[] 2
                [void]$stream.Read($tail, 0, 2)
                return $head[0] -eq 0xFF -and $head[1] -eq 0xD8 -and $tail[0] -eq 0xFF -and $tail[1] -eq 0xD9
            }
            if ($Format -eq 'png') {
                if ($File.Length -lt 20) { return $false }
                $signature = New-Object byte[] 8
                [void]$stream.Read($signature, 0, 8)
                $pngHeader = @(0x89,0x50,0x4E,0x47,0x0D,0x0A,0x1A,0x0A)
                for ($i = 0; $i -lt 8; $i++) { if ($signature[$i] -ne $pngHeader[$i]) { return $false } }
                [void]$stream.Seek(-8, [System.IO.SeekOrigin]::End)
                $iend = New-Object byte[] 4
                [void]$stream.Read($iend, 0, 4)
                return [System.Text.Encoding]::ASCII.GetString($iend) -eq 'IEND'
            }
            return $true
        } finally {
            $stream.Dispose()
        }
    } catch {
        return $false
    }
}

function Test-AiOutputSequence {
    param(
        [Parameter(Mandatory)][string]$InputDir,
        [Parameter(Mandatory)][string]$OutputDir,
        [Parameter(Mandatory)][string]$Format
    )

    if (-not (Test-Path -LiteralPath $InputDir -PathType Container)) {
        return [pscustomobject]@{
            Success=$false
            Complete=$false
            InputCount=0
            OutputCount=0
            Missing=@()
            Unexpected=@()
            Corrupt=@()
            Error="dossier entree IA absent : $InputDir"
        }
    }

    try {
        $inputFrames = @(Get-ChildItem -LiteralPath $InputDir -File -Filter "frame_*.$Format" -ErrorAction Stop | Sort-Object Name)
    } catch {
        return [pscustomobject]@{
            Success=$false
            Complete=$false
            InputCount=0
            OutputCount=0
            Missing=@()
            Unexpected=@()
            Corrupt=@()
            Error="lecture du dossier entree IA impossible : $InputDir | $($_.Exception.Message)"
        }
    }
    $outputFrames = @(if (Test-Path -LiteralPath $OutputDir -PathType Container) {
        Get-ChildItem -LiteralPath $OutputDir -File -Filter "frame_*.$Format" -ErrorAction Stop | Sort-Object Name
    })
    $inputNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($frame in $inputFrames) { [void]$inputNames.Add($frame.Name) }
    $outputNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $unexpected = [System.Collections.Generic.List[string]]::new()
    $corrupt = [System.Collections.Generic.List[string]]::new()
    foreach ($frame in $outputFrames) {
        if (-not $inputNames.Contains($frame.Name)) { $unexpected.Add($frame.Name); continue }
        if (-not $outputNames.Add($frame.Name)) { $unexpected.Add($frame.Name); continue }
        if (-not (Test-FrameContainerSignature -File $frame -Format $Format)) { $corrupt.Add($frame.Name) }
    }
    $missing = [System.Collections.Generic.List[string]]::new()
    foreach ($frame in $inputFrames) { if (-not $outputNames.Contains($frame.Name)) { $missing.Add($frame.Name) } }
    $success = $unexpected.Count -eq 0 -and $corrupt.Count -eq 0
    return [pscustomobject]@{
        Success=$success
        Complete=($success -and $missing.Count -eq 0 -and $outputFrames.Count -eq $inputFrames.Count)
        InputCount=$inputFrames.Count
        OutputCount=$outputFrames.Count
        Missing=@($missing)
        Unexpected=@($unexpected)
        Corrupt=@($corrupt)
        Error=''
    }
}

function Initialize-AiResumeState {
    param(
        [Parameter(Mandatory)][string]$InputDir,
        [Parameter(Mandatory)][string]$OutputDir,
        [Parameter(Mandatory)][string]$Format,
        [Parameter(Mandatory)][psobject]$Descriptor
    )

    $manifestName = '.ai-resume.json'
    $outputExists = Test-Path -LiteralPath $OutputDir -PathType Container
    $manifestPath = Join-Path $OutputDir $manifestName
    $manifest = $null
    if ($outputExists -and (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        try { $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { $manifest = $null }
    }
    $compatible = $manifest -and $manifest.Fingerprint -eq $Descriptor.Fingerprint
    $sequence = if ($outputExists) { Test-AiOutputSequence -InputDir $InputDir -OutputDir $OutputDir -Format $Format } else { $null }
    $staleDir = $null

    if ($outputExists -and (-not $compatible -or -not $sequence.Success)) {
        $staleDir = '{0}.stale.{1}.{2}' -f $OutputDir,(Get-Date -Format 'yyyyMMdd_HHmmss_fff'),([guid]::NewGuid().ToString('N'))
        Move-Item -LiteralPath $OutputDir -Destination $staleDir -ErrorAction Stop
        $outputExists = $false
        $sequence = $null
    }

    if (-not $outputExists) {
        New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
        $manifestPath = Join-Path $OutputDir $manifestName
        $Descriptor | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding utf8NoBOM
        return [pscustomobject]@{ Mode=$(if($staleDir){'restart'}else{'fresh'}); AiInputDir=$InputDir; ExistingCount=0; MissingCount=$Descriptor.Payload.InputFrameCount; StageDir=$null; StaleDir=$staleDir; ManifestPath=$manifestPath }
    }

    if ($sequence.Complete) {
        return [pscustomobject]@{ Mode='complete'; AiInputDir=$null; ExistingCount=$sequence.OutputCount; MissingCount=0; StageDir=$null; StaleDir=$null; ManifestPath=$manifestPath }
    }

    $stageDir = '{0}.resume_input.{1}.{2}' -f $OutputDir,$PID,([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
    foreach ($name in $sequence.Missing) {
        $sourceFrame = Join-Path $InputDir $name
        $stageFrame = Join-Path $stageDir $name
        try {
            New-Item -ItemType HardLink -Path $stageFrame -Target $sourceFrame -ErrorAction Stop | Out-Null
        } catch {
            Copy-Item -LiteralPath $sourceFrame -Destination $stageFrame -ErrorAction Stop
        }
    }
    return [pscustomobject]@{ Mode='resume'; AiInputDir=$stageDir; ExistingCount=$sequence.OutputCount; MissingCount=$sequence.Missing.Count; StageDir=$stageDir; StaleDir=$null; ManifestPath=$manifestPath }
}

# ── Etape 3 : Upscale IA frame-par-frame (mode async pour pipeline) ──────────
function Start-AIUpscale {
    param(
        [string]$InputDir,
        [string]$OutputDir,
        [int]$GpuId,
        [string]$LogFile
    )
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

    # RTX 5060 Ti 8 GB : AiJobs controle load:proc:save sans changer la qualite de sortie.
    $rawArgs = [System.Collections.Generic.List[string]]::new()
    $rawArgs.AddRange([string[]]@('-i', $InputDir, '-o', $OutputDir,
               '-s', [string]$ScaleFactor,
               '-g', [string]$GpuId,
               '-f', $FrameFormat,
               '-j', $AiJobs))

    if ($Engine -eq 'realcugan') {
        $cuganModelPath = Join-Path $CuganModelsDir $CuganModel
        $rawArgs.AddRange([string[]]@('-n', [string]$CuganNoiseLevel,
                    '-c', '3',
                    '-m', $cuganModelPath))
        $exe = $CuganExe
    } elseif ($Engine -eq 'waifu2x') {
        $waifu2xModelPath = Join-Path $Waifu2xModelsDir $Waifu2xModel
        $rawArgs.AddRange([string[]]@('-n', [string]$Waifu2xNoiseLevel,
                    '-m', $waifu2xModelPath))
        $exe = $Waifu2xExe
    } else {
        $rawArgs.AddRange([string[]]@('-n', $EffectiveEsrganModel,
                    '-m', $EsrganModels))
        $exe = $EsrganExe
    }

    $cmdLine = Build-CmdLine $rawArgs
    Write-Log "  AI CMD : $exe $cmdLine" DEBUG

    # Lancement ASYNC : retourne le process handle sans attendre
    $p = Start-LiteralRedirectProcess -FilePath $exe -ArgumentList $rawArgs.ToArray() `
        -RedirectStandardOutput "$LogFile.stdout" -RedirectStandardError $LogFile -NoNewWindow
    Register-ManagedProcess -Process $p -Label "$Engine upscale" | Out-Null

    return $p
}

function Convert-FpsToFfmpegRate {
    param([double]$Fps)
    foreach ($rate in @(
        @{ Value=(24000.0/1001.0); Text='24000/1001' },
        @{ Value=(30000.0/1001.0); Text='30000/1001' },
        @{ Value=(60000.0/1001.0); Text='60000/1001' },
        @{ Value=24.0; Text='24' }, @{ Value=25.0; Text='25' },
        @{ Value=30.0; Text='30' }, @{ Value=50.0; Text='50' }, @{ Value=60.0; Text='60' }
    )) {
        if ([math]::Abs($Fps - [double]$rate.Value) -lt 0.0005) { return [string]$rate.Text }
    }
    return $Fps.ToString('0.######', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Convert-ProbeRateToDouble {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return [double]::NaN }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'N/A' -or $text -eq '0/0') { return [double]::NaN }
    if ($text -match '^(-?[0-9]+(?:\.[0-9]+)?)/(-?[0-9]+(?:\.[0-9]+)?)$') {
        $numerator = [double]::Parse($matches[1], [System.Globalization.CultureInfo]::InvariantCulture)
        $denominator = [double]::Parse($matches[2], [System.Globalization.CultureInfo]::InvariantCulture)
        if ([math]::Abs($denominator) -lt 0.0000001) { return [double]::NaN }
        return $numerator / $denominator
    }
    $parsed = 0.0
    if ([double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        return $parsed
    }
    return [double]::NaN
}

function ConvertTo-NormalizedVideoTimeline {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [double[]]$PtsSeconds
    )

    if ($PtsSeconds.Count -lt 1) {
        throw 'chronologie video vide'
    }

    $ordered = @($PtsSeconds | Sort-Object)
    foreach ($value in $ordered) {
        if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) {
            throw 'chronologie video contenant un PTS non fini'
        }
    }

    $origin = [double]$ordered[0]
    $timeline = [System.Collections.Generic.List[double]]::new()
    for ($i = 0; $i -lt $ordered.Count; $i++) {
        $normalized = [double]$ordered[$i] - $origin
        if ($timeline.Count -gt 0 -and $normalized -le $timeline[$timeline.Count - 1]) {
            $normalized = $timeline[$timeline.Count - 1] + 0.001
        }
        $timeline.Add($normalized)
    }
    return [double[]]$timeline.ToArray()
}

function Write-MkvTimestampV2File {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [double[]]$TimelineSeconds,

        [Parameter(Mandatory)]
        [string]$Path
    )

    $normalized = @(ConvertTo-NormalizedVideoTimeline -PtsSeconds $TimelineSeconds)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# timestamp format v2')
    foreach ($seconds in $normalized) {
        $lines.Add(($seconds * 1000.0).ToString('0.000', [System.Globalization.CultureInfo]::InvariantCulture))
    }
    [System.IO.File]::WriteAllLines($Path, $lines.ToArray(), [System.Text.UTF8Encoding]::new($false))
    return Get-Item -LiteralPath $Path -ErrorAction Stop
}

function Invoke-MkvTimelineRemux {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InputFile,
        [Parameter(Mandatory)][string]$OutputFile,
        [Parameter(Mandatory)][string]$TimestampFile,
        [Parameter(Mandatory)][string]$MkvmergePath,
        [Parameter(Mandatory)][string]$MkvpropeditPath,
        [Parameter(Mandatory)][double]$DefaultDurationFps
    )

    foreach ($requiredPath in @($InputFile, $TimestampFile, $MkvmergePath, $MkvpropeditPath)) {
        if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
            return [pscustomobject]@{
                Success=$false; ExitCode=-1; StdOut=''; StdErr=''; HeaderStdOut=''; HeaderStdErr=''
                Error="fichier requis absent pour mkvmerge : $requiredPath"; OutputFile=$OutputFile
            }
        }
    }
    if ([double]::IsNaN($DefaultDurationFps) -or [double]::IsInfinity($DefaultDurationFps) -or $DefaultDurationFps -le 0) {
        return [pscustomobject]@{
            Success=$false; ExitCode=-1; StdOut=''; StdErr=''; HeaderStdOut=''; HeaderStdErr=''
            Error="cadence default-duration invalide : $DefaultDurationFps"; OutputFile=$OutputFile
        }
    }
    if (Test-Path -LiteralPath $OutputFile) {
        return [pscustomobject]@{
            Success=$false; ExitCode=-1; StdOut=''; StdErr=''; HeaderStdOut=''; HeaderStdErr=''
            Error="collision de candidat mkvmerge : $OutputFile"; OutputFile=$OutputFile
        }
    }

    try {
        $capture = Invoke-NativeProcessCapture -FilePath $MkvmergePath -ArgumentList @(
            '--output', $OutputFile,
            '--timestamps', "0:$TimestampFile",
            $InputFile
        )
    } catch {
        return [pscustomobject]@{
            Success=$false; ExitCode=-1; StdOut=''; StdErr=''; HeaderStdOut=''; HeaderStdErr=''
            Error="lancement mkvmerge impossible : $($_.Exception.Message)"; OutputFile=$OutputFile
        }
    }

    $outputItem = if (Test-Path -LiteralPath $OutputFile -PathType Leaf) {
        Get-Item -LiteralPath $OutputFile -ErrorAction SilentlyContinue
    } else {
        $null
    }
    $remuxSuccess = $capture.ExitCode -eq 0 -and $outputItem -and $outputItem.Length -gt 1KB
    $diagnosticParts = @($capture.StdOut.Trim(), $capture.StdErr.Trim()) |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    if (-not $remuxSuccess) {
        $errorText = if ($capture.ExitCode -ne 0) {
        "mkvmerge exit=$($capture.ExitCode) : $($diagnosticParts -join ' | ')"
        } else {
            "mkvmerge exit=0 sans candidat non vide : $OutputFile"
        }
        return [pscustomobject]@{
            Success=$false; ExitCode=[int]$capture.ExitCode
            StdOut=[string]$capture.StdOut; StdErr=[string]$capture.StdErr
            HeaderStdOut=''; HeaderStdErr=''; Error=$errorText; OutputFile=$OutputFile
        }
    }

    $defaultDurationNs = [int64][math]::Round(
        1000000000.0 / $DefaultDurationFps,
        [System.MidpointRounding]::AwayFromZero
    )
    try {
        $headerCapture = Invoke-NativeProcessCapture -FilePath $MkvpropeditPath -ArgumentList @(
            $OutputFile,
            '--edit', 'track:v1',
            '--set', "default-duration=$defaultDurationNs"
        )
    } catch {
        return [pscustomobject]@{
            Success=$false; ExitCode=-1
            StdOut=[string]$capture.StdOut; StdErr=[string]$capture.StdErr
            HeaderStdOut=''; HeaderStdErr=''
            Error="lancement mkvpropedit impossible : $($_.Exception.Message)"; OutputFile=$OutputFile
        }
    }
    if ($headerCapture.ExitCode -ne 0) {
        $headerDiagnostic = @($headerCapture.StdOut.Trim(), $headerCapture.StdErr.Trim()) |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        return [pscustomobject]@{
            Success=$false; ExitCode=[int]$headerCapture.ExitCode
            StdOut=[string]$capture.StdOut; StdErr=[string]$capture.StdErr
            HeaderStdOut=[string]$headerCapture.StdOut; HeaderStdErr=[string]$headerCapture.StdErr
            Error="mkvpropedit exit=$($headerCapture.ExitCode) : $($headerDiagnostic -join ' | ')"; OutputFile=$OutputFile
        }
    }

    return [pscustomobject]@{
        Success    = $true
        ExitCode   = 0
        StdOut     = [string]$capture.StdOut
        StdErr     = [string]$capture.StdErr
        HeaderStdOut = [string]$headerCapture.StdOut
        HeaderStdErr = [string]$headerCapture.StdErr
        Error      = ''
        OutputFile = $OutputFile
    }
}

function Get-AvSyncProfile {
    param([Parameter(Mandatory)][string]$FilePath)

    $result = [ordered]@{
        Success          = $false
        Error            = ''
        FilePath         = $FilePath
        VideoStart       = [double]::NaN
        VideoFps         = [double]::NaN
        VideoDuration    = [double]::NaN
        VideoCodec       = ''
        VideoPacketCount = [int64]-1
        VideoFrameCount  = [int64]-1
        VideoTimelineSeconds = @()
        AudioStreams     = @()
        Warnings         = @()
    }
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        $result.Error = "fichier absent : $FilePath"
        return [pscustomobject]$result
    }

    try {
        $warningList = [System.Collections.Generic.List[string]]::new()
        $probeCapture = Invoke-NativeProcessCapture -FilePath $FfprobeExe -ArgumentList @(
            '-v', 'error',
            '-count_packets',
            '-show_entries', 'stream=index,codec_name,codec_type,start_time,avg_frame_rate,r_frame_rate,nb_read_packets',
            '-of', 'json',
            '--', $FilePath
        )
        if ($probeCapture.ExitCode -ne 0) {
            $diagnostic = if (-not [string]::IsNullOrWhiteSpace($probeCapture.StdErr)) { $probeCapture.StdErr.Trim() } else { $probeCapture.StdOut.Trim() }
            throw "ffprobe exit=$($probeCapture.ExitCode) : $diagnostic"
        }
        foreach ($warning in @($probeCapture.StdErr -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
            if (-not $warningList.Contains($warning)) { $warningList.Add($warning) }
        }
        try {
            $probe = $probeCapture.StdOut | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "JSON FFprobe sync invalide : $($_.Exception.Message)"
        }
        $video = @($probe.streams | Where-Object codec_type -eq 'video' | Sort-Object index | Select-Object -First 1)
        if ($video.Count -ne 1) { throw 'aucun flux video principal lisible' }

        $videoStart = Convert-ProbeRateToDouble $video[0].start_time
        $videoFps = Convert-ProbeRateToDouble $video[0].avg_frame_rate
        if ([double]::IsNaN($videoFps) -or $videoFps -le 0) {
            $videoFps = Convert-ProbeRateToDouble $video[0].r_frame_rate
        }
        $videoPackets = Convert-ProbeRateToDouble $video[0].nb_read_packets
        if ([double]::IsNaN($videoStart)) { throw 'timestamp initial video absent' }
        if ([double]::IsNaN($videoFps) -or $videoFps -le 0) { throw 'cadence video absente' }
        if ([double]::IsNaN($videoPackets) -or $videoPackets -lt 1) { throw 'nombre de paquets video absent' }

        # Un paquet MPEG-4 packed n'est pas necessairement une image affichee.
        $decodeVideoTimeline = [string]$video[0].codec_name -eq 'mpeg4'
        $videoTimelineMode = if ($decodeVideoTimeline) { '-show_frames' } else { '-show_packets' }
        $videoTimelineEntries = if ($decodeVideoTimeline) { 'frame=best_effort_timestamp_time' } else { 'packet=pts_time' }
        $videoProbeLabel = if ($decodeVideoTimeline) { 'images video' } else { 'paquets video' }
        $videoPacketCapture = Invoke-NativeProcessCapture -FilePath $FfprobeExe -ArgumentList @(
            '-v', 'error',
            '-fflags', '+genpts',
            '-select_streams', 'v:0',
            $videoTimelineMode,
            '-show_entries', $videoTimelineEntries,
            '-of', 'csv=p=0',
            '--', $FilePath
        )
        if ($videoPacketCapture.ExitCode -ne 0) {
            $diagnostic = if (-not [string]::IsNullOrWhiteSpace($videoPacketCapture.StdErr)) { $videoPacketCapture.StdErr.Trim() } else { $videoPacketCapture.StdOut.Trim() }
            throw "ffprobe $videoProbeLabel exit=$($videoPacketCapture.ExitCode) : $diagnostic"
        }
        foreach ($warning in @($videoPacketCapture.StdErr -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
            if (-not $warningList.Contains($warning)) { $warningList.Add($warning) }
        }
        $videoPts = [System.Collections.Generic.List[double]]::new()
        foreach ($row in @($videoPacketCapture.StdOut -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
            $parts = @([string]$row -split ',')
            $packetPts = Convert-ProbeRateToDouble $parts[0]
            if ([double]::IsNaN($packetPts) -or [double]::IsInfinity($packetPts)) {
                throw "chronologie video contenant un PTS invalide : $row"
            }
            $videoPts.Add($packetPts)
        }
        $videoTimeline = @(ConvertTo-NormalizedVideoTimeline -PtsSeconds $videoPts.ToArray())
        $videoPacketCount = [int64][math]::Round($videoPackets)
        if (-not $decodeVideoTimeline -and $videoTimeline.Count -ne $videoPacketCount) {
            throw "chronologie video incomplete : PTS=$($videoTimeline.Count), paquets=$videoPacketCount"
        }

        $audioProfiles = [System.Collections.Generic.List[object]]::new()
        $audioOrdinal = 0
        foreach ($audio in @($probe.streams | Where-Object codec_type -eq 'audio' | Sort-Object index)) {
            $audioStart = Convert-ProbeRateToDouble $audio.start_time
            $audioPackets = Convert-ProbeRateToDouble $audio.nb_read_packets
            if ([double]::IsNaN($audioStart)) { throw "timestamp initial absent pour le flux audio $($audio.index)" }
            if ([double]::IsNaN($audioPackets) -or $audioPackets -lt 1) { throw "nombre de paquets absent pour le flux audio $($audio.index)" }

            # Mesurer le premier et le dernier paquet permet de detecter une derive
            # temporelle meme si le remux conserve le nombre total de paquets.
            $packetCapture = Invoke-NativeProcessCapture -FilePath $FfprobeExe -ArgumentList @(
                '-v', 'error',
                '-select_streams', "a:$audioOrdinal",
                '-show_packets',
                '-show_entries', 'packet=pts_time,duration_time',
                '-of', 'csv=p=0',
                '--', $FilePath
            )
            if ($packetCapture.ExitCode -ne 0) {
                $diagnostic = if (-not [string]::IsNullOrWhiteSpace($packetCapture.StdErr)) { $packetCapture.StdErr.Trim() } else { $packetCapture.StdOut.Trim() }
                throw "ffprobe paquets audio $($audio.index) exit=$($packetCapture.ExitCode) : $diagnostic"
            }
            foreach ($warning in @($packetCapture.StdErr -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                if (-not $warningList.Contains($warning)) { $warningList.Add($warning) }
            }
            $packetRows = @($packetCapture.StdOut -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $firstPacket = [double]::PositiveInfinity
            $lastPacketEnd = [double]::NegativeInfinity
            foreach ($row in $packetRows) {
                $parts = @([string]$row -split ',')
                if ($parts.Count -lt 1) { continue }
                $packetPts = Convert-ProbeRateToDouble $parts[0]
                $packetDuration = if ($parts.Count -ge 2) { Convert-ProbeRateToDouble $parts[1] } else { 0.0 }
                if ([double]::IsNaN($packetPts)) { continue }
                if ([double]::IsNaN($packetDuration) -or $packetDuration -lt 0) { $packetDuration = 0.0 }
                if ($packetPts -lt $firstPacket) { $firstPacket = $packetPts }
                $packetEnd = $packetPts + $packetDuration
                if ($packetEnd -gt $lastPacketEnd) { $lastPacketEnd = $packetEnd }
            }
            if ([double]::IsInfinity($firstPacket) -or [double]::IsInfinity($lastPacketEnd) -or $lastPacketEnd -lt $firstPacket) {
                throw "chronologie des paquets audio $($audio.index) illisible"
            }
            $audioProfiles.Add([pscustomobject]@{
                Index       = [int]$audio.index
                CodecName   = [string]$audio.codec_name
                Start       = [double]$audioStart
                Offset      = [double]$audioStart - [double]$videoStart
                PacketCount = [int64][math]::Round($audioPackets)
                FirstPacket = [double]$firstPacket
                LastPacketEnd = [double]$lastPacketEnd
                TimelineSpan = [double]$lastPacketEnd - [double]$firstPacket
            })
            $audioOrdinal++
        }

        $result.Success = $true
        $result.VideoStart = [double]$videoStart
        $result.VideoFps = [double]$videoFps
        $result.VideoDuration = [double]$videoTimeline[-1] + (1.0 / $videoFps)
        $result.VideoCodec = [string]$video[0].codec_name
        $result.VideoPacketCount = $videoPacketCount
        $result.VideoFrameCount = [int64]$videoTimeline.Count
        $result.VideoTimelineSeconds = @($videoTimeline)
        $result.AudioStreams = @($audioProfiles)
        $result.Warnings = @($warningList)
    } catch {
        $result.Error = $_.Exception.Message
        if ($null -ne $warningList) { $result.Warnings = @($warningList) }
    }
    return [pscustomobject]$result
}

function Invoke-AudioDecodeCheck {
    param([string]$Path, [int]$Ordinal)

    $arguments = @('-hide_banner', '-nostdin', '-v', 'error', '-xerror',
        "-err_detect:a:$Ordinal", 'crccheck+explode', '-i', $Path, '-map', "0:a:$Ordinal", '-f', 'null', '-')
    Write-Log "  AUDIO CHECK CMD : $FfmpegExe -v error -xerror -err_detect:a:$Ordinal crccheck+explode -i `"$Path`" -map 0:a:$Ordinal -f null -" DEBUG
    return Invoke-NativeProcessCapture -FilePath $FfmpegExe -ArgumentList $arguments
}

function Get-AudioRepairOrdinals {
    param([string]$Path, [object[]]$AudioStreams, [string]$MkvmergePath)

    $remainingMp3 = [System.Collections.Generic.List[int]]::new()
    for ($ordinal = 0; $ordinal -lt $AudioStreams.Count; $ordinal++) {
        $codec = $AudioStreams[$ordinal].CodecName
        $decoder = switch ($codec) {
            'mp3' { 'mp3(?:float)?' }
            'aac' { 'aac(?:_fixed)?' }
            'flac' { 'flac' }
            'opus' { '(?:lib)?opus' }
        }
        if (-not $decoder) { continue }

        $check = Invoke-AudioDecodeCheck -Path $Path -Ordinal $ordinal
        $diagnostic = $check.StdErr.Trim()
        # Opus peut journaliser un paquet invalide puis poursuivre avec un code 0.
        $decoderError = $diagnostic -match "(?im)^\[(?:$decoder)\s+@[^\]]+\]\s+\S"
        if ($diagnostic -match '(?i)input/output error|permission denied|cannot allocate memory|no space left on device' -or
            ($check.ExitCode -ne 0 -and -not $decoderError)) {
            throw "controle audio a:${ordinal} exit=$($check.ExitCode) : $diagnostic"
        }
        if ($decoderError) {
            Write-Log "  AUDIO REPAIR : $($codec.ToUpperInvariant()) a:${ordinal} invalide (exit=$($check.ExitCode)) : $diagnostic" WARN
            $ordinal
        } elseif ($codec -eq 'mp3') {
            $remainingMp3.Add($ordinal)
        }
    }

    if ($remainingMp3.Count -eq 0 -or -not $MkvmergePath) { return }

    # Certains octets MP3 sont toleres par le decodeur mais retires au remux.
    # Le scan audio seul vers NUL n'utilise aucun espace de travail.
    Write-Log "  AUDIO SCAN CMD : $MkvmergePath -J `"$Path`"" DEBUG
    $identify = Invoke-NativeProcessCapture -FilePath $MkvmergePath -ArgumentList @('-J', $Path)
    if ($identify.ExitCode -ne 0) {
        Write-Log "  AUDIO SCAN : mkvmerge -J exit=$($identify.ExitCode) : $($identify.StdErr.Trim()) $($identify.StdOut.Trim())" WARN
        return
    }
    $tracks = @(($identify.StdOut | ConvertFrom-Json).tracks | Where-Object type -eq 'audio')
    if ($tracks.Count -ne $AudioStreams.Count) {
        Write-Log '  AUDIO SCAN : identification des pistes differente entre FFprobe et mkvmerge.' WARN
        return
    }
    $ordinalsById = @{}
    foreach ($ordinal in $remainingMp3) {
        if ($tracks[$ordinal].codec -match '^MP3$|MPEG.*Layer.*(?:III|3)') {
            $ordinalsById[[int]$tracks[$ordinal].id] = $ordinal
        }
    }
    if ($ordinalsById.Count -eq 0) { return }

    $trackIds = @($ordinalsById.Keys | Sort-Object) -join ','
    $scanArgs = @('--ui-language','en','--quiet','--output','NUL','--no-video','--no-subtitles',
        '--no-attachments','--no-chapters','--audio-tracks',$trackIds,$Path)
    Write-Log "  AUDIO SCAN CMD : $MkvmergePath --ui-language en --quiet --output NUL --no-video --no-subtitles --no-attachments --no-chapters --audio-tracks $trackIds `"$Path`"" DEBUG
    $scan = Invoke-NativeProcessCapture -FilePath $MkvmergePath -ArgumentList $scanArgs
    if ($scan.ExitCode -notin @(0,1)) {
        Write-Log "  AUDIO SCAN : mkvmerge exit=$($scan.ExitCode) : $($scan.StdErr.Trim()) $($scan.StdOut.Trim())" WARN
        return
    }
    $reported = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($line in (($scan.StdOut + "`n" + $scan.StdErr) -split '[\r\n]+')) {
        if ($line -match '^Warning: .* track (\d+): This audio track contains \d+ bytes of invalid data') {
            $id = [int]$Matches[1]
            if ($ordinalsById.ContainsKey($id) -and $reported.Add($id)) {
                $ordinal = $ordinalsById[$id]
                Write-Log "  AUDIO REPAIR : MP3 a:${ordinal} invalide selon mkvmerge (exit=$($scan.ExitCode)) : $line" WARN
                $ordinal
            }
        }
    }
}

function Test-AvSyncOutput {
    param(
        [Parameter(Mandatory)][psobject]$SourceProfile,
        [Parameter(Mandatory)][string]$OutputFile,
        [Parameter(Mandatory)][int64]$ExpectedFrames,
        [Parameter(Mandatory)][double]$ExpectedFps,
        [Parameter(Mandatory)][ValidateSet('off','ivtc','bob')][string]$CadenceAction,
        [int[]]$RepairedAudioOrdinals = @()
    )

    $errors = [System.Collections.Generic.List[string]]::new()
    $missingAudioPackets = [System.Collections.Generic.List[int]]::new()
    $outputProfile = Get-AvSyncProfile -FilePath $OutputFile
    $tolerance = [math]::Max(0.050, (1.0 / $ExpectedFps) + 0.032)
    $maxVideoError = 0.0
    $maxVideoErrorIndex = -1
    if (-not $SourceProfile.Success) { $errors.Add("profil source invalide : $($SourceProfile.Error)") }
    if (-not $outputProfile.Success) { $errors.Add("profil sortie invalide : $($outputProfile.Error)") }

    if ($errors.Count -eq 0) {
        $outputFrameCount = if ($outputProfile.PSObject.Properties['VideoFrameCount']) { [int64]$outputProfile.VideoFrameCount } else { [int64]$outputProfile.VideoPacketCount }
        if ($outputFrameCount -ne $ExpectedFrames) {
            $errors.Add("images encodees=$outputFrameCount, attendu=$ExpectedFrames")
        }
        $fpsErrorRatio = [math]::Abs([double]$outputProfile.VideoFps - $ExpectedFps) / $ExpectedFps
        if ($fpsErrorRatio -gt 0.0005) {
            $errors.Add(("cadence sortie={0:N9}, attendu={1:N9}" -f $outputProfile.VideoFps,$ExpectedFps))
        }

        if ($CadenceAction -eq 'off') {
            $sourceTimelineProperty = $SourceProfile.PSObject.Properties['VideoTimelineSeconds']
            $outputTimelineProperty = $outputProfile.PSObject.Properties['VideoTimelineSeconds']
            if (-not $sourceTimelineProperty -or -not $outputTimelineProperty) {
                $errors.Add('chronologie video absente du profil source ou sortie')
            } else {
                $sourceTimeline = @($sourceTimelineProperty.Value)
                $outputTimeline = @($outputTimelineProperty.Value)
                if ($sourceTimeline.Count -ne $ExpectedFrames -or $outputTimeline.Count -ne $ExpectedFrames) {
                    $errors.Add("chronologie video incomplete : source=$($sourceTimeline.Count), sortie=$($outputTimeline.Count), attendu=$ExpectedFrames")
                } else {
                    $previousSource = [double]::NegativeInfinity
                    $previousOutput = [double]::NegativeInfinity
                    for ($i = 0; $i -lt $ExpectedFrames; $i++) {
                        try {
                            $sourcePts = [System.Convert]::ToDouble($sourceTimeline[$i], [System.Globalization.CultureInfo]::InvariantCulture)
                            $outputPts = [System.Convert]::ToDouble($outputTimeline[$i], [System.Globalization.CultureInfo]::InvariantCulture)
                        } catch {
                            $errors.Add("chronologie video invalide a l'index $i : $($_.Exception.Message)")
                            break
                        }
                        if ([double]::IsNaN($sourcePts) -or [double]::IsInfinity($sourcePts) -or
                            [double]::IsNaN($outputPts) -or [double]::IsInfinity($outputPts)) {
                            $errors.Add("chronologie video non finie a l'index $i")
                            break
                        }
                        if ($sourcePts -lt $previousSource -or $outputPts -lt $previousOutput) {
                            $errors.Add("chronologie video non monotone a l'index $i")
                            break
                        }
                        $localError = [math]::Abs($outputPts - $sourcePts)
                        if ($localError -gt $maxVideoError) {
                            $maxVideoError = $localError
                            $maxVideoErrorIndex = $i
                        }
                        $previousSource = $sourcePts
                        $previousOutput = $outputPts
                    }
                    if ($maxVideoError -gt 0.005) {
                        $errors.Add(("chronologie video : ecart local maximal={0:N3} ms a l'index {1}, tolerance=5 ms" -f ($maxVideoError * 1000.0),$maxVideoErrorIndex))
                    }
                }
            }
        }

        $sourceAudio = @($SourceProfile.AudioStreams)
        $outputAudio = @($outputProfile.AudioStreams)
        if ($outputAudio.Count -ne $sourceAudio.Count) {
            $errors.Add("flux audio sortie=$($outputAudio.Count), source=$($sourceAudio.Count)")
        } else {
            for ($i = 0; $i -lt $sourceAudio.Count; $i++) {
                if ($i -in $RepairedAudioOrdinals) {
                    # Le premier paquet peut preceder le debut audible declare par la piste.
                    $sourceFirst = [math]::Max($sourceAudio[$i].FirstPacket - $SourceProfile.VideoStart, [double]$sourceAudio[$i].Offset)
                    $sourceEnd = $sourceAudio[$i].LastPacketEnd - $SourceProfile.VideoStart
                    $outputFirst = $outputAudio[$i].FirstPacket - $outputProfile.VideoStart
                    $outputEnd = $outputAudio[$i].LastPacketEnd - $outputProfile.VideoStart
                    if ($outputAudio[$i].CodecName -ne 'flac' -or
                        [math]::Abs($outputFirst - $sourceFirst) -gt 0.032 -or
                        [math]::Abs($outputEnd - $sourceEnd) -gt 0.032) {
                        $errors.Add(("audio {0} FLAC ou bornes temporelles invalides (debut {1:N1} ms, fin {2:N1} ms)" -f
                            $i,(1000 * ($outputFirst - $sourceFirst)),(1000 * ($outputEnd - $sourceEnd))))
                    }
                    continue
                }
                if ([int64]$outputAudio[$i].PacketCount -ne [int64]$sourceAudio[$i].PacketCount) {
                    $errors.Add("audio $i paquets sortie=$($outputAudio[$i].PacketCount), source=$($sourceAudio[$i].PacketCount)")
                    if ($outputAudio[$i].PacketCount -lt $sourceAudio[$i].PacketCount -and
                        $sourceAudio[$i].PSObject.Properties['CodecName'] -and $sourceAudio[$i].CodecName -in @('mp3','aac','flac','opus')) {
                        $missingAudioPackets.Add($i)
                    }
                }
                $offsetError = [math]::Abs([double]$outputAudio[$i].Offset - [double]$sourceAudio[$i].Offset)
                if ($offsetError -gt $tolerance) {
                    $errors.Add(("audio {0} offset sortie={1:N3}s, source={2:N3}s, ecart={3:N3}s" -f $i,$outputAudio[$i].Offset,$sourceAudio[$i].Offset,$offsetError))
                }
                $spanError = [math]::Abs([double]$outputAudio[$i].TimelineSpan - [double]$sourceAudio[$i].TimelineSpan)
                if ($spanError -gt $tolerance) {
                    $errors.Add(("audio {0} duree temporelle sortie={1:N3}s, source={2:N3}s, derive={3:N3}s" -f $i,$outputAudio[$i].TimelineSpan,$sourceAudio[$i].TimelineSpan,$spanError))
                }
            }
        }
    }

    return [pscustomobject]@{
        Success          = $errors.Count -eq 0
        Error            = $errors -join ' ; '
        OutputProfile    = $outputProfile
        RetryAudioOrdinals = @(if ($errors.Count -eq $missingAudioPackets.Count) { $missingAudioPackets.ToArray() })
        ToleranceSeconds = $tolerance
        MaxVideoTimelineErrorSeconds = [double]$maxVideoError
        MaxVideoTimelineErrorIndex   = [int]$maxVideoErrorIndex
    }
}

function Get-AvSyncSourceInputArgumentList {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$AudioSource,
        [Parameter(Mandatory)][psobject]$AvSyncPlan
    )

    $videoStartProperty = $AvSyncPlan.PSObject.Properties['VideoStart']
    if (-not $videoStartProperty) {
        throw 'plan de synchronisation sans timestamp initial video'
    }
    $videoStartValue = $videoStartProperty.Value
    if ($null -eq $videoStartValue -or ($videoStartValue -is [string] -and [string]::IsNullOrWhiteSpace($videoStartValue))) {
        throw 'timestamp initial video vide dans le plan de synchronisation'
    }
    try {
        $videoStart = [System.Convert]::ToDouble($videoStartValue, [System.Globalization.CultureInfo]::InvariantCulture)
    } catch {
        throw "timestamp initial video invalide dans le plan de synchronisation : $($_.Exception.Message)"
    }
    if ([double]::IsNaN($videoStart) -or [double]::IsInfinity($videoStart)) {
        throw 'timestamp initial video invalide dans le plan de synchronisation'
    }

    # Les frames reconstruites commencent a t=0. Translater tous les flux
    # recopies de la source par -VideoStart conserve leurs offsets relatifs
    # audio/video et sous-titres/video sans reencoder l'audio.
    $sourceOffset = -$videoStart
    if ([math]::Abs($sourceOffset) -lt 0.0000000005) { $sourceOffset = 0.0 }
    $offsetText = $sourceOffset.ToString('0.#########', [System.Globalization.CultureInfo]::InvariantCulture)
    return [string[]]@('-itsoffset', $offsetText, '-i', $AudioSource)
}

# ── Etape 4 : Reassemblage + encodage NVENC ──────────────────────────────────
function Get-NvencWorkPrefix {
    param([System.IO.FileInfo]$Source, [string]$OutputFile, [string]$ProfileKey)

    $directory = Join-Path (Split-Path -LiteralPath $OutputFile) '_waifu2x_work'
    if (Test-Path -LiteralPath $directory) {
        $item = Get-Item -LiteralPath $directory -Force -ErrorAction Stop
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "dossier de travail MKV non ordinaire : $directory"
        }
    }
    $identity = @($Source.FullName,$Source.Length,$Source.LastWriteTimeUtc.Ticks,$OutputFile,$ProfileKey)
    $key = Get-TextSha256 -Text (ConvertTo-Json -InputObject $identity -Compress)
    return Join-Path $directory $key.Substring(0, 32)
}

function Start-Reassemble {
    param(
        [string]$FrameDir,
        [string]$AudioSource,
        [string]$OutputFile,
        [double]$Fps,
        [Parameter(Mandatory)][psobject]$AvSyncPlan,
        [Parameter(Mandatory)][ValidateSet('off','ivtc','bob')][string]$CadenceAction,
        [string]$LogFile,
        [int]   $FileIndex = 1,
        [int]   $TotalFiles = 1,
        [string]$EncodeScopePath,
        [string]$FileName,
        [System.Diagnostics.Stopwatch]$FileStopwatch,
        [string]$ExtractDurationText = 'n/a',
        [string]$UpscaleDurationText = 'n/a',
        [switch]$Deferred,
        [string]$InputFrameDir = '',
        [int[]]$RepairedAudioOrdinals = @(),
        [Parameter(Mandatory)][string]$WorkPrefix
    )

    # Conserver les cadences NTSC exactes au lieu de les arrondir a trois decimales.
    $fpsStr = Convert-FpsToFfmpegRate -Fps $Fps
    $targetPixFmt = if ($Codec -eq 'hevc_nvenc' -or $Codec -eq 'av1_nvenc') { 'p010le' } else { 'yuv420p' }
    $framePath = Join-Path $FrameDir "frame_%08d.$FrameFormat"
    $finalOutputFile = $OutputFile
    $token = '{0}.{1}' -f $PID,([guid]::NewGuid().ToString('N'))
    $OutputFile = "$WorkPrefix.partial.$token.mkv"

    if (-not $AvSyncPlan.Success) {
        Write-Log "  ERREUR SYNC PRECHECK : $($AvSyncPlan.Error) ; encodage refuse, frames IA purgees au nettoyage final." ERROR
        return $false
    }
    if (Test-Path -LiteralPath $finalOutputFile) {
        Write-Log "  ERREUR PUBLICATION : sortie finale deja presente : $finalOutputFile" ERROR
        return $false
    }

    try {
        [void][IO.Directory]::CreateDirectory((Split-Path -LiteralPath $WorkPrefix))
    } catch {
        Write-Log "  ERREUR dossier de travail MKV : $($_.Exception.Message)" ERROR
        return $false
    }

    $aiFrameHeight = 0
    if ($TargetHeight -gt 0) {
        $firstFrame = Get-ChildItem -LiteralPath $FrameDir -File -Filter "frame_*.$FrameFormat" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $firstFrame) {
            Write-Log "  ERREUR : aucune frame IA disponible pour appliquer TargetHeight=$TargetHeight." ERROR
            return $false
        }
        try {
            $aiFrameHeight = [int](& $FfprobeExe -v error -select_streams v:0 -show_entries stream=height `
                -of default=noprint_wrappers=1:nokey=1 $firstFrame.FullName 2>$null | Select-Object -First 1)
        } catch {
            Write-Log "  ERREUR : hauteur de la frame IA non lisible : $($firstFrame.FullName)" ERROR
            return $false
        }
        if ($aiFrameHeight -le 0) {
            Write-Log "  ERREUR : hauteur IA invalide pour TargetHeight=$TargetHeight." ERROR
            return $false
        }
        if ($TargetHeight -gt $aiFrameHeight) {
            Write-Log "  ERREUR : TargetHeight=${TargetHeight}p depasse la sortie IA (${aiFrameHeight}p). Augmenter ScaleFactor." ERROR
            return $false
        }
    }

    $rawArgs = [System.Collections.Generic.List[string]]::new()
    $rawArgs.AddRange([string[]]@('-hide_banner', '-nostdin', '-y', '-threads', [string]$ThreadCount))
    $rawArgs.AddRange([string[]]@('-framerate', $fpsStr))
    $rawArgs.AddRange([string[]]@('-i', $framePath))
    foreach ($ordinal in $RepairedAudioOrdinals) {
        $rawArgs.AddRange([string[]]@("-err_detect:a:$ordinal", 'crccheck+explode'))
    }
    $rawArgs.AddRange([string[]](Get-AvSyncSourceInputArgumentList -AudioSource $AudioSource -AvSyncPlan $AvSyncPlan))
    $rawArgs.AddRange([string[]]@('-map', '0:v', '-map', '1:a?', '-map', '1:s?'))

    $sar = Get-VideoSAR $AudioSource
    $vfFilters = [System.Collections.Generic.List[string]]::new()
    $sarWasAdded = $false
    $useGpuDownscale = $false
    $scaleW = if ($TargetHeight -gt 0) { '-2' } else { "trunc(iw*$TargetScale/$ScaleFactor/2)*2" }
    $scaleH = if ($TargetHeight -gt 0) { [string]$TargetHeight } else { "trunc(ih*$TargetScale/$ScaleFactor/2)*2" }
    $needsFinalResize = if ($TargetHeight -gt 0) { $TargetHeight -ne $aiFrameHeight } else { $TargetScale -lt $ScaleFactor -and $TargetScale -gt 0 }

    if ($needsFinalResize) {
        $canUseGpuDownscale = (
            $targetPixFmt -eq 'p010le' -and
            -not $PostProcess -and
            -not [string]::IsNullOrWhiteSpace($script:PreferredGpuScaleFilter)
        )

        if ($canUseGpuDownscale) {
            if ($sar -match '^\d+:\d+$' -and $sar -ne '0:1' -and $sar -ne '1:1') {
                $safeSar = $sar -replace ':', '/'
                $vfFilters.Add("setsar=${safeSar}:max=100000")
                $sarWasAdded = $true
            }
            $vfFilters.Add('format=yuv420p')
            $vfFilters.Add('hwupload_cuda')
            if ($script:PreferredGpuScaleFilter -eq 'scale_npp') {
                $vfFilters.Add("scale_npp=w=${scaleW}:h=${scaleH}:format=p010le:interp_algo=lanczos")
            } else {
                $vfFilters.Add("scale_cuda=w=${scaleW}:h=${scaleH}:format=p010le:interp_algo=lanczos")
            }
            $useGpuDownscale = $true
            $resizeLabel = if ($TargetHeight -gt 0) { "${TargetHeight}p" } else { "${TargetScale}x" }
            Write-Log "  SCALE GPU : $script:PreferredGpuScaleFilter vers $resizeLabel avant NVENC" DEBUG
        } else {
            $vfFilters.Add("scale=${scaleW}:${scaleH}:flags=spline")
            Write-Log "  SCALE CPU : redimensionnement final via scale=spline" DEBUG
        }
    }

    if (-not $sarWasAdded -and $sar -match '^\d+:\d+$' -and $sar -ne '0:1' -and $sar -ne '1:1') {
        $safeSar = $sar -replace ':', '/'
        $vfFilters.Add("setsar=${safeSar}:max=100000")
    }

    if ($PostProcess) {
        $vfFilters.Add("hqdn3d=0:0:4:3")
    }

    if ($vfFilters.Count -gt 0) {
        $rawArgs.AddRange([string[]]@('-vf', ($vfFilters -join ',')))
    }

    if ($Codec -eq 'hevc_nvenc') {
        $rawArgs.AddRange([string[]]@('-profile:v', 'main10'))
    }
    $subArgs = Get-SubtitleCodecArgs $AudioSource
    $rawArgs.AddRange([string[]]@(
        '-c:v', $Codec,
        '-preset', $NvencPreset,
        '-rc', 'vbr',
        '-cq', [string]$GlobalQuality,
        '-b:v', '0',
        '-spatial-aq', '1',
        '-temporal-aq', '1',
        '-rc-lookahead', [string]$RcLookahead,
        '-bf', [string]$MaxBFrames,
        '-c:a', 'copy'
    ))
    foreach ($ordinal in $RepairedAudioOrdinals) {
        $rawArgs.AddRange([string[]]@(
            "-c:a:$ordinal", 'flac', "-sample_fmt:a:$ordinal", 's32',
            "-bits_per_raw_sample:a:$ordinal", '24', "-filter:a:$ordinal",
            'aresample=async=1:min_comp=0.010:min_hard_comp=0.010'
        ))
    }
    if (-not $useGpuDownscale) {
        $rawArgs.AddRange([string[]]@('-pix_fmt', $targetPixFmt))
    }
    foreach ($arg in $subArgs) { [void]$rawArgs.Add($arg) }
    $rawArgs.Add($OutputFile)

    $expectedFrames = Get-FrameFileCount -Path $FrameDir -Filter "frame_*.$FrameFormat"
    $cmdLine = Build-CmdLine $rawArgs
    Write-Log "  ENCODE CMD : $FfmpegExe $cmdLine" DEBUG

    if ([string]::IsNullOrWhiteSpace($FileName)) {
        $FileName = Split-Path $AudioSource -Leaf
    }
    if ([string]::IsNullOrWhiteSpace($EncodeScopePath)) {
        $EncodeScopePath = Split-Path -LiteralPath $finalOutputFile
    }

    $encodeStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $encodeSlot = $null
    try {
        $encodeSlot = Enter-EncodeSlot -ScopePath $EncodeScopePath -Slots $EncodeSlots -FileName $FileName
        $p = Start-LiteralRedirectProcess -FilePath $FfmpegExe -ArgumentList $rawArgs.ToArray() `
            -RedirectStandardError $LogFile -NoNewWindow
        Register-ManagedProcess -Process $p -Label "ffmpeg encode $(Split-Path $OutputFile -Leaf)" | Out-Null
    } catch {
        Exit-EncodeSlot -Semaphore $encodeSlot
        $encodeStopwatch.Stop()
        throw
    }

    $context = [pscustomobject]@{
        Process             = $p
        FrameDir            = $FrameDir
        InputFrameDir       = $InputFrameDir
        RepairedAudioOrdinals = $RepairedAudioOrdinals
        AudioSource         = $AudioSource
        OutputFile          = $OutputFile
        FinalOutputFile     = $finalOutputFile
        AvSyncPlan          = $AvSyncPlan
        CadenceAction       = $CadenceAction
        LogFile             = $LogFile
        ExpectedFrames      = $expectedFrames
        FileIndex           = $FileIndex
        TotalFiles          = $TotalFiles
        FileName            = $FileName
        BaseName            = [IO.Path]::GetFileNameWithoutExtension($finalOutputFile)
        RecoveryFile        = "$WorkPrefix.ready.$token.mkv"
        WorkPrefix          = $WorkPrefix
        EncodeStopwatch     = $encodeStopwatch
        FileStopwatch       = $FileStopwatch
        ExtractDurationText = $ExtractDurationText
        UpscaleDurationText = $UpscaleDurationText
        ScaleMode           = $(if ($useGpuDownscale) { $script:PreferredGpuScaleFilter } else { 'cpu' })
        Semaphore           = $encodeSlot
        Deferred            = [bool]$Deferred
        TimedOut            = $false
        Completed           = $false
        OutputValidated     = $false
        PostProcessEnabled  = [bool]$PostProcess
    }
    Register-PendingEncodeArtifact -Context $context
    if ($Deferred) {
        Write-Log "  OVERLAP START : encodage differe lance pour $FileName (PID=$($p.Id))" OK
    }
    return $context
}

function Get-ReassembleProgress {
    param([psobject]$Context)

    $tail = @(Get-Content -LiteralPath $Context.LogFile -Tail 5 -ErrorAction SilentlyContinue |
        Where-Object { $_ -match 'frame=\s*(\d+).*fps=\s*([\d\.]+).*time=([\d:\.]+)' })
    if ($tail.Count -eq 0) { return $null }

    $lastLine = $tail[-1]
    if ($lastLine -notmatch 'frame=\s*(\d+).*fps=\s*([\d\.]+).*time=([\d:\.]+).*speed=\s*([\d\.]+)x') {
        return $null
    }

    $frame = [int]$matches[1]
    $fpsValue = [double]::Parse($matches[2], [System.Globalization.CultureInfo]::InvariantCulture)
    $speed = $matches[4]
    $percent = if ($Context.ExpectedFrames -gt 0) {
        [math]::Min(100, [math]::Max(0, ($frame / $Context.ExpectedFrames) * 100))
    } else {
        0
    }
    $etaText = 'calcul...'
    if ($fpsValue -gt 0 -and $Context.ExpectedFrames -gt $frame) {
        $etaText = Format-Eta -Seconds (($Context.ExpectedFrames - $frame) / $fpsValue)
    } elseif ($Context.ExpectedFrames -le $frame) {
        $etaText = 'finalisation...'
    }

    return [pscustomobject]@{
        Frame   = $frame
        Fps     = $fpsValue
        Speed   = $speed
        Percent = $percent
        Eta     = $etaText
    }
}

function Test-ReusableNvencCandidate {
    param([string]$Path, [long]$ExpectedFrames)

    try {
        $arguments = @('-v','error','-select_streams','v:0','-count_packets',
            '-show_entries','stream=nb_read_packets','-of','csv=p=0','--',$Path)
        Write-Log "  CANDIDAT CMD : $FfprobeExe -v error -select_streams v:0 -count_packets -show_entries stream=nb_read_packets -of csv=p=0 -- `"$Path`"" DEBUG
        $probe = Invoke-NativeProcessCapture -FilePath $FfprobeExe -ArgumentList $arguments
        $packets = [long]0
        if ($probe.ExitCode -eq 0 -and -not $probe.StdErr.Trim() -and
            [long]::TryParse($probe.StdOut.Trim(),[ref]$packets) -and $packets -eq $ExpectedFrames) {
            return $true
        }
        Write-Log "  CANDIDAT : compte video non valide (attendu=$ExpectedFrames, exit=$($probe.ExitCode)) : $($probe.StdOut.Trim()) $($probe.StdErr.Trim())" WARN
    } catch {
        Write-Log "  CANDIDAT : verification impossible : $($_.Exception.Message)" WARN
    }
    return $false
}

function Find-NvencRecoveryCandidate {
    param([string]$WorkPrefix, [long]$ExpectedFrames)

    $directory = Split-Path -LiteralPath $WorkPrefix
    $stem = [IO.Path]::GetFileName($WorkPrefix)
    $pattern = '^' + [regex]::Escape($stem) + '\.ready\.\d+\.[0-9a-f]{32}\.mkv$'
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { return $null }
    foreach ($item in (Get-ChildItem -LiteralPath $directory -File -Filter "$stem.ready.*.mkv" |
            Sort-Object LastWriteTimeUtc -Descending)) {
        if ($item.Name -match $pattern -and $item.Length -gt 1KB -and
            -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            (Test-ReusableNvencCandidate -Path $item.FullName -ExpectedFrames $ExpectedFrames)) {
            return $item
        }
    }
    return $null
}

function Resume-Reassemble {
    param(
        [string]$WorkPrefix, [string]$SourceFile, [string]$OutputFile, [string]$LogFile,
        [psobject]$Analysis, [int]$FileIndex, [int]$TotalFiles
    )

    if ($Analysis.CadenceAction -ne 'off') { return $null }
    $directory = Split-Path -LiteralPath $WorkPrefix
    $stem = [IO.Path]::GetFileName($WorkPrefix)
    if (-not (Test-Path -LiteralPath $directory -PathType Container) -or
        -not (Get-ChildItem -LiteralPath $directory -File -Filter "$stem.ready.*.mkv" | Select-Object -First 1)) {
        return $null
    }

    $plan = Get-AvSyncProfile -FilePath $SourceFile
    if (-not $plan.Success -or $plan.VideoFrameCount -ne @($plan.VideoTimelineSeconds).Count) {
        Write-Log "  REPRISE NVENC : chronologie source non verifiable : $($plan.Error)" WARN
        return $null
    }
    $candidate = Find-NvencRecoveryCandidate -WorkPrefix $WorkPrefix -ExpectedFrames $plan.VideoFrameCount
    if (-not $candidate) { return $null }

    $cadence = Resolve-ExtractedCadence -CadenceAction 'off' -PlannedFps $Analysis.OutputFps -SourceFps $Analysis.Metadata.Fps `
        -SourceDuration $plan.VideoDuration -ExtractedFrames $plan.VideoFrameCount
    if (-not $cadence.Success) {
        Write-Log "  REPRISE NVENC : $($cadence.Error)" WARN
        return $null
    }
    Add-Member -InputObject $plan -MemberType NoteProperty -Name ExpectedFps -Value ([double]$cadence.EffectiveFps) -Force
    try {
        $audioOrdinals = @(Get-AudioRepairOrdinals -Path $SourceFile -AudioStreams $plan.AudioStreams -MkvmergePath $MkvmergeExe)
    } catch {
        Write-Log "  REPRISE NVENC AUDIO ERR : $($_.Exception.Message)" ERROR
        return [pscustomobject]@{ Success=$false; PostProcessed=$false; FileName=[IO.Path]::GetFileName($SourceFile); FileIndex=$FileIndex }
    }
    $context = [pscustomobject]@{
        Process=$null; FrameDir=''; OutputFile=$candidate.FullName; FinalOutputFile=$OutputFile
        AvSyncPlan=$plan; RepairedAudioOrdinals=$audioOrdinals; CadenceAction='off'; LogFile=$LogFile
        WorkPrefix=$WorkPrefix; ExpectedFrames=$plan.VideoFrameCount; FileIndex=$FileIndex; TotalFiles=$TotalFiles
        FileName=[IO.Path]::GetFileName($SourceFile); BaseName=[IO.Path]::GetFileNameWithoutExtension($SourceFile)
        EncodeStopwatch=[Diagnostics.Stopwatch]::StartNew(); FileStopwatch=$null
        ExtractDurationText='reprise'; UpscaleDurationText='reprise'
        Completed=$false; OutputValidated=$false; PostProcessEnabled=[bool]$PostProcess
    }
    Write-Log "  REPRISE NVENC : $($context.FileName), candidat complet : $($candidate.FullName)" OK
    return Complete-Reassemble -Context $context -Resume
}

function Invoke-RetimedAudioRepair {
    param([string]$RetimedFile, [string]$AudioFile, [string]$OutputFile, [int[]]$AudioOrdinals)

    if (-not ($ffmpegEncoders -match '\s+flac\s+') -or -not ($ffmpegFilters -match '\s+aresample\s+')) {
        throw 'encodeur flac ou filtre aresample absent de FFmpeg'
    }
    $audioCandidate = Get-Item -LiteralPath $AudioFile -ErrorAction Stop
    if (-not (Test-ProcessingDiskReserve -Paths @($OutputFile) -MinimumFreeBytes (8GB + 2 * $audioCandidate.Length))) {
        throw 'reserve insuffisante pour le remux audio'
    }

    # Le candidat retime fournit la chronologie video ; le candidat NVENC
    # fournit l'audio anterieur a la perte de paquets par mkvmerge.
    $argsRepair = @('-hide_banner','-nostdin','-v','warning','-n','-copyts','-i',$RetimedFile)
    foreach ($ordinal in $AudioOrdinals) {
        $argsRepair += @("-err_detect:a:$ordinal",'crccheck+explode')
    }
    $argsRepair += @('-i',$AudioFile,'-map','0:v:0','-map','1:a','-map','0:s?','-map','0:t?',
        '-map_metadata','0','-map_chapters','0','-c','copy')
    foreach ($ordinal in $AudioOrdinals) {
        $argsRepair += @("-c:a:$ordinal",'flac',"-sample_fmt:a:$ordinal",'s32',
            "-bits_per_raw_sample:a:$ordinal",'24',"-filter:a:$ordinal",
            'aresample=async=1:min_comp=0.010:min_hard_comp=0.010')
    }
    $argsRepair += @('-avoid_negative_ts','disabled',$OutputFile)

    Write-Log "  AUDIO RETRY CMD : $FfmpegExe $(Build-CmdLine $argsRepair)" DEBUG
    $capture = Invoke-NativeProcessCapture -FilePath $FfmpegExe -ArgumentList $argsRepair
    if ($capture.ExitCode -ne 0) {
        throw "FFmpeg remux audio exit=$($capture.ExitCode) : $($capture.StdErr.Trim()) $($capture.StdOut.Trim())"
    }
    if ($capture.StdErr.Trim()) { Write-Log "  AUDIO RETRY FFmpeg : $($capture.StdErr.Trim())" WARN }
    if (-not (Test-Path -LiteralPath $OutputFile -PathType Leaf)) { throw 'candidat de reprise audio absent' }
}

function Complete-Reassemble {
    param(
        [psobject]$Context,
        [switch]$Wait,
        [switch]$Resume
    )

    if (-not $Context -or $Context.Completed) { return $null }
    $process = $Context.Process
    if (-not $process -and -not $Resume) { return $null }

    $diskStopped = $false
    $encodeOk = [bool]$Resume
    if (-not $Resume) {
        do {
            if (-not $process.HasExited -and $Wait) {
                Start-Sleep -Milliseconds 1000
            }

            if (-not $process.HasExited) {
                $diskStopped = Stop-PhaseForStorageFailure -Paths @($Context.OutputFile,$Context.LogFile) -Activity "Encodage $($Context.BaseName)" -Processes @($process)
                if (-not $diskStopped -and (Test-TimeoutExceeded -Stopwatch $Context.EncodeStopwatch -Activity "Encodage $($Context.BaseName)" -Processes @($process))) {
                    $Context.TimedOut = $true
                    if (-not $process.HasExited) { [void]$process.WaitForExit(5000) }
                }
            }

            if (-not $process.HasExited) {
                Write-LightDiagnostics -Phase 'encode' -Detail "$($Context.BaseName) | scale=$($Context.ScaleMode) | elapsed=$($Context.EncodeStopwatch.Elapsed.ToString('hh\:mm\:ss'))"
                $progress = Get-ReassembleProgress -Context $Context
                if ($progress) {
                    $statusText = "[$($Context.FileIndex)/$($Context.TotalFiles)] $([math]::Round($progress.Percent, 1))% | ETA: $($progress.Eta) | $([math]::Round($progress.Fps, 1)) fps ($($progress.Speed)x) | $($Context.BaseName)"
                    if ($Context.Deferred) {
                        Write-Progress -Id 30 -Activity 'Encodage NVENC differe' -Status $statusText -PercentComplete $progress.Percent
                    } else {
                        Write-Progress -Activity 'Etape 3/3 : Reassemblage & Encodage NVENC' -Status $statusText -PercentComplete $progress.Percent
                    }
                } else {
                    $statusText = "[$($Context.FileIndex)/$($Context.TotalFiles)] $($Context.BaseName) | Demarrage de l'encodage..."
                    if ($Context.Deferred) {
                        Write-Progress -Id 30 -Activity 'Encodage NVENC differe' -Status $statusText
                    } else {
                        Write-Progress -Activity 'Etape 3/3 : Reassemblage & Encodage NVENC' -Status $statusText
                    }
                }
            }

            if (-not $Wait -and -not $process.HasExited) {
                return $null
            }
        } while (-not $process.HasExited)

        $encodeLogOk = $true
        try {
            Complete-LiteralRedirectProcess -Process $process
        } catch {
            Write-Log "  ENCODE LOG ERR : $($_.Exception.Message)" ERROR
            $encodeLogOk = $false
        }

        if ($Context.Deferred) {
            Write-Progress -Id 30 -Activity 'Encodage NVENC differe' -Completed
        } else {
            Write-Progress -Activity 'Etape 3/3 : Reassemblage & Encodage NVENC' -Completed
        }

        if ($Context.EncodeStopwatch.IsRunning) { $Context.EncodeStopwatch.Stop() }
        $exitCode = $process.ExitCode
        $encodeOk = -not $diskStopped -and -not $Context.TimedOut -and $encodeLogOk -and $exitCode -eq 0
        if (-not $encodeOk) {
            Write-Log "  ENCODE ERR : $($Context.FileName) | exit=$exitCode$(if ($Context.TimedOut) { ' | timeout' } else { '' }). Voir $($Context.LogFile)" WARN
            try {
                $errorTail = Get-Content -LiteralPath $Context.LogFile -Tail 5 -ErrorAction SilentlyContinue
                foreach ($line in $errorTail) { Write-Log "    $line" WARN }
            } catch {}
        }
    }

    $outputItem = if (Test-Path -LiteralPath $Context.OutputFile) {
        Get-Item -LiteralPath $Context.OutputFile -ErrorAction SilentlyContinue
    } else {
        $null
    }
    $candidateOk = $encodeOk -and $outputItem -and $outputItem.Length -gt 1KB
    $managedWork = [bool]$Context.PSObject.Properties['WorkPrefix']
    if ($candidateOk -and -not $Resume -and $Context.CadenceAction -eq 'off' -and $managedWork) {
        try {
            [IO.File]::Move($Context.OutputFile, $Context.RecoveryFile)
            $Context.OutputFile = $Context.RecoveryFile
        } catch {
            Write-Log "  REPRISE NVENC WARN : candidat non enregistrable : $($_.Exception.Message)" WARN
        }
    }
    $completedFrameDirs = @($Context.FrameDir)
    if ($Context.PSObject.Properties['InputFrameDir'] -and $Context.InputFrameDir) {
        $completedFrameDirs += $Context.InputFrameDir
    }
    $syncValidation = $null
    $success = $false
    $publicationCandidate = $Context.OutputFile
    $retimedCandidate = ''
    $timestampFile = ''
    $keepNvencCandidate = [bool]$Resume
    $retryFile = ''

    if ($candidateOk -and $Context.CadenceAction -eq 'off') {
        $retimeToken = '{0}.{1}' -f $PID,([guid]::NewGuid().ToString('N'))
        $finalStem = if ($managedWork) { [IO.Path]::GetFileName($Context.WorkPrefix) } else {
            [IO.Path]::GetFileNameWithoutExtension($Context.FinalOutputFile)
        }
        $logDirectory = Split-Path $Context.LogFile -Parent
        $outputDirectory = Split-Path $Context.OutputFile -Parent
        $timestampFile = Join-Path $logDirectory "$finalStem.$retimeToken.timestamps.v2.txt"
        $retimedCandidate = Join-Path $outputDirectory "$finalStem.retimed.$retimeToken.mkv"
        try {
            $testRemuxReserve = {
                (Test-ProcessingDiskReserve -Paths @($timestampFile)) -and
                    (Test-ProcessingDiskReserve -Paths @($Context.OutputFile) -MinimumFreeBytes (8GB + $outputItem.Length))
            }
            if (-not (& $testRemuxReserve)) {
                if (-not $Resume) {
                    $keepNvencCandidate = Test-ReusableNvencCandidate -Path $Context.OutputFile -ExpectedFrames $Context.ExpectedFrames
                }
                if (-not $keepNvencCandidate -or $Resume) {
                    throw 'reserve insuffisante pour un second MKV'
                }
                Write-Log "  DISQUE : liberation des frames de $($Context.FileName) avant de retenter le remux." WARN
                Clear-FileFrameDirectories -Paths $completedFrameDirs
                if (-not (& $testRemuxReserve)) {
                    throw 'reserve insuffisante pour un second MKV apres purge ciblee'
                }
            }
            [void](Write-MkvTimestampV2File -TimelineSeconds @($Context.AvSyncPlan.VideoTimelineSeconds) -Path $timestampFile)
            Write-Log "  RETIME VFR : application de la chronologie source avec mkvmerge..." INFO
            $retimeResult = Invoke-MkvTimelineRemux -InputFile $Context.OutputFile -OutputFile $retimedCandidate `
                -TimestampFile $timestampFile -MkvmergePath $MkvmergeExe `
                -MkvpropeditPath $MkvpropeditExe -DefaultDurationFps $Context.AvSyncPlan.ExpectedFps
            foreach ($line in @($retimeResult.StdOut -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                Write-Log "  MKVMERGE OUT : $($line.Trim())" DEBUG
            }
            foreach ($line in @($retimeResult.StdErr -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                Write-Log "  MKVMERGE ERR : $($line.Trim())" WARN
            }
            foreach ($line in @($retimeResult.HeaderStdOut -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                Write-Log "  MKVPROPEDIT OUT : $($line.Trim())" DEBUG
            }
            foreach ($line in @($retimeResult.HeaderStdErr -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                Write-Log "  MKVPROPEDIT ERR : $($line.Trim())" WARN
            }
            if (-not $retimeResult.Success) {
                throw $retimeResult.Error
            }
            $publicationCandidate = $retimedCandidate
        } catch {
            Write-Log "  RETIME ERR : $($_.Exception.Message) ; aucune publication." ERROR
            if (-not $keepNvencCandidate) {
                $keepNvencCandidate = Test-ReusableNvencCandidate -Path $Context.OutputFile -ExpectedFrames $Context.ExpectedFrames
            }
            $candidateOk = $false
        }
    }

    if ($candidateOk) {
        Write-Log "  SYNC CHECK : verification complete des paquets et timestamps avant publication..." INFO
        $repairValidation = @{}
        if ($Context.PSObject.Properties['RepairedAudioOrdinals'] -and $Context.RepairedAudioOrdinals.Count -gt 0) {
            $repairValidation.RepairedAudioOrdinals = $Context.RepairedAudioOrdinals
        }
        $syncValidation = Test-AvSyncOutput -SourceProfile $Context.AvSyncPlan -OutputFile $publicationCandidate `
            -ExpectedFrames $Context.ExpectedFrames -ExpectedFps $Context.AvSyncPlan.ExpectedFps `
            -CadenceAction $Context.CadenceAction @repairValidation
        if ($Context.CadenceAction -eq 'off' -and -not $syncValidation.Success -and
            $syncValidation.PSObject.Properties['RetryAudioOrdinals'] -and $syncValidation.RetryAudioOrdinals.Count -gt 0) {
            if (-not $keepNvencCandidate) {
                $keepNvencCandidate = Test-ReusableNvencCandidate -Path $Context.OutputFile -ExpectedFrames $Context.ExpectedFrames
            }
            if ($keepNvencCandidate) {
                Clear-FileFrameDirectories -Paths $completedFrameDirs
                $retryOrdinals = $syncValidation.RetryAudioOrdinals
                $retryToken = '{0}.{1}' -f $PID,([guid]::NewGuid().ToString('N'))
                $retryFile = Join-Path (Split-Path -Path $retimedCandidate -Parent) "$finalStem.retimed.$retryToken.mkv"
                Write-Log "  AUDIO RETRY : $($syncValidation.Error) ; reprise FLAC des pistes $($retryOrdinals -join ',')." WARN
                try {
                    Invoke-RetimedAudioRepair -RetimedFile $retimedCandidate -AudioFile $Context.OutputFile -OutputFile $retryFile -AudioOrdinals $retryOrdinals
                    $repairValidation.RepairedAudioOrdinals = @(@($repairValidation['RepairedAudioOrdinals']) + $retryOrdinals |
                        Where-Object { $null -ne $_ } | Sort-Object -Unique)
                    $syncValidation = Test-AvSyncOutput -SourceProfile $Context.AvSyncPlan -OutputFile $retryFile `
                        -ExpectedFrames $Context.ExpectedFrames -ExpectedFps $Context.AvSyncPlan.ExpectedFps `
                        -CadenceAction $Context.CadenceAction @repairValidation
                    $publicationCandidate = $retryFile
                } catch {
                    Write-Log "  AUDIO RETRY ERR : $($_.Exception.Message)" ERROR
                }
            }
        }
        if ($syncValidation.Success -and $repairValidation.ContainsKey('RepairedAudioOrdinals')) {
            foreach ($ordinal in $repairValidation.RepairedAudioOrdinals) {
                try {
                    $audioCheck = Invoke-AudioDecodeCheck -Path $publicationCandidate -Ordinal $ordinal
                    if ($audioCheck.ExitCode -ne 0 -or $audioCheck.StdErr.Trim()) {
                        throw "exit=$($audioCheck.ExitCode) : $($audioCheck.StdErr.Trim())"
                    }
                } catch {
                    $syncValidation.Success = $false
                    $syncValidation.Error = "audio FLAC a:${ordinal} illisible : $($_.Exception.Message)"
                    break
                }
            }
        }
        if ($syncValidation.Success) {
            try {
                if (Test-Path -LiteralPath $Context.FinalOutputFile) {
                    throw "la sortie finale existe deja : $($Context.FinalOutputFile)"
                }
                [System.IO.File]::Move($publicationCandidate, $Context.FinalOutputFile)
                $success = $true
                $Context.OutputValidated = $true
                $outputItem = Get-Item -LiteralPath $Context.FinalOutputFile -ErrorAction Stop
                Write-Log ("  SYNC OK : {0} images a {1} fps, {2} piste(s) audio, tolerance={3:N0} ms ; publication atomique OK." -f `
                    $Context.ExpectedFrames,(Convert-FpsToFfmpegRate $Context.AvSyncPlan.ExpectedFps),@($Context.AvSyncPlan.AudioStreams).Count,($syncValidation.ToleranceSeconds * 1000)) OK
                if ($Context.CadenceAction -eq 'off') {
                    Write-Log ("  VIDEO TIMELINE OK : ecart local maximal={0:N3} ms a l'index {1}." -f `
                        ($syncValidation.MaxVideoTimelineErrorSeconds * 1000.0),$syncValidation.MaxVideoTimelineErrorIndex) OK
                }
            } catch {
                Write-Log "  PUBLICATION ERR : $($_.Exception.Message) ; fichier partiel conserve, frames purgees au nettoyage final." ERROR
            }
            if ($success -and -not [string]::IsNullOrWhiteSpace($timestampFile) -and (Test-Path -LiteralPath $timestampFile -PathType Leaf)) {
                try {
                    Remove-Item -LiteralPath $timestampFile -Force -ErrorAction Stop
                } catch {
                    Write-Log "  WARN : fichier timestamps temporaire non supprime : $timestampFile ($($_.Exception.Message))" WARN
                }
            }
        } else {
            Write-Log "  SYNC ERR : $($syncValidation.Error) ; sortie non publiee, fichier partiel conserve et frames IA purgees au nettoyage final." ERROR
        }
    }
    if ($success -or ($managedWork -and $keepNvencCandidate)) {
        $obsoleteFiles = @($retimedCandidate,$retryFile)
        if ($success) { $obsoleteFiles += $Context.OutputFile }
        foreach ($obsolete in $obsoleteFiles) {
            if (-not $obsolete -or ($success -and $obsolete -eq $publicationCandidate) -or
                -not (Test-Path -LiteralPath $obsolete -PathType Leaf)) { continue }
            try {
                Remove-Item -LiteralPath $obsolete -Force -ErrorAction Stop
            } catch {
                Write-Log "  WARN : candidat obsolete non supprime : $obsolete ($($_.Exception.Message))" WARN
            }
        }
    }
    if ($Resume -and $Context.EncodeStopwatch.IsRunning) { $Context.EncodeStopwatch.Stop() }
    if ($success) {
        $outputSize = [math]::Round($outputItem.Length / 1GB, 2)
        Write-Log "  ENCODE OK : $($Context.FileName) | $($Context.EncodeStopwatch.Elapsed.ToString('mm\:ss')) → $outputSize GB" OK
        if ($Context.FileStopwatch -and $Context.FileStopwatch.IsRunning) { $Context.FileStopwatch.Stop() }
        $totalTime = if ($Context.FileStopwatch) { $Context.FileStopwatch.Elapsed.ToString('hh\:mm\:ss') } else { 'n/a' }
        Write-Log "  TERMINE : $($Context.FileName) → $totalTime" OK
    } else {
        Write-Log "  ECHEC encodage final : $($Context.FileName)" ERROR
        if (Test-Path -LiteralPath $Context.OutputFile) {
            Write-Log "  CANDIDAT NVENC CONSERVE : $($Context.OutputFile)" WARN
        }
        if ($Context.FrameDir -and (Test-Path -LiteralPath $Context.FrameDir)) {
            Write-Log "  TEMP A PURGER : frames IA dans $($Context.FrameDir)" WARN
        }
        if ($Context.FileStopwatch -and $Context.FileStopwatch.IsRunning) { $Context.FileStopwatch.Stop() }
    }

    $fileTotalText = if ($Context.FileStopwatch) { $Context.FileStopwatch.Elapsed.ToString('hh\:mm\:ss') } else { 'n/a' }
    Write-Log "  PHASES : extraction=$($Context.ExtractDurationText) | upscale=$($Context.UpscaleDurationText) | reassemblage=$($Context.EncodeStopwatch.Elapsed.ToString('hh\:mm\:ss')) | total=$fileTotalText"

    if (-not $Resume) {
        Unregister-ManagedProcess -Process $process
        if ($success -or $keepNvencCandidate -or $diskStopped) {
            Clear-FileFrameDirectories -Paths $completedFrameDirs
        }
        Unregister-PendingEncodeArtifact -Context $Context
        Exit-EncodeSlot -Semaphore $Context.Semaphore
        $Context.Semaphore = $null
        $process.Dispose()
    }
    $Context.Completed = $true

    return [pscustomobject]@{
        Success       = [bool]$success
        PostProcessed = [bool]($success -and $Context.PostProcessEnabled)
        FileName      = $Context.FileName
        FileIndex     = $Context.FileIndex
    }
}

function Resolve-PendingEncodes {
    param(
        [System.Collections.Generic.List[object]]$PendingEncodes,
        [switch]$Wait
    )

    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($context in @($PendingEncodes.ToArray())) {
        $result = Complete-Reassemble -Context $context -Wait:$Wait
        if ($result) {
            [void]$PendingEncodes.Remove($context)
            [void]$results.Add($result)
        }
    }
    return $results.ToArray()
}

function Update-BatchCountersFromEncodeResults {
    param(
        [object[]]$Results,
        [ref]$DoneCount,
        [ref]$FailCount,
        [ref]$PostCount
    )

    foreach ($result in $Results) {
        if ($result.Success) {
            $DoneCount.Value++
            if ($result.PostProcessed) { $PostCount.Value++ }
        } else {
            $FailCount.Value++
        }
    }
}

function Write-BatchProgressSummary {
    param(
        [int]$DoneCount,
        [int]$FailCount,
        [int]$TotalFiles,
        [System.Diagnostics.Stopwatch]$GlobalStopwatch,
        [string]$EngineName,
        [switch]$DeferredMode
    )

    if ($TotalFiles -le 0) { return }
    $completedCount = $DoneCount + $FailCount
    $remainingCount = [math]::Max(0, $TotalFiles - $completedCount)
    $percent = [math]::Min(100, [math]::Round(($completedCount / $TotalFiles) * 100))
    $batchEta = ''
    if ($completedCount -gt 0 -and $remainingCount -gt 0) {
        $averageSeconds = $GlobalStopwatch.Elapsed.TotalSeconds / $completedCount
        $batchEta = " | Fin estimee $(Format-Eta -Seconds ($averageSeconds * $remainingCount) -Approximate)"
    }

    Write-Log ''
    Write-Log '  ─── PROGRESSION GLOBALE ──────────────────────────────────────'
    Write-Log "    Termines  : $completedCount / $TotalFiles ($percent%) | reussis=$DoneCount"
    if ($FailCount -gt 0) { Write-Log "    Echecs    : $FailCount" WARN }
    Write-Log "    Duree     : $($GlobalStopwatch.Elapsed.ToString('hh\:mm\:ss'))$batchEta"
    Write-Log '  ─────────────────────────────────────────────────────────────'

    $status = "Termines: $completedCount/$TotalFiles ($percent%) | Reussis: $DoneCount | Echecs: $FailCount$batchEta"
    if ($DeferredMode) {
        Write-Progress -Id 40 -Activity "Progression du lot Waifu2x ($EngineName)" -Status $status -PercentComplete $percent
    } else {
        Write-Progress -Activity "Progression du lot Waifu2x ($EngineName)" -Status $status -PercentComplete $percent
    }
}

function Apply-EncodeResultsToBatch {
    param(
        [object[]]$Results,
        [ref]$DoneCount,
        [ref]$FailCount,
        [ref]$PostCount,
        [int]$TotalFiles,
        [System.Diagnostics.Stopwatch]$GlobalStopwatch,
        [string]$EngineName,
        [switch]$DeferredMode
    )

    if (-not $Results -or $Results.Count -eq 0) { return }
    Update-BatchCountersFromEncodeResults -Results $Results -DoneCount $DoneCount -FailCount $FailCount -PostCount $PostCount
    Write-BatchProgressSummary -DoneCount $DoneCount.Value -FailCount $FailCount.Value -TotalFiles $TotalFiles `
        -GlobalStopwatch $GlobalStopwatch -EngineName $EngineName -DeferredMode:$DeferredMode
}
# ── Collecte des fichiers ────────────────────────────────────────────────────
$includePatterns = ($Extension -split ',') | ForEach-Object { "*.$($_.Trim())" }
if ($Recurse) {
    $allFiles = @(Get-ChildItem -LiteralPath $InputDir -File -Include $includePatterns -Recurse -ErrorAction SilentlyContinue |
        Where-Object { -not (Test-IsGeneratedMediaArtifact -File $_) } |
        Sort-Object FullName)
} else {
    $allFiles = @(Get-ChildItem -LiteralPath $InputDir -File -Include $includePatterns -ErrorAction SilentlyContinue |
        Where-Object { -not (Test-IsGeneratedMediaArtifact -File $_) } |
        Sort-Object Name)
}

$filesToProcess = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
foreach ($f in $allFiles) {
    $outFile = Get-OutputFile $f
    if (-not (Test-Path -LiteralPath $outFile)) { $filesToProcess.Add($f) }
}

$pendingBeforeShard = $filesToProcess.Count
$shardExcludedCount = 0
if ($WorkerMode) {
    $workerFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    for ($i = 0; $i -lt $filesToProcess.Count; $i++) {
        if (($i % $WorkerCount) -eq $WorkerIndex) {
            $workerFiles.Add($filesToProcess[$i])
        }
    }
    $shardExcludedCount = $pendingBeforeShard - $workerFiles.Count
    $filesToProcess = $workerFiles
}

$skippedCount = $allFiles.Count - $pendingBeforeShard
$totalFiles   = $filesToProcess.Count

if ($totalFiles -eq 0) {
    Write-Log "Tous les fichiers sont deja traites !" INFO
    Invoke-ScriptCleanup -Reason 'No work' -ExitCode 0
    exit 0
}

$preLaunchGpuConflicts = @(Get-GpuWorkloadConflicts -WorkerMode:$WorkerMode)
if ($preLaunchGpuConflicts.Count -gt 0) {
    Write-GpuWorkloadConflictError -Conflicts $preLaunchGpuConflicts -Context 'le lancement du traitement'
    foreach ($conflict in $preLaunchGpuConflicts) {
        Write-Log "CONFLIT GPU : PID=$($conflict.ProcessId) | $($conflict.Name) | $($conflict.Reason)" ERROR
    }
    Invoke-ScriptCleanup -Reason 'GPU workload conflict before processing' -ExitCode 1
    exit 1
}

if (-not $WorkerMode -and $ParallelInstances -eq 2) {
    $scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
    if (-not $scriptPath -or -not (Test-Path $scriptPath -PathType Leaf)) {
        Write-Log "ERREUR : chemin du script courant introuvable pour lancer les workers." ERROR
        exit 1
    }

    $pwshExe = Join-Path $PSHOME "pwsh.exe"
    if (-not (Test-Path $pwshExe -PathType Leaf)) {
        $pwshExe = (Get-Command pwsh -ErrorAction Stop).Source
    }

    $MaxJobs = 1
    Write-Log "  Parallelisme   : 2 instances paralleles, MaxJobs=1"
    Write-Log "  EncodeSlots    : $EncodeSlots (2=parallele, 1=serialise reassemblage final)"
    Write-Log "  Logs workers   : $LogDir"

    if ($GpuDevices.Count -gt 1) {
        Write-Log "WARN : le script utilise actuellement le premier GPU declare ($($GpuDevices[0])) pour chaque worker." WARN
    }

    $workers = [System.Collections.Generic.List[object]]::new()
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'

    for ($worker = 0; $worker -lt $ParallelInstances; $worker++) {
        $workerLog = Join-Path $LogDir ("parallel_worker_{0}_{1}.log" -f $worker, $stamp)
        $workerErrLog = Join-Path $LogDir ("parallel_worker_{0}_{1}.err.log" -f $worker, $stamp)

        $workerArgs = [System.Collections.Generic.List[string]]::new()
        $workerArgs.AddRange([string[]]@(
            '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
            '-File', $scriptPath,
            '-WorkerMode',
            '-DisableAutoElevate',
            '-WorkerIndex', [string]$worker,
            '-WorkerCount', [string]$ParallelInstances,
            '-InputDir', $InputDir,
            '-OutputDir', $OutputDir,
            '-Extension', $Extension,
            '-Engine', $Engine,
            '-CuganModel', $CuganModel,
            '-CuganNoiseLevel', [string]$CuganNoiseLevel,
            '-EsrganModel', $EsrganModel,
            '-Waifu2xModel', $Waifu2xModel,
            '-Waifu2xNoiseLevel', [string]$Waifu2xNoiseLevel,
            '-OneXProfile', $OneXProfile,
            '-CadenceMode', $CadenceMode,
            '-DeinterlaceFilter', $DeinterlaceFilter,
            '-QtgmcPreset', $QtgmcPreset,
            "-QtgmcUltra:$QtgmcUltra",
            "-ForceDeinterlace:$($ForceDeinterlace.IsPresent)",
            '-DenoiseStrength', $DenoiseStrength,
            '-GpuDevices', [string]$GpuDevices[0],
            '-ScaleFactor', [string]$ScaleFactor,
            '-TargetScale', [string]$TargetScale,
            '-TargetHeight', [string]$TargetHeight,
            '-Codec', $Codec,
            '-GlobalQuality', [string]$GlobalQuality,
            '-NvencPreset', $NvencPreset,
            '-RcLookahead', [string]$RcLookahead,
            '-TimeoutHours', [string]$TimeoutHours,
            '-MaxBFrames', [string]$MaxBFrames,
            '-ThreadCount', [string]$ThreadCount,
            '-MaxJobs', '1',
            "-Recurse:$Recurse",
            "-PostProcess:$PostProcess",
            "-AutoCrop:$AutoCrop",
            "-GateWeaveFix:$GateWeaveFix",
            '-FrameFormat', $FrameFormat,
            '-AiJobs', $AiJobs,
            '-MonitorIntervalSeconds', [string]$MonitorIntervalSeconds,
            '-SizeProbeIntervalSeconds', [string]$SizeProbeIntervalSeconds,
            '-ParallelInstances', [string]$ParallelInstances,
            '-EncodeSlots', [string]$EncodeSlots,
            "-AddTempDirDefenderExclusion:$AddTempDirDefenderExclusion"
        ))
        if ($customTempDirRequested) {
            $workerArgs.AddRange([string[]]@('-TempDir', $tempDirRoot))
        }

        $workerCmdLine = Build-CmdLine $workerArgs.ToArray()
        Write-Log "  WORKER[$worker] CMD : $pwshExe $workerCmdLine" DEBUG
        $proc = Start-LiteralRedirectProcess -FilePath $pwshExe -ArgumentList $workerArgs.ToArray() `
            -RedirectStandardOutput $workerLog `
            -RedirectStandardError $workerErrLog `
            -HiddenWindow
        Register-ManagedProcess -Process $proc -Label "worker[$worker] pwsh" | Out-Null

        $workers.Add([pscustomobject]@{
            Index = $worker
            Process = $proc
            StdOutLog = $workerLog
            StdErrLog = $workerErrLog
        })
        Write-Log "  WORKER[$worker] lance : PID=$($proc.Id) | log=$workerLog" OK
    }

    try {
        $parentSw = [System.Diagnostics.Stopwatch]::StartNew()
        $workerLastPhase = @{}
        $workerLastDone = @{}
        $workerLastTotal = @{}
        while ($true) {
            $doneWorkers = 0
            $globalDone = 0
            $globalTotal = 0
            $globalProgressUnits = 0.0
            $activePhaseSummary = [System.Collections.Generic.List[string]]::new()
            $encodingWorkersThisTick = 0
            
            for ($wIdx = 0; $wIdx -lt $workers.Count; $wIdx++) {
                $w = $workers[$wIdx]
                $w.Process.Refresh()
                $isExited = $w.Process.HasExited
                if ($isExited) { Complete-LiteralRedirectProcess -Process $w.Process }

                $exitCode = if ($isExited) { $w.Process.ExitCode } else { 0 }
                $fallbackTotal = [math]::Ceiling($totalFiles / $workers.Count)
                $tailCount = if ($isExited) { 300 } else { 700 }
                $lines = @()
                if (Test-Path -LiteralPath $w.StdOutLog) {
                    $lines = @(Get-Content -LiteralPath $w.StdOutLog -Tail $tailCount -ErrorAction SilentlyContinue)
                }

                $workerProgress = Get-WorkerProgressFromLog `
                    -Lines $lines `
                    -IsExited $isExited `
                    -ExitCode $exitCode `
                    -FallbackTotal $fallbackTotal

                $phaseFraction = [math]::Max(0.0, [double]$workerProgress.ProgressUnits - [double]$workerProgress.DoneCount)
                if (-not $isExited -and $workerProgress.DoneCount -eq 0 -and $workerLastDone.ContainsKey($wIdx) -and $workerProgress.Phase -ne 'demarrage') {
                    $workerProgress.DoneCount = [int]$workerLastDone[$wIdx]
                    $workerProgress.ProgressUnits = [double]$workerProgress.DoneCount + $phaseFraction
                }
                if ($workerLastTotal.ContainsKey($wIdx) -and $workerProgress.TotalCount -eq $fallbackTotal) {
                    $workerProgress.TotalCount = [int]$workerLastTotal[$wIdx]
                    if ($workerProgress.TotalCount -gt 0) {
                        $workerProgress.ProgressUnits = [math]::Min([double]$workerProgress.TotalCount, [double]$workerProgress.ProgressUnits)
                    }
                }
                if ($workerProgress.TotalCount -gt 0) { $workerLastTotal[$wIdx] = [int]$workerProgress.TotalCount }
                if ($workerProgress.DoneCount -gt 0) { $workerLastDone[$wIdx] = [int]$workerProgress.DoneCount }

                $wFile = $workerProgress.File
                $wStatus = $workerProgress.Status
                $wPct = $workerProgress.Percent
                $wDoneCount = $workerProgress.DoneCount
                $wTotalCount = $workerProgress.TotalCount
                $wPhase = $workerProgress.Phase

                if ($isExited) {
                    $doneWorkers++
                }
                
                $globalDone += $wDoneCount
                if ($wTotalCount -gt 0) {
                    $globalTotal += $wTotalCount
                } else {
                    $globalTotal += $fallbackTotal
                }
                $globalProgressUnits += [double]$workerProgress.ProgressUnits
                
                $wId = $wIdx + 1
                $wShortName = $wFile
                if ($wShortName.Length -gt 40) { $wShortName = $wShortName.Substring(0, 37) + "..." }
                $previousPhase = if ($workerLastPhase.ContainsKey($wIdx)) { $workerLastPhase[$wIdx] } else { '' }
                if ($wPhase -eq 'encode' -and $previousPhase -ne 'encode') {
                    Write-Log "  WORKER[$wIdx] phase=encode detectee depuis log worker" DEBUG
                }
                $workerLastPhase[$wIdx] = $wPhase

                if ($wPhase -eq 'encode') { $encodingWorkersThisTick++ }
                [void]$activePhaseSummary.Add(("w{0}={1}" -f $wIdx, $wPhase))
                
                if ($isExited -or $wPhase -eq 'termine' -or $wPhase -eq 'erreur') {
                    Write-Progress -Id $wId -ParentId 0 -Activity "Worker $wIdx : $wShortName" -Completed
                } else {
                    Write-Progress -Id $wId -ParentId 0 -Activity "Worker $wIdx : $wShortName" `
                        -Status $wStatus -PercentComplete $wPct
                }
            }

            $phaseDetail = ($activePhaseSummary -join '; ')
            if ($encodingWorkersThisTick -ge 2) {
                $phaseDetail += " | WARN=2 reassemblages actifs simultanement"
            }
            Write-LightDiagnostics -Phase 'parallel' -Detail "$phaseDetail | EncodeSlots=$EncodeSlots"

            $mainPct = 0
            if ($globalTotal -gt 0) {
                $mainPct = [math]::Min(100, [math]::Round(($globalProgressUnits / $globalTotal) * 100))
            } else {
                $mainPct = [math]::Round(($doneWorkers / $workers.Count) * 100)
            }
            
            $globalEtaStr = ""
            $elapsedSec = $parentSw.Elapsed.TotalSeconds
            if ($globalProgressUnits -gt 0.1 -and $elapsedSec -gt 10) {
                $avgSecPerProgressUnit = $elapsedSec / $globalProgressUnits
                $remainingProgressUnits = [math]::Max(0, $globalTotal - $globalProgressUnits)
                $etaSec = $avgSecPerProgressUnit * $remainingProgressUnits
                $globalEtaStr = " | Global ETA $(Format-Eta -Seconds $etaSec -Approximate)"
            }

            $progressText = if ($globalTotal -gt 0) {
                [math]::Round($globalProgressUnits, 1).ToString('F1', [System.Globalization.CultureInfo]::InvariantCulture)
            } else {
                '0.0'
            }
            
            Write-Progress -Id 0 -Activity "Waifu2x Parallel - 2 instances" `
                -Status "$globalDone/$globalTotal videos terminees | avancee $progressText/$globalTotal$globalEtaStr | duree $($parentSw.Elapsed.ToString('hh\:mm\:ss'))" `
                -PercentComplete $mainPct

            if ($doneWorkers -ge $workers.Count) { break }
            Start-Sleep -Seconds 5
        }
    } finally {
        # Si le processus parent est interrompu (Ctrl+C), arreter recursivement les workers et leurs enfants.
        foreach ($w in $workers) {
            if ($w.Process) {
                if (-not $w.Process.HasExited) {
                    Stop-ManagedProcessTree -Process $w.Process -Label "worker[$($w.Index)]" -Reason 'Parent cleanup'
                }
            }
        }
    }

    # Nettoyage final des barres de progression
    Write-Progress -Id 0 -Completed
    for ($wIdx = 0; $wIdx -lt $workers.Count; $wIdx++) {
        Write-Progress -Id ($wIdx + 1) -Completed
    }
    $parentSw.Stop()

    $failedWorkers = 0
    foreach ($w in $workers) {
        if (-not $w.Process.HasExited) { [void]$w.Process.WaitForExit(5000) }
        Complete-LiteralRedirectProcess -Process $w.Process
        $exitCode = $w.Process.ExitCode
        if ($exitCode -eq 0) {
            Write-Log "  WORKER[$($w.Index)] OK : $($w.StdOutLog)" OK
        } else {
            $failedWorkers++
            Write-Log "  WORKER[$($w.Index)] ECHEC : exit=$exitCode | stdout=$($w.StdOutLog) | stderr=$($w.StdErrLog)" ERROR
            foreach ($tailFile in @($w.StdErrLog, $w.StdOutLog)) {
                if (Test-Path -LiteralPath $tailFile) {
                    $tail = Get-Content -LiteralPath $tailFile -Tail 8 -ErrorAction SilentlyContinue
                    foreach ($line in $tail) { Write-Log "    $line" WARN }
                }
            }
        }
        Unregister-ManagedProcess -Process $w.Process
        $w.Process.Dispose()
    }

    Write-Log "  Parallel       : termine en $($parentSw.Elapsed.ToString('hh\:mm\:ss')) | echecs workers=$failedWorkers"
    $parallelExitCode = if ($failedWorkers -gt 0) { 1 } else { 0 }
    Invoke-ScriptCleanup -Reason 'Parallel shutdown' -ExitCode $parallelExitCode
    exit $parallelExitCode
}


# ── Pre-scan : entrelacement et cadence ──────────────────────────────────────
$fileInterlaced = @{}
$fileCadenceAnalysis = @{}
$interlacedCount = 0
$progressiveCount = 0
$telecineCount = 0
$preScanRejectedCount = 0
$validatedFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()

foreach ($f in @($filesToProcess)) {
    Write-Log "Pre-scan cadence : $($f.Name)" INFO
    try {
        $metadata = Get-VideoCadenceMetadata $f.FullName
        if (-not $metadata.Success) { throw "Pre-scan FFprobe impossible : $($metadata.Error)" }
        if ($metadata.PSObject.Properties['Warnings']) {
            foreach ($warning in @($metadata.Warnings)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
                    Write-Log "  FFPROBE WARN : $warning" WARN
                }
            }
        }
        $idet = Get-IdetAnalysis -FilePath $f.FullName -Metadata $metadata
        $ivtc = if ($CadenceMode -in @('auto', 'ivtc')) { Get-IvtcAnalysis -FilePath $f.FullName -Metadata $metadata } else { [pscustomobject]@{IsTelecine=$false;Windows=@();Reason="CadenceMode=$CadenceMode";ProbeDegraded=$false} }
        if ($ivtc.PSObject.Properties['ProbeDegraded'] -and [bool]$ivtc.ProbeDegraded) {
            Write-Log "  PROBE IVTC DEGRADE : $($ivtc.Reason) ; source conservee sans IVTC non prouve." WARN
        }
        $cadenceAction = if ($CadenceMode -eq 'off' -or $DeinterlaceFilter -eq 'off') {
            'off'
        } elseif ($CadenceMode -eq 'ivtc') {
            if ([math]::Abs($metadata.Fps-(30000.0/1001.0)) -lt 0.05 -or [math]::Abs($metadata.Fps-(60000.0/1001.0)) -lt 0.05) { 'ivtc' } else { 'bob' }
        } elseif ($ForceDeinterlace -or $CadenceMode -eq 'bob') {
            'bob'
        } elseif ($ivtc.IsTelecine) {
            'ivtc'
        } elseif ($idet.IsInterlaced) {
            'bob'
        } else {
            'off'
        }
        $isInterlaced = $cadenceAction -eq 'bob'
        $analysis = [pscustomobject]@{
            Metadata=$metadata; Idet=$idet; Ivtc=$ivtc; CadenceAction=$cadenceAction; TopFieldFirst=[bool]$idet.TopFieldFirst
            OutputFps=$(if($cadenceAction -eq 'ivtc'){24000.0/1001.0}elseif($cadenceAction -eq 'bob'){$metadata.Fps*2.0}else{$metadata.Fps})
        }
        $fileCadenceAnalysis[$f.FullName] = $analysis
        $fileInterlaced[$f.FullName] = $isInterlaced
        if ($isInterlaced) { $interlacedCount++ } else { $progressiveCount++ }
        if ($cadenceAction -eq 'ivtc') { $telecineCount++ }
        $validatedFiles.Add($f)
        Write-Log ("  CADENCE : action={0} | idet={1:P1} | TFF={2} | fps planifie={3:N6}" -f $cadenceAction,$idet.InterlacedRatio,$analysis.TopFieldFirst,$analysis.OutputFps) INFO
    } catch {
        $preScanRejectedCount++
        Write-Log "  PRE-SCAN REJET : $($f.FullName) | $($_.Exception.Message)" ERROR
    }
}

$filesToProcess = $validatedFiles
$totalFiles = $filesToProcess.Count
if ($totalFiles -eq 0) {
    Write-Log "ERREUR : aucune source valide apres le pre-scan ; sources rejetees=$preScanRejectedCount." ERROR
    Invoke-ScriptCleanup -Reason 'No valid source after pre-scan' -ExitCode 1
    exit 1
}

# ── Bandeau d'info ───────────────────────────────────────────────────────────
Write-Log ""
Write-Log "  ================================================================="
Write-Log "   WAIFU2X-EXT UPSCALE : RTX 5060 Ti + RYZEN 5950X"
Write-Log "  ================================================================="
Write-Log "  Source         : $InputDir"
Write-Log "  Sortie         : $OutputDir"
if ($WorkerMode) {
    Write-Log "  Worker         : $($WorkerIndex + 1)/$WorkerCount | shard exclus=$shardExcludedCount"
}
Write-Log "  Fichiers       : $totalFiles a traiter / $skippedCount ignores"
if ($preScanRejectedCount -gt 0) {
    Write-Log "  Sources rejetees: $preScanRejectedCount (traitement des sources valides maintenu)" WARN
}
Write-Log "  Cadence        : bob=$interlacedCount | IVTC=$telecineCount | progressif/off=$progressiveCount"
$deintLabel = if ($DeinterlaceFilter -eq 'qtgmc') {
    $qtgmcUltraSuffix = if ($QtgmcUltra) { '+ultra' } else { '' }
    "qtgmc ($QtgmcPreset$qtgmcUltraSuffix)"
} else {
    $DeinterlaceFilter
}
Write-Log "  Desentrelac.   : $(if ($DeinterlaceFilter -ne 'off') { "$interlacedCount fichiers ($deintLabel)" } else { 'desactive' })"
Write-Log "  Debruitage pre : $(if ($denoiseEnabled) { "hqdn3d $DenoiseStrength ($denoiseVf)" } else { 'desactive (IA gere le denoise)' })"
if ($Engine -eq 'realcugan') {
    Write-Log "  Moteur         : RealCUGAN ($CuganModel, noise=$CuganNoiseLevel, syncgap=3)"
    Write-Log "  Denoise IA     : noise=$CuganNoiseLevel $(switch ($CuganNoiseLevel) { -1 { '(auto)' }; 0 { '(off)' }; 1 { '(light)' }; 2 { '(medium)' }; 3 { '(heavy)' } })"
} elseif ($Engine -eq 'waifu2x') {
    Write-Log "  Moteur         : Waifu2x ($Waifu2xModel, noise=$Waifu2xNoiseLevel)"
    Write-Log "  Denoise IA     : noise=$Waifu2xNoiseLevel"
} else {
    Write-Log "  Moteur         : RealESRGAN ($EffectiveEsrganModel)"
    if ($TargetScale -eq 1 -and $TargetHeight -eq 0) {
        Write-Log "  Profil 1x      : $OneXProfile"
    }
    Write-Log "  Denoise IA     : integre au modele"
}
Write-Log "  Echelle cible  : $(if ($TargetHeight -gt 0) { "${TargetHeight}p (prioritaire sur TargetScale)" } else { "${TargetScale}x" })"
Write-Log "  Echelle IA     : ${ScaleFactor}x$(if ($ScaleFactor -gt $TargetScale -and $TargetHeight -eq 0) { ' puis reduction finale' } else { '' })"
$frameFormatDescription = switch ($FrameFormat) {
    'jpg'  { 'haute qualite, qscale 1, profil rapide' }
    'png'  { 'sans perte' }
}
Write-Log "  Format frames  : $($FrameFormat.ToUpper()) ($frameFormatDescription)"
Write-Log "  Traitement     : $(if ($effectiveOverlapEncode) { 'encode(N) chevauche avec extraction/upscale(N+1)' } else { 'extraction directe → IA → reassemblage NVENC' })"
Write-Log "  Encodeur       : $Codec (cq=$GlobalQuality, preset=$NvencPreset, lookahead=$RcLookahead, b-frames=$MaxBFrames)"
$decodeLabel = if ($DeinterlaceFilter -eq 'qtgmc') { 'VapourSynth/CPU pour QTGMC' } else { 'NVDEC demande par FFmpeg' }
Write-Log "  GPU            : $($GpuDevices -join ', ') | Threads IA : $AiJobs | Decodage : $decodeLabel"
if ($Engine -eq 'realcugan') {
    Write-Log "  Tile size      : auto (frame entiere si VRAM suffisante)"
    Write-Log "  Syncgap        : 3"
}
Write-Log "  Parallelisme   : $(if ($ParallelInstances -gt 1) { "$ParallelInstances instances paralleles, MaxJobs=$MaxJobs, EncodeSlots=$EncodeSlots" } elseif ($effectiveOverlapEncode) { '1 instance, encode(N) + extraction/upscale(N+1), file encode=1, MaxJobs=1' } elseif ($MaxJobs -gt 1) { 'pre-extraction N+1 activee' } else { 'sequentiel stable (MaxJobs=1)' })"
Write-Log "  Overlap encode : $(if ($effectiveOverlapEncode) { 'actif (un encodage differe maximum)' } else { 'desactive' })"
Write-Log "  Post-process   : $(if ($PostProcess) { 'hqdn3d integre au reassemblage (un seul encodage)' } else { 'desactive' })"
Write-Log "  Gate Weave     : $(if ($GateWeaveFix) { 'FFmpeg VidStab deux passes CPU avec recadrage' } else { 'desactive' })"
if ($GateWeaveFix -and $progressiveCount -gt 0) {
    Write-Log "  WARN GateWeave : $progressiveCount fichier(s) progressif(s) detecte(s) ; cout eleve, a garder seulement si tremblement visible." WARN
}
Write-Log "  AutoCrop       : $(if ($AutoCrop) { 'active' } else { 'desactive' })"
Write-Log "  Timeout        : $(if ($TimeoutHours -gt 0) { "${TimeoutHours}h" } else { 'desactive' })"
Write-Log "  ================================================================="

# ── Boucle principale ────────────────────────────────────────────────────────
# MaxJobs=1 desactive la pre-extraction N+1 ; OverlapEncode peut toutefois chevaucher encode(N) et extraction/upscale(N+1).
$doneCount  = 0
$failCount  = 0
$postCount  = 0
$globalSw   = [System.Diagnostics.Stopwatch]::StartNew()
$pendingEncodes = [System.Collections.Generic.List[object]]::new()

# Cache pour les frames pre-extraites du fichier suivant
$preExtractedFrames = @{}   # key=fullname → value=@{Dir; Count; Size; Crop; Fps}

# Inclure les options effectives (y compris celles choisies dans le menu).
$nvencProfileKey = Get-TextSha256 -Text (ConvertTo-Json -InputObject @(
    (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash,
    $ffmpegVersion,$upscaleExeHash,$modelPair.ParamSha256,$modelPair.BinSha256,
    $Engine,$EsrganModel,$CuganModel,$CuganNoiseLevel,$Waifu2xModel,$Waifu2xNoiseLevel,$OneXProfile,
    $ScaleFactor,$TargetScale,$TargetHeight,$FrameFormat,$AutoCrop,$GateWeaveFix,$DenoiseStrength,
    $CadenceMode,$DeinterlaceFilter,[bool]$ForceDeinterlace,$QtgmcPreset,$QtgmcUltra,$PostProcess,
    $Codec,$GlobalQuality,$NvencPreset,$RcLookahead,$MaxBFrames,$ThreadCount,$script:PreferredGpuScaleFilter
) -Compress)

for ($fileIdx = 0; $fileIdx -lt $filesToProcess.Count; $fileIdx++) {
    if ($effectiveOverlapEncode -and $pendingEncodes.Count -gt 0) {
        $completedEncodes = @(Resolve-PendingEncodes -PendingEncodes $pendingEncodes)
        Apply-EncodeResultsToBatch -Results $completedEncodes -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
            -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine -DeferredMode
    }

    $file      = $filesToProcess[$fileIdx]
    $nextFile  = if ($fileIdx + 1 -lt $filesToProcess.Count) { $filesToProcess[$fileIdx + 1] } else { $null }
    $fileNum   = $fileIdx + 1
    $outFile   = Get-OutputFile $file
    $logFile   = Get-LogFile $file
    $gpuId     = $GpuDevices[0]
    $currentAnalysis = $fileCadenceAnalysis[$file.FullName]
    if (-not $currentAnalysis) { throw "Analyse de cadence absente pour $($file.FullName)" }

    if (Test-Path -LiteralPath $outFile) {
        Write-Log ""
        Write-Log "[$fileNum/$totalFiles] SKIP : sortie deja presente apres re-verification : $($file.Name)" WARN
        $skippedCount++
        continue
    }

    try {
        $nvencWorkPrefix = Get-NvencWorkPrefix -Source $file -OutputFile $outFile -ProfileKey $nvencProfileKey
        $resumed = Resume-Reassemble -WorkPrefix $nvencWorkPrefix -SourceFile $file.FullName -OutputFile $outFile `
            -LogFile (Join-Path $LogDir "$($file.BaseName)_encode.log") -Analysis $currentAnalysis -FileIndex $fileNum -TotalFiles $totalFiles
    } catch {
        Write-Log "  REPRISE NVENC ERR : $($file.Name) : $($_.Exception.Message)" ERROR
        $failCount++
        continue
    }
    if ($resumed) {
        Apply-EncodeResultsToBatch -Results @($resumed) -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
            -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine
        continue
    }

    # Creer le sous-dossier de sortie si necessaire
    $outDir = Split-Path $outFile -Parent
    if (-not (Test-ProcessingDiskReserve -Paths @($TempDir,$outDir,$LogDir))) {
        Write-Log "  DISQUE : fichier reporte : $($file.Name)" WARN
        $failCount++
        continue
    }
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null

    Write-Log ""
    Write-Log "[$fileNum/$totalFiles] ═══════════════════════════════════════════"
    Write-Log "  Fichier : $($file.Name)"
    Write-Log "  Taille  : $([math]::Round($file.Length / 1GB, 2)) GB"

    $fileSw = [System.Diagnostics.Stopwatch]::StartNew()
    $extractDurationText = 'pre-extrait'
    $upscaleDurationText = 'n/a'
    $fileHash = Get-StablePathHash $file.FullName
    $shortBase = if ($file.BaseName.Length -gt 15) { $file.BaseName.Substring(0, 15).Trim() } else { $file.BaseName }
    $shortBase = $shortBase -replace '[^\p{L}\p{N}_\-]', ''
    $frameWorkspace = Get-FrameWorkspacePaths -TempDir $TempDir -ShortBase $shortBase -FileHash $fileHash -Format $FrameFormat
    $framesInDir  = $frameWorkspace.InputDir
    $framesOutDir = $frameWorkspace.OutputDir

    # ── Etape 1 : Extraction frames (ou reutilisation du pre-extract) ─────
    $needsDeint = $fileInterlaced[$file.FullName]
    $qtgmcGraphReport = $null
    if ($preExtractedFrames.ContainsKey($file.FullName)) {
        # Frames deja extraites pendant l'upscale du fichier precedent
        $cached = $preExtractedFrames[$file.FullName]
        $framesInDir = $cached.Dir
        $frameCount  = $cached.Count
        $framesSize  = $cached.Size
        $cropValue   = $cached.Crop
        $qtgmcGraphReport = $cached.QtgmcReport
        $preExtractedFrames.Remove($file.FullName)
        Write-Log "  [1/3] Frames deja extraites (pipeline) : $frameCount frames ($framesSize GB)" OK
    } else {
        # Extraction normale : crop detect + filters + extraction en 1 pass
        $cropValue = $null
        if ($AutoCrop) {
            Write-Log "  [1/3] Cropdetect..."
            $cropValue = Get-CropValues $file.FullName
            if ($cropValue) { Write-Log "  CROP : bandes noires → crop=$cropValue" INFO }
        }

        $filterLabel = @()
        if ($cropValue)      { $filterLabel += 'crop' }
        if ($needsDeint)     { $filterLabel += $DeinterlaceFilter }
        if ($denoiseEnabled) { $filterLabel += 'hqdn3d' }
        $labelStr = if ($filterLabel.Count -gt 0) { " ($($filterLabel -join '+'))" } else { '' }

        $extractBackend = if ($needsDeint -and $DeinterlaceFilter -eq 'qtgmc') { 'VapourSynth/CPU' } else { 'FFmpeg/NVDEC' }
        Write-Log "  [1/3] Extraction directe$labelStr via $extractBackend..."
        $extractSw = [System.Diagnostics.Stopwatch]::StartNew()
        $extractInvocationOutput = @(Invoke-ExtractFrames `
            -InputFile     $file.FullName `
            -FrameDir      $framesInDir `
            -Format        $FrameFormat `
            -PlannedFps    $currentAnalysis.OutputFps `
            -DoDeinterlace $needsDeint `
            -ForceAllFrames ([bool]$ForceDeinterlace) `
            -DeintFilter   $DeinterlaceFilter `
            -CadenceAction $currentAnalysis.CadenceAction `
            -TopFieldFirst $currentAnalysis.TopFieldFirst `
            -DenoiseFilter $(if ($denoiseEnabled) { $denoiseVf } else { '' }) `
            -CropValue     $(if ($cropValue) { $cropValue } else { '' }) `
            -DoStabilize   $GateWeaveFix `
            -LogFile       (Join-Path $LogDir "$($file.BaseName)_extract.log") `
            -FileIndex     $fileNum `
            -TotalFiles    $totalFiles)
        $extractResult = @($extractInvocationOutput | Where-Object { $_ -and $_.PSObject.Properties['Success'] } | Select-Object -Last 1)
        if ($extractResult.Count -ne 1) { throw "Resultat structure d'extraction absent pour $($file.FullName)" }
        $extractResult = $extractResult[0]
        $extractOk = [bool]$extractResult.Success
        $qtgmcGraphReport = $extractResult.QtgmcReport
        $extractSw.Stop()
        $extractDurationText = $extractSw.Elapsed.ToString('hh\:mm\:ss')

        $frameStats = Get-FrameDirectoryStats -Path $framesInDir -Filter "frame_*.$FrameFormat"
        $frameCount = $frameStats.Count
        $framesSize = [math]::Round($frameStats.Bytes / 1GB, 2)
        Write-Log "  EXTRACT : $frameCount frames ($framesSize GB) en $($extractSw.Elapsed.ToString('mm\:ss'))" OK

        if (-not $extractOk -or $frameCount -eq 0) {
            Write-Log "  ECHEC extraction frames" ERROR
            $failCount++
            if ($frameCount -gt 0) { Write-Log "  TEMP A PURGER : frames extraites dans $framesInDir" WARN }
            continue
        }
    }

    $requireQtgmcGraph = [bool]($needsDeint -and $DeinterlaceFilter -eq 'qtgmc')
    $qtgmcInputFrames = if ($qtgmcGraphReport) { [int64]$qtgmcGraphReport.input_frames } else { [int64]0 }
    $qtgmcOutputFrames = if ($qtgmcGraphReport) { [int64]$qtgmcGraphReport.output_frames } else { [int64]0 }

    $avSyncPlan = Get-AvSyncProfile -FilePath $file.FullName
    if (-not $avSyncPlan.Success) {
        Write-Log "  ERREUR SYNC PRECHECK : $($avSyncPlan.Error) ; upscale non lance, frames extraites purgees au nettoyage final." ERROR
        $failCount++
        continue
    }
    if ($currentAnalysis.CadenceAction -eq 'off' -and
        ($frameCount -ne $avSyncPlan.VideoFrameCount -or @($avSyncPlan.VideoTimelineSeconds).Count -ne $frameCount)) {
        Write-Log "  ERREUR CADENCE EXTRAITE : $frameCount frames extraites, source=$($avSyncPlan.VideoFrameCount) images/$($avSyncPlan.VideoPacketCount) paquets ; upscale non lance." ERROR
        $failCount++
        continue
    }
    # En progressif, mesurer la video seule ; la duree du conteneur peut inclure une queue audio.
    $cadenceSourceDuration = if ($currentAnalysis.CadenceAction -eq 'off') {
        [double]$avSyncPlan.VideoDuration
    } else {
        [double]$currentAnalysis.Metadata.Duration
    }
    $cadenceResolution = Resolve-ExtractedCadence -CadenceAction $currentAnalysis.CadenceAction -PlannedFps $currentAnalysis.OutputFps `
        -SourceFps $currentAnalysis.Metadata.Fps -SourceDuration $cadenceSourceDuration -ExtractedFrames $frameCount `
        -RequireQtgmcGraph $requireQtgmcGraph -QtgmcInputFrames $qtgmcInputFrames -QtgmcOutputFrames $qtgmcOutputFrames
    if (-not $cadenceResolution.Success) {
        Write-Log "  ERREUR CADENCE EXTRAITE : $($cadenceResolution.Error) ; upscale non lance." ERROR
        Write-Log "  TEMP A PURGER : frames extraites dans $framesInDir et frames IA existantes dans $framesOutDir" WARN
        $failCount++
        continue
    }
    $effectiveOutputFps = [double]$cadenceResolution.EffectiveFps
    Write-Log ("  CADENCE : planifiee={0:N6} | observee={1:N6} | retenue={2:N6} fps | ratio QTGMC={3:N4} | {4}" -f $currentAnalysis.OutputFps,$cadenceResolution.ObservedFps,$effectiveOutputFps,$cadenceResolution.GraphRatio,$cadenceResolution.Reason) $(if($cadenceResolution.Adjusted){'WARN'}else{'INFO'})

    if ($avSyncPlan.PSObject.Properties['Warnings']) {
        foreach ($warning in @($avSyncPlan.Warnings)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
                Write-Log "  FFPROBE WARN SYNC : $warning" WARN
            }
        }
    }
    Add-Member -InputObject $avSyncPlan -MemberType NoteProperty -Name ExpectedFps -Value $effectiveOutputFps -Force
    $sourceOffsets = @($avSyncPlan.AudioStreams | ForEach-Object { 'a{0}={1:N3}s/{2} paquets' -f $_.Index,$_.Offset,$_.PacketCount })
    $sourceOffsetsText = if ($sourceOffsets.Count -gt 0) { $sourceOffsets -join ', ' } else { 'aucun audio' }
    Write-Log "  SYNC PRECHECK OK : videoStart=$($avSyncPlan.VideoStart.ToString('N3'))s | $sourceOffsetsText" OK
    $repairedAudioOrdinals = @()
    try {
        if ($avSyncPlan.AudioStreams.Count -gt 0) {
            $repairedAudioOrdinals = @(Get-AudioRepairOrdinals -Path $file.FullName -AudioStreams $avSyncPlan.AudioStreams -MkvmergePath $MkvmergeExe)
        }
        if ($repairedAudioOrdinals.Count -gt 0 -and
            (-not ($ffmpegEncoders -match '\s+flac\s+') -or -not ($ffmpegFilters -match '\s+aresample\s+'))) {
            throw 'encodeur flac ou filtre aresample absent de FFmpeg'
        }
    } catch {
        Write-Log "  ERREUR AUDIO PRECHECK : $($_.Exception.Message) ; fichier reporte." ERROR
        Clear-FileFrameDirectories -Paths @($framesInDir,$framesOutDir)
        $failCount++
        continue
    }

    if ($effectiveOverlapEncode -and $pendingEncodes.Count -gt 0) {
        $completedEncodes = @(Resolve-PendingEncodes -PendingEncodes $pendingEncodes)
        Apply-EncodeResultsToBatch -Results $completedEncodes -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
            -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine -DeferredMode
    }

    if ($TargetHeight -gt 0) {
        $firstInputFrame = Get-ChildItem -LiteralPath $framesInDir -File -Filter "frame_*.$FrameFormat" -ErrorAction SilentlyContinue | Select-Object -First 1
        $inputFrameHeight = 0
        if ($firstInputFrame) {
            try {
                $inputFrameHeight = [int](& $FfprobeExe -v error -select_streams v:0 -show_entries stream=height `
                    -of default=noprint_wrappers=1:nokey=1 $firstInputFrame.FullName 2>$null | Select-Object -First 1)
            } catch {
                Write-Log "  WARN : hauteur de frame source non lisible pour TargetHeight : $($_.Exception.Message)" WARN
            }
        }
        $plannedAiHeight = $inputFrameHeight * $ScaleFactor
        if ($inputFrameHeight -le 0 -or $TargetHeight -gt $plannedAiHeight) {
            Write-Log "  ECHEC TargetHeight : cible=${TargetHeight}p, hauteur IA planifiee=${plannedAiHeight}p (source extraite=${inputFrameHeight}p, IA=x$ScaleFactor)." ERROR
            $failCount++
            Remove-Item -LiteralPath $framesInDir -Recurse -Force -ErrorAction SilentlyContinue
            continue
        }
    }

    # ── Etape 2 : Upscale IA (ASYNC — GPU travaille) ──────────────────────
    $tempRootFull  = [System.IO.Path]::GetFullPath($TempDir)
    if (-not $tempRootFull.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $tempRootFull += [System.IO.Path]::DirectorySeparatorChar
    }
    $framesOutFull = [System.IO.Path]::GetFullPath($framesOutDir)
    if (-not $framesOutFull.StartsWith($tempRootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Chemin frames_out invalide hors dossier temporaire : $framesOutDir"
    }

    $aiModelName = switch ($Engine) {
        'realcugan' { $CuganModel }
        'waifu2x'   { $Waifu2xModel }
        default     { $EffectiveEsrganModel }
    }
    $aiNoiseLevel = switch ($Engine) {
        'realcugan' { $CuganNoiseLevel }
        'waifu2x'   { $Waifu2xNoiseLevel }
        default     { 0 }
    }
    try {
        $aiDescriptor = Get-AiResumeDescriptor -SourceFile $file.FullName -InputDir $framesInDir -ExpectedFrames $frameCount `
            -EngineName $Engine -ModelName $aiModelName -NoiseLevel $aiNoiseLevel -Scale $ScaleFactor -Format $FrameFormat
        $aiResumeState = Initialize-AiResumeState -InputDir $framesInDir -OutputDir $framesOutDir -Format $FrameFormat -Descriptor $aiDescriptor
    } catch {
        Write-Log "  ECHEC preparation reprise IA : $($_.Exception.Message) ; frames purgees au nettoyage final." ERROR
        $failCount++
        continue
    }
    switch ($aiResumeState.Mode) {
        'complete' { Write-Log "  UPSCALE REUSE : $($aiResumeState.ExistingCount) frames compatibles deja completes ; IA ignoree." OK }
        'resume'   { Write-Log "  UPSCALE RESUME : $($aiResumeState.ExistingCount) conservees, $($aiResumeState.MissingCount) manquantes a traiter via hardlinks." OK }
        'restart'  { Write-Log "  UPSCALE RESTART : anciennes frames mises a l'ecart dans $($aiResumeState.StaleDir) ; recalcul complet." WARN }
        default    { Write-Log "  UPSCALE FRESH : aucune frame IA compatible existante." DEBUG }
    }

    $aiLaunchGpuConflicts = @()
    if ($aiResumeState.Mode -ne 'complete') {
        $aiLaunchGpuConflicts = @(Get-GpuWorkloadConflicts -WorkerMode:$WorkerMode)
    }
    if ($aiLaunchGpuConflicts.Count -gt 0) {
        foreach ($conflict in $aiLaunchGpuConflicts) {
            Write-Log "  CONFLIT GPU AVANT IA : PID=$($conflict.ProcessId) | $($conflict.Name) | $($conflict.Reason) ; upscale non lance, frames purgees au nettoyage final." ERROR
        }
        $failCount++
        continue
    }

    Write-Log "  [2/3] Upscale $Engine IA=${ScaleFactor}x, cible=$(if ($TargetHeight -gt 0) { "${TargetHeight}p" } else { "${TargetScale}x" }) ($frameCount frames)..."
    $upscaleSw = [System.Diagnostics.Stopwatch]::StartNew()
    $upscaleProc = $null
    if ($aiResumeState.Mode -ne 'complete') {
        $upscaleProc = Start-AIUpscale `
            -InputDir  $aiResumeState.AiInputDir `
            -OutputDir $framesOutDir `
            -GpuId     $gpuId `
            -LogFile   (Join-Path $LogDir "$($file.BaseName)_upscale.log")
    }

    # ── PIPELINE optionnel : seulement si MaxJobs > 1
    if ($MaxJobs -gt 1 -and $nextFile -and -not $preExtractedFrames.ContainsKey($nextFile.FullName)) {
        $nextHash = Get-StablePathHash $nextFile.FullName
        $nextShort = if ($nextFile.BaseName.Length -gt 15) { $nextFile.BaseName.Substring(0, 15).Trim() } else { $nextFile.BaseName }
        $nextShort = $nextShort -replace '[^\p{L}\p{N}_\-]', ''
            $nextWorkspace = Get-FrameWorkspacePaths -TempDir $TempDir -ShortBase $nextShort -FileHash $nextHash -Format $FrameFormat
            $nextFramesDir = $nextWorkspace.InputDir
        $nextNeedsDeint = $fileInterlaced[$nextFile.FullName]
        $nextAnalysis = $fileCadenceAnalysis[$nextFile.FullName]
        if (-not $nextAnalysis) { throw "Analyse de cadence absente pour $($nextFile.FullName)" }
        $nextCrop = $null
        if ($AutoCrop) {
            Write-Log "  PIPELINE : cropdetect $($nextFile.Name)..."
            $nextCrop = Get-CropValues $nextFile.FullName
            if ($nextCrop) { Write-Log "  PIPELINE CROP : $nextCrop" DEBUG }
        }

        Write-Log "  PIPELINE : pre-extraction $($nextFile.Name) pendant l'upscale..."
        $pipeInvocationOutput = @(Invoke-ExtractFrames `
            -InputFile     $nextFile.FullName `
            -FrameDir      $nextFramesDir `
            -Format        $FrameFormat `
            -DoDeinterlace $nextNeedsDeint `
            -ForceAllFrames ([bool]$ForceDeinterlace) `
            -DeintFilter   $DeinterlaceFilter `
            -CadenceAction $nextAnalysis.CadenceAction `
            -TopFieldFirst $nextAnalysis.TopFieldFirst `
            -DenoiseFilter $(if ($denoiseEnabled) { $denoiseVf } else { '' }) `
            -CropValue     $(if ($nextCrop) { $nextCrop } else { '' }) `
            -DoStabilize   $GateWeaveFix `
            -LogFile       (Join-Path $LogDir "$($nextFile.BaseName)_extract.log") `
            -FileIndex     ($fileNum + 1) `
            -TotalFiles    $totalFiles)
        $pipeResult = @($pipeInvocationOutput | Where-Object { $_ -and $_.PSObject.Properties['Success'] } | Select-Object -Last 1)
        if ($pipeResult.Count -eq 1) { $pipeResult = $pipeResult[0] } else { $pipeResult = [pscustomobject]@{Success=$false;QtgmcReport=$null} }

        if ($pipeResult.Success) {
            $nextFrameStats = Get-FrameDirectoryStats -Path $nextFramesDir -Filter "frame_*.$FrameFormat"
            $nCount = $nextFrameStats.Count
            $nSize  = [math]::Round($nextFrameStats.Bytes / 1GB, 2)
            $preExtractedFrames[$nextFile.FullName] = @{
                Dir   = $nextFramesDir
                Count = $nCount
                Size  = $nSize
                Crop  = $nextCrop
                QtgmcReport = $pipeResult.QtgmcReport
            }
            Write-Log "  PIPELINE OK : $nCount frames ($nSize GB) pretes" OK
        } else {
            Write-Log "  PIPELINE ECHEC : extraction $($nextFile.Name) — sera retentee" WARN
            $failedPreExtractCount = Get-FrameFileCount -Path $nextFramesDir -Filter "frame_*.$FrameFormat"
            if ($failedPreExtractCount -gt 0) { Write-Log "  PIPELINE TEMP A PURGER : $failedPreExtractCount frames dans $nextFramesDir" WARN }
        }
    }

    # ── Attendre l'upscale avec suivi progression ──────────────────────────
    $outputFrameFilter = "frame_*.$FrameFormat"
    $monitorInterval = $MonitorIntervalSeconds   # secondes entre chaque mesure
    $countProbeInterval = [math]::Max(30, $MonitorIntervalSeconds * 3)
    $lastCountProbeTime = -[double]$countProbeInterval
    $lastActualCount = 0
    $lastActualTime = 0.0
    $smoothFps = 0.0
    $currentCount = 0

    $diskStopped = $false
    while ($upscaleProc -and -not $upscaleProc.HasExited) {
        Start-Sleep -Seconds ([math]::Min(5,$monitorInterval))
        if (-not $upscaleProc.HasExited) {
            $diskStopped = Stop-PhaseForStorageFailure -Paths @($framesOutDir,$LogDir) -Activity "Upscale $($file.Name)" -Processes @($upscaleProc)
        }
        if ($diskStopped -or (Test-TimeoutExceeded -Stopwatch $upscaleSw -Activity "Upscale $($file.Name)" -Processes @($upscaleProc))) {
            break
        }

        if ($effectiveOverlapEncode -and $pendingEncodes.Count -gt 0) {
            $completedEncodes = @(Resolve-PendingEncodes -PendingEncodes $pendingEncodes)
            Apply-EncodeResultsToBatch -Results $completedEncodes -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
                -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine -DeferredMode
        }

        $elapsedSec = $upscaleSw.Elapsed.TotalSeconds
        $shouldProbeCount = (($elapsedSec - $lastCountProbeTime) -ge $countProbeInterval)

        if ($shouldProbeCount) {
            # Sondage volontairement espace : enumerer 30k+ JPG toutes les 10 s ralentit NTFS.
            $currentCount = Get-FrameFileCount -Path $framesOutDir -Filter $outputFrameFilter
            $intervalSec = $elapsedSec - $lastActualTime
            $intervalFrames = [math]::Max(0, $currentCount - $lastActualCount)
            $instantFps = if ($intervalSec -gt 1 -and $intervalFrames -gt 0) { $intervalFrames / $intervalSec } else { 0 }
            $avgFps = if ($elapsedSec -gt 2 -and $currentCount -gt 0) { $currentCount / $elapsedSec } else { $instantFps }

            if ($instantFps -gt 0) {
                if ($smoothFps -eq 0) { $smoothFps = $instantFps } else { $smoothFps = ($smoothFps * 0.65) + ($instantFps * 0.35) }
            } elseif ($smoothFps -eq 0 -and $avgFps -gt 0) {
                $smoothFps = $avgFps
            }

            $lastActualCount = $currentCount
            $lastActualTime = $elapsedSec
            $lastCountProbeTime = $elapsedSec
        } elseif ($smoothFps -gt 0 -and $lastActualTime -gt 0) {
            $estimated = [int]($lastActualCount + ($smoothFps * ($elapsedSec - $lastActualTime)))
            $currentCount = [math]::Min($frameCount, [math]::Max($lastActualCount, $estimated))
        } else {
            $currentCount = $lastActualCount
        }

        $displayFps = if ($smoothFps -gt 0) { $smoothFps } elseif ($elapsedSec -gt 2 -and $currentCount -gt 0) { $currentCount / $elapsedSec } else { 0 }

        # Pourcentage
        $pct = if ($frameCount -gt 0) { [math]::Min(100, [math]::Round(($currentCount / $frameCount) * 100, 1)) } else { 0 }

        # ETA
        $remaining = $frameCount - $currentCount
        $etaStr = "~??:??:??"
        if ($displayFps -gt 0 -and $remaining -gt 0) {
            $etaSec = [int]($remaining / $displayFps)
            $etaStr = Format-Eta -Seconds $etaSec -Approximate
        } elseif ($remaining -le 0) {
            $etaStr = "finalisation..."
        }
        Write-LightDiagnostics -Phase 'upscale' -Detail "$($file.Name) | frames=$currentCount/$frameCount | fps=$([math]::Round($displayFps, 1))"

        # Affichage console
        $elapsed = $upscaleSw.Elapsed.ToString('hh\:mm\:ss')
        $shortName = $file.Name
        if ($shortName.Length -gt 45) { $shortName = $shortName.Substring(0, 42) + "..." }

        Write-Host ("`r  IA : {0}% ({1}/{2}) | {3:F1} fps | {4} | ETA {5}  " -f `
            $pct, $currentCount, $frameCount, $displayFps, $elapsed, $etaStr) -NoNewline

        # Barre Write-Progress globale
        if ($effectiveOverlapEncode) {
            $completedForProgress = $doneCount + $failCount
            $pendingEncodeFraction = if ($pendingEncodes.Count -gt 0) { 0.90 } else { 0.0 }
            $currentUpscaleFraction = 0.25 + (0.60 * ($pct / 100))
            $globalProgressUnits = $completedForProgress + $pendingEncodeFraction + $currentUpscaleFraction
            $globalPct = if ($totalFiles -gt 0) {
                [math]::Min(100, [math]::Round(($globalProgressUnits / $totalFiles) * 100))
            } else {
                0
            }
        } else {
            $globalPct = if ($totalFiles -gt 0) { [math]::Min(100, [math]::Round((($doneCount + ($pct / 100)) / $totalFiles) * 100)) } else { 0 }
        }
        $globalEta = ""
        $completedForEta = $doneCount + $failCount
        if ($completedForEta -gt 0) {
            $avgFileTime = $globalSw.Elapsed.TotalSeconds / $completedForEta
            $remFiles    = [math]::Max(0, $totalFiles - $completedForEta - 1)
            $remainSec   = ($remaining / [math]::Max(0.1, $displayFps)) + ($avgFileTime * $remFiles)
            $globalEta = " | Global ETA $(Format-Eta -Seconds $remainSec -Approximate)"
        }
        Write-Progress -Activity "Étape 2/3 : Upscale IA ($Engine)" `
            -Status "[$fileNum/$totalFiles] ${pct}% | ETA: $etaStr | $([math]::Round($displayFps, 1)) fps | $shortName$globalEta" `
            -PercentComplete $globalPct

    }
    Write-Host ""  # Nouvelle ligne apres la progression
    $upscaleLogOk = $true
    if ($upscaleProc) {
        if (-not $upscaleProc.HasExited -and -not $upscaleProc.WaitForExit(5000)) { throw 'Arret du moteur IA non confirme.' }
        try {
            Complete-LiteralRedirectProcess -Process $upscaleProc
        } catch {
            Write-Log "  UPSCALE LOG ERR : $($_.Exception.Message)" ERROR
            $upscaleLogOk = $false
        }
    }
    $upscaleSw.Stop()
    if ($diskStopped) {
        if ($upscaleProc) {
            Unregister-ManagedProcess -Process $upscaleProc
            $upscaleProc.Dispose()
        }
        Clear-FileFrameDirectories -Paths @($aiResumeState.StageDir,$framesInDir,$framesOutDir)
        $failCount++
        continue
    }
    $upscaleDurationText = $upscaleSw.Elapsed.ToString('hh\:mm\:ss')

    $upscaledStats = Get-FrameDirectoryStats -Path $framesOutDir -Filter $outputFrameFilter
    $upscaledCount = $upscaledStats.Count
    $upscaledSize = [math]::Round($upscaledStats.Bytes / 1GB, 2)
    $finalFps = if ($upscaleSw.Elapsed.TotalSeconds -gt 0) { [math]::Round($upscaledCount / $upscaleSw.Elapsed.TotalSeconds, 1) } else { 0 }
    Write-Log "  UPSCALE : $upscaledCount/$frameCount frames ($upscaledSize GB) en $($upscaleSw.Elapsed.ToString('hh\:mm\:ss')) ($finalFps fps moyen)" OK

    $upscaleExitCode = if ($upscaleProc) { $upscaleProc.ExitCode } else { 0 }
    $aiSequenceValidation = Test-AiOutputSequence -InputDir $framesInDir -OutputDir $framesOutDir -Format $FrameFormat
    if (-not $upscaleLogOk -or $upscaleExitCode -ne 0 -or -not $aiSequenceValidation.Complete -or $upscaledCount -ne $frameCount) {
        $sequenceDetail = "missing=$(@($aiSequenceValidation.Missing).Count), unexpected=$(@($aiSequenceValidation.Unexpected).Count), corrupt=$(@($aiSequenceValidation.Corrupt).Count)"
        if ($aiSequenceValidation.PSObject.Properties['Error'] -and $aiSequenceValidation.Error) {
            $sequenceDetail += ", diagnostic=$($aiSequenceValidation.Error)"
        }
        Write-Log "  ECHEC upscale ($upscaledCount/$frameCount frames, exit=$upscaleExitCode, $sequenceDetail) ; cache de travail purge au nettoyage final." ERROR
        $failCount++
        if ($upscaleProc) {
            Unregister-ManagedProcess -Process $upscaleProc
            $upscaleProc.Dispose()
        }
        continue
    }
    if ($upscaleProc) {
        Unregister-ManagedProcess -Process $upscaleProc
        $upscaleProc.Dispose()
    }
    if ($aiResumeState.StageDir -and (Test-Path -LiteralPath $aiResumeState.StageDir -PathType Container)) {
        Remove-Item -LiteralPath $aiResumeState.StageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Log "  UPSCALE VALID : sequence exacte de $frameCount frames ; entrees maintenues pendant l'encodage puis purgees au nettoyage final." OK

    # ── Etape 3 : Reassemblage + encodage NVENC ───────────────────────────
    $fps = [double]$effectiveOutputFps
    if ($currentAnalysis.CadenceAction -eq 'off') {
        # Le remux restaure les PTS source : la duree CFR temporaire et celle
        # du conteneur (audio inclus) ne prouvent pas la completude des images.
        $sourceTimelineCount = @($avSyncPlan.VideoTimelineSeconds).Count
        $sourceFrameCount = if ($avSyncPlan.PSObject.Properties['VideoFrameCount']) { [int64]$avSyncPlan.VideoFrameCount } else { [int64]$avSyncPlan.VideoPacketCount }
        if (-not $avSyncPlan.Success -or $upscaledCount -ne $sourceFrameCount -or $sourceTimelineCount -ne $upscaledCount) {
            Write-Log "  ERREUR TIMING : $upscaledCount frames IA, source=$sourceFrameCount images/$($avSyncPlan.VideoPacketCount) paquets video/$sourceTimelineCount PTS, profil valide=$($avSyncPlan.Success) ; encodage refuse, frames IA purgees au nettoyage final." ERROR
            $failCount++
            continue
        }
        Write-Log "  TIMING OK : $upscaledCount frames IA / $sourceTimelineCount PTS video source ; chronologie source restauree au remux puis controlee avant publication." DEBUG
    } else {
        $frameSequenceDuration = [double]$upscaledCount / $fps
        $timingTolerance = [math]::Max(1.0, 2.0 / $fps)
        $timingDelta = [math]::Abs($frameSequenceDuration - [double]$currentAnalysis.Metadata.Duration)
        if ($timingDelta -gt $timingTolerance) {
            Write-Log "  ERREUR TIMING : $upscaledCount frames a $fps fps = $([math]::Round($frameSequenceDuration,3)) s, source=$([math]::Round($currentAnalysis.Metadata.Duration,3)) s ; encodage refuse, frames IA purgees au nettoyage final." ERROR
            $failCount++
            continue
        }
        Write-Log "  TIMING OK : $upscaledCount frames / $fps fps = $([math]::Round($frameSequenceDuration,3)) s." DEBUG
    }
    Write-Log "  [3/3] Reassemblage $Codec (fps=$([math]::Round($fps, 3)), cq=$GlobalQuality)..."

    if ($effectiveOverlapEncode -and $pendingEncodes.Count -gt 0) {
        Write-Log "  OVERLAP WAIT : attente de l'encodage precedent avant de lancer $($file.Name)..."
        $completedEncodes = @(Resolve-PendingEncodes -PendingEncodes $pendingEncodes -Wait)
        Apply-EncodeResultsToBatch -Results $completedEncodes -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
            -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine -DeferredMode
    }

    $encodeContext = Start-Reassemble `
        -FrameDir            $framesOutDir `
        -InputFrameDir       $framesInDir `
        -WorkPrefix          $nvencWorkPrefix `
        -AudioSource         $file.FullName `
        -RepairedAudioOrdinals $repairedAudioOrdinals `
        -OutputFile          $outFile `
        -Fps                 $fps `
        -AvSyncPlan          $avSyncPlan `
        -CadenceAction       $currentAnalysis.CadenceAction `
        -LogFile             (Join-Path $LogDir "$($file.BaseName)_encode.log") `
        -FileIndex           $fileNum `
        -TotalFiles          $totalFiles `
        -EncodeScopePath     $OutputDir `
        -FileName            $file.Name `
        -FileStopwatch       $fileSw `
        -ExtractDurationText $extractDurationText `
        -UpscaleDurationText $upscaleDurationText `
        -Deferred:$effectiveOverlapEncode

    if (-not $encodeContext) {
        Write-Log "  ECHEC lancement encodage final : $($file.Name)" ERROR
        Write-Log "  TEMP A PURGER : frames IA dans $framesOutDir" WARN
        if ($fileSw.IsRunning) { $fileSw.Stop() }
        Write-Log "  PHASES : extraction=$extractDurationText | upscale=$upscaleDurationText | reassemblage=echec lancement | total=$($fileSw.Elapsed.ToString('hh\:mm\:ss'))"
        $failCount++
        Write-BatchProgressSummary -DoneCount $doneCount -FailCount $failCount -TotalFiles $totalFiles `
            -GlobalStopwatch $globalSw -EngineName $Engine -DeferredMode:$effectiveOverlapEncode
        continue
    }

    if ($effectiveOverlapEncode) {
        [void]$pendingEncodes.Add($encodeContext)
        Write-Log "  OVERLAP NEXT : la boucle peut demarrer extraction/upscale du fichier suivant." DEBUG
    } else {
        $completedEncodes = @(Complete-Reassemble -Context $encodeContext -Wait)
        Apply-EncodeResultsToBatch -Results $completedEncodes -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
            -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine
    }
}

if ($pendingEncodes.Count -gt 0) {
    Write-Log "DRAIN FINAL : attente de $($pendingEncodes.Count) encodage(s) avant le resume..."
    $completedEncodes = @(Resolve-PendingEncodes -PendingEncodes $pendingEncodes -Wait)
    Apply-EncodeResultsToBatch -Results $completedEncodes -DoneCount ([ref]$doneCount) -FailCount ([ref]$failCount) `
        -PostCount ([ref]$postCount) -TotalFiles $totalFiles -GlobalStopwatch $globalSw -EngineName $Engine -DeferredMode
}

# ── Nettoyage final ──────────────────────────────────────────────────────────
$cacheCleanupFailed = $false
$finalTempPurge = Remove-ManagedFrameCache -CachePath $TempDir -AllowedRoot $tempDirRoot -Phase 'END'
if ($finalTempPurge.Success) {
    $script:ManagedFrameCachePurged = $true
    Write-Log ("TEMP PURGE END : {0} fichier(s), {1:N2} Gio liberes | {2}" -f `
        $finalTempPurge.FileCount,($finalTempPurge.Bytes / 1GB),$finalTempPurge.CachePath) OK
} else {
    $cacheCleanupFailed = $true
    Write-Log "TEMP PURGE END ERR : $($finalTempPurge.Error)" ERROR
}

# ── Resume ───────────────────────────────────────────────────────────────────
Write-Progress -Activity "Progression du lot Waifu2x ($Engine)" -Completed
Write-Progress -Id 30 -Activity 'Encodage NVENC differe' -Completed
Write-Progress -Id 40 -Activity "Progression du lot Waifu2x ($Engine)" -Completed
$globalSw.Stop()

Write-Log ""
Write-Log "  ================================================================="
Write-Log "                            RESUME"
Write-Log "  ================================================================="
Write-Log "    Reussis        : $doneCount" INFO
if ($failCount -gt 0) { Write-Log "    Echoues        : $failCount" ERROR }
if ($preScanRejectedCount -gt 0) { Write-Log "    Sources rejetees: $preScanRejectedCount" ERROR }
Write-Log "    Post-traites   : $postCount" INFO
Write-Log "    Moteur         : $Engine | cible=$(if ($TargetHeight -gt 0) { "${TargetHeight}p" } else { "${TargetScale}x" }) | IA=${ScaleFactor}x" INFO
Write-Log "    Overlap encode : $(if ($effectiveOverlapEncode) { 'actif' } else { 'desactive' })" INFO
if ($skippedCount -gt 0) { Write-Log "    Ignores        : $skippedCount (deja traites)" WARN }
Write-Log "    Duree          : $($globalSw.Elapsed.ToString('hh\:mm\:ss'))"
Write-Log "    Log            : $($script:GlobalLogFile)"
Write-Log "  ================================================================="

$finalExitCode = if ($failCount -gt 0 -or $preScanRejectedCount -gt 0 -or $cacheCleanupFailed) { 1 } else { 0 }
Invoke-ScriptCleanup -Reason 'Normal shutdown' -ExitCode $finalExitCode
exit $finalExitCode
