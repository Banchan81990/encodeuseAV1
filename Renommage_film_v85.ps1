<#
.SYNOPSIS
    Renommage de fichiers multimédias via l'API TMDB.
.DESCRIPTION
    Sélection du dossier via fenêtre parcourir.
    Nettoyage complet des tags "Scene" avant requête TMDB.
    Sélection du meilleur candidat TMDB par score Levenshtein (VO/VF).
    v8.5 - Corrections nettoyage titres scène :
      - BUG : VOF/VOQ absents de $techTokens → résidu "Police Python 357 VOF" / "Le solitaire VOF"
      - BUG : tags d'édition (Directors Cut, Extended Cut…) non gérés → résidu dans titre Zodiac
      - BUG : marqueurs langue (MULTI, VFF, VOF, FRENCH…) absents de $safeTokens → résidu si step 5 échoue
      - NEW : $techTokens étendu avec VOF|VOQ + Directors?Cut + Extended/Theatrical/Final Cut
      - NEW : $safeTokens étendu avec marqueurs langue (belt-and-suspenders)
    v8.4 - Optimisations équilibrées :
      - NEW : cache TMDB mémoire + disque dans %LOCALAPPDATA%
      - NEW : scan des fichiers en flux pour éviter de charger tout le lot en RAM
      - NEW : clé de cache normalisée avec mode avec/sans année
      - NEW : scoring exact-match rapide avant Levenshtein
      - NEW : écriture atomique du cache JSON avec reprise si fichier corrompu
    v8.3 - Renommage strict sur le titre TMDB fr-FR :
      - NEW : renommage basé uniquement sur le titre localisé français TMDB
      - NEW : score FR et score VO séparés pour éviter un auto-match piloté par la VO
      - NEW : skip explicite si TMDB ne fournit pas de titre FR exploitable
      - NEW : logs distincts pour match FR valide, match VO assisté et rejet année
    v8.2 - Corrections post-audit :
      - BUG : Write-Error → Write-Warning + return $null dans Invoke-TmdbApi
      - BUG : return $null explicite après épuisement des retries 429
      - BUG : guard $officialYear vide → skip avec log
      - VARIABLE MORTE : $YEAR_TOLERANCE désormais utilisé (delta année TMDB vs fichier)
      - UX : option "Skip série" masquée pour les films
      - PERF : score calculé une seule fois via Select-Object personnalisé
      - COMMENTAIRE : "PRODUCTION ISE" remplacé par "PRODUCTION"
      - ROBUSTESSE : $season/$episode initialisés en début de boucle
#>

[CmdletBinding()]
param (
    [Parameter(Position=0)]
    [string]$TargetDir = (Get-Location).Path,

    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Windows.Forms

# =============================================================================
# CONFIGURATION
# =============================================================================
$API_KEY = if (-not [string]::IsNullOrWhiteSpace($env:TMDB_API_KEY)) {
    $env:TMDB_API_KEY
}
else {
    $secretPath = Join-Path $env:LOCALAPPDATA 'ClassementFilms\tmdb-api-key.dat'
    if (Test-Path -LiteralPath $secretPath -PathType Leaf) {
        $encrypted = Get-Content -LiteralPath $secretPath -Raw -ErrorAction Stop
        $secure = ConvertTo-SecureString -String $encrypted -ErrorAction Stop
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr); $secure.Dispose() }
    }
    else {
        throw "Clé API TMDB introuvable. Définir `$env:TMDB_API_KEY ou lancer : .\classer-films.ps1 -ConfigureTmdbKey"
    }
}
$EXTENSIONS                 = @("mkv","mp4","avi","iso","mov","wmv")
$SIMILARITY_THRESHOLD       = 0.65   # Seuil films/séries standard
$SIMILARITY_THRESHOLD_ANIME = 0.35   # Seuil abaissé pour animés (nommage [SubGroup])
$YEAR_TOLERANCE             = 2      # Delta max entre année du fichier et année TMDB
$TMDB_CACHE_TTL_HIT_DAYS    = 30
$TMDB_CACHE_TTL_MISS_DAYS   = 7
$TMDB_CACHE_DIR             = Join-Path ([Environment]::GetFolderPath("LocalApplicationData")) "RenommageFilmTmdb"
$TMDB_CACHE_PATH            = Join-Path $TMDB_CACHE_DIR "tmdb-cache-v1.json"

