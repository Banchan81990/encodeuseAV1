# ============================================================
# Migration du cache TMDB : ajoute OriginalLanguage,
# ProductionCountries, OriginCountry et CastNames
# pour toutes les entrees existantes (776 films).
# Lance une seule fois, puis le cache est complet.
# ============================================================

param(
    [string]$ApiKey    = '',
    [string]$CachePath = 'C:\ffmpeg\tmdb_cache.json',
    [int]$DelayMs      = 260   # ~260ms entre requetes = ~3.8 req/sec << limite 50/sec TMDB
)

# Résolution sécurisée de la clé TMDB si non fournie en paramètre
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    if (-not [string]::IsNullOrWhiteSpace($env:TMDB_API_KEY)) {
        $ApiKey = $env:TMDB_API_KEY
    }
    else {
        $secretPath = Join-Path $env:LOCALAPPDATA 'ClassementFilms\tmdb-api-key.dat'
        if (Test-Path -LiteralPath $secretPath -PathType Leaf) {
            $encrypted = Get-Content -LiteralPath $secretPath -Raw -ErrorAction Stop
            $secure = ConvertTo-SecureString -String $encrypted -ErrorAction Stop
            $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
            try { $ApiKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr); $secure.Dispose() }
        }
        else {
            Write-Error "Clé API TMDB introuvable. Spécifier -ApiKey ou définir `$env:TMDB_API_KEY."
            exit 1
        }
    }
}

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $CachePath)) {
    Write-Error "Cache introuvable : $CachePath"
    exit 1
}

Write-Host "Chargement du cache..." -ForegroundColor Cyan
$json    = Get-Content -LiteralPath $CachePath -Raw | ConvertFrom-Json
$movies  = $json.Movies
$props   = @($movies.psobject.properties)
$total   = $props.Count
$updated = 0
$skipped = 0
$errors  = 0

Write-Host "Total films en cache : $total" -ForegroundColor Cyan
Write-Host ""

$idx = 0
foreach ($prop in $props) {
    $idx++
    $key  = $prop.Name
    $item = $prop.Value

    # Deja enrichi
    if ($item -and $item.PSObject.Properties['OriginalLanguage'] -ne $null) {
        $skipped++
        continue
    }

    # Entree null (film non trouve precedemment) : on ignore
    if (-not $item -or -not $item.TmdbId) {
        $skipped++
        continue
    }

    $pct = [math]::Round(($idx / $total) * 100)
    Write-Progress -Activity "Migration cache TMDB" `
        -Status "[$idx/$total] $($item.Title)" `
        -PercentComplete $pct

    try {
        $uri = "https://api.themoviedb.org/3/movie/$($item.TmdbId)?api_key=$ApiKey&language=fr-FR&append_to_response=credits"
        $details = Invoke-RestMethod -Uri $uri -TimeoutSec 20

        # Pays de production
        $prodCountries = @()
        if ($details.production_countries) {
            $prodCountries = @($details.production_countries | ForEach-Object { $_.iso_3166_1 })
        }
        $originCountries = @()
        if ($details.origin_country) {
            $originCountries = @($details.origin_country)
        }

        # Casting (top 10)
        $castNames = @()
        if ($details.credits -and $details.credits.cast) {
            $castNames = @($details.credits.cast | Select-Object -First 10 | ForEach-Object { $_.name })
        }

        # Realisateur
        $director = $details.credits.crew |
            Where-Object { $_.job -eq 'Director' } |
            Select-Object -First 1 -ExpandProperty name

        # Reconstruire l'entree enrichie
        $enriched = [pscustomobject]@{
            TmdbId              = $details.id
            Title               = $details.title
            OriginalTitle       = $details.original_title
            ReleaseDate         = $details.release_date
            Year                = if ($details.release_date -match '^\d{4}') { [int]$details.release_date.Substring(0,4) } else { $null }
            Director            = $director
            GenreNames          = @($details.genres | ForEach-Object { $_.name })
            BelongsToCollection = $details.belongs_to_collection
            OriginalLanguage    = $details.original_language
            ProductionCountries = $prodCountries
            OriginCountry       = $originCountries
            CastNames           = $castNames
        }

        $movies.$key = $enriched
        $updated++

        if ($updated % 50 -eq 0) {
            Write-Host "  [$idx/$total] $updated mis a jour..." -ForegroundColor DarkGray
        }
    }
    catch {
        $errors++
        Write-Warning "  Erreur pour '$($item.Title)' (TmdbId=$($item.TmdbId)): $($_.Exception.Message)"
        # Pause plus longue en cas d'erreur (rate limit probable)
        Start-Sleep -Milliseconds 2000
        continue
    }

    Start-Sleep -Milliseconds $DelayMs
}

Write-Progress -Activity "Migration cache TMDB" -Completed

Write-Host ""
Write-Host "=== Migration terminee ===" -ForegroundColor Green
Write-Host "  Mis a jour : $updated" -ForegroundColor Green
Write-Host "  Deja OK    : $skipped" -ForegroundColor DarkGray
Write-Host "  Erreurs    : $errors" -ForegroundColor $(if ($errors -gt 0) { 'Yellow' } else { 'DarkGray' })

# Sauvegarde
Write-Host ""
Write-Host "Sauvegarde du cache enrichi..." -ForegroundColor Cyan
$export = [pscustomobject]@{
    Movies  = $movies
    TvShows = $json.TvShows
}
$export | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $CachePath -Encoding UTF8 -Force
Write-Host "Cache sauvegarde : $CachePath" -ForegroundColor Green

# Invalider le cache d'index pour forcer un re-scan avec les nouvelles donnees
$indexCachePath = 'C:\ffmpeg\library_index_cache.json'
if (Test-Path -LiteralPath $indexCachePath) {
    Remove-Item -LiteralPath $indexCachePath -Force
    Write-Host "Cache d'index bibliotheque invalide (sera re-genere au prochain lancement)." -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "Migration complete ! Le prochain lancement du script de classement" -ForegroundColor Cyan
Write-Host "detectera correctement tous les films francais via TMDB." -ForegroundColor Cyan
Write-Host ""
Write-Host "Appuyez sur Entree pour quitter..."
Read-Host
