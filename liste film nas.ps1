#Requires -Version 7.0
<#
.SYNOPSIS
Inventaire video Excel avec metadonnees techniques et informations cinema TMDb.
.DESCRIPTION
La date correspond a LastWriteTime. L'annee est l'annee de sortie TMDb.
Acteurs : cinq premiers noms du casting. Cache Classement_films en lecture seule.
Les recherches en ligne exigent un titre et une annee concordants, ou un tmdbid explicite.
Les fichiers de series restent dans l'inventaire technique, sans association a un film.
Cache JSON local : seuls les fichiers nouveaux ou modifies sont sondes.
CacheOnly exporte sans acces au NAS ; UpdatePath limite la decouverte aux chemins indiques.
.EXAMPLE
& '.\liste film nas.ps1' -TargetDir 'Y:\Movies' -OutputXlsxPath 'C:\ffmpeg\inventaire_films.xlsx'
.EXAMPLE
& '.\liste film nas.ps1' -TargetDir 'Y:\Movies' -Offline -OutputCsvPath 'C:\ffmpeg\inventaire_films.csv'
.EXAMPLE
& '.\liste film nas.ps1' -ExcludeSeries -CacheOnly
.EXAMPLE
& '.\liste film nas.ps1' -ExcludeSeries -UpdatePath 'Y:\Movies\films\99_a_trier'
#>

