param(
    [string[]]$Extensions = @('*.mkv', '*.mp4', '*.avi', '*.mov')
)

function Get-TrueFieldOrder {
    param([string]$FilePath)
    
    $ffmpegOutput = & ffmpeg -ss 00:02:00 -i $FilePath -filter:v idet -frames:v 1000 -an -f null - 2>&1
    $multiFrameLine = $ffmpegOutput | Where-Object { $_ -match "Multi frame detection" } | Select-Object -Last 1
    
    if ($multiFrameLine -match "TFF:\s*(\d+).*BFF:\s*(\d+).*Progressive:\s*(\d+).*Undetermined:\s*(\d+)") {
        $tff = [int]$matches[1]
        $bff = [int]$matches[2]
        $prog = [int]$matches[3]
        $undet = [int]$matches[4]
        
        Write-Host " [TFF:$tff BFF:$bff PROG:$prog UNDET:$undet]" -ForegroundColor DarkGray -NoNewline
        
        if ($undet -gt ($tff + $bff + $prog)) { return "undetermined (too static)" }
        if ($prog -ge $tff -and $prog -ge $bff) { return "progressive (analyzed)" }
        if ($tff -gt $bff -and $tff -gt $prog) { return "tff (analyzed)" }
        if ($bff -gt $tff -and $bff -gt $prog) { return "bff (analyzed)" }
    }
    
    return "undetermined (parsing failed)"
}

# Remplacement de l'interface graphique (source de blocage) par une entrée standard
$TargetFolder = Read-Host "Chemin absolu du dossier vidéo"

if (-not (Test-Path $TargetFolder)) {
    Write-Error "Dossier introuvable."
    exit
}

Write-Host "Analyse du dossier : $TargetFolder" -ForegroundColor Cyan

$Files = Get-ChildItem -Path $TargetFolder -Include $Extensions -Recurse -File
if ($Files.Count -eq 0) {
    Write-Warning "Aucun fichier vidéo trouvé dans $TargetFolder."
    exit
}

$Files | ForEach-Object {
    $filePath = $_.FullName
    Write-Host "Scan : $($_.Name)" -NoNewline
    
    $probeRaw = & ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,field_order,r_frame_rate,height -of json $filePath
    $probe = $probeRaw | ConvertFrom-Json
    $stream = $probe.streams[0]

    $fps = $stream.r_frame_rate
    if ($fps -match '/') {
        $parts = $fps -split '/'
        if ($parts.Count -eq 2 -and [int]$parts[1] -ne 0) {
            $fps = [math]::Round([double]$parts[0] / [double]$parts[1], 3)
        }
    }

    $metadataFieldOrder = $stream.field_order

    if ([string]::IsNullOrWhiteSpace($metadataFieldOrder) -or $metadataFieldOrder -eq "unknown" -or $metadataFieldOrder -eq "progressive") {
        Write-Host " -> Metadata imprécise, lancement idet..." -ForegroundColor DarkGray -NoNewline
        $finalFieldOrder = Get-TrueFieldOrder -FilePath $filePath
    } else {
        $finalFieldOrder = "$metadataFieldOrder (metadata)"
    }
    
    Write-Host " -> $finalFieldOrder" -ForegroundColor Green

    [PSCustomObject]@{
        FileName   = $_.Name
        Resolution = if ($stream.height) { "$($stream.height)p" } else { "N/A" }
        Codec      = if ($stream.codec_name) { $stream.codec_name } else { "N/A" }
        FieldOrder = $finalFieldOrder
        FPS        = $fps
        Path       = $_.DirectoryName
    }
} | Out-GridView -Title "Validation de l'analyse ($TargetFolder)" -PassThru | 
    Export-Csv -Path (Join-Path $TargetFolder "Video_Scan_Report.csv") -NoTypeInformation -Encoding UTF8