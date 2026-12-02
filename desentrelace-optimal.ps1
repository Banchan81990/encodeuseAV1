#Requires -Version 7.0
<#
.SYNOPSIS
    Désentrelacement FFmpeg adaptatif : analyse idet de toute la vidéo puis choix du traitement optimal.

.DESCRIPTION
    1. Analyse complète avec idet (rapide, décodage seul) et lecture des métadonnées FFprobe.
    2. Choix automatique du mode :
         Film     : source progressive marquée entrelacée (DVD PAL 2:2, hybride).
                    fieldmatch reconstruit les images (corrige aussi les décalages de phase),
                    puis bwdif ne traite QUE les images encore peignées.
                    Les images propres ressortent identiques au bit près (aucune perte de résolution).
         Telecine : NTSC 3:2 (29.97 -> 23.976) : fieldmatch + bwdif résiduel + decimate.
         Video    : vrai entrelacé : bwdif en double cadence (50p/59.94p), ou -SameRate pour 25p/29.97p.
    3. Encodage vidéo qualité (x265 10 bits par défaut), copie sans perte de l'audio,
       des sous-titres, chapitres et pièces jointes.
    4. Vérification du nombre d'images produit avant publication (sinon le .partial est conservé).

.EXAMPLE
    .\desentrelace-optimal.ps1 -AnalyseOnly
.EXAMPLE
    .\desentrelace-optimal.ps1 -SampleStart 1500 -SampleSeconds 60
.EXAMPLE
    .\desentrelace-optimal.ps1 -Encoder ffv1      # intermédiaire sans perte avant upscale
#>
[CmdletBinding()]
param(
    [string]$InputPath = 'C:\Users\ben\Downloads\renomme\Time Drive',
    [string]$OutputDir,
    [ValidateSet('Auto', 'Film', 'Telecine', 'Video')]
    [string]$Mode = 'Auto',
    [ValidateSet('x265', 'nvenc', 'x264', 'ffv1')]
    [string]$Encoder = 'x265',
    # CRF (x264/x265) ou CQ (NVENC). -1 = valeur par défaut de l'encodeur.
    [ValidateRange(-1, 51)]
    [int]$Quality = -1,
    [ValidateSet('ultrafast', 'superfast', 'veryfast', 'faster', 'fast', 'medium', 'slow', 'slower', 'veryslow')]
    [string]$Preset = 'slow',
    [switch]$SameRate,
    [switch]$AnalyseOnly,
    [double]$SampleStart = 0,
    [double]$SampleSeconds = 0,
    [string]$FFmpeg = 'C:\ffmpeg\ffmpeg.exe',
    [string]$FFprobe = 'C:\ffmpeg\ffprobe.exe',
    [string]$WorkDir = 'C:\TMP\Gemini\Deinterlace'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$videoExtensions = @('.mkv', '.mp4', '.m4v', '.avi', '.mpg', '.mpeg', '.vob', '.ts', '.m2ts', '.mov', '.wmv')

foreach ($tool in $FFmpeg, $FFprobe) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { throw "Introuvable : $tool" }
}
$logDir = Join-Path $WorkDir 'logs'
$sampleDir = Join-Path $WorkDir 'samples'
New-Item -ItemType Directory -Force -Path $logDir, $sampleDir | Out-Null
$runLog = Join-Path $logDir ('desentrelace_{0}.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    Write-Host $Message -ForegroundColor $Color
    Add-Content -LiteralPath $runLog -Value ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message)
}

function ConvertTo-Fps([string]$Rate) {
    if ($Rate -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -ne 0) { return [double]$Matches[1] / [double]$Matches[2] }
    return 0.0
}

function Get-VideoInfo([string]$File) {
    $json = & $FFprobe -v error -select_streams v:0 `
        -show_entries 'stream=codec_name,width,height,field_order,r_frame_rate,sample_aspect_ratio,color_space,color_primaries,color_transfer:format=duration' `
        -of json $File 2>$null
    if ($LASTEXITCODE -ne 0) { throw "FFprobe a échoué sur $File" }
    $data = ($json -join "`n") | ConvertFrom-Json
    if (-not $data.streams) { throw "Aucun flux vidéo dans $File" }
    $s = $data.streams[0]
    $get = { param($o, $n) if ($o.PSObject.Properties[$n]) { [string]$o.$n } else { '' } }
    [pscustomobject]@{
        Codec      = & $get $s 'codec_name'
        Width      = [int](& $get $s 'width')
        Height     = [int](& $get $s 'height')
        FieldOrder = & $get $s 'field_order'
        Fps        = ConvertTo-Fps (& $get $s 'r_frame_rate')
        Sar        = & $get $s 'sample_aspect_ratio'
        ColorSpace = & $get $s 'color_space'
        Duration   = [double]::Parse((& $get $data.format 'duration'), $inv)
    }
}

function Get-IdetStats([string]$File) {
    # idet seul : ne jamais le chaîner derrière fieldmatch (crash 0xC0000005 constaté sur certains builds).
    $out = & $FFmpeg -hide_banner -nostdin -nostats -i $File -map 0:v:0 -an -sn -dn -vf idet -f null - 2>&1 |
        ForEach-Object { "$_" }
    $out | Set-Content -LiteralPath (Join-Path $logDir ('idet_{0}.txt' -f [IO.Path]::GetFileNameWithoutExtension($File)))
    $multi = $out | Select-String 'Multi frame detection: TFF:\s*(\d+)\s+BFF:\s*(\d+)\s+Progressive:\s*(\d+)\s+Undetermined:\s*(\d+)' | Select-Object -Last 1
    $rep = $out | Select-String 'Repeated Fields: Neither:\s*(\d+)\s+Top:\s*(\d+)\s+Bottom:\s*(\d+)' | Select-Object -Last 1
    if (-not $multi -or -not $rep) { throw "Analyse idet impossible pour $File" }
    $m = $multi.Matches[0].Groups; $r = $rep.Matches[0].Groups
    [pscustomobject]@{
        Tff = [long]$m[1].Value; Bff = [long]$m[2].Value; Progressive = [long]$m[3].Value; Undetermined = [long]$m[4].Value
        RepNeither = [long]$r[1].Value; RepTop = [long]$r[2].Value; RepBottom = [long]$r[3].Value
        Frames = [long]$r[1].Value + [long]$r[2].Value + [long]$r[3].Value
    }
}

function Get-VideoPacketCount([string]$File) {
    $n = & $FFprobe -v error -select_streams v:0 -count_packets -show_entries stream=nb_read_packets -of csv=p=0 $File 2>$null
    return [long](($n | Select-Object -First 1) -replace '[^\d]', '')
}

function Get-EncoderArgs([string]$Name, [int]$Q, [string]$Pre) {
    switch ($Name) {
        'x265' {
            if ($Q -lt 0) { $Q = 16 }
            # 10 bits : évite le banding sur les dégradés ; réglages orientés grain argentique.
            return @('-c:v', 'libx265', '-preset', $Pre, '-crf', "$Q", '-pix_fmt', 'yuv420p10le', '-profile:v', 'main10',
                '-x265-params', 'aq-mode=3:aq-strength=0.9:psy-rd=2.0:psy-rdoq=1.5:rdoq-level=2:deblock=-1,-1:no-sao=1:bframes=8:rc-lookahead=60:log-level=error')
        }
        'nvenc' {
            if ($Q -lt 0) { $Q = 18 }
            return @('-c:v', 'hevc_nvenc', '-preset', 'p7', '-tune', 'hq', '-rc', 'vbr', '-cq', "$Q", '-b:v', '0',
                '-spatial-aq', '1', '-temporal-aq', '1', '-rc-lookahead', '32', '-bf', '4', '-b_ref_mode', 'middle',
                '-pix_fmt', 'p010le', '-profile:v', 'main10')
        }
        'x264' {
            if ($Q -lt 0) { $Q = 16 }
            return @('-c:v', 'libx264', '-preset', $Pre, '-crf', "$Q", '-tune', 'film', '-pix_fmt', 'yuv420p')
        }
        'ffv1' {
            return @('-c:v', 'ffv1', '-level', '3', '-g', '1', '-slices', '24', '-slicecrc', '1', '-pix_fmt', 'yuv420p')
        }
    }
}