$script:Stats          = @{ Renamed = 0; Skipped = 0; NotFound = 0; Rejected = 0 }
$script:SkipSeriesMap  = @{}
$script:TmdbMemoryCache = @{}
$script:TmdbDiskCache   = @{}
$script:TmdbCacheDirty  = $false

# =============================================================================
# SÉLECTION DU DOSSIER — fenêtre parcourir
# Déclenchée si : aucun chemin passé en argument, ou chemin issu d'un shell
# système (ISE/pwsh depuis C:\Windows\...) qui n'est pas un dossier cible valide.
# =============================================================================
if ($TargetDir -eq (Get-Location).Path -or $TargetDir -match "(?i)^[a-z]:\\Windows") {
    $browser = New-Object System.Windows.Forms.FolderBrowserDialog
    $browser.Description = "Sélectionnez le dossier contenant les vidéos à renommer :"
    $browser.RootFolder = [System.Environment+SpecialFolder]::MyComputer
    $browser.ShowNewFolderButton = $false

    if ($browser.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $TargetDir = $browser.SelectedPath
    } else {
        Write-Warning "Sélection annulée. Arrêt."
        exit 0
    }
}

Write-Host "--- SCAN v8.5 $(if($DryRun){'[SIMULATION]'}else{'[PRODUCTION]'}) ---" -ForegroundColor Yellow
Write-Host "Dossier : $TargetDir" -ForegroundColor Cyan

# =============================================================================
# FONCTIONS
# =============================================================================

function Get-NormalizedText {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }

    $normalized = $Value.ToLowerInvariant()
    $normalized = $normalized -replace '[\._\-]+', ' '
    $normalized = $normalized -replace '\s+', ' '
    return $normalized.Trim()
}

function Get-NormalizedLookupKey {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [ValidateSet("movie","tv")]
        [string]$EndpointType,

        [Parameter(Mandatory=$true)]
        [string]$Query,

        [AllowNull()]
        [string]$Year,

        [Parameter(Mandatory=$true)]
        [ValidateSet("WithYear","NoYear")]
        [string]$QueryMode
    )

    $normalizedQuery = Get-NormalizedText $Query
    $yearPart = if ([string]::IsNullOrWhiteSpace($Year)) { 'na' } else { $Year.Trim() }
    return ('{0}|{1}|{2}|{3}' -f $EndpointType, $QueryMode.ToLowerInvariant(), $normalizedQuery, $yearPart)
}

# Calcul de similarité Levenshtein normalisé [0..1]
function Get-StringSimilarity {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [string]$a,

        [AllowNull()]
        [string]$b
    )

    if ([string]::IsNullOrWhiteSpace($a) -or [string]::IsNullOrWhiteSpace($b)) { return 0.0 }

    $la = $a.Length
    $lb = $b.Length

    $m = New-Object 'int[,]' ($la + 1), ($lb + 1)
    for ($i = 0; $i -le $la; $i++) { $m[$i, 0] = $i }
    for ($j = 0; $j -le $lb; $j++) { $m[0, $j] = $j }
    for ($i = 1; $i -le $la; $i++) {
        for ($j = 1; $j -le $lb; $j++) {
            $c = if ($a[$i-1] -eq $b[$j-1]) { 0 } else { 1 }
            $del = $m[($i-1), $j] + 1
            $ins = $m[$i, ($j-1)] + 1
            $sub = $m[($i-1), ($j-1)] + $c
            $m[$i, $j] = [Math]::Min([Math]::Min($del, $ins), $sub)
        }
    }

    return [Math]::Round(1 - ($m[$la, $lb] / [Math]::Max($la, $lb)), 2)
}

function Get-MatchScore {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [string]$NormalizedQuery,

        [AllowNull()]
        [string]$Candidate
    )

    $normalizedCandidate = Get-NormalizedText $Candidate
    if ([string]::IsNullOrWhiteSpace($normalizedCandidate)) { return 0.0 }
    if ($NormalizedQuery -eq $normalizedCandidate) { return 1.0 }

    return Get-StringSimilarity $NormalizedQuery $normalizedCandidate
}

