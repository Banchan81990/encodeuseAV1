#Requires -Version 7.0
<#
.SYNOPSIS
    Désentrelacement / IVTC optimal pour anime japonais téléciné 3:2 (29.97i/p -> 23.976p)
    avec préservation maximale de la qualité en vue d'un encodage AV1 ultérieur.

.DESCRIPTION
    Conçu pour les masters anime japonais hard-télécinés (ex. 2009 - Time Drive Vol1/Vol2) :
      1. fieldmatch (mode=pc_n_ub, combmatch=full, cthresh=12, combpel=80) reconstruit
         les images progressives 24p d'origine sans toucher aux trames saines et récupère
         les correspondances u/b aux changements de plan tout en évitant les faux positifs
         sur les traits fins et génériques nets.
      2. Post-désentrelacement résiduel UNIQUEMENT sur les très rares images encore peignées
         (deint=interlaced) via NNEDI3 (interpolation intra-trame neuronale sans fantôme
         temporel ni crénelage sur les contours anime), avec repli automatique sur estdif.
      3. decimate supprime le doublon de chaque cycle de 5 images (29.97 -> 23.976 fps exact).
      4. Sortie sans perte FFV1 niveau 3 par défaut (intra-image g=1 pour seek instantané
         sous ab-av1 / encodeuse.v5), ou x264 lossless / x264 HQ animation en option.
      5. Copie bit-exacte des pistes audio, sous-titres PGS, chapitres et métadonnées,
         suivie d'une vérification complète par ffprobe avant publication atomique.

.EXAMPLE
    .\desentrelace-anime-ivtc.ps1 -DryRun
.EXAMPLE
    .\desentrelace-anime-ivtc.ps1 -SampleStart 300 -SampleSeconds 5
.EXAMPLE
    .\desentrelace-anime-ivtc.ps1
.EXAMPLE
    .\desentrelace-anime-ivtc.ps1 -Codec x264hq
#>
[CmdletBinding()]
param(
    [string]$InputPath = 'C:\Users\ben\Downloads\renomme\Time Drive',
    [string]$OutputDir,
    [ValidateSet('ffv1', 'x264lossless', 'x264hq')]
    [string]$Codec = 'ffv1',
    [ValidateSet('nnedi', 'estdif', 'bwdif')]
    [string]$PostDeint = 'nnedi',
    [ValidateSet('tff', 'bff')]
    [string]$FieldOrder = 'tff',
    [ValidateRange(5, 30)]
    [int]$CThresh = 12,
    [ValidateRange(20, 300)]
    [int]$CombPel = 80,
    [string]$NnediWeights = 'C:\Users\ben\AppData\Local\Programs\Python\Python313\Lib\site-packages\vapoursynth\plugins\qtgmc-legacy\nnedi3_weights.bin',
    [double]$SampleStart = 0,
    [double]$SampleSeconds = 0,
    [switch]$Force,
    [switch]$DryRun,
    [string]$FFmpeg = 'C:\ffmpeg\ffmpeg.exe',
    [string]$FFprobe = 'C:\ffmpeg\ffprobe.exe',
    [string]$WorkDir = 'C:\TMP\Gemini\DeinterlaceAnime'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$videoExtensions = @('.mkv', '.mp4', '.m2ts', '.ts', '.vob', '.mpg', '.mpeg', '.avi', '.mov')

foreach ($tool in $FFmpeg, $FFprobe) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw "Outil introuvable : $tool"
    }
}
if (-not (Test-Path -LiteralPath $InputPath)) {
    throw "Chemin source introuvable : $InputPath"
}

$logDir = Join-Path $WorkDir 'logs'
$sampleDir = Join-Path $WorkDir 'samples'
New-Item -ItemType Directory -Force -Path $logDir, $sampleDir | Out-Null
$runLog = Join-Path $logDir ('ivtc_anime_{0}.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    Write-Host $Message -ForegroundColor $Color
    Add-Content -LiteralPath $runLog -Value ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message) -Encoding UTF8
}

function ConvertTo-Fps {
    param([string]$Rate)
    if ($Rate -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -ne 0) {
        return [double]$Matches[1] / [double]$Matches[2]
    }
    return 0.0
}

function ConvertTo-FFmpegFilterPath {
    param([string]$Path)
    return ($Path -replace '\\', '/' -replace ':', '\:')
}