# ---------- Collecte ----------
if (-not (Test-Path -LiteralPath $InputPath)) { throw "Chemin introuvable : $InputPath" }
$item = Get-Item -LiteralPath $InputPath
$files = if ($item.PSIsContainer) {
    Get-ChildItem -LiteralPath $item.FullName -File | Where-Object { $videoExtensions -contains $_.Extension.ToLowerInvariant() }
} else { @($item) }
if (-not $files) { throw "Aucune vidéo trouvée dans $InputPath" }
if (-not $OutputDir) {
    $base = if ($item.PSIsContainer) { $item.FullName } else { $item.DirectoryName }
    $OutputDir = Join-Path $base '_desentrelace'
}
$isSample = $SampleSeconds -gt 0
$targetDir = if ($isSample) { $sampleDir } else { $OutputDir }
if (-not $AnalyseOnly) { New-Item -ItemType Directory -Force -Path $targetDir | Out-Null }

Write-Log "Journal : $runLog" 'DarkGray'
$failures = 0

foreach ($f in $files) {
    Write-Log ''
    Write-Log "=== $($f.Name)" 'Cyan'
    try {
        $info = Get-VideoInfo $f.FullName
        Write-Log ('Source : {0} {1}x{2} SAR {3}  {4:N3} fps  field_order={5}  durée {6:N0} s' -f `
                $info.Codec, $info.Width, $info.Height, $info.Sar, $info.Fps, $info.FieldOrder, $info.Duration)

        Write-Log 'Analyse idet de la vidéo complète...' 'DarkGray'
        $st = Get-IdetStats $f.FullName
        $known = [math]::Max(1, $st.Tff + $st.Bff + $st.Progressive)
        $interRatio = ($st.Tff + $st.Bff) / $known
        $repRatio = ($st.RepTop + $st.RepBottom) / [math]::Max(1, $st.Frames)
        Write-Log ('idet : {0} images | progressives {1} | TFF {2} | BFF {3} | indéterminées {4} | champs répétés {5:P2}' -f `
                $st.Frames, $st.Progressive, $st.Tff, $st.Bff, $st.Undetermined, $repRatio)
        Write-Log ('Taux d''images réellement entrelacées : {0:P3}' -f $interRatio)

        # ---------- Décision ----------
        $chosen = $Mode
        if ($chosen -eq 'Auto') {
            $isNtsc = [math]::Abs($info.Fps - 29.97) -lt 0.05
            if ($isNtsc -and $repRatio -ge 0.10) { $chosen = 'Telecine' }
            elseif ($interRatio -ge 0.50) { $chosen = 'Video' }
            else { $chosen = 'Film' }
        }
        # Parité : si l'entrelacement réel est négligeable, le drapeau du flux est plus fiable
        # que quelques faux positifs idet (noirs, bruit, fondus).
        $parity = 'tff'
        if ($interRatio -ge 0.05 -and ($st.Tff + $st.Bff) -gt 0) {
            $parity = if ($st.Bff -gt $st.Tff) { 'bff' } else { 'tff' }
        } elseif ($info.FieldOrder -in 'bb', 'bt') { $parity = 'bff' }

        $filter = switch ($chosen) {
            'Film' { "fieldmatch=order=${parity}:mode=pc_n:combmatch=full,bwdif=mode=send_frame:parity=${parity}:deint=interlaced,setfield=prog" }
            'Telecine' { "fieldmatch=order=${parity}:mode=pc_n:combmatch=full,bwdif=mode=send_frame:parity=${parity}:deint=interlaced,decimate,setfield=prog" }
            'Video' {
                $bm = if ($SameRate) { 'send_frame' } else { 'send_field' }
                "bwdif=mode=${bm}:parity=${parity}:deint=all,setfield=prog"
            }
        }
        $expectedFactor = switch ($chosen) { 'Film' { 1.0 } 'Telecine' { 0.8 } 'Video' { if ($SameRate) { 1.0 } else { 2.0 } } }
        $explain = switch ($chosen) {
            'Film' { 'progressif marqué entrelacé -> reconstruction des images, désentrelacement résiduel seulement (images propres intactes)' }
            'Telecine' { 'télécinéma 3:2 -> IVTC (fieldmatch + decimate)' }
            'Video' { if ($SameRate) { 'vrai entrelacé -> bwdif cadence simple' } else { 'vrai entrelacé -> bwdif double cadence (mouvement fluide)' } }
        }
        Write-Log "Mode retenu : $chosen ($explain), parité $parity" 'Green'
        if ($chosen -eq 'Film' -and $interRatio -ge 0.05) {
            Write-Log 'Source hybride : les passages entrelacés seront traités par bwdif image par image.' 'Yellow'
        }
        if ($chosen -eq 'Video') {
            Write-Log 'Astuce : pour du vrai entrelacé, QTGMC (waifu2x-qtgmc-nvidia.ps1) reste supérieur à bwdif.' 'DarkYellow'
        }
        Write-Log "Filtre : $filter" 'DarkGray'
        if ($AnalyseOnly) { continue }

        # ---------- Encodage ----------
        $suffix = if ($isSample) { '.sample_{0}s_{1}s' -f $SampleStart, $SampleSeconds } else { '' }
        $finalOut = Join-Path $targetDir ($f.BaseName + $suffix + '.mkv')
        if (Test-Path -LiteralPath $finalOut) { Write-Log "Déjà présent, ignoré : $finalOut" 'Yellow'; continue }
        $partial = Join-Path $targetDir ($f.BaseName + $suffix + '.partial.mkv')

        $vf = $filter
        if (-not $info.ColorSpace -or $info.ColorSpace -eq 'unknown') {
            # Sources SD sans balises : BT.601 (PAL 625 lignes / NTSC 525 lignes).
            # setparams balise les images elles-mêmes : fiable quel que soit l'encodeur.
            if ($info.Height -eq 576) { $vf += ',setparams=color_primaries=bt470bg:color_trc=smpte170m:colorspace=bt470bg:range=tv' }
            elseif ($info.Height -eq 480 -or $info.Height -eq 486) { $vf += ',setparams=color_primaries=smpte170m:color_trc=smpte170m:colorspace=smpte170m:range=tv' }
        }

        $ffArgs = @('-hide_banner', '-nostdin', '-y', '-loglevel', 'warning', '-stats')
        if ($isSample) { $ffArgs += @('-ss', $SampleStart.ToString($inv)) }
        $ffArgs += @('-i', $f.FullName)
        if ($isSample) { $ffArgs += @('-t', $SampleSeconds.ToString($inv)) }
        $ffArgs += @('-map', '0:v:0', '-map', '0:a?', '-map', '0:s?', '-map', '0:t?', '-map_chapters', '0', '-map_metadata', '0',
            '-vf', $vf, '-fps_mode', 'passthrough')
        $ffArgs += Get-EncoderArgs $Encoder $Quality $Preset
        $ffArgs += @('-c:a', 'copy', '-c:s', 'copy', '-c:t', 'copy', '-max_muxing_queue_size', '4096', '-f', 'matroska', $partial)

        Write-Log "Encodage $Encoder -> $finalOut" 'Cyan'
        Add-Content -LiteralPath $runLog -Value ('ffmpeg ' + ($ffArgs -join ' '))
        $sw = [Diagnostics.Stopwatch]::StartNew()
        & $FFmpeg @ffArgs
        if ($LASTEXITCODE -ne 0) { throw "FFmpeg a échoué (code $LASTEXITCODE), fichier partiel conservé : $partial" }
        $sw.Stop()

        # ---------- Vérification ----------
        $outFrames = Get-VideoPacketCount $partial
        $srcFrames = if ($isSample) { [math]::Round($SampleSeconds * $info.Fps) } else { $st.Frames }
        $expected = [math]::Round($srcFrames * $expectedFactor)
        $tolerance = if ($isSample -or $chosen -eq 'Telecine') { [math]::Max(3, $expected * 0.01) } else { 2 }
        Write-Log ('Images : source {0} -> sortie {1} (attendu {2})  en {3:hh\:mm\:ss}' -f $srcFrames, $outFrames, $expected, $sw.Elapsed)
        if ([math]::Abs($outFrames - $expected) -gt $tolerance) {
            throw "Nombre d'images incohérent, fichier partiel conservé pour diagnostic : $partial"
        }
        Move-Item -LiteralPath $partial -Destination $finalOut
        Write-Log "OK : $finalOut" 'Green'
    } catch {
        $failures++
        Write-Log "ERREUR : $($_.Exception.Message)" 'Red'
    }
}

Write-Log ''
Write-Log ("Terminé : {0} fichier(s), {1} échec(s). Journal : {2}" -f @($files).Count, $failures, $runLog) $(if ($failures) { 'Red' } else { 'Green' })
exit [int]($failures -gt 0)