function New-TmdbResponseFromResults {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object[]]$Results
    )

    $normalizedResults = @()
    if ($null -ne $Results) {
        $normalizedResults = @($Results)
    }

    return [PSCustomObject]@{
        results = $normalizedResults
    }
}

function Initialize-TmdbCache {
    [CmdletBinding()]
    param ()

    $script:TmdbMemoryCache = @{}
    $script:TmdbDiskCache = @{}
    $script:TmdbCacheDirty = $false

    if (-not (Test-Path -LiteralPath $TMDB_CACHE_PATH)) {
        return
    }

    try {
        $rawCache = Get-Content -LiteralPath $TMDB_CACHE_PATH -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($rawCache)) {
            return
        }

        $cacheContent = $rawCache | ConvertFrom-Json -ErrorAction Stop
        foreach ($entry in @($cacheContent.Entries)) {
            if ($null -eq $entry -or [string]::IsNullOrWhiteSpace($entry.Key)) {
                continue
            }

            $results = @()
            if ($null -ne $entry.Results) {
                $results = @($entry.Results)
            }

            $script:TmdbDiskCache[$entry.Key] = [ordered]@{
                CachedAtUtc = [string]$entry.CachedAtUtc
                ExpiresAtUtc = [string]$entry.ExpiresAtUtc
                EndpointType = [string]$entry.EndpointType
                Query = [string]$entry.Query
                Year = if ($null -eq $entry.Year) { $null } else { [string]$entry.Year }
                Results = $results
            }
        }
    } catch {
        Write-Warning "[CACHE] Cache disque JSON invalide ou illisible. Reprise avec un cache vide."
        $script:TmdbDiskCache = @{}
    }
}

function Get-TmdbCachedResponse {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [ValidateSet("movie","tv")]
        [string]$EndpointType,

        [Parameter(Mandatory=$true)]
        [string]$Query,

        [AllowNull()]
        [string]$Year,

        [Parameter(Mandatory=$true)]
        [ValidateSet("WithYear","NoYear")]
        [string]$QueryMode
    )

    $cacheKey = Get-NormalizedLookupKey -EndpointType $EndpointType -Query $Query -Year $Year -QueryMode $QueryMode
    $nowUtc = [datetime]::UtcNow

    if ($script:TmdbMemoryCache.ContainsKey($cacheKey)) {
        $cacheEntry = $script:TmdbMemoryCache[$cacheKey]
        if ([datetime]$cacheEntry.ExpiresAtUtc -gt $nowUtc) {
            Write-Host "[CACHE HIT MEM] $cacheKey" -ForegroundColor DarkGray
            return New-TmdbResponseFromResults -Results $cacheEntry.Results
        }

        Write-Host "[CACHE STALE] $cacheKey" -ForegroundColor DarkGray
        [void]$script:TmdbMemoryCache.Remove($cacheKey)
    }

    if ($script:TmdbDiskCache.ContainsKey($cacheKey)) {
        $cacheEntry = $script:TmdbDiskCache[$cacheKey]
        if ([datetime]$cacheEntry.ExpiresAtUtc -gt $nowUtc) {
            $script:TmdbMemoryCache[$cacheKey] = $cacheEntry
            Write-Host "[CACHE HIT DISK] $cacheKey" -ForegroundColor DarkGray
            return New-TmdbResponseFromResults -Results $cacheEntry.Results
        }

        Write-Host "[CACHE STALE] $cacheKey" -ForegroundColor DarkGray
        [void]$script:TmdbDiskCache.Remove($cacheKey)
        $script:TmdbCacheDirty = $true
    }

    Write-Host "[CACHE MISS] $cacheKey" -ForegroundColor DarkGray
    return $null
}