function Get-OptionalString {
    param($Obj, [string]$PropName)
    if ($null -ne $Obj -and $Obj.PSObject.Properties[$PropName]) {
        return [string]$Obj.$PropName
    }
    return ''
}

function Get-SourceProfile {
    param([string]$File)
    $raw = & $FFprobe -v error -show_entries 'stream=index,codec_type,codec_name,width,height,field_order,r_frame_rate,avg_frame_rate,pix_fmt,color_range,color_space,color_transfer,color_primaries,nb_read_packets:format=duration' -count_packets -of json $File 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "FFprobe a échoué sur $File : $($raw -join ' ')"
    }
    $data = ($raw -join "`n") | ConvertFrom-Json
    $vStreams = @($data.streams | Where-Object { $_.codec_type -eq 'video' })
    if (-not $vStreams) {
        throw "Aucun flux vidéo dans $File"
    }
    $v = $vStreams[0]
    $aCount = @($data.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
    $sCount = @($data.streams | Where-Object { $_.codec_type -eq 'subtitle' }).Count
    $fpsStr = Get-OptionalString $v 'r_frame_rate'
    $fps = ConvertTo-Fps $fpsStr
    $durStr = Get-OptionalString $data.format 'duration'
    $dur = if ($durStr) { [double]::Parse($durStr, $inv) } else { 0.0 }
    $pktStr = (Get-OptionalString $v 'nb_read_packets') -replace '[^\d]', ''
    $pkts = if ($pktStr) { [long]$pktStr } else { [long][math]::Round($dur * $fps) }

    [pscustomobject]@{
        Codec          = Get-OptionalString $v 'codec_name'
        Width          = [int](Get-OptionalString $v 'width')
        Height         = [int](Get-OptionalString $v 'height')
        PixFmt         = Get-OptionalString $v 'pix_fmt'
        FieldOrder     = Get-OptionalString $v 'field_order'
        FpsStr         = $fpsStr
        Fps            = $fps
        ColorRange     = Get-OptionalString $v 'color_range'
        ColorSpace     = Get-OptionalString $v 'color_space'
        ColorTransfer  = Get-OptionalString $v 'color_transfer'
        ColorPrimaries = Get-OptionalString $v 'color_primaries'
        Duration       = $dur
        VideoPackets   = $pkts
        AudioCount     = $aCount
        SubtitleCount  = $sCount
    }
}

function Get-OutputProbe {
    param([string]$File)
    $raw = & $FFprobe -v error -show_entries 'stream=index,codec_type,codec_name,width,height,field_order,r_frame_rate,avg_frame_rate,pix_fmt,color_range,color_space,color_transfer,color_primaries,nb_read_packets:format=duration' -count_packets -of json $File 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "FFprobe a échoué sur la sortie $File : $($raw -join ' ')"
    }
    $data = ($raw -join "`n") | ConvertFrom-Json
    $vStreams = @($data.streams | Where-Object { $_.codec_type -eq 'video' })
    if (-not $vStreams) {
        throw "Aucun flux vidéo dans la sortie $File"
    }
    $v = $vStreams[0]
    $durStr = Get-OptionalString $data.format 'duration'
    $pktStr = (Get-OptionalString $v 'nb_read_packets') -replace '[^\d]', ''

    [pscustomobject]@{
        Codec         = Get-OptionalString $v 'codec_name'
        Width         = [int](Get-OptionalString $v 'width')
        Height        = [int](Get-OptionalString $v 'height')
        FieldOrder    = Get-OptionalString $v 'field_order'
        RFrameRate    = Get-OptionalString $v 'r_frame_rate'
        AvgFrameRate  = Get-OptionalString $v 'avg_frame_rate'
        PixFmt        = Get-OptionalString $v 'pix_fmt'
        ColorSpace    = Get-OptionalString $v 'color_space'
        ColorPrim     = Get-OptionalString $v 'color_primaries'
        ColorTrc      = Get-OptionalString $v 'color_transfer'
        ColorRange    = Get-OptionalString $v 'color_range'
        Duration      = if ($durStr) { [double]::Parse($durStr, $inv) } else { 0.0 }
        VideoPackets  = if ($pktStr) { [long]$pktStr } else { 0L }
        AudioCount    = @($data.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
        SubtitleCount = @($data.streams | Where-Object { $_.codec_type -eq 'subtitle' }).Count
    }
}