[CmdletBinding()]
param(
    [Parameter()]
    [string]$TargetDir = 'Y:\Movies',

    [Parameter()]
    [string]$FfprobePath = 'ffprobe.exe',

    [Parameter()]
    [string]$OutputCsvPath,

    [Parameter()]
    [string]$OutputXlsxPath,

    [Parameter()]
    [ValidateRange(1, 3600)]
    [int]$ProbeTimeoutSeconds = 60,

    [Parameter()]
    [string]$TmdbCachePath = (Join-Path $PSScriptRoot 'tmdb_cache.json'),

    [Parameter()]
    [switch]$Offline,

    [Parameter()]
    [switch]$ExcludeSeries,

    [Parameter()]
    [string]$InventoryCachePath = (Join-Path $PSScriptRoot 'inventaire_films_cache.json'),

    [Parameter()]
    [switch]$CacheOnly,

    [Parameter()]
    [string[]]$UpdatePath = @(),

    [Parameter()]
    [switch]$RebuildCache,

    [Parameter()]
    [switch]$RefreshCinema,

    [Parameter()]
    [ValidateRange(1, 32)]
    [int]$ThrottleLimit = 4
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ErrorLogPath = $null
$cacheMutex = $null

trap [System.Management.Automation.PipelineStoppedException] {
    Write-Host ''
    Write-Host 'Interruption détectée. L''inventaire est peut-être incomplet.' -ForegroundColor Yellow
    exit 130
}

function Format-ReadableSize {
    param(
        [Parameter(Mandatory = $true)]
        [UInt64] $Bytes
    )

    $units = @('B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB')
    $value = [double] $Bytes
    $unitIndex = 0

    while ($value -ge 1024 -and $unitIndex -lt ($units.Count - 1)) {
        $value = $value / 1024
        $unitIndex++
    }

    if ($unitIndex -eq 0) {
        return ('{0}{1}' -f [UInt64] $value, $units[$unitIndex])
    }

    if ([math]::Abs($value - [math]::Round($value)) -lt 0.05) {
        return ('{0}{1}' -f [math]::Round($value), $units[$unitIndex])
    }

    if ($value -ge 10) {
        return ('{0:0.#}{1}' -f $value, $units[$unitIndex])
    }

    return ('{0:0.0}{1}' -f $value, $units[$unitIndex])
}

function Resolve-FfprobeExecutable {
    param(
        [Parameter(Mandatory = $true)]
        [string] $CommandPath
    )

    $expandedPath = [Environment]::ExpandEnvironmentVariables($CommandPath)

    if ([string]::IsNullOrWhiteSpace($expandedPath)) {
        throw 'Le chemin ffprobe est vide.'
    }

    if ([System.IO.Path]::IsPathRooted($expandedPath) -or
        $expandedPath.StartsWith('.\') -or
        $expandedPath.StartsWith('..\')) {

        if (-not (Test-Path -LiteralPath $expandedPath -PathType Leaf)) {
            throw ("ffprobe est introuvable : {0}" -f $expandedPath)
        }

        return (Resolve-Path -LiteralPath $expandedPath).ProviderPath
    }

    $commandInfo = Get-Command -Name $expandedPath -CommandType Application -ErrorAction Stop | Select-Object -First 1
    return $commandInfo.Source
}

function Get-VideoMetadata {
    param(
        [Parameter(Mandatory = $true)]
        [string] $ExecutablePath,

        [Parameter(Mandatory = $true)]
        [string] $FilePath,

        [int] $TimeoutSeconds = 60
    )

    $ffprobeArguments = @(
        '-v', 'error'
        '-show_entries', 'format=duration,bit_rate'
        '-show_entries', 'stream=codec_name,codec_type,width,height'
        '-show_entries', 'stream_tags=language'
        '-show_entries', 'stream_disposition=attached_pic'
        '-of', 'json'
        $FilePath
    )

    $commandText = '"' + $ExecutablePath + '" ' + (($ffprobeArguments | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $process = [System.Diagnostics.Process]::new()
    $outputText = ''
    $errorText = ''
    $exitCode = $null
    try {
        $process.StartInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $process.StartInfo.FileName = $ExecutablePath
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.CreateNoWindow = $true
        $process.StartInfo.RedirectStandardOutput = $true
        $process.StartInfo.RedirectStandardError = $true
        $process.StartInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $process.StartInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        foreach ($argument in $ffprobeArguments) { $process.StartInfo.ArgumentList.Add($argument) }
        if (-not $process.Start()) { throw 'Impossible de lancer ffprobe.' }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            $process.Kill($true)
            $process.WaitForExit()
            $outputText = $stdoutTask.GetAwaiter().GetResult().Trim()
            $errorText = $stderrTask.GetAwaiter().GetResult().Trim()
            throw "Delai ffprobe depasse (${TimeoutSeconds}s). $errorText"
        }
        $outputText = $stdoutTask.GetAwaiter().GetResult().Trim()
        $errorText = $stderrTask.GetAwaiter().GetResult().Trim()
        $exitCode = $process.ExitCode
    }
    catch {
        return @{
            Codec        = 'ERREUR'
            Width        = 'ERREUR'
            Height       = 'ERREUR'
            Duration     = 'ERREUR'
            Bitrate      = 'ERREUR'
            Audio        = 'ERREUR'
            Subtitles    = 'ERREUR'
            ErrorMessage = $_.Exception.Message
            Success      = $false
            DurationSeconds = $null
            CommandLine  = $commandText
            ExitCode     = $exitCode
            StdOut       = $outputText
            StdErr       = $errorText
        }
    }
    finally {
        $process.Dispose()
    }

    if ($exitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($outputText)) {
        try {
            $probeData = $outputText | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            
            $videoStream = $probeData['streams'] | Where-Object {
                $_['codec_type'] -eq 'video' -and -not ($_['disposition'] -and $_['disposition']['attached_pic'] -eq 1)
            } | Select-Object -First 1
            $audioStreams = $probeData['streams'] | Where-Object { $_['codec_type'] -eq 'audio' }
            $subtitleStreams = $probeData['streams'] | Where-Object { $_['codec_type'] -eq 'subtitle' }

            if ($videoStream) {
                $codecName = if ([string]::IsNullOrWhiteSpace([string]$videoStream['codec_name'])) { 'INCONNU' } else { [string]$videoStream['codec_name'] }
                $width = if ($null -ne $videoStream['width']) { [string]$videoStream['width'] } else { 'INCONNU' }
                $height = if ($null -ne $videoStream['height']) { [string]$videoStream['height'] } else { 'INCONNU' }

                # Duration
                $durationStr = 'INCONNU'
                $durationValue = $null
                if ($probeData['format'] -and $probeData['format']['duration']) {
                    $durationSeconds = 0.0
                    if ([double]::TryParse($probeData['format']['duration'], [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$durationSeconds)) {
                        if ($durationSeconds -gt 0 -and [double]::IsFinite($durationSeconds)) {
                            $durationValue = $durationSeconds
                            $ts = [TimeSpan]::FromSeconds($durationSeconds)
                            $durationStr = "{0:00}:{1:00}:{2:00}" -f [int][math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds
                        }
                    }
                }

                # Bitrate
                $bitrateStr = 'INCONNU'
                if ($probeData['format'] -and $probeData['format']['bit_rate']) {
                    $bitrateBytes = 0.0
                    if ([double]::TryParse($probeData['format']['bit_rate'], [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$bitrateBytes)) {
                        if ($bitrateBytes -gt 0) {
                            $bitrateStr = "{0:N2} Mbps" -f ($bitrateBytes / 1000000.0)
                        }
                    }
                }

                # Audio
                $audioDetails = @()
                if ($audioStreams) {
                    foreach ($audio in $audioStreams) {
                        $lang = if ($audio['tags'] -and $audio['tags']['language']) { $audio['tags']['language'] } else { 'und' }
                        $aCodec = $audio['codec_name']
                        $audioDetails += "$lang ($aCodec)"
                    }
                }
                $audioStr = if ($audioDetails.Count -gt 0) { $audioDetails -join ', ' } else { 'AUCUN' }

                # Subtitles
                $subDetails = @()
                if ($subtitleStreams) {
                    foreach ($sub in $subtitleStreams) {
                        $lang = if ($sub['tags'] -and $sub['tags']['language']) { $sub['tags']['language'] } else { 'und' }
                        $subDetails += $lang
                    }
                }
                $subStr = if ($subDetails.Count -gt 0) { $subDetails -join ', ' } else { 'AUCUN' }

                return @{
                    Codec        = $codecName
                    Width        = $width
                    Height       = $height
                    Duration     = $durationStr
                    Bitrate      = $bitrateStr
                    Audio        = $audioStr
                    Subtitles    = $subStr
                    ErrorMessage = $null
                    Success      = $true
                    DurationSeconds = $durationValue
                    CommandLine  = $commandText
                    ExitCode     = $exitCode
                    StdOut       = $outputText
                    StdErr       = $errorText
                }
            }
        }
        catch {
            $errorText = ($errorText + [Environment]::NewLine + 'JSON ffprobe : ' + $_.Exception.Message).Trim()
        }
    }

    $failureMessage = if ($errorText) { $errorText } else { 'ffprobe n''a retourné aucune métadonnée vidéo exploitable.' }

    return @{
        Codec        = 'ERREUR'
        Width        = 'ERREUR'
        Height       = 'ERREUR'
        Duration     = 'ERREUR'
        Bitrate      = 'ERREUR'
        Audio        = 'ERREUR'
        Subtitles    = 'ERREUR'
        ErrorMessage = "ffprobe code=$exitCode : $failureMessage"
        Success      = $false
        DurationSeconds = $null
        CommandLine  = $commandText
        ExitCode     = $exitCode
        StdOut       = $outputText
        StdErr       = $errorText
    }
}

function Get-InventoryRow {
    param(
        [Parameter(Mandatory = $true)]
        [System.IO.FileInfo]$File,

        [Parameter(Mandatory = $true)]
        [string]$ExecutablePath,

        [int]$TimeoutSeconds = 60
    )

    $meta = Get-VideoMetadata -ExecutablePath $ExecutablePath -FilePath $File.FullName -TimeoutSeconds $TimeoutSeconds

    return [pscustomobject]@{
        Dossier_Parent    = $File.DirectoryName
        Nom_Fichier       = $File.Name
        Taille_Octets     = [string]$File.Length
        Taille_Octets_Num = [UInt64]$File.Length
        Date_Modification = $File.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
        Codec_Video       = $meta.Codec
        Largeur           = $meta.Width
        Hauteur           = $meta.Height
        Duree             = $meta.Duration
        Bitrate           = $meta.Bitrate
        Audio             = $meta.Audio
        Sous_Titres       = $meta.Subtitles
        Success           = $meta.Success
        ErrorMessage      = $meta.ErrorMessage
        FullName          = $File.FullName
        FilmName          = $File.BaseName
        DateValue         = $File.LastWriteTime
        DurationSeconds   = $meta.DurationSeconds
        CommandLine       = $meta.CommandLine
        ExitCode          = $meta.ExitCode
        StdOut            = $meta.StdOut
        StdErr            = $meta.StdErr
        LastWriteTimeUtcTicks = $File.LastWriteTimeUtc.Ticks
        CacheHit          = $false
    }
}

function ConvertTo-MovieTitleKey {
    param([AllowEmptyString()][string]$Title)
    $normalized = $Title.Normalize([System.Text.NormalizationForm]::FormD)
    $normalized = [regex]::Replace($normalized, '\p{M}', '')
    return [regex]::Replace($normalized.ToLowerInvariant(), '[^\p{L}\p{Nd}]+', ' ').Trim()
}

function Get-MovieCatalogIndex {
    param([string]$CachePath)
    $index = @{ ById = @{}; ByTitleYear = @{} }
    if (-not (Test-Path -LiteralPath $CachePath -PathType Leaf)) { return $index }
    $cache = Get-Content -LiteralPath $CachePath -Raw | ConvertFrom-Json -AsHashtable
    $movies = if ($cache.ContainsKey('Movies')) { $cache['Movies'] } else { $cache }
    foreach ($entry in $movies.GetEnumerator()) {
        $record = $entry.Value
        if ($record -isnot [System.Collections.IDictionary] -or $record['State'] -ne 'Found' -or -not $record['Metadata']) { continue }
        $metadata = $record['Metadata']
        if (-not $metadata['TmdbId']) { continue }
        $index.ById[[string]$metadata['TmdbId']] = $metadata
        $keys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($title in @($metadata['Title'], $metadata['OriginalTitle'])) {
            if ($title -and $metadata['Year']) { [void]$keys.Add((ConvertTo-MovieTitleKey $title) + '|' + $metadata['Year']) }
        }
        foreach ($key in $keys) {
            if (-not $index.ByTitleYear.ContainsKey($key)) { $index.ByTitleYear[$key] = @{} }
            $index.ByTitleYear[$key][[string]$metadata['TmdbId']] = $metadata
        }
    }
    return $index
}

function Get-InventoryTmdbKey {
    if (-not [string]::IsNullOrWhiteSpace($env:TMDB_API_KEY)) { return $env:TMDB_API_KEY }
    $secretPath = Join-Path $env:LOCALAPPDATA 'ClassementFilms\tmdb-api-key.dat'
    if (-not (Test-Path -LiteralPath $secretPath -PathType Leaf)) { return '' }
    $secure = $null
    $pointer = [IntPtr]::Zero
    try {
        $secure = Get-Content -LiteralPath $secretPath -Raw | ConvertTo-SecureString
        $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    }
    finally {
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
        if ($null -ne $secure) { $secure.Dispose() }
    }
}

function Invoke-InventoryTmdbRequest {
    param([string]$Endpoint, [string]$ApiKey)
    $uri = 'https://api.themoviedb.org/3/' + $Endpoint
    $headers = @{}
    if ($ApiKey.Length -gt 64) { $headers.Authorization = 'Bearer ' + $ApiKey }
    else { $uri += '&api_key=' + [uri]::EscapeDataString($ApiKey) }
    try {
        return Invoke-RestMethod -Uri $uri -Headers $headers -TimeoutSec 20 -MaximumRetryCount 2 -RetryIntervalSec 2 -ErrorAction Stop
    }
    catch {
        $status = if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 'reseau' }
        # Ne jamais journaliser l'URL authentifiee ou le message contenant la cle.
        throw "TMDb : echec HTTP $status sur $($Endpoint.Split('?')[0])."
    }
}

function Get-InventoryMovieInfo {
    param([string]$FilePath, [hashtable]$Index, [hashtable]$Memo, [AllowEmptyString()][string]$ApiKey)
    $empty = @{ Title = $null; Year = $null; Actors = ''; Director = ''; Genres = ''; TmdbId = $null; Source = ''; Status = 'Non identifie'; Error = '' }
    if ($FilePath -match '(?i)(?:^|[\\/])(?:Series?|TV|mangas|\d+_series)(?:[\\/]|$)' -or
        [System.IO.Path]::GetFileNameWithoutExtension($FilePath) -match '(?i)\bS\d{1,3}[ ._-]*E\d{1,3}\b') {
        $empty.Status = 'Serie : metadonnees cinema non appliquees'
        return $empty
    }
    $id = $null
    $title = ''
    $year = $null
    $segments = $FilePath -split '[\\/]'
    [array]::Reverse($segments)
    foreach ($segment in $segments) {
        if (-not $id -and $segment -match '(?i)\[tmdb(?:id)?[-= ](\d+)\]') { $id = $Matches[1] }
        if (-not $title -and $segment -match '^(.*?)\s*[\(\[]((?:18|19|20)\d{2})[\)\]]') {
            $title = $Matches[1].Trim()
            $year = [int]$Matches[2]
            $title = [regex]::Replace($title, '^\d{1,2}\s*[-.]\s*', '')
        }
    }
    $key = if ($id) { 'id:' + $id } elseif ($title) { (ConvertTo-MovieTitleKey $title) + '|' + $year } else { return $empty }
    if ($Memo.ContainsKey($key)) { return $Memo[$key] }
    $metadata = $null
    if ($id -and $Index.ById.ContainsKey([string]$id)) {
        $metadata = $Index.ById[[string]$id]
    }
    elseif (-not $id -and $Index.ByTitleYear.ContainsKey($key)) {
        $candidates = @($Index.ByTitleYear[$key].Values)
        if ($candidates.Count -eq 1) { $metadata = $candidates[0] }
        else { $empty.Status = 'Correspondance ambigue'; $Memo[$key] = $empty; return $empty }
    }
    # Une ancienne recherche approximative n'est pas une preuve d'identite.
    if ($metadata -and -not $id -and (-not $metadata['CastNames'] -or -not $metadata['Director'])) {
        $metadata = $null
    }
    $source = 'Cache TMDb'
    try {
        if (-not $metadata -and $ApiKey) {
            if (-not $id) {
                $query = 'search/movie?language=fr-FR&query=' + [uri]::EscapeDataString($title) + '&year=' + $year
                $search = Invoke-InventoryTmdbRequest -Endpoint $query -ApiKey $ApiKey
                $titleKey = ConvertTo-MovieTitleKey $title
                $candidates = @($search.results | Where-Object {
                    $_.release_date -match ('^' + $year + '-') -and (
                        (ConvertTo-MovieTitleKey $_.title) -eq $titleKey -or
                        (ConvertTo-MovieTitleKey $_.original_title) -eq $titleKey)
                })
                if ($candidates.Count -ne 1) {
                    if ($candidates.Count -gt 1) { $empty.Status = 'Correspondance ambigue' }
                    $Memo[$key] = $empty
                    return $empty
                }
                $id = [string]$candidates[0].id
            }
            $details = Invoke-InventoryTmdbRequest -Endpoint ("movie/${id}?language=fr-FR&append_to_response=credits") -ApiKey $ApiKey
            $metadata = @{
                TmdbId = $details.id; Title = $details.title
                Year = if ($details.release_date -match '^(\d{4})-') { [int]$Matches[1] } else { $null }
                Director = (@($details.credits.crew | Where-Object job -eq 'Director' | Select-Object -ExpandProperty name -Unique) -join ', ')
                CastNames = @($details.credits.cast | Sort-Object order | Select-Object -First 5 -ExpandProperty name)
                GenreNames = @($details.genres | Select-Object -ExpandProperty name)
            }
            $source = 'API TMDb'
        }
        if ($metadata) {
            $result = @{
                Title = $metadata['Title']; Year = $metadata['Year']; TmdbId = $metadata['TmdbId']
                Actors = (@($metadata['CastNames'] | Select-Object -First 5) -join ', ')
                Genres = (@($metadata['GenreNames']) -join ', ')
                Director = [string]$metadata['Director']; Source = $source; Status = 'Identifie'; Error = ''
            }
            $Memo[$key] = $result
            return $result
        }
    }
    catch { $empty.Error = $_.Exception.Message; $empty.Status = 'TMDb indisponible' }
    $Memo[$key] = $empty
    return $empty
}

function Set-InventoryRowHeights {
    param($Sheet)
    $Sheet.Row(1).Height = 30
    $Sheet.Cells[$Sheet.Dimension.Address].Style.VerticalAlignment = [OfficeOpenXml.Style.ExcelVerticalAlignment]::Top
    for ($rowNumber = 2; $rowNumber -le $Sheet.Dimension.End.Row; $rowNumber++) {
        $lines = 1
        foreach ($columnNumber in @(1, 2, 4, 5, 7, 8, 9, 11)) {
            $text = $Sheet.Cells[$rowNumber, $columnNumber].Text
            $charactersPerLine = [math]::Max(1, [math]::Floor($Sheet.Column($columnNumber).Width - 4))
            $lines = [math]::Max($lines, [math]::Ceiling($text.Length / $charactersPerLine))
        }
        $Sheet.Row($rowNumber).Height = [math]::Min(409, [math]::Max(30, 16 * $lines + 8))
    }
}

function Test-InventoryPathWithin {
    param([string]$Path, [string]$Root)
    $fullPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\')
    return $fullPath.Equals($fullRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
        $fullPath.StartsWith($fullRoot + '\', [System.StringComparison]::OrdinalIgnoreCase)
}

function Read-InventoryCache {
    param([string]$Path, [string]$TargetRoot, [bool]$ExcludeSeries, [switch]$IgnoreScope)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $cache = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
        if ($cache['SchemaVersion'] -ne 1 -or $cache['Files'] -isnot [System.Collections.IDictionary]) { throw 'Schema non pris en charge.' }
        if (-not [string]::Equals([string]$cache['TargetRoot'], $TargetRoot, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'Le cache appartient a une autre racine.' }
        if (-not $IgnoreScope -and [bool]$cache['ExcludeSeries'] -ne $ExcludeSeries) { throw 'Le perimetre ExcludeSeries differe du cache. Utilisez le meme perimetre ou un autre chemin de cache.' }
        foreach ($entry in $cache['Files'].GetEnumerator()) {
            if (-not $entry.Value['Technical'] -or -not (Test-InventoryPathWithin -Path $entry.Key -Root $TargetRoot) -or
                -not [string]::Equals($entry.Key, [string]$entry.Value['Technical']['FullName'], [System.StringComparison]::OrdinalIgnoreCase)) { throw 'Entree invalide dans le cache.' }
        }
        return $cache
    }
    catch { throw "Cache inventaire invalide ($Path) : $($_.Exception.Message) Aucun remplacement automatique." }
}

function ConvertFrom-InventoryCacheRow {
    param([System.Collections.IDictionary]$Entry)
    $row = [pscustomobject]$Entry['Technical']
    $row.DateValue = [datetime]$row.DateValue
    $row | Add-Member -NotePropertyName CacheHit -NotePropertyValue $true -Force
    return $row
}

function Write-InventoryCache {
    param([string]$Path, [hashtable]$Cache, [string]$RunDirectory)
    $stage = Join-Path $RunDirectory 'inventaire-cache.json'
    $Cache | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $stage -Encoding UTF8
    $check = Get-Content -LiteralPath $stage -Raw | ConvertFrom-Json -AsHashtable
    if ($check['Files'].Count -ne $Cache['Files'].Count) { throw 'Validation du cache JSON impossible.' }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $backupDirectory = Join-Path 'C:\TMP\Codex\InventaireFilms\backup' ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $backupDirectory -Force | Out-Null
        Copy-Item -LiteralPath $Path -Destination (Join-Path $backupDirectory 'inventaire-cache.json')
    }
    # File.Move remplace atomiquement le fichier sur le meme volume.
    if ([System.IO.Path]::GetPathRoot($stage) -ine [System.IO.Path]::GetPathRoot($Path)) { throw 'Le cache doit etre sur le meme volume que C:\TMP\Codex pour garantir sa publication atomique.' }
    [System.IO.File]::Move($stage, $Path, $true)
}

try {
    if ($CacheOnly -and ($UpdatePath.Count -gt 0 -or $RebuildCache -or $RefreshCinema)) { throw 'CacheOnly est incompatible avec UpdatePath, RebuildCache et RefreshCinema.' }
    if ($RebuildCache -and $UpdatePath.Count -gt 0) { throw 'RebuildCache exige une decouverte complete.' }
    # Resolve Output Paths
    if ([string]::IsNullOrWhiteSpace($OutputXlsxPath)) {
        $desktopDirectory = [Environment]::GetFolderPath('Desktop')
        if ([string]::IsNullOrWhiteSpace($desktopDirectory)) {
            $desktopDirectory = Join-Path -Path $env:USERPROFILE -ChildPath 'Desktop'
        }
        $OutputXlsxPath = Join-Path -Path $desktopDirectory -ChildPath ('inventaire_nas_{0}.xlsx' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    }

    $OutputXlsxPath = [System.IO.Path]::GetFullPath($OutputXlsxPath)
    if ([System.IO.Path]::GetExtension($OutputXlsxPath) -ine '.xlsx') { throw 'Le rapport Excel doit avoir l''extension .xlsx.' }
    $outputDirectory = Split-Path -Path $OutputXlsxPath -Parent
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) { throw "Dossier de sortie introuvable : $outputDirectory" }
    if (Test-Path -LiteralPath $OutputXlsxPath) { throw "Le rapport existe deja : $OutputXlsxPath. Choisissez un autre nom." }
    if (-not [string]::IsNullOrWhiteSpace($OutputCsvPath)) {
        $OutputCsvPath = [System.IO.Path]::GetFullPath($OutputCsvPath)
        if ([System.IO.Path]::GetExtension($OutputCsvPath) -ine '.csv') { throw 'Le rapport CSV doit avoir l''extension .csv.' }
        if (Test-Path -LiteralPath $OutputCsvPath) { throw "Le rapport existe deja : $OutputCsvPath" }
        if (-not (Test-Path -LiteralPath (Split-Path -Path $OutputCsvPath -Parent) -PathType Container)) { throw 'Dossier CSV introuvable.' }
    }
    if (-not (Get-Module -ListAvailable -Name ImportExcel)) {
        throw 'ImportExcel est requis. Installez-le avec : Install-PSResource -Name ImportExcel -Scope CurrentUser -Repository PSGallery -TrustRepository'
    }
    Import-Module ImportExcel -ErrorAction Stop
    $runDirectory = Join-Path 'C:\TMP\Codex\InventaireFilms\logs' ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $runDirectory -Force | Out-Null
    $script:ErrorLogPath = Join-Path $runDirectory 'erreurs.log'
    $probeLogPath = Join-Path $runDirectory 'ffprobe.jsonl'
    $logWriter = $null

    $targetRoot = [System.IO.Path]::GetFullPath($TargetDir).TrimEnd('\')
    if ($targetRoot -match '^[A-Za-z]:$') { $targetRoot += '\' }
    $InventoryCachePath = [System.IO.Path]::GetFullPath($InventoryCachePath)
    if ($InventoryCachePath -ieq [System.IO.Path]::GetFullPath($TmdbCachePath)) { throw 'Le cache inventaire doit etre distinct du cache TMDb.' }
    if ([System.IO.Path]::GetExtension($InventoryCachePath) -ine '.json') { throw 'Le cache doit avoir l''extension .json.' }
    if (-not (Test-Path -LiteralPath (Split-Path $InventoryCachePath -Parent) -PathType Container)) { throw 'Dossier du cache introuvable.' }
    $hasher = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($hasher.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($InventoryCachePath.ToUpperInvariant()))).Replace('-', '') }
    finally { $hasher.Dispose() }
    $cacheMutex = [System.Threading.Mutex]::new($false, "Local\CodexInventaireFilms-$hash")
    try { $lockAcquired = $cacheMutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $lockAcquired = $true }
    if (-not $lockAcquired) { $cacheMutex.Dispose(); $cacheMutex = $null; throw 'Un autre inventaire utilise deja ce cache.' }
    $inventoryCache = if ($RebuildCache) { $null } else { Read-InventoryCache -Path $InventoryCachePath -TargetRoot $targetRoot -ExcludeSeries ([bool]$ExcludeSeries) -IgnoreScope:($CacheOnly -or -not $PSBoundParameters.ContainsKey('ExcludeSeries')) }
    if ($null -ne $inventoryCache -and -not $PSBoundParameters.ContainsKey('ExcludeSeries')) { $ExcludeSeries = [bool]$inventoryCache['ExcludeSeries'] }
    if (($CacheOnly -or $UpdatePath.Count -gt 0) -and $null -eq $inventoryCache) { throw 'Un cache initialise est requis pour CacheOnly ou UpdatePath.' }
    $nextCache = @{ SchemaVersion = 1; TargetRoot = $targetRoot; ExcludeSeries = [bool]$ExcludeSeries; UpdatedAtUtc = (Get-Date).ToUniversalTime().ToString('o'); Files = @{} }

    # Validate Target Directory
    if (-not $CacheOnly) {
        try {
            $targetDirectoryInfo = Get-Item -LiteralPath $TargetDir -ErrorAction Stop
        }
        catch {
            Write-Host ("Erreur critique : Le répertoire cible est introuvable ou illisible. {0}" -f $_.Exception.Message) -ForegroundColor Red
            exit 1
        }

        if (-not $targetDirectoryInfo.PSIsContainer) {
            Write-Host 'Erreur critique : Le chemin cible n''est pas un répertoire.' -ForegroundColor Red
            exit 1
        }

        try {
            $resolvedFfprobePath = Resolve-FfprobeExecutable -CommandPath $FfprobePath
        }
        catch {
            Write-Host ("Erreur critique : ffprobe est requis mais indisponible. {0}" -f $_.Exception.Message) -ForegroundColor Red
            exit 2
        }
        $probeVersion = & $resolvedFfprobePath -version 2>&1
        if ($LASTEXITCODE -ne 0) { throw "ffprobe -version a echoue : $($probeVersion -join [Environment]::NewLine)" }
        Set-Content -LiteralPath (Join-Path $runDirectory 'version-ffprobe.txt') -Value $probeVersion -Encoding UTF8
    }
    $logWriter = [System.IO.StreamWriter]::new($probeLogPath, $false, [System.Text.UTF8Encoding]::new($false))

    $videoExtensions = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($extension in @('.mp4', '.mkv', '.avi', '.mov', '.flv', '.wmv', '.webm', '.ts', '.m2ts', '.mpg', '.mpeg', '.vob', '.m4v')) {
        [void] $videoExtensions.Add($extension)
    }

    Write-Host "[i] Analyse du répertoire : $TargetDir" -ForegroundColor Cyan
    Write-Host "[i] Recherche et analyse des fichiers vidéo..." -ForegroundColor Cyan
    Write-Host "[i] Rapport prévu : $OutputXlsxPath" -ForegroundColor Cyan
    Write-Host "[i] Journaux : $runDirectory" -ForegroundColor Cyan

    $successRows = [System.Collections.Generic.List[pscustomobject]]::new()
    $excelRows = [System.Collections.Generic.List[pscustomobject]]::new()
    $errorLines = [System.Collections.Generic.List[string]]::new()
    $totalBytes = [UInt64]0
    $errorCount = 0
    $totalFiles = 0

    $fileEnumerator = {
        foreach ($scope in $scanScopes) {
            Get-ChildItem -LiteralPath $scope.FullName -File -Recurse -Force -ErrorAction Stop |
                Where-Object {
                    $videoExtensions.Contains($_.Extension) -and (-not $ExcludeSeries -or (
                        $_.FullName -notmatch '(?i)(?:^|[\\/])(?:Series?|TV|mangas|\d+_series)(?:[\\/]|$)' -and
                        $_.BaseName -notmatch '(?i)\bS\d{1,3}[ ._-]*E\d{1,3}\b'))
                } | Where-Object { $seenFiles.Add($_.FullName) }
        }
    }

    $scanScopes = @()
    $seenFiles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $cachedRows = [System.Collections.Generic.List[object]]::new()
    $filesToProbe = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    $cacheReuseCount = 0
    $actualProbeCount = 0
    if ($CacheOnly) {
        $nextCache.ExcludeSeries = $inventoryCache['ExcludeSeries']
        foreach ($entry in $inventoryCache['Files'].GetEnumerator()) {
            $nextCache.Files[$entry.Key] = $entry.Value
            $cachedRows.Add((ConvertFrom-InventoryCacheRow $entry.Value))
        }
    }
    else {
        $scopePaths = if ($UpdatePath.Count -gt 0) { $UpdatePath } else { @($targetRoot) }
        $scanScopes = @(foreach ($scopePath in $scopePaths) {
            if (-not (Test-InventoryPathWithin -Path $scopePath -Root $targetRoot)) { throw "UpdatePath hors racine : $scopePath" }
            Get-Item -LiteralPath $scopePath -ErrorAction Stop
        })
        if ($null -ne $inventoryCache -and $UpdatePath.Count -gt 0) {
            foreach ($entry in $inventoryCache['Files'].GetEnumerator()) {
                $inScope = $false
                foreach ($scope in $scanScopes) { if (Test-InventoryPathWithin -Path $entry.Key -Root $scope.FullName) { $inScope = $true; break } }
                if (-not $inScope) {
                    $nextCache.Files[$entry.Key] = $entry.Value
                    $cachedRows.Add((ConvertFrom-InventoryCacheRow $entry.Value))
                }
            }
        }
        foreach ($file in (& $fileEnumerator)) {
            $entry = if ($null -ne $inventoryCache) { $inventoryCache['Files'][$file.FullName] } else { $null }
            if ($entry -and $entry['Technical']['Success'] -and [UInt64]$entry['Technical']['Taille_Octets_Num'] -eq [UInt64]$file.Length -and
                [long]$entry['Technical']['LastWriteTimeUtcTicks'] -eq $file.LastWriteTimeUtc.Ticks) {
                $nextCache.Files[$file.FullName] = $entry
                $cachedRows.Add((ConvertFrom-InventoryCacheRow $entry))
            }
            else { $filesToProbe.Add($file) }
        }
    }
    Write-Host ("[i] Cache : {0} reutilisables ; {1} fichiers a sonder." -f $cachedRows.Count, $filesToProbe.Count) -ForegroundColor Cyan

    if ($filesToProbe.Count -eq 0) {
        $rowEnumerator = { $cachedRows }
    }
    elseif ($ThrottleLimit -eq 1) {
        Write-Host '[i] Exécution de l''analyse en mode séquentiel...' -ForegroundColor Cyan
        $rowEnumerator = {
            $cachedRows
            $filesToProbe | ForEach-Object {
                Get-InventoryRow -File $_ -ExecutablePath $resolvedFfprobePath -TimeoutSeconds $ProbeTimeoutSeconds
            }
        }
    }
    else {
        Write-Host "[i] Exécution de l'analyse en parallèle avec $ThrottleLimit threads..." -ForegroundColor Cyan
        $metadataDefinition = 'function Get-VideoMetadata {' + (Get-Command Get-VideoMetadata).ScriptBlock.ToString() + '}'
        $rowDefinition = 'function Get-InventoryRow {' + (Get-Command Get-InventoryRow).ScriptBlock.ToString() + '}'

        $rowEnumerator = {
            $cachedRows
            $filesToProbe | ForEach-Object -Parallel {
                Set-StrictMode -Version Latest
                $ErrorActionPreference = 'Stop'
                if (-not (Get-Command -Name Get-InventoryRow -CommandType Function -ErrorAction Ignore)) {
                    . ([scriptblock]::Create($using:metadataDefinition))
                    . ([scriptblock]::Create($using:rowDefinition))
                }

                Get-InventoryRow -File $_ -ExecutablePath $using:resolvedFfprobePath -TimeoutSeconds $using:ProbeTimeoutSeconds
            } -ThrottleLimit $ThrottleLimit
        }
    }

    & $rowEnumerator | ForEach-Object {
        $row = $_
        if ($row.CacheHit) { $cacheReuseCount++ }
        else {
            $actualProbeCount++
            $nextCache.Files[$row.FullName] = @{ Technical = $row; Cinema = $null }
        }
        $totalFiles++
        $totalBytes += $row.Taille_Octets_Num
        $logWriter.WriteLine(([ordered]@{
            Date = (Get-Date).ToString('o'); File = $row.FullName; Command = $row.CommandLine
            ExitCode = $row.ExitCode; Success = $row.Success; StdOut = $row.StdOut; StdErr = $row.StdErr; Error = $row.ErrorMessage
            Source = if ($row.CacheHit) { 'Cache' } else { 'ffprobe' }
        } | ConvertTo-Json -Compress -Depth 5))
        $logWriter.Flush()
        $excelRows.Add([pscustomobject][ordered]@{
            'Nom film' = $row.FilmName
            'Resolution' = if ($row.Success) { ('{0} x {1}' -f $row.Largeur, $row.Hauteur) } else { 'ERREUR' }
            'Duree' = if ($null -ne $row.DurationSeconds) { [double]$row.DurationSeconds / 86400.0 } else { $row.Duree }
            'Format video' = $row.Codec_Video
            'Format audio' = $row.Audio
            'Date' = $row.DateValue.ToOADate()
            'Emplacement' = $row.FullName
            'Acteurs principaux' = ''
            'Realisateur' = ''
            'Annee de sortie' = $null
            'Genre film' = ''
            'Taille du fichier (Gio)' = [double]$row.Taille_Octets_Num / 1GB
        })

        if (-not $row.Success) {
            $errorCount++
            $timeStamp = Get-Date -Format 'HH:mm:ss'
            $errorLines.Add(("[{0}] Échec ffprobe : {1} :: {2}" -f $timeStamp, $row.FullName, $row.ErrorMessage))
        }

        $exportRow = [pscustomobject][ordered]@{
            Dossier_Parent    = $row.Dossier_Parent
            Nom_Fichier       = $row.Nom_Fichier
            Taille_Octets     = $row.Taille_Octets
            Taille_Lisible    = Format-ReadableSize -Bytes $row.Taille_Octets_Num
            Date_Modification = $row.Date_Modification
            Codec_Video       = $row.Codec_Video
            Largeur           = $row.Largeur
            Hauteur           = $row.Hauteur
            Duree             = $row.Duree
            Bitrate           = $row.Bitrate
            Audio             = $row.Audio
            Sous_Titres       = $row.Sous_Titres
        }
        $successRows.Add($exportRow)

        if (($totalFiles % 25) -eq 0) {
            Write-Progress -Activity 'Analyse ffprobe' -Status "$totalFiles fichier(s) traités" -CurrentOperation $row.Nom_Fichier
        }
    }
    Write-Progress -Activity 'Analyse ffprobe' -Completed
    $logWriter.Dispose()
    $logWriter = $null

    if ($totalFiles -eq 0) {
        Write-Host 'Aucun fichier vidéo trouvé dans le répertoire cible.' -ForegroundColor Yellow
        if (-not $CacheOnly) {
            $nextCache.LastRun = @{ Probed = 0; Reused = 0; UpdatePath = $UpdatePath }
            Write-InventoryCache -Path $InventoryCachePath -Cache $nextCache -RunDirectory $runDirectory
        }
        exit 0
    }

    Write-Host "[i] $totalFiles fichier(s) vidéo trouvé(s)." -ForegroundColor Cyan
    if ($errorCount -gt 0) {
        Set-Content -LiteralPath $script:ErrorLogPath -Value ($errorLines -join [Environment]::NewLine) -Encoding UTF8
    }

    Write-Host '[i] Enrichissement cinema : cache local et TMDb...' -ForegroundColor Cyan
    $catalogIndex = $null
    $tmdbKey = ''
    $movieMemo = @{}
    $catalogLog = [System.IO.StreamWriter]::new((Join-Path $runDirectory 'cinema.jsonl'), $false, [System.Text.UTF8Encoding]::new($false))
    $identifiedMovies = 0
    try {
        $enrichedCount = 0
        foreach ($excelRow in $excelRows) {
            $entry = $nextCache.Files[$excelRow.Emplacement]
            if ($entry['Cinema'] -and -not $RefreshCinema) {
                $movie = $entry['Cinema']
            }
            elseif ($CacheOnly) {
                $movie = @{ Status = 'Non identifie'; Title = $null; Year = $null; Actors = ''; Director = ''; Genres = ''; TmdbId = $null; Source = ''; Error = '' }
            }
            else {
                if ($null -eq $catalogIndex) {
                    $catalogIndex = Get-MovieCatalogIndex -CachePath $TmdbCachePath
                    if (-not $Offline) {
                        try { $tmdbKey = Get-InventoryTmdbKey }
                        catch { Write-Warning 'Cle TMDb locale illisible : utilisation du cache uniquement.' }
                    }
                }
                $movie = Get-InventoryMovieInfo -FilePath $excelRow.Emplacement -Index $catalogIndex -Memo $movieMemo -ApiKey $tmdbKey
                $entry['Cinema'] = $movie
            }
            if ($movie.Status -eq 'Identifie') {
                $identifiedMovies++
                $excelRow.'Nom film' = $movie.Title
                $excelRow.'Acteurs principaux' = $movie.Actors
                $excelRow.Realisateur = $movie.Director
                $excelRow.'Annee de sortie' = $movie.Year
                $excelRow.'Genre film' = $movie.Genres
            }
            $catalogLog.WriteLine((@{ File = $excelRow.Emplacement; Metadata = $movie } | ConvertTo-Json -Depth 5 -Compress))
            $catalogLog.Flush()
            $enrichedCount++
            if (($enrichedCount % 25) -eq 0) {
                Write-Progress -Activity 'Informations cinema' -Status "$enrichedCount / $totalFiles" -PercentComplete (100 * $enrichedCount / $totalFiles)
            }
        }
    }
    finally { $catalogLog.Dispose(); $tmdbKey = ''; Write-Progress -Activity 'Informations cinema' -Completed }

    Write-Host '[i] Generation du rapport Excel...' -ForegroundColor Cyan
    $stagedXlsxPath = Join-Path $runDirectory 'inventaire.xlsx'
    $package = $excelRows | Sort-Object -Property 'Nom film', 'Emplacement' |
        Export-Excel -Path $stagedXlsxPath -WorksheetName 'Films' -TableName 'InventaireFilms' -TableStyle Medium2 -FreezeTopRow -BoldTopRow -NoNumberConversion 'Nom film','Resolution','Format video','Format audio','Emplacement','Acteurs principaux','Realisateur','Genre film' -NoHyperLinkConversion '*' -PassThru
    try {
        $sheet = $package.Workbook.Worksheets['Films']
        $sheet.Column(1).Width = 60
        $sheet.Column(2).Width = 18
        $sheet.Column(3).Width = 14
        $sheet.Column(3).Style.Numberformat.Format = '[h]:mm:ss'
        $sheet.Column(4).Width = 18
        $sheet.Column(5).Width = 45
        $sheet.Column(6).Width = 22
        $sheet.Column(6).Style.Numberformat.Format = 'yyyy-mm-dd hh:mm:ss'
        $sheet.Column(7).Width = 100
        $sheet.Column(8).Width = 65
        $sheet.Column(9).Width = 30
        $sheet.Column(10).Width = 20
        $sheet.Column(10).Style.Numberformat.Format = '0'
        $sheet.Column(11).Width = 40
        $sheet.Column(12).Width = 24
        $sheet.Column(12).Style.Numberformat.Format = '#,##0.000'
        $sheet.Cells[$sheet.Dimension.Address].Style.WrapText = $true
        # Les noms et chemins provenant du disque restent du texte, meme s'ils commencent par '='.
        $sortedRows = @($excelRows | Sort-Object -Property 'Nom film', 'Emplacement')
        for ($index = 0; $index -lt $sortedRows.Count; $index++) {
            foreach ($column in @(1, 2, 4, 5, 7, 8, 9, 11)) {
                $cell = $sheet.Cells[($index + 2), $column]
                $cell.Formula = ''
                $propertyName = @('Nom film','Resolution','Duree','Format video','Format audio','Date','Emplacement','Acteurs principaux','Realisateur','Annee de sortie','Genre film')[$column - 1]
                $textValue = [string]$sortedRows[$index].PSObject.Properties[$propertyName].Value
                $cell.Value = if ([string]::IsNullOrEmpty($textValue)) { $null } else { $textValue }
            }
        }
        Set-InventoryRowHeights -Sheet $sheet
        $package.Save()
    }
    finally { $package.Dispose() }
    [System.IO.File]::Copy($stagedXlsxPath, $OutputXlsxPath, $false)
    if (-not [string]::IsNullOrWhiteSpace($OutputCsvPath)) {
        $successRows | Sort-Object -Property Dossier_Parent, Nom_Fichier |
            Export-Csv -LiteralPath $OutputCsvPath -NoTypeInformation -Encoding UTF8 -NoClobber
    }
    if (-not $CacheOnly) {
        $nextCache.LastRun = @{ Probed = $actualProbeCount; Reused = $cacheReuseCount; UpdatePath = $UpdatePath }
        Write-InventoryCache -Path $InventoryCachePath -Cache $nextCache -RunDirectory $runDirectory
    }

    $totalReadable = Format-ReadableSize -Bytes $totalBytes

    Write-Host ''
    Write-Host '------------------------------------------------' -ForegroundColor Green
    Write-Host 'Inventaire généré avec succès' -ForegroundColor Green
    Write-Host ("  -> Fichier   : {0}" -f $OutputXlsxPath) -ForegroundColor Green
    Write-Host ("  -> Fichiers  : {0}" -f $totalFiles) -ForegroundColor Green
    Write-Host ("  -> Taille    : {0}" -f $totalReadable) -ForegroundColor Green
    Write-Host ("  -> Cinema    : {0}/{1} fichiers identifies (details : cinema.jsonl)" -f $identifiedMovies, $totalFiles) -ForegroundColor Cyan
    Write-Host ("  -> Cache     : {0} reutilises ; {1} sondes : {2}" -f $cacheReuseCount, $actualProbeCount, $InventoryCachePath) -ForegroundColor Cyan

    if ($errorCount -gt 0) {
        Write-Host ("  -> Erreurs   : {0} (voir {1})" -f $errorCount, $script:ErrorLogPath) -ForegroundColor Yellow
    }
    else {
        Write-Host '  -> Erreurs   : 0' -ForegroundColor Green
    }
    Write-Host '------------------------------------------------' -ForegroundColor Green
    exit 0
}
catch {
    if (Get-Variable -Name logWriter -ErrorAction SilentlyContinue) {
        if ($null -ne $logWriter) { $logWriter.Dispose() }
    }
    Write-Host ("Erreur critique : {0}" -f $_.Exception.Message) -ForegroundColor Red
    if (-not [string]::IsNullOrWhiteSpace($script:ErrorLogPath)) {
        Add-Content -LiteralPath $script:ErrorLogPath -Value ("{0}`n{1}" -f $_.Exception.ToString(), $_.ScriptStackTrace) -Encoding UTF8
    }
    exit 3
}
finally {
    if ($null -ne $cacheMutex) { $cacheMutex.ReleaseMutex(); $cacheMutex.Dispose() }
}