function Set-TmdbCachedResponse {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [ValidateSet("movie","tv")]
        [string]$EndpointType,

        [Parameter(Mandatory=$true)]
        [string]$Query,

        [AllowNull()]
        [string]$Year,

        [Parameter(Mandatory=$true)]
        [ValidateSet("WithYear","NoYear")]
        [string]$QueryMode,

        [Parameter(Mandatory=$true)]
        [psobject]$Response
    )

    $results = @()
    if ($null -ne $Response.results) {
        $results = @($Response.results)
    }

    $ttlDays = if ($results.Count -gt 0) { $TMDB_CACHE_TTL_HIT_DAYS } else { $TMDB_CACHE_TTL_MISS_DAYS }
    $nowUtc = [datetime]::UtcNow
    $cacheKey = Get-NormalizedLookupKey -EndpointType $EndpointType -Query $Query -Year $Year -QueryMode $QueryMode

    $cacheEntry = [ordered]@{
        CachedAtUtc = $nowUtc.ToString("o")
        ExpiresAtUtc = $nowUtc.AddDays($ttlDays).ToString("o")
        EndpointType = $EndpointType
        Query = $Query
        Year = $Year
        Results = $results
    }

    $script:TmdbMemoryCache[$cacheKey] = $cacheEntry
    $script:TmdbDiskCache[$cacheKey] = $cacheEntry
    $script:TmdbCacheDirty = $true
}