function Build-AnimeIvtcFilter {
    param(
        $SourceInfo,
        [string]$EffectivePostDeint,
        [string]$Order,
        [int]$Ct,
        [int]$Cp,
        [string]$WeightsPath
    )

    $fm = "fieldmatch=order=${Order}:mode=pc_n_ub:combmatch=full:cthresh=${Ct}:combpel=${Cp}"
    $post = switch ($EffectivePostDeint) {
        'nnedi' {
            $nnediField = if ($Order -eq 'bff') { 'b' } else { 't' }
            $escapedWeights = ConvertTo-FFmpegFilterPath $WeightsPath
            "nnedi=weights='${escapedWeights}':field=${nnediField}:deint=interlaced:nsize=s32x6:nns=n64:qual=slow"
        }
        'estdif' {
            "estdif=mode=frame:parity=${Order}:deint=interlaced"
        }
        'bwdif' {
            "bwdif=mode=send_frame:parity=${Order}:deint=interlaced"
        }
    }
    $dec = 'decimate=cycle=5:dupthresh=1.1:scthresh=15'

    $isHd = $SourceInfo.Height -ge 720
    $prim = if ($SourceInfo.ColorPrimaries -and $SourceInfo.ColorPrimaries -ne 'unknown') { $SourceInfo.ColorPrimaries } elseif ($isHd) { 'bt709' } else { 'smpte170m' }
    $trc  = if ($SourceInfo.ColorTransfer  -and $SourceInfo.ColorTransfer  -ne 'unknown') { $SourceInfo.ColorTransfer  } elseif ($isHd) { 'bt709' } else { 'smpte170m' }
    $cs   = if ($SourceInfo.ColorSpace     -and $SourceInfo.ColorSpace     -ne 'unknown') { $SourceInfo.ColorSpace     } elseif ($isHd) { 'bt709' } else { 'smpte170m' }
    $rng  = if ($SourceInfo.ColorRange     -and $SourceInfo.ColorRange     -ne 'unknown') { $SourceInfo.ColorRange     } else { 'tv' }

    $tags = "setfield=prog,setparams=field_mode=prog:color_primaries=${prim}:color_trc=${trc}:colorspace=${cs}:range=${rng}"
    return "$fm,$post,$dec,$tags"
}

function Get-CodecArgs {
    param([string]$CodecName)
    switch ($CodecName) {
        'ffv1' {
            return @('-c:v', 'ffv1', '-level', '3', '-coder', '1', '-context', '1', '-g', '1', '-slices', '24', '-slicecrc', '1', '-pix_fmt', 'yuv420p')
        }
        'x264lossless' {
            return @('-c:v', 'libx264', '-preset', 'fast', '-qp', '0', '-g', '24', '-pix_fmt', 'yuv420p')
        }
        'x264hq' {
            return @('-c:v', 'libx264', '-preset', 'slow', '-crf', '10', '-tune', 'animation', '-g', '48', '-pix_fmt', 'yuv420p')
        }
    }
}

# ---------- Collecte des fichiers ----------
$item = Get-Item -LiteralPath $InputPath
$files = if ($item.PSIsContainer) {
    Get-ChildItem -LiteralPath $item.FullName -File |
        Where-Object { $videoExtensions -contains $_.Extension.ToLowerInvariant() } |
        Sort-Object Name
} else {
    @($item)
}
if (-not $files) {
    throw "Aucune vidéo trouvée dans $InputPath"
}

if (-not $OutputDir) {
    $baseDir = if ($item.PSIsContainer) { $item.FullName } else { $item.DirectoryName }
    $OutputDir = Join-Path $baseDir '_desentrelace_ivtc'
}

$isSample = $SampleSeconds -gt 0
$targetDir = if ($isSample) { $sampleDir } else { $OutputDir }
if (-not $DryRun) {
    New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
}

$effectivePostDeint = $PostDeint
if ($effectivePostDeint -eq 'nnedi' -and -not (Test-Path -LiteralPath $NnediWeights -PathType Leaf)) {
    Write-Log "AVERTISSEMENT : poids NNEDI introuvables ($NnediWeights). Repli automatique sur estdif." 'Yellow'
    $effectivePostDeint = 'estdif'
}

# ---------- Contrôle d'espace disque ----------
if (-not $DryRun -and -not $isSample) {
    $perFileGB = switch ($Codec) {
        'ffv1'         { 25 }
        'x264lossless' { 20 }
        'x264hq'       { 5 }
    }
    $requiredBytes = [int64]$perFileGB * 1GB * @($files).Count
    $rootPath = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($targetDir))
    $driveName = $rootPath.TrimEnd('\').TrimEnd(':')
    $psDrive = Get-PSDrive -Name $driveName -ErrorAction SilentlyContinue
    if ($psDrive -and $psDrive.Free -lt $requiredBytes) {
        $freeGB = [math]::Round($psDrive.Free / 1GB, 1)
        $reqGB = [math]::Round($requiredBytes / 1GB, 1)
        throw "Espace disque insuffisant sur ${driveName}: ($freeGB Go libres, $reqGB Go requis pour $($files.Count) fichier(s) en $Codec)."
    }
}

Write-Log "Journal : $runLog" 'DarkGray'
Write-Log "Mode : IVTC anime 3:2 ($FieldOrder) | Post-deint : $effectivePostDeint | Codec : $Codec" 'Cyan'
if ($DryRun) {
    Write-Log 'Mode DryRun actif : aucun encodage ne sera lancé.' 'Yellow'
}

$failures = 0