function Save-TmdbCacheSafely {
    [CmdletBinding()]
    param ()

    if (-not $script:TmdbCacheDirty) {
        return
    }

    if (-not (Test-Path -LiteralPath $TMDB_CACHE_DIR)) {
        $null = New-Item -Path $TMDB_CACHE_DIR -ItemType Directory -Force
    }

    $entries = foreach ($item in ($script:TmdbDiskCache.GetEnumerator() | Sort-Object Key)) {
        [ordered]@{
            Key = $item.Key
            CachedAtUtc = $item.Value.CachedAtUtc
            ExpiresAtUtc = $item.Value.ExpiresAtUtc
            EndpointType = $item.Value.EndpointType
            Query = $item.Value.Query
            Year = $item.Value.Year
            Results = @($item.Value.Results)
        }
    }

    $payload = [ordered]@{
        Version = 1
        SavedAtUtc = [datetime]::UtcNow.ToString("o")
        Entries = @($entries)
    }

    $tempPath = '{0}.{1}.tmp' -f $TMDB_CACHE_PATH, ([guid]::NewGuid().ToString('N'))

    try {
        $json = $payload | ConvertTo-Json -Depth 20
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($tempPath, $json, $utf8NoBom)
        Move-Item -LiteralPath $tempPath -Destination $TMDB_CACHE_PATH -Force
        $script:TmdbCacheDirty = $false
    } catch {
        Write-Warning "[CACHE] Échec d'écriture du cache : $($_.Exception.Message)"
    } finally {
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-TmdbApi {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [string]$Uri,

        [Parameter(Mandatory=$true)]
        [hashtable]$Params
    )

    $Params.api_key = $API_KEY
    $Params.language = "fr-FR"
    $Params.include_adult = "false"

    $queryString = ($Params.GetEnumerator() | Where-Object { $_.Value } |
        ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString($_.Value))" }) -join "&"
    $fullUri = "${Uri}?${queryString}"

    $retry = 0
    while ($retry -lt 3) {
        try {
            return Invoke-RestMethod -Uri $fullUri -Method Get -TimeoutSec 10
        } catch {
            $statusCode = $null
            if ($_.Exception.Response) {
                try {
                    $statusCode = [int]$_.Exception.Response.StatusCode
                } catch {
                    $statusCode = $null
                }
            }

            if ($statusCode -eq 429) {
                $sleepSeconds = [int][Math]::Pow(2, $retry + 1)
                Write-Warning "[API] Rate limit 429 — attente ${sleepSeconds}s..."
                Start-Sleep -Seconds $sleepSeconds
                $retry++
            } else {
                Write-Warning "[API] Erreur HTTP : $($_.Exception.Message)"
                return $null
            }
        }
    }

    Write-Warning "[API] Rate limit persistant après 3 tentatives — fichier ignoré."
    return $null
}

function Clean-FilmTitle {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [string]$Title
    )

    # 1. Caractères de contrôle / symboles Unicode parasites
    $Title = $Title -replace '[\p{C}\p{So}]', ''
    # 2. Séparateurs courants → espaces
    $Title = $Title -replace '[._]', ' '
    # 3. Tags entre crochets : [BluRay], [SubFR], [1080p]
    $Title = $Title -replace '\[[^\]]*\]', ''
    # 4. Plage d'années → garder la seconde : 2018-2022 → 2022
    $Title = $Title -replace '(19|20)(\d{2})-(19|20)(\d{2})', '$3$4'

    # ---------------------------------------------------------------
    # 5. COUPURE PRIMAIRE : "Titre ANNÉE TOKEN_TECHNIQUE ..."
    #    Couvre le pattern dominant : "Paycheck 2003 MULTi 1080p ..."
    #    Sûr : conditionné à la présence d'une année avant le token.
    # ---------------------------------------------------------------
    $techTokens = 'MULTI|MULTi|VFF|VFi|VF[123i]?|VOF|VOQ|VOSTFR|FRENCH|TrueFrench|HDLight|' +
                  'x26[45]|H\.?26[45]|HEVC|AVC|BluRay|Blu Ray|BDRip|WEB[\. -]?DL|WEBRip|' +
                  'HDTV|UHD|4K|2160p|1080[ip]|720p|576p|480p|DVDRip|DVDScr|CAM|' +
                  'DTS|AC3|DDP|EAC3|AAC|TrueHD|ATMOS|DD[57]|' +
                  'HDR10?|SDR|10bit|8bit|REPACK|PROPER|EXTENDED|THEATRICAL|REMUX|CUSTOM|' +
                  'REMASTERED|UNRATED|' +
                  'Directors? Cut|Director s Cut|Extended Cut|Theatrical Cut|Final Cut|Special Edition'
    $Title = $Title -replace "(?i)\b((19|20)\d{2})\s+($techTokens)\b.*$", '$1'

    # ---------------------------------------------------------------
    # 6. COUPURE SECONDAIRE : tokens sans ambiguïté même sans année
    #    ("1080p", "BDRip"... n'apparaissent jamais dans un titre légitime)
    # ---------------------------------------------------------------
    $safeTokens = '(?i)\b(2160p|1080[ip]|720p|576p|480p|BDRip|WEB[\.\-]?DL|WEBRip|HDLight|' +
                  'x26[45]|HEVC|HDR10?|REMUX|DVDRip|DVDScr|' +
                  'MULTI|VFF|VF[123i]?|VOF|VOQ|VOSTFR|FRENCH|TrueFrench)\b.*$'
    $Title = $Title -replace $safeTokens, ''

    # 7. Coupure rétrocompat : séparateur tiret + tag technique
    $dashTags = '(?i)\s*[-–]\s*(2160p|1080p|720p|4K|UHD|Blu-?ray|BDRip|HDTV|WEB-?DL|WEBRip|' +
                'VFF|VFi|VF[123i]?|VOSTFR|FRENCH|MULTI|x26[45]|H\.?265|HEVC|' +
                'DTS|AC3|DDP|EAC3|TrueHD|10bit|8bit|REPACK|REMUX).*$'
    $Title = $Title -replace $dashTags, ''

    # 8. Suffixe " - GroupName" résiduel en toute fin de chaîne.
    #    Risque limité : appliqué après les coupures techniques, donc le titre
    #    légitime "Titre - Suite" aurait déjà été tronqué à "Titre" à l'étape 7.
    $Title = $Title -replace '\s+-\s*[A-Za-z0-9]+\s*$', ''

    # 9. Tronquer après "(YYYY)" si des résidus subsistent — ex: "Titre (2003) REPACK"
    $Title = $Title -replace '(\((19|20)\d{2}\)).*', '$1'

    # 10. Parenthèses non-années résiduelles : (BluRay), (VOSTFR)
    $Title = $Title -replace '\([^)0-9][^)]*\)', ''

    # 11. Normaliser les espaces
    return ($Title -replace '\s+', ' ').Trim()
}

function Format-NtfsName {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [string]$Title
    )

    $invalid = [IO.Path]::GetInvalidFileNameChars() -join ''
    return ($Title -replace "[$invalid]", '').Trim()
}