foreach ($f in $files) {
    Write-Log ''
    Write-Log "=== $($f.Name)" 'Cyan'
    try {
        $src = Get-SourceProfile $f.FullName
        Write-Log ('Source : {0} {1}x{2} {3}  {4:N3} fps ({5})  field_order={6}  durée {7:N1} s  paquets={8}  audio={9}  sous-titres={10}' -f `
                $src.Codec, $src.Width, $src.Height, $src.PixFmt, $src.Fps, $src.FpsStr, $src.FieldOrder, $src.Duration, $src.VideoPackets, $src.AudioCount, $src.SubtitleCount)

        if ($src.Fps -gt 0 -and [math]::Abs($src.Fps - 29.97) -gt 0.1) {
            Write-Log ("AVERTISSEMENT : cadence source ({0:N3} fps) inhabituelle pour un IVTC 29.97->23.976." -f $src.Fps) 'Yellow'
        }

        $vf = Build-AnimeIvtcFilter -SourceInfo $src -EffectivePostDeint $effectivePostDeint -Order $FieldOrder -Ct $CThresh -Cp $CombPel -WeightsPath $NnediWeights
        $suffix = if ($isSample) { '.sample_{0}s_{1}s' -f $SampleStart.ToString($inv), $SampleSeconds.ToString($inv) } else { '' }
        $finalOut = Join-Path $targetDir ($f.BaseName + $suffix + '.mkv')
        $partial = Join-Path $targetDir ($f.BaseName + $suffix + '.partial.mkv')

        if ((Test-Path -LiteralPath $finalOut) -and -not $Force -and -not $DryRun) {
            Write-Log "Déjà présent, ignoré (utiliser -Force pour écraser) : $finalOut" 'Yellow'
            continue
        }

        $ffArgs = @('-hide_banner', '-nostdin', '-y', '-loglevel', 'warning', '-stats')
        if ($isSample) {
            $ffArgs += @('-ss', $SampleStart.ToString($inv))
        }
        $ffArgs += @('-i', $f.FullName)
        if ($isSample) {
            $ffArgs += @('-t', $SampleSeconds.ToString($inv))
        }
        $ffArgs += @('-map', '0:v:0', '-map', '0:a?', '-map', '0:s?', '-map', '0:t?', '-map_chapters', '0', '-map_metadata', '0',
            '-vf', $vf, '-fps_mode', 'passthrough')
        $ffArgs += Get-CodecArgs $Codec
        $ffArgs += @('-c:a', 'copy', '-c:s', 'copy', '-c:t', 'copy', '-max_muxing_queue_size', '4096', '-f', 'matroska', $partial)

        Write-Log "Filtre : $vf" 'DarkGray'
        Write-Log "Sortie : $finalOut" 'DarkGray'
        Add-Content -LiteralPath $runLog -Value ('ffmpeg ' + (($ffArgs | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')) -Encoding UTF8

        if ($DryRun) {
            Write-Log ('[DryRun] ffmpeg ' + (($ffArgs | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')) 'DarkCyan'
            continue
        }

        $sw = [Diagnostics.Stopwatch]::StartNew()
        & $FFmpeg @ffArgs
        if ($LASTEXITCODE -ne 0) {
            throw "FFmpeg a échoué (code $LASTEXITCODE), fichier partiel conservé : $partial"
        }
        $sw.Stop()

        if (-not (Test-Path -LiteralPath $partial -PathType Leaf)) {
            throw "Fichier partiel absent après encodage : $partial"
        }
        $partialFile = Get-Item -LiteralPath $partial
        if ($partialFile.Length -le 0) {
            throw "Fichier partiel vide : $partial"
        }

        # ---------- Vérification d'intégrité post-encodage ----------
        $outInfo = Get-OutputProbe $partial
        if ($outInfo.RFrameRate -ne '24000/1001') {
            throw "Cadence de sortie invalide ($($outInfo.RFrameRate), attendu 24000/1001). Partiel conservé : $partial"
        }
        if ($outInfo.FieldOrder -ne 'progressive') {
            throw "field_order invalide ($($outInfo.FieldOrder), attendu progressive). Partiel conservé : $partial"
        }
        if ($outInfo.AudioCount -ne $src.AudioCount) {
            throw "Nombre de pistes audio divergent (source $($src.AudioCount) -> sortie $($outInfo.AudioCount)). Partiel conservé : $partial"
        }
        if ($outInfo.SubtitleCount -ne $src.SubtitleCount) {
            throw "Nombre de pistes sous-titres divergent (source $($src.SubtitleCount) -> sortie $($outInfo.SubtitleCount)). Partiel conservé : $partial"
        }

        $expectedDuration = if ($isSample) { [math]::Min($SampleSeconds, [math]::Max(0, $src.Duration - $SampleStart)) } else { $src.Duration }
        $videoDur = $outInfo.VideoPackets / (24000.0 / 1001.0)
        if ($expectedDuration -gt 0 -and [math]::Abs($videoDur - $expectedDuration) -gt 2.0) {
            throw ("Durée vidéo de sortie incohérente (attendue {0:N2} s, obtenue {1:N2} s). Partiel conservé : {2}" -f $expectedDuration, $videoDur, $partial)
        }
        if (-not $isSample -and $expectedDuration -gt 0 -and [math]::Abs($outInfo.Duration - $expectedDuration) -gt 2.0) {
            throw ("Durée conteneur de sortie incohérente (attendue {0:N2} s, obtenue {1:N2} s). Partiel conservé : {2}" -f $expectedDuration, $outInfo.Duration, $partial)
        }

        $srcFramesRef = if ($isSample) { [math]::Round($expectedDuration * $src.Fps) } else { $src.VideoPackets }
        $expectedFrames = [math]::Round($srcFramesRef * 0.8)
        $tolerance = if ($isSample) { [math]::Max(5, $expectedFrames * 0.015) } else { [math]::Max(5, $expectedFrames * 0.005) }
        if ([math]::Abs($outInfo.VideoPackets - $expectedFrames) -gt $tolerance) {
            throw ("Nombre d'images incohérent (attendu ~{0}, obtenu {1}, tolérance {2:N0}). Partiel conservé : {3}" -f $expectedFrames, $outInfo.VideoPackets, $tolerance, $partial)
        }

        if ($Force -and (Test-Path -LiteralPath $finalOut)) {
            Remove-Item -LiteralPath $finalOut -Force
        }
        Move-Item -LiteralPath $partial -Destination $finalOut

        $finalSizeGB = (Get-Item -LiteralPath $finalOut).Length / 1GB
        $avgFps = if ($sw.Elapsed.TotalSeconds -gt 0) { $outInfo.VideoPackets / $sw.Elapsed.TotalSeconds } else { 0 }
        Write-Log ('OK : {0} | {1} images ({2}, {3}) | {4:N2} s | {5:N2} Go | {6:hh\:mm\:ss} ({7:N1} fps)' -f `
                $finalOut, $outInfo.VideoPackets, $outInfo.RFrameRate, $outInfo.FieldOrder, $outInfo.Duration, $finalSizeGB, $sw.Elapsed, $avgFps) 'Green'
    } catch {
        $failures++
        Write-Log "ERREUR : $($_.Exception.Message)" 'Red'
    }
}

Write-Log ''
Write-Log ("Terminé : {0} fichier(s), {1} échec(s). Journal : {2}" -f @($files).Count, $failures, $runLog) $(if ($failures) { 'Red' } else { 'Green' })
exit [int]($failures -gt 0)