function Process-MediaFile {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [System.IO.FileInfo]$File
    )

    $baseName = $File.BaseName
    $isSeries = $false
    $isAnime = $baseName -match '^\[[^\]]+\]'
    $season = ''
    $episode = ''

    if ($baseName -match '(?i)s(\d{1,2})e(\d{1,2})') {
        $isSeries = $true
        $season = "{0:D2}" -f [int]$Matches[1]
        $episode = "{0:D2}" -f [int]$Matches[2]
    }

    $cleanTitle = Clean-FilmTitle $baseName

    $queryYear = if ($cleanTitle -match '\(?((?:19|20)\d{2})\)?') { $Matches[1] } else { $null }
    if ($queryYear) {
        $cleanTitle = ($cleanTitle -replace "\(?$([regex]::Escape($queryYear))\)?", '').Trim()
        $cleanTitle = ($cleanTitle -replace '\(\s*\)', '' -replace '\s+', ' ').Trim()
    }

    if ([string]::IsNullOrWhiteSpace($cleanTitle)) {
        Write-Host "[SKIP] Titre vide après nettoyage : $($File.Name)" -ForegroundColor DarkGray
        $script:Stats.Skipped++
        return
    }

    $normalizedCleanTitle = Get-NormalizedText $cleanTitle
    $endpointType = if ($isSeries) { "tv" } else { "movie" }
    $endpoint = if ($isSeries) { "https://api.themoviedb.org/3/search/tv" } else { "https://api.themoviedb.org/3/search/movie" }
    $primaryQueryMode = if ($queryYear) { "WithYear" } else { "NoYear" }

    $response = Get-TmdbCachedResponse -EndpointType $endpointType -Query $cleanTitle -Year $queryYear -QueryMode $primaryQueryMode
    if ($null -eq $response) {
        $response = Invoke-TmdbApi -Uri $endpoint -Params @{ query = $cleanTitle; year = $queryYear }
        if ($null -ne $response) {
            Set-TmdbCachedResponse -EndpointType $endpointType -Query $cleanTitle -Year $queryYear -QueryMode $primaryQueryMode -Response $response
        }
    }

    if ((!$response -or $response.results.Count -eq 0) -and $queryYear) {
        Write-Host "[RETRY] '$cleanTitle' sans filtre année..." -ForegroundColor DarkGray

        $response = Get-TmdbCachedResponse -EndpointType $endpointType -Query $cleanTitle -Year $null -QueryMode "NoYear"
        if ($null -eq $response) {
            $response = Invoke-TmdbApi -Uri $endpoint -Params @{ query = $cleanTitle }
            if ($null -ne $response) {
                Set-TmdbCachedResponse -EndpointType $endpointType -Query $cleanTitle -Year $null -QueryMode "NoYear" -Response $response
            }
        }
    }

    if (!$response -or $response.results.Count -eq 0) {
        Write-Host "[NON TROUVÉ] '$cleanTitle'" -ForegroundColor Red
        $script:Stats.NotFound++
        return
    }

    $scored = $response.results |
        ForEach-Object {
            $titleFr = if ($isSeries) { $_.name } else { $_.title }
            $titleOrig = if ($isSeries) { $_.original_name } else { $_.original_title }
            $hasFrenchDisplayTitle = -not [string]::IsNullOrWhiteSpace($titleFr)
            $scoreFr = Get-MatchScore -NormalizedQuery $normalizedCleanTitle -Candidate $titleFr
            $scoreVo = Get-MatchScore -NormalizedQuery $normalizedCleanTitle -Candidate $titleOrig

            [PSCustomObject]@{
                Result = $_
                HasFrenchDisplayTitle = $hasFrenchDisplayTitle
                ScoreFr = $scoreFr
                ScoreVo = $scoreVo
                TitleFr = if ($hasFrenchDisplayTitle) { $titleFr.Trim() } else { '' }
                TitleOrig = if ([string]::IsNullOrWhiteSpace($titleOrig)) { '' } else { $titleOrig.Trim() }
            }
        } |
        Sort-Object -Property `
            @{ Expression = { $_.HasFrenchDisplayTitle }; Descending = $true }, `
            @{ Expression = { $_.ScoreFr }; Descending = $true }, `
            @{ Expression = { $_.ScoreVo }; Descending = $true } |
        Select-Object -First 1

    $tmdbResult = $scored.Result
    $officialTitle = $scored.TitleFr
    $originalTitle = $scored.TitleOrig
    $hasFrenchDisplayTitle = $scored.HasFrenchDisplayTitle
    $scoreFr = $scored.ScoreFr
    $scoreVo = $scored.ScoreVo
    $officialYear = if ($isSeries) { $tmdbResult.first_air_date -replace '-.*', '' } else { $tmdbResult.release_date -replace '-.*', '' }

    if (-not $hasFrenchDisplayTitle) {
        $originalLabel = if ([string]::IsNullOrWhiteSpace($originalTitle)) { 'N/A' } else { $originalTitle }
        Write-Host "[SKIP FR] Titre FR absent : $($File.Name)  |  Recherche='$cleanTitle'  |  VO='$originalLabel'" -ForegroundColor DarkGray
        $script:Stats.Skipped++
        return
    }

    if ([string]::IsNullOrWhiteSpace($officialYear)) {
        Write-Host "[SKIP] Date TMDB absente pour '$officialTitle'" -ForegroundColor DarkGray
        $script:Stats.Skipped++
        return
    }

    if ($queryYear) {
        $deltaYear = [Math]::Abs([int]$queryYear - [int]$officialYear)
        if ($deltaYear -gt $YEAR_TOLERANCE) {
            Write-Host "[SKIP ANNÉE +$deltaYear] $($File.Name)  (fichier=$queryYear, TMDB=$officialYear)" -ForegroundColor DarkGray
            $script:Stats.Rejected++
            return
        }
    }

    if ($isSeries -and $script:SkipSeriesMap.ContainsKey($officialTitle)) {
        Write-Host "[SÉRIE IGNORÉE] $($File.Name)" -ForegroundColor DarkGray
        $script:Stats.Skipped++
        return
    }

    $threshold = if ($isAnime) { $SIMILARITY_THRESHOLD_ANIME } else { $SIMILARITY_THRESHOLD }
    $suffix = if ($isSeries) { " - S${season}E${episode}" } else { '' }
    $safeOfficialTitle = Format-NtfsName $officialTitle

    if ([string]::IsNullOrWhiteSpace($safeOfficialTitle)) {
        Write-Host "[SKIP FR] Titre FR invalide après normalisation NTFS : $($File.Name)" -ForegroundColor DarkGray
        $script:Stats.Skipped++
        return
    }

    $newFileName = "${safeOfficialTitle} ($officialYear)${suffix}$($File.Extension)"
    $newPath = Join-Path $File.DirectoryName $newFileName

    if ($File.Name -eq $newFileName) {
        $script:Stats.Skipped++
        return
    }

    if ($scoreFr -ge $threshold) {
        Write-Host "[MATCH FR $scoreFr] $officialTitle ($officialYear)" -ForegroundColor Cyan
        Write-Host "    OLD : $($File.Name)" -ForegroundColor Red
        Write-Host "    NEW : $newFileName" -ForegroundColor Green

        if ($DryRun) {
            $script:Stats.Renamed++
            return
        }

        $promptMsg = "ACTUEL  : $($File.Name)`nNOUVEAU : $newFileName`n`nConfirmer le renommage ?"

        if ($isSeries) {
            $choices = @(
                [System.Management.Automation.Host.ChoiceDescription]::new("&Yes", "Renommer ce fichier")
                [System.Management.Automation.Host.ChoiceDescription]::new("&No", "Ignorer ce fichier")
                [System.Management.Automation.Host.ChoiceDescription]::new("&Skip série", "Ignorer toute la série")
                [System.Management.Automation.Host.ChoiceDescription]::new("&Quit", "Arrêter le script")
            )
            $decision = $Host.UI.PromptForChoice("Match FR ($scoreFr)", $promptMsg, $choices, 0)
            switch ($decision) {
                0 {
                    if (Test-Path -LiteralPath $newPath) {
                        Write-Warning "Destination existe déjà."
                        $script:Stats.Skipped++
                    } else {
                        Rename-Item -LiteralPath $File.FullName -NewName $newFileName
                        Write-Host " -> OK" -ForegroundColor Green
                        $script:Stats.Renamed++
                    }
                }
                1 { $script:Stats.Skipped++ }
                2 {
                    $script:SkipSeriesMap[$officialTitle] = $true
                    $script:Stats.Skipped++
                }
                3 { throw [System.OperationCanceledException]::new("Renommage interrompu par l'utilisateur.") }
            }
        } else {
            $choices = @(
                [System.Management.Automation.Host.ChoiceDescription]::new("&Yes", "Renommer ce fichier")
                [System.Management.Automation.Host.ChoiceDescription]::new("&No", "Ignorer ce fichier")
                [System.Management.Automation.Host.ChoiceDescription]::new("&Quit", "Arrêter le script")
            )
            $decision = $Host.UI.PromptForChoice("Match FR ($scoreFr)", $promptMsg, $choices, 0)
            switch ($decision) {
                0 {
                    if (Test-Path -LiteralPath $newPath) {
                        Write-Warning "Destination existe déjà."
                        $script:Stats.Skipped++
                    } else {
                        Rename-Item -LiteralPath $File.FullName -NewName $newFileName
                        Write-Host " -> OK" -ForegroundColor Green
                        $script:Stats.Renamed++
                    }
                }
                1 { $script:Stats.Skipped++ }
                2 { throw [System.OperationCanceledException]::new("Renommage interrompu par l'utilisateur.") }
            }
        }
    } else {
        $isVoAssisted = $scoreVo -ge $threshold

        if ($isVoAssisted) {
            Write-Host "[MATCH VO ASSISTÉ] FR=$scoreFr VO=$scoreVo  |  $($File.Name)  |  SUG: $officialTitle ($officialYear)" -ForegroundColor Yellow
        } else {
            Write-Host "[SCORE FAIBLE] FR=$scoreFr VO=$scoreVo  |  $($File.Name)  |  SUG: $officialTitle ($officialYear)" -ForegroundColor Yellow
        }

        if ($DryRun) {
            $script:Stats.Rejected++
            return
        }

        $promptLow = if ($isVoAssisted) {
            "ACTUEL  : $($File.Name)`nSUGGÉRÉ : $newFileName`n`nTitre FR sous le seuil (FR=$scoreFr), candidat retrouvé via VO (VO=$scoreVo). Forcer quand même ?"
        } else {
            "ACTUEL  : $($File.Name)`nSUGGÉRÉ : $newFileName`n`nCorrespondance faible — forcer quand même ?"
        }
        $choicesLow = @(
            [System.Management.Automation.Host.ChoiceDescription]::new("&Force", "Forcer le renommage")
            [System.Management.Automation.Host.ChoiceDescription]::new("&No", "Ignorer ce fichier")
            [System.Management.Automation.Host.ChoiceDescription]::new("&Quit", "Arrêter le script")
        )
        $decisionLow = if ($isVoAssisted) {
            $Host.UI.PromptForChoice("Match VO assisté", $promptLow, $choicesLow, 1)
        } else {
            $Host.UI.PromptForChoice("Score faible (FR=$scoreFr / VO=$scoreVo)", $promptLow, $choicesLow, 1)
        }
        switch ($decisionLow) {
            0 {
                if (Test-Path -LiteralPath $newPath) {
                    Write-Warning "Destination existe déjà."
                    $script:Stats.Skipped++
                } else {
                    Rename-Item -LiteralPath $File.FullName -NewName $newFileName
                    Write-Host " -> FORCÉ OK" -ForegroundColor Green
                    $script:Stats.Renamed++
                }
            }
            1 { $script:Stats.Rejected++ }
            2 { throw [System.OperationCanceledException]::new("Renommage interrompu par l'utilisateur.") }
        }
    }
}

# =============================================================================
# TRAITEMENT
# =============================================================================
Initialize-TmdbCache

$foundAny = $false

try {
    Get-ChildItem -Path $TargetDir -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Extension.TrimStart('.').ToLowerInvariant() -in $EXTENSIONS -and
            $_.Attributes -notmatch "Hidden|System"
        } |
        ForEach-Object {
            $foundAny = $true
            Process-MediaFile -File $_
        }
} catch [System.OperationCanceledException] {
    # Arrêt demandé par l'utilisateur via PromptForChoice : on conserve les stats.
} finally {
    Save-TmdbCacheSafely
}

if (-not $foundAny) {
    Write-Warning "Aucun fichier vidéo trouvé dans $TargetDir."
    exit 0
}

Write-Host ("`nTerminé — Renommés : {0}  |  Ignorés : {1}  |  Non trouvés : {2}  |  Rejetés : {3}" -f `
    $script:Stats.Renamed, $script:Stats.Skipped, $script:Stats.NotFound, $script:Stats.Rejected) -ForegroundColor Green
