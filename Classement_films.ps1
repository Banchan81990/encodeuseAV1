#Requires -Version 7.0

[CmdletBinding(SupportsShouldProcess = $true)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSReviewUnusedParameter',
    'ConfigureTmdbKey',
    Justification = 'Utilisé dans le bloc principal gardé.'
)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSReviewUnusedParameter',
    'TmdbApiKey',
    Justification = 'Utilisé dans le bloc principal gardé.'
)]
param(
    [Parameter()]
    [string]$LibraryRoot = 'Y:\Movies\films',

    [Parameter()]
    [string]$ScanRoot = '',

    [Parameter()]
    [string]$ReportPath = '',

    [Parameter()]
    [switch]$Apply,

    [Parameter()]
    [switch]$CreateStructure,

    [Parameter()]
    [switch]$ConfirmEmptyFolderCleanup,

    [Parameter()]
    [switch]$MergeSagaDuplicates,

    [Parameter()]
    [switch]$ConfigureTmdbKey,

    [Parameter()]
    [string[]]$Extensions = @('.mkv', '.mp4', '.m4v', '.avi', '.mov', '.ts', '.m2ts'),

    [Parameter()]
    [string]$TmdbApiKey = '',

    [Parameter()]
    [int]$TmdbTimeoutSec = 15,

    [Parameter()]
    [ValidateRange(100, 5000)]
    [int]$TmdbMinRequestIntervalMs = 250,

    # Budget de requêtes par session (0 = illimité, aucun quota sur le nombre de films scannés dans 99_a_trier)
    [Parameter()]
    [ValidateRange(0, 1000000)]
    [int]$TmdbMaxRequestsPerSession = 0,

    # Nombre minimum de films pour qu'une saga soit effective (dossier cree)
    [Parameter()]
    [int]$MinSagaSize = 2,

    # Nombre minimum de films pour qu'un dossier realisateur soit cree dynamiquement
    [Parameter()]
    [int]$MinDirectorSize = 8,

    # Desactiver le scan de toute la bibliotheque pour la detection dynamique (plus rapide, moins precis)
    [Parameter()]
    [switch]$SkipLibraryScan,

    [Parameter()]
    [switch]$ForceLibraryIndexRebuild,

    [Parameter()]
    [string]$TmdbCachePath = '',

    [Parameter()]
    [string]$TmdbSagaListsPath = '',

    [Parameter()]
    [string]$LibraryIndexCachePath = '',

    [Parameter()]
    [ValidateRange(2, 300)]
    [int]$ActivityHeartbeatSec = 10,

    [Parameter()]
    [switch]$NoPause
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($TmdbCachePath)) {
    $TmdbCachePath = Join-Path $PSScriptRoot 'tmdb_cache.json'
}
else {
    $TmdbCachePath = [System.IO.Path]::GetFullPath($TmdbCachePath)
}
$script:TmdbCachePath = $TmdbCachePath
if ([string]::IsNullOrWhiteSpace($TmdbSagaListsPath)) {
    $TmdbSagaListsPath = Join-Path $PSScriptRoot 'sagas_tmdb_lists.json'
}
$script:TmdbSagaListMovieIndex = @{}
if ([string]::IsNullOrWhiteSpace($LibraryIndexCachePath)) {
    $LibraryIndexCachePath = Join-Path `
        $PSScriptRoot `
        'library_index_cache.json'
}
else {
    $LibraryIndexCachePath =
        [System.IO.Path]::GetFullPath($LibraryIndexCachePath)
}
$script:LibraryIndexCachePath = $LibraryIndexCachePath
$script:LibraryIndexCacheSchemaVersion = 3
$script:LibraryIndexSelectionPolicyVersion = 'tmdb-match-task12-v2-adjacent-year-french-origin-v2-asian-origin-v1-disney-pixar-v1-folder-nfc-colon-v1'

$ManagedFolders = @(
    '00_a_encoder',
    'a_encoder',
    '01_collections',
    '02_films',
    '03_animation',
    '04_documentaires',
    '05_concerts_captations',
    '06_series',
    '99_a_trier'
)

$DefaultStructure = @(
    '00_a_encoder',
    '01_collections\realisateurs',
    '01_collections\sagas',
    '01_collections\univers',
    '02_films',
    '03_animation',
    '04_documentaires',
    '05_concerts_captations',
    '06_series',
    '99_a_trier'
)

$LegacyFilmSubfolders = @(
    '1950_et_avant',
    '1960',
    '1970',
    '1980',
    '1990',
    '2000',
    '2010',
    '2020'
)

# A personnaliser librement: on ne cree une collection que si elle a une vraie utilite.
$DirectorCollections = @{
    'John Woo' = @(
        'A Better Tomorrow',
        'A Better Tomorrow II',
        'Bullet in the Head',
        'Hard Boiled',
        'Le Syndicat du crime',
        'The Killer'
    )
    'James Cameron' = @(
        'Aliens',
        'Avatar',
        'Avatar: The Way of Water',
        'The Abyss',
        'Terminator 2: Judgment Day',
        'The Terminator',
        'Titanic',
        'True Lies'
    )
    'John Carpenter' = @(
        'Big Trouble in Little China',
        'Christine',
        'Escape from L.A.',
        'Escape from New York',
        'Halloween',
        'Prince of Darkness',
        'They Live',
        'The Fog',
        'The Thing'
    )
    'Martin Scorsese' = @(
        'After Hours',
        'Casino',
        'Goodfellas',
        'Killers of the Flower Moon',
        'Mean Streets',
        'Raging Bull',
        'Shutter Island',
        'Taxi Driver',
        'The Departed',
        'The Irishman',
        'The King of Comedy',
        'The Wolf of Wall Street'
    )
    'Michael Mann' = @(
        'Blackhat',
        'Collateral',
        'Heat',
        'Manhunter',
        'Miami Vice',
        'Public Enemies',
        'The Insider',
        'Thief'
    )
    'Paul Verhoeven' = @(
        'Basic Instinct',
        'Black Book',
        'Elle',
        'RoboCop',
        'Showgirls',
        'Starship Troopers',
        'Total Recall'
    )
    'Quentin Tarantino' = @(
        'Death Proof',
        'Django Unchained',
        'Inglourious Basterds',
        'Jackie Brown',
        'Kill Bill: Vol. 1',
        'Kill Bill: Vol. 2',
        'Once Upon a Time... in Hollywood',
        'Pulp Fiction',
        'Reservoir Dogs',
        'The Hateful Eight'
    )
    'Ridley Scott' = @(
        'Alien',
        'American Gangster',
        'Blade Runner',
        'Black Hawk Down',
        'Gladiator',
        'Hannibal',
        'Kingdom of Heaven',
        'Legend',
        'Prometheus',
        'The Last Duel',
        'The Martian',
        'Thelma & Louise'
    )
    'Steven Spielberg' = @(
        '1941',
        'A.I. Artificial Intelligence',
        'Amistad',
        'Bridge of Spies',
        'Catch Me If You Can',
        'Close Encounters of the Third Kind',
        'Duel',
        'E.T. the Extra-Terrestrial',
        'Empire of the Sun',
        'Hook',
        'Indiana Jones and the Last Crusade',
        'Indiana Jones and the Temple of Doom',
        'Jaws',
        'Jurassic Park',
        'Lincoln',
        'Minority Report',
        'Munich',
        'Ready Player One',
        'Saving Private Ryan',
        'Schindler''s List',
        'The Adventures of Tintin',
        'The Fabelmans',
        'The Lost World: Jurassic Park',
        'The Post',
        'War of the Worlds',
        'West Side Story'
    )
    'J.J. Abrams' = @(
        'Mission: Impossible III',
        'Star Trek',
        'Super 8',
        'Star Trek Into Darkness',
        'Star Wars: The Force Awakens',
        'Star Trek Beyond',
        'Star Wars: The Rise of Skywalker'
    )
}

$SagaCollections = @{
    'Alien' = @(
        'Alien',
        'Aliens',
        'Alien 3',
        'Alien Resurrection',
        'Prometheus',
        'Alien Covenant'
    )
    'Batman' = @(
        'Batman',
        'Batman Returns',
        'Batman Forever',
        'Batman & Robin',
        'Batman Begins',
        'The Dark Knight',
        'The Dark Knight Rises',
        'The Batman'
    )
    'Blade Runner' = @(
        'Blade Runner',
        'Blade Runner 2049'
    )
    'Die Hard' = @(
        'Die Hard',
        'Die Hard 2',
        'Die Hard with a Vengeance',
        'Live Free or Die Hard',
        'A Good Day to Die Hard'
    )
    'James Bond' = @(
        'James Bond 007 contre Dr. No',
        'Bons baisers de Russie',
        'Goldfinger',
        'Opération Tonnerre',
        'Jamais plus jamais',
        'On ne vit que deux fois',
        'Au service secret de Sa Majesté',
        'Les diamants sont éternels',
        'Vivre et laisser mourir',
        'L''homme au pistolet d''or',
        'L''Espion qui m''aimait',
        'Moonraker',
        'Rien que pour vos yeux',
        'Octopussy',
        'Dangereusement vôtre',
        'Tuer n''est pas jouer',
        'Permis de tuer',
        'GoldenEye',
        'Demain ne meurt jamais',
        'Le monde ne suffit pas',
        'Meurs un autre jour',
        'Casino Royale',
        'Quantum of Solace',
        'Skyfall',
        'Spectre',
        'Mourir peut attendre'
    )
    'Mad Max' = @(
        'Mad Max',
        'Mad Max 2',
        'Mad Max Beyond Thunderdome',
        'Mad Max: Fury Road',
        'Furiosa: A Mad Max Saga'
    )
    'Ocean''s' = @(
        'Ocean''s Eleven',
        'Ocean''s Twelve',
        'Ocean''s Thirteen',
        'Ocean''s 8'
    )
    'Rambo' = @(
        'First Blood',
        'Rambo: First Blood Part II',
        'Rambo III',
        'Rambo',
        'Rambo: Last Blood'
    )
    'Rocky' = @(
        'Rocky',
        'Rocky II',
        'Rocky III',
        'Rocky IV',
        'Rocky V',
        'Rocky Balboa',
        'Creed',
        'Creed II',
        'Creed III'
    )
    'Terminator' = @(
        'The Terminator',
        'Terminator 2: Judgment Day',
        'Terminator 3: Rise of the Machines',
        'Terminator Salvation',
        'Terminator Genisys',
        'Terminator: Dark Fate'
    )
}

$UniverseCollections = @{
}

$TrackedDirectors = @(
    'J.J. Abrams',
    'James Cameron',
    'John Carpenter',
    'John Woo',
    'Martin Scorsese',
    'Michael Mann',
    'Paul Verhoeven',
    'Quentin Tarantino',
    'Ridley Scott',
    'Steven Spielberg'
)

$TrackedTmdbCollections = @{
    'Alien Collection' = 'Alien'
    'Batman Collection' = 'Batman'
    'Blade Runner Collection' = 'Blade Runner'
    'Die Hard Collection' = 'Die Hard'
    'James Bond Collection' = 'James Bond'
    'Mad Max Collection' = 'Mad Max'
    'Ocean''s Collection' = 'Ocean''s'
    'Rambo Collection' = 'Rambo'
    'Rocky Collection' = 'Rocky'
    'The Terminator Collection' = 'Terminator'
}

$SagaCanonicalAliases = @{
    'alien' = 'Alien'
    'alien collection' = 'Alien'
    'prometheus' = 'Alien'
    'batman' = 'Batman'
    'blade runner' = 'Blade Runner'
    'die hard' = 'Die Hard'
    'james bond' = 'James Bond'
    'james bond 007' = 'James Bond'
    'james bond 007 saga' = 'James Bond'
    '007' = 'James Bond'
    'mad max' = 'Mad Max'
    'oceans' = 'Ocean''s'
    'ocean s' = 'Ocean''s'
    'ocean s collection' = 'Ocean''s'
    'ocean eleven' = 'Ocean''s'
    'ocean twelve' = 'Ocean''s'
    'ocean thirteen' = 'Ocean''s'
    'ocean 8' = 'Ocean''s'
    'rambo' = 'Rambo'
    'rocky' = 'Rocky'
    'creed' = 'Rocky'
    'terminator' = 'Terminator'
    'the terminator' = 'Terminator'
}

$TitleAliasMap = @{
    'James Bond 007 contre Dr. No' = @('Dr. No')
    'Bons baisers de Russie' = @('From Russia with Love')
    'Opération Tonnerre' = @('Thunderball')
    'Jamais plus jamais' = @('Never Say Never Again')
    'On ne vit que deux fois' = @('You Only Live Twice')
    'Au service secret de Sa Majesté' = @('On Her Majesty''s Secret Service')
    'Les diamants sont éternels' = @('Diamonds Are Forever')
    'Vivre et laisser mourir' = @('Live and Let Die')
    'L''homme au pistolet d''or' = @('The Man with the Golden Gun')
    'L''Espion qui m''aimait' = @('The Spy Who Loved Me')
    'Rien que pour vos yeux' = @('For Your Eyes Only')
    'Dangereusement vôtre' = @('A View to a Kill')
    'Tuer n''est pas jouer' = @('The Living Daylights')
    'Permis de tuer' = @('Licence to Kill', 'License to Kill')
    'Demain ne meurt jamais' = @('Tomorrow Never Dies')
    'Le monde ne suffit pas' = @('The World Is Not Enough')
    'Meurs un autre jour' = @('Die Another Day')
    'Mourir peut attendre' = @('No Time to Die')
    'Casino Royale' = @('Casino Royale 1967')
    'Rocky' = @('Rocky I', 'Rocky 1')
}

$AnimationTitleHints = @(
    'Perfect Blue'
)

$AnimationPathHints = @(
    'animation',
    'anime',
    'pixar',
    'ghibli',
    'dreamworks',
    'illumination',
    'disney animation',
    'stop motion'
)

$DocumentaryPathHints = @(
    'documentaire',
    'documentary',
    'docu'
)

$ConcertPathHints = @(
    'concert',
    'captation',
    'live',
    'spectacle',
    'opera'
)

# Films a garder en classement standard dans 02_films, meme si TMDB les expose comme une collection.
$DecadeTitleOverrides = @(
    'Chasse à l''homme',
    'Hard Target',
    'Heat'
)

function Get-TmdbPropertyValue {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter()]
        [AllowNull()]
        [object]$DefaultValue = $null
    )

    if ($null -eq $InputObject) {
        return $DefaultValue
    }

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $DefaultValue
    }

    return $property.Value
}

function Test-TmdbMovieMetadataComplete {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Metadata
    )

    if ($null -eq $Metadata) {
        return $false
    }

    foreach ($propertyName in @(
            'TmdbId',
            'Title',
            'OriginalTitle',
            'ReleaseDate',
            'Year',
            'Director',
            'GenreNames',
            'BelongsToCollection',
            'OriginalLanguage',
            'ProductionCompanies',
            'ProductionCountries',
            'OriginCountry',
            'CastNames'
        )) {
        if ($null -eq $Metadata.PSObject.Properties[$propertyName]) {
            return $false
        }
    }

    return $true
}

function ConvertTo-NormalizedTmdbMovieMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Metadata
    )

    $title = [string](Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'Title' `
        -DefaultValue '')
    $releaseDate = [string](Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'ReleaseDate' `
        -DefaultValue '')
    $year = Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'Year' `
        -DefaultValue $null
    if ($null -eq $year -and $releaseDate -match '^\d{4}') {
        $year = [int]$releaseDate.Substring(0, 4)
    }

    $genreNames = Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'GenreNames' `
        -DefaultValue @()
    $productionCountries = Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'ProductionCountries' `
        -DefaultValue @()
    $originCountry = Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'OriginCountry' `
        -DefaultValue @()
    $castNames = Get-TmdbPropertyValue `
        -InputObject $Metadata `
        -Name 'CastNames' `
        -DefaultValue @()

    return [pscustomobject]@{
        TmdbId = Get-TmdbPropertyValue `
            -InputObject $Metadata `
            -Name 'TmdbId'
        Title = $title
        OriginalTitle = [string](Get-TmdbPropertyValue `
            -InputObject $Metadata `
            -Name 'OriginalTitle' `
            -DefaultValue $title)
        ReleaseDate = $releaseDate
        Year = $year
        Director = Get-TmdbPropertyValue `
            -InputObject $Metadata `
            -Name 'Director'
        GenreNames = @($genreNames)
        BelongsToCollection = Get-TmdbPropertyValue `
            -InputObject $Metadata `
            -Name 'BelongsToCollection'
        OriginalLanguage = [string](Get-TmdbPropertyValue `
            -InputObject $Metadata `
            -Name 'OriginalLanguage' `
            -DefaultValue '')
        ProductionCompanies = @(Get-TmdbPropertyValue -InputObject $Metadata -Name 'ProductionCompanies' -DefaultValue @())
        ProductionCountries = @($productionCountries)
        OriginCountry = @($originCountry)
        CastNames = @($castNames)
    }
}

function Test-IsFrenchMovie {
    [CmdletBinding()]
    param(
        [Parameter()]
        [pscustomobject]$TmdbMetadata
    )

    if (-not $TmdbMetadata) { return $false }

    $TmdbMetadata = ConvertTo-NormalizedTmdbMovieMetadata `
        -Metadata $TmdbMetadata

    if ($TmdbMetadata.OriginalLanguage -eq 'fr') { return $true }

    $originCountries = @($TmdbMetadata.OriginCountry | Where-Object {
        -not [string]::IsNullOrWhiteSpace([string]$_)
    })
    if ($originCountries.Count -gt 0) {
        return ($originCountries -contains 'FR')
    }

    return ($TmdbMetadata.ProductionCountries -contains 'FR')
}

# Titres de films français connus — fallback si TMDB indisponible
# Normalises en minuscules sans accents pour matching souple
$KnownFrenchMovieTitles = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($t in @(
    # 7eme compagnie
    'La 7eme compagnie au clair de lune', 'On a retrouve la 7eme compagnie', 'Mais ou est donc passee la 7eme compagnie',
    'La 7eme compagnie', 'La septieme compagnie',
    # Classiques Gabin / noir français
    'Tchao Pantin', 'Tchaio Pantin', 'Le Cave se rebiffe', 'Maigret tend un piege', 'Maigret et l affaire Saint-Fiacre',
    'Le Sang des betes', 'Touchez pas au grisbi',
    # Films avec acteurs français
    'I comme Icare', 'L Homme en colere', 'Le Casse', 'L Arnaque',
    'Borsalino', 'Le Professionnel', 'Garde a vue',
    # Comédies françaises
    'La Grande Vadrouille', 'Le Diner de Cons', 'Les Bronzes', 'Les Bronzes font du ski',
    'Asterix le Gaulois', 'Asterix et Obelix contre Cesar', 'Asterix aux Jeux Olympiques',
    'Les Visiteurs', 'Les Visiteurs 2', 'Bienvenue chez les Chtis', 'Intouchables',
    'La Tour Montparnasse Infernale', 'Camping', 'Qu est ce qu on a fait au bon Dieu',
    'La Vérité si je mens', 'Le Petit Nicolas', 'Oss 117', 'OSS 117 Le Caire nid d espions',
    'OSS 117 Rio ne repond plus', 'Brice de Nice', 'Caméra Café', 'Le Boulet',
    'Taxi', 'Taxi 2', 'Taxi 3', 'Taxi 4', 'Taxi 5',
    # Polars/thrillers français
    'Le Cercle Rouge', 'Melville', 'Plein Soleil', 'Le Samourai', 'Le Deuxieme Souffle',
    'Les Ripoux', 'Ripoux contre ripoux', 'La Balance',
    # Frantic (co-prod franco-us)
    'Frantic',
    # Luc Besson
    'Subway', 'Le Grand Bleu', 'Nikita', 'Leon', 'Le Cinquieme Element', 'Arthur et les Minimoys',
    'Taken', 'Lucy',
    # Gendarme
    'Le Gendarme de Saint-Tropez', 'Le Gendarme a New York', 'Le Gendarme se marie',
    'Le Gendarme en balade', 'Le Gendarme et les Extraterrestres', 'Le Gendarme et les Gendarmettes',
    # Fantomas
    'Fantomas', 'Fantomas se dechaine', 'Fantomas contre Scotland Yard',
    # Genres diver
    'La Jetee', 'Les Quatre Cents Coups', 'A Bout de Souffle', 'Jules et Jim',
    'Le Mepris', 'Hiroshima mon amour', 'Belle de Jour'
)) {
    [void]$KnownFrenchMovieTitles.Add($t)
}

function Test-IsFrenchMovieByTitle {
    [CmdletBinding()]
    param([string]$Title)

    if ([string]::IsNullOrWhiteSpace($Title)) { return $false }

    $normalizedTitle = Normalize-Token -Value $Title
    foreach ($known in $KnownFrenchMovieTitles) {
        if ((Normalize-Token -Value $known) -eq $normalizedTitle) {
            return $true
        }
    }

    return $false
}

function Test-IsExplicitFrenchPathMarker {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SourceFullName
    )

    $segments = @($SourceFullName -split '[\\/]')
    foreach ($segment in $segments) {
        if ($segment -match '(?i)(?:\[(?:fr|french|francais|français)\]|\((?:fr|french|francais|français)\))') {
            return $true
        }
    }

    if ($segments.Count -gt 1) {
        foreach ($directorySegment in $segments[0..($segments.Count - 2)]) {
            $normalizedSegment = Normalize-Token -Value $directorySegment
            if ($normalizedSegment -in @('french', 'francais')) {
                return $true
            }
        }
    }

    return $false
}

function Get-FrenchMovieDecision {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [pscustomobject]$TmdbMetadata,

        [Parameter()]
        [ValidateSet('Found', 'Ambiguous', 'NotFound', 'Unavailable', 'RateLimited', 'Unauthorized', 'NoApiKey', 'NotQueried')]
        [string]$TmdbStatus = 'NotQueried',

        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter(Mandatory)]
        [string]$SourceFullName
    )

    if (Test-IsExplicitFrenchPathMarker -SourceFullName $SourceFullName) {
        return [pscustomobject]@{
            IsFrench  = $true
            Reason    = 'film_francais_nom_explicite'
            Evidence  = 'marqueur_local_explicite'
            TmdbStatus = $TmdbStatus
        }
    }

    if ($TmdbMetadata) {
        $TmdbMetadata = ConvertTo-NormalizedTmdbMovieMetadata `
            -Metadata $TmdbMetadata
        if ($TmdbMetadata.OriginalLanguage -eq 'fr') {
            return [pscustomobject]@{
                IsFrench  = $true
                Reason    = 'film_francais_tmdb_langue'
                Evidence  = 'original_language=fr'
                TmdbStatus = $TmdbStatus
            }
        }

        # Une participation à la production ne remplace pas un pays d'origine connu.
        $originCountries = @($TmdbMetadata.OriginCountry | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_)
        })
        if ($originCountries.Count -gt 0) {
            if ($originCountries -contains 'FR') {
                return [pscustomobject]@{
                    IsFrench  = $true
                    Reason    = 'film_francais_tmdb_pays'
                    Evidence  = 'origin_country=FR'
                    TmdbStatus = $TmdbStatus
                }
            }

            return [pscustomobject]@{
                IsFrench  = $false
                Reason    = 'non_francais_tmdb'
                Evidence  = 'origin_country={0}' -f ($originCountries -join ',')
                TmdbStatus = $TmdbStatus
            }
        }

        if ($TmdbMetadata.ProductionCountries -contains 'FR') {
            return [pscustomobject]@{
                IsFrench  = $true
                Reason    = 'film_francais_tmdb_pays'
                Evidence  = 'production_country=FR'
                TmdbStatus = $TmdbStatus
            }
        }

        return [pscustomobject]@{
            IsFrench  = $false
            Reason    = 'non_francais_tmdb'
            Evidence  = 'tmdb_sans_preuve_francaise'
            TmdbStatus = $TmdbStatus
        }
    }

    if ($TmdbStatus -eq 'Ambiguous') {
        return [pscustomobject]@{
            IsFrench  = $false
            Reason    = 'tmdb_correspondance_ambigue'
            Evidence  = ''
            TmdbStatus = $TmdbStatus
        }
    }

    if (Test-IsFrenchMovieByTitle -Title $Title) {
        return [pscustomobject]@{
            IsFrench  = $true
            Reason    = 'film_francais_liste_statique'
            Evidence  = 'titre_liste_statique'
            TmdbStatus = $TmdbStatus
        }
    }

    return [pscustomobject]@{
        IsFrench  = $false
        Reason    = 'aucune_preuve_francaise'
        Evidence  = ''
        TmdbStatus = $TmdbStatus
    }
}

function Get-DisneyMovieDecision {
    [CmdletBinding()]
    param([AllowNull()] [pscustomobject]$TmdbMetadata)

    $studios = @(
        'Walt Disney Pictures', 'Walt Disney Productions',
        'Walt Disney Animation Studios', 'Walt Disney Feature Animation',
        'DisneyToon Studios', 'Disney Television Animation',
        'Walt Disney Television Animation', 'Disney Channel',
        'Disney Branded Television', 'Disney Junior',
        'Pixar', 'Pixar Animation Studios'
    )
    foreach ($company in @(Get-TmdbPropertyValue -InputObject $TmdbMetadata -Name 'ProductionCompanies' -DefaultValue @())) {
        $name = [string](Get-TmdbPropertyValue -InputObject $company -Name 'name' -DefaultValue '')
        if ($studios -contains $name.Trim()) {
            return [pscustomobject]@{
                IsDisney = $true
                Reason = 'film_disney_pixar_tmdb_studio'
                Evidence = 'production_company={0}' -f $name
            }
        }
    }
    return [pscustomobject]@{ IsDisney = $false; Reason = 'non_disney_pixar_tmdb'; Evidence = '' }
}

function Resolve-DisneyMoviesRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$LibraryRoot)

    $parent = Split-Path -Path (Resolve-FullPath -Path $LibraryRoot) -Parent
    if ([string]::IsNullOrWhiteSpace($parent)) {
        throw "Parent de la bibliotheque indeterminable : $LibraryRoot"
    }
    return [System.IO.Path]::GetFullPath((Join-Path $parent 'Disney_films')).TrimEnd('\', '/')
}

function Get-AsianMovieDecision {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [pscustomobject]$TmdbMetadata
    )

    if (-not $TmdbMetadata) {
        return [pscustomobject]@{
            IsAsian = $false
            Reason = 'aucune_preuve_asiatique'
            Evidence = ''
        }
    }

    # Asie ONU M49 (https://unstats.un.org/unsd/methodology/m49/) et code TMDB TW.
    $asianCountries = @(
        'KZ', 'KG', 'TJ', 'TM', 'UZ',
        'CN', 'HK', 'MO', 'KP', 'JP', 'MN', 'KR', 'TW',
        'BN', 'KH', 'ID', 'LA', 'MY', 'MM', 'PH', 'SG', 'TH', 'TL', 'VN',
        'AF', 'BD', 'BT', 'IN', 'IR', 'MV', 'NP', 'PK', 'LK',
        'AM', 'AZ', 'BH', 'CY', 'GE', 'IQ', 'IL', 'JO', 'KW', 'LB',
        'OM', 'QA', 'SA', 'PS', 'SY', 'TR', 'AE', 'YE'
    )
    $metadata = ConvertTo-NormalizedTmdbMovieMetadata -Metadata $TmdbMetadata
    $countries = @($metadata.OriginCountry | Where-Object {
        -not [string]::IsNullOrWhiteSpace([string]$_)
    })
    $evidenceField = 'origin_country'
    if ($countries.Count -eq 0) {
        $countries = @($metadata.ProductionCountries | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_)
        })
        $evidenceField = 'production_country'
    }
    $isAsian = @($countries | Where-Object { $_ -in $asianCountries }).Count -gt 0
    return [pscustomobject]@{
        IsAsian = $isAsian
        Reason = $(if ($isAsian) { 'film_asiatique_tmdb_pays' } else { 'non_asiatique_tmdb' })
        Evidence = '{0}={1}' -f $evidenceField, ($countries -join ',')
    }
}

$script:TmdbMovieCache = @{}
$script:TmdbTvCache = @{}
$script:TmdbCacheSchemaVersion = 2
$script:TmdbCacheModified = $false
$script:TmdbApiKeyResolved = ''
$script:TmdbConnectivityFailure = $false
$script:TmdbConnectivityFailureMessage = ''
$script:TmdbConsecutiveErrors = 0
$script:TmdbRefetchCount = 0
$script:TmdbMaxRefetchPerSession = 60  # Limite de re-fetch d'anciens caches par session
$script:TmdbRequestCount = 0
$script:TmdbLastRequestStartedUtc = [DateTime]::MinValue
$script:TmdbTotalThrottleDelayMs = 0
$script:TmdbRetryCount = 0
$script:TmdbRateLimitCount = 0
$script:TmdbCircuitBreakerReason = ''
$script:TmdbCacheHitCount = 0

function New-TmdbCacheEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Found', 'NotFound')]
        [string]$State,

        [Parameter()]
        [AllowNull()]
        [pscustomobject]$Metadata,

        [Parameter()]
        [string]$FetchedAtUtc = ([DateTime]::UtcNow.ToString('o')),

        [Parameter()]
        [bool]$NeedsRefresh = $false
    )

    if ($State -eq 'Found' -and $null -eq $Metadata) {
        throw 'Une entree TMDB Found doit contenir des metadonnees.'
    }

    return [pscustomobject]@{
        State        = $State
        FetchedAtUtc = $FetchedAtUtc
        Metadata     = $Metadata
        NeedsRefresh = $NeedsRefresh
    }
}

function Import-TmdbCacheCollection {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [pscustomobject]$Source,

        [Parameter(Mandatory)]
        [hashtable]$Destination,

        [Parameter()]
        [ValidateSet('Movie', 'TvShow')]
        [string]$ContentType = 'Movie'
    )

    if ($null -eq $Source) {
        return
    }

    foreach ($property in $Source.PSObject.Properties) {
        $value = $property.Value
        if ($null -eq $value) {
            # Les anciennes valeurs null ne distinguent pas "introuvable" d'une erreur API.
            $script:TmdbCacheModified = $true
            continue
        }

        $stateProperty = $value.PSObject.Properties['State']
        if ($stateProperty -and $stateProperty.Value -in @('Found', 'NotFound')) {
            $metadata = Get-TmdbPropertyValue `
                -InputObject $value `
                -Name 'Metadata'
            if ($stateProperty.Value -eq 'Found' -and $null -eq $metadata) {
                $script:TmdbCacheModified = $true
                continue
            }

            if (
                $stateProperty.Value -eq 'Found' -and
                $ContentType -eq 'Movie'
            ) {
                $metadataWasComplete = Test-TmdbMovieMetadataComplete `
                    -Metadata $metadata
                $refreshProperty = $value.PSObject.Properties['NeedsRefresh']
                $needsRefresh = if ($refreshProperty) {
                    [bool]$refreshProperty.Value
                }
                else {
                    -not $metadataWasComplete
                }
                $fetchedAtUtc = [string](Get-TmdbPropertyValue `
                    -InputObject $value `
                    -Name 'FetchedAtUtc' `
                    -DefaultValue ([DateTime]::UtcNow.ToString('o')))
                $Destination[$property.Name] = New-TmdbCacheEntry `
                    -State Found `
                    -Metadata (
                        ConvertTo-NormalizedTmdbMovieMetadata `
                            -Metadata $metadata
                    ) `
                    -FetchedAtUtc $fetchedAtUtc `
                    -NeedsRefresh $needsRefresh
                if (
                    -not $metadataWasComplete -or
                    $null -eq $refreshProperty
                ) {
                    $script:TmdbCacheModified = $true
                }
            }
            else {
                $Destination[$property.Name] = $value
            }
            continue
        }

        # Migration transparente des anciennes metadonnees vers le schema v2.
        $legacyMetadata = if ($ContentType -eq 'Movie') {
            ConvertTo-NormalizedTmdbMovieMetadata -Metadata $value
        }
        else {
            $value
        }
        $Destination[$property.Name] = New-TmdbCacheEntry `
            -State Found `
            -Metadata $legacyMetadata `
            -NeedsRefresh ($ContentType -eq 'Movie')
        $script:TmdbCacheModified = $true
    }
}

function Load-TmdbCache {
    [CmdletBinding()]
    param()

    $cachePath = $script:TmdbCachePath
    if (Test-Path -LiteralPath $cachePath) {
        try {
            $json = Get-Content -LiteralPath $cachePath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            Import-TmdbCacheCollection `
                -Source $json.Movies `
                -Destination $script:TmdbMovieCache `
                -ContentType Movie
            Import-TmdbCacheCollection `
                -Source $json.TvShows `
                -Destination $script:TmdbTvCache `
                -ContentType TvShow
            $schemaProperty = $json.PSObject.Properties['SchemaVersion']
            if (-not $schemaProperty -or [int]$schemaProperty.Value -ne $script:TmdbCacheSchemaVersion) {
                $script:TmdbCacheModified = $true
            }
            Write-Host "Cache TMDB charge ($($script:TmdbMovieCache.Count) films, $($script:TmdbTvCache.Count) series)." -ForegroundColor DarkGray
        }
        catch {
            Write-Warning ("Impossible de charger le cache TMDB existant : {0}" -f $_.Exception.Message)
        }
    }
}

function Save-TmdbCache {
    [CmdletBinding()]
    param()

    if (-not $script:TmdbCacheModified) { return }

    $cachePath = $script:TmdbCachePath
    $temporaryPath = "$cachePath.tmp_$([guid]::NewGuid().ToString('N'))"
    try {
        $export = [pscustomobject]@{
            SchemaVersion = $script:TmdbCacheSchemaVersion
            Movies        = $script:TmdbMovieCache
            TvShows       = $script:TmdbTvCache
        }
        $export |
            ConvertTo-Json -Depth 8 -Compress -ErrorAction Stop |
            Set-Content -LiteralPath $temporaryPath -Encoding UTF8 -ErrorAction Stop
        [System.IO.File]::Move($temporaryPath, $cachePath, $true)
        $script:TmdbCacheModified = $false
        Write-Host "Cache TMDB mis a jour ($cachePath)." -ForegroundColor DarkGray
    }
    catch {
        Write-Warning ("Erreur lors de la sauvegarde du cache TMDB : {0}" -f $_.Exception.Message)
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) {
            Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-LibraryFingerprint {
    param([string]$LibraryRoot, [System.Collections.Generic.HashSet[string]]$AllowedExtensions)
    # Empreinte rapide : nombre de fichiers video dans la bibliotheque + date de modif la plus recente
    $allFiles = Get-ClassifiableFiles -Root $LibraryRoot -AllowedExtensions $AllowedExtensions -ExcludedFolderNames @('00_a_encoder', 'a_encoder', '99_a_trier')
    $count = if ($allFiles) { @($allFiles).Count } else { 0 }
    $latestWrite = if ($allFiles) { ($allFiles | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc.ToString('o') } else { '' }
    return "$count|$latestWrite"
}

function Get-NormalizedLibraryExtension {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AllowedExtensions
    )

    return @(
        $AllowedExtensions |
            ForEach-Object {
                $extension = [string]$_
                if (-not $extension.StartsWith('.')) {
                    $extension = ".$extension"
                }
                $extension.ToLowerInvariant()
            } |
            Sort-Object -Unique
    )
}

function Load-LibraryIndexCache {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AllowedExtensions,

        [Parameter(Mandatory)]
        [string]$CachePath
    )

    $cachePath = [System.IO.Path]::GetFullPath($CachePath)
    if (-not (Test-Path -LiteralPath $cachePath)) { return $null }
    try {
        $canonicalLibraryRoot = Resolve-CanonicalPath -Path $LibraryRoot
        $normalizedExtensions = @(
            Get-NormalizedLibraryExtension `
                -AllowedExtensions $AllowedExtensions
        )
        $json = Get-Content `
            -LiteralPath $cachePath `
            -Raw `
            -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
        if (
            [int]$json.SchemaVersion -ne
            $script:LibraryIndexCacheSchemaVersion
        ) {
            return $null
        }
        $selectionPolicyProperty =
            $json.PSObject.Properties['SelectionPolicyVersion']
        if (
            $null -eq $selectionPolicyProperty -or
            -not [string]::Equals(
                [string]$selectionPolicyProperty.Value,
                $script:LibraryIndexSelectionPolicyVersion,
                [System.StringComparison]::Ordinal
            )
        ) {
            return $null
        }
        if (-not [string]::Equals(
                [string]$json.CanonicalLibraryRoot,
                $canonicalLibraryRoot,
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
            return $null
        }
        $cachedExtensions = @(
            $json.AllowedExtensions |
                ForEach-Object { ([string]$_).ToLowerInvariant() } |
                Sort-Object -Unique
        )
        if (
            ($cachedExtensions -join '|') -cne
            ($normalizedExtensions -join '|')
        ) {
            return $null
        }

        $fileRecords = @{}
        if (-not $json.PSObject.Properties['FileRecords'] -or
            $null -eq $json.FileRecords) {
            throw "Cache d'index sans fichiers"
        }
        if ($json.FileRecords) {
            foreach ($property in $json.FileRecords.PSObject.Properties) {
                $record = $property.Value
                if (-not $record.Signature -or -not $record.MovieKey -or
                    -not $record.PSObject.Properties['MetadataSignature'] -or
                    -not $record.PSObject.Properties['SagaLabel'] -or
                    -not $record.PSObject.Properties['Director'] -or
                    -not $record.PSObject.Properties['IsFrench'] -or
                    -not $record.PSObject.Properties['IsAsian']) {
                    throw "Entree d'index invalide : $($property.Name)"
                }
                $fileRecords[$property.Name] = $record
            }
        }
        Write-Host "Index bibliotheque charge depuis le cache ($($fileRecords.Count) fichiers)." -ForegroundColor DarkGray
        return [pscustomobject]@{ FileRecords = $fileRecords }
    }
    catch {
        Write-Warning "Impossible de charger le cache d'index bibliotheque."
        return $null
    }
}

function Save-LibraryIndexCache {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Index,

        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AllowedExtensions,

        [Parameter(Mandatory)]
        [string]$CachePath
    )

    $cachePath = [System.IO.Path]::GetFullPath($CachePath)
    $temporaryPath = "$cachePath.tmp_$([guid]::NewGuid().ToString('N'))"
    try {
        $canonicalLibraryRoot = Resolve-CanonicalPath -Path $LibraryRoot
        $normalizedExtensions = @(
            Get-NormalizedLibraryExtension `
                -AllowedExtensions $AllowedExtensions
        )
        $cacheParent = Split-Path -Path $cachePath -Parent
        if (-not (
            Test-Path -LiteralPath $cacheParent -PathType Container
        )) {
            [void][System.IO.Directory]::CreateDirectory($cacheParent)
        }
        $export = [pscustomobject]@{
            SchemaVersion        = $script:LibraryIndexCacheSchemaVersion
            SelectionPolicyVersion =
                $script:LibraryIndexSelectionPolicyVersion
            CanonicalLibraryRoot = $canonicalLibraryRoot
            AllowedExtensions    = $normalizedExtensions
            FileRecords          = $Index.FileRecords
        }
        [System.IO.File]::WriteAllText(
            $temporaryPath,
            ($export | ConvertTo-Json -Depth 5 -Compress),
            [System.Text.UTF8Encoding]::new($false)
        )
        [System.IO.File]::Move($temporaryPath, $cachePath, $true)
        Write-Host "Index bibliotheque mis en cache ($cachePath)." -ForegroundColor DarkGray
    }
    catch {
        Write-Warning "Erreur lors de la sauvegarde du cache d'index bibliotheque."
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) {
            Remove-Item `
                -LiteralPath $temporaryPath `
                -Force `
                -ErrorAction SilentlyContinue
        }
    }
}

function Resolve-FullPath {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    # Si le chemin commence par une lettre de lecteur reseau (ex: Y:\...)
    if ($Path -match '^([A-Za-z]):(.*)$') {
        $driveLetter = $Matches[1].ToUpper()
        $remainingPath = $Matches[2]

        $remotePath = $null

        # 1. Tenter via la base de registre HKCU (tres rapide)
        $regPath = "HKCU:\Network\$driveLetter"
        if (Test-Path -LiteralPath $regPath) {
            $remotePath = (Get-ItemProperty -Path $regPath -Name "RemotePath" -ErrorAction SilentlyContinue).RemotePath
        }

        # 2. Tenter via WMI/CIM si non trouve
        if (-not $remotePath) {
            $netConn = Get-CimInstance -ClassName Win32_NetworkConnection -ErrorAction SilentlyContinue |
                Where-Object { $_.LocalName -eq "$driveLetter`:" } |
                Select-Object -First 1
            if ($netConn) {
                $remotePath = $netConn.RemoteName
            }
        }

        # 3. Tenter via Win32_LogicalDisk
        if (-not $remotePath) {
            $logicalDisk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$driveLetter`:'" -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($logicalDisk -and $logicalDisk.ProviderName) {
                $remotePath = $logicalDisk.ProviderName
            }
        }

        # Reconstruire le chemin UNC si trouve
        if ($remotePath) {
            $uncPath = Join-Path -Path $remotePath -ChildPath $remainingPath
            if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) {
                if (Test-Path -LiteralPath $uncPath -ErrorAction SilentlyContinue) {
                    $Path = $uncPath
                }
            }
        }
    }

    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($resolved) {
        return $resolved.ProviderPath
    }

    return [System.IO.Path]::GetFullPath($Path)
}

function Resolve-CanonicalPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $fullPath = [System.IO.Path]::GetFullPath(
        (Resolve-FullPath -Path $Path)
    )
    $rootPath = [System.IO.Path]::GetPathRoot($fullPath)
    $relativePath = [System.IO.Path]::GetRelativePath(
        $rootPath,
        $fullPath
    )
    $canonicalPath = $rootPath

    if ($relativePath -ne '.') {
        foreach ($segment in $relativePath.Split(
                [char[]]@(
                    [System.IO.Path]::DirectorySeparatorChar,
                    [System.IO.Path]::AltDirectorySeparatorChar
                ),
                [System.StringSplitOptions]::RemoveEmptyEntries
            )) {
            $candidatePath = Join-Path $canonicalPath $segment
            if (Test-Path -LiteralPath $candidatePath) {
                $item = Get-Item `
                    -LiteralPath $candidatePath `
                    -Force `
                    -ErrorAction Stop
                if (
                    $item.Attributes -band
                    [System.IO.FileAttributes]::ReparsePoint
                ) {
                    $resolvedTarget = $item.ResolveLinkTarget($true)
                    if ($null -eq $resolvedTarget) {
                        throw (
                            "Point de réanalyse non résolu : {0}" -f
                            $candidatePath
                        )
                    }
                    $canonicalPath = $resolvedTarget.FullName
                }
                else {
                    $canonicalPath = $item.FullName
                }
            }
            else {
                $canonicalPath = $candidatePath
            }
        }
    }

    $canonicalPath = [System.IO.Path]::GetFullPath($canonicalPath)
    $rootPath = [System.IO.Path]::GetPathRoot($canonicalPath)
    if ($canonicalPath.Equals(
            $rootPath,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
        return $canonicalPath
    }
    return $canonicalPath.TrimEnd('\', '/')
}

function Get-StableBundleId {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SourcePath
    )

    $canonicalPath = Resolve-CanonicalPath -Path $SourcePath
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($canonicalPath.ToUpperInvariant())
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return [Convert]::ToHexString($hash).Substring(0, 16)
}

function Get-AssociatedBundleMember {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.IO.FileInfo]$VideoFile,

        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AssociatedExtensions
    )

    $members = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    $members.Add($VideoFile)

    foreach ($candidate in Get-ChildItem -LiteralPath $VideoFile.DirectoryName -File -Force -ErrorAction Stop) {
        if ($candidate.FullName -ieq $VideoFile.FullName) {
            continue
        }
        if (-not $candidate.BaseName.Equals(
            $VideoFile.BaseName,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            continue
        }
        if ($AssociatedExtensions.Contains($candidate.Extension)) {
            $members.Add($candidate)
        }
    }

    return @($members | Sort-Object @{ Expression = { $_.FullName -ine $VideoFile.FullName } }, Name)
}

function Expand-VideoPlanEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$VideoPlan,

        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AssociatedExtensions
    )

    $videoFile = Get-Item -LiteralPath $VideoPlan.Source -ErrorAction Stop
    $members = Get-AssociatedBundleMember -VideoFile $videoFile -AssociatedExtensions $AssociatedExtensions
    $bundleId = Get-StableBundleId -SourcePath $VideoPlan.Source
    $destinationFolder = Split-Path -Path $VideoPlan.Destination -Parent
    $tmdbId = $VideoPlan.PSObject.Properties['TmdbId']
    $tmdbStatus = $VideoPlan.PSObject.Properties['TmdbStatus']
    $tmdbConfidence =
        $VideoPlan.PSObject.Properties['TmdbConfidence']
    $tmdbMatchReason =
        $VideoPlan.PSObject.Properties['TmdbMatchReason']
    $reviewRequired =
        $VideoPlan.PSObject.Properties['ReviewRequired']
    $director = $VideoPlan.PSObject.Properties['Director']
    $tmdbCollection = $VideoPlan.PSObject.Properties['TmdbCollection']
    $classificationEvidence =
        $VideoPlan.PSObject.Properties['ClassificationEvidence']

    foreach ($member in $members) {
        [pscustomobject]@{
            BundleId      = $bundleId
            Phase         = 'classement'
            Source        = $member.FullName
            Destination   = Join-Path -Path $destinationFolder -ChildPath $member.Name
            ItemType      = $(if ($member.FullName -ieq $VideoPlan.Source) { 'video' } else { 'associated' })
            RelativeClass = $VideoPlan.RelativeClass
            Title         = $VideoPlan.Title
            Year          = $VideoPlan.Year
            TmdbId        = $(if ($tmdbId) { $tmdbId.Value } else { '' })
            TmdbStatus    = $(if ($tmdbStatus) { $tmdbStatus.Value } else { '' })
            TmdbConfidence = $(if ($tmdbConfidence) {
                $tmdbConfidence.Value
            }
            else {
                'None'
            })
            TmdbMatchReason = $(if ($tmdbMatchReason) {
                $tmdbMatchReason.Value
            }
            else {
                'tmdb_non_interroge'
            })
            ReviewRequired = $(if ($reviewRequired) {
                [bool]$reviewRequired.Value
            }
            else {
                $false
            })
            Director      = $(if ($director) { $director.Value } else { '' })
            TmdbCollection = $(if ($tmdbCollection) {
                $tmdbCollection.Value
            }
            else {
                ''
            })
            ClassificationEvidence = $(if ($classificationEvidence) {
                $classificationEvidence.Value
            }
            else {
                ''
            })
            Action        = $VideoPlan.Action
            Reason        = $VideoPlan.Reason
        }
    }
}

function Resolve-PlanSourceDuplicate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Plan
    )

    if ($null -eq $Plan -or $Plan.Count -eq 0) {
        return @()
    }

    $reviewSourceSet =
        [System.Collections.Generic.HashSet[string]]::new(
            [System.StringComparer]::OrdinalIgnoreCase
        )
    $reviewBundleSet =
        [System.Collections.Generic.HashSet[string]]::new(
            [System.StringComparer]::OrdinalIgnoreCase
        )
    $getCanonicalEntrySource = {
        param([AllowNull()][object]$Entry)

        if ($null -eq $Entry) {
            return ''
        }
        $sourceProperty = $Entry.PSObject.Properties['Source']
        if (
            $null -eq $sourceProperty -or
            [string]::IsNullOrWhiteSpace([string]$sourceProperty.Value)
        ) {
            return ''
        }

        return (Resolve-CanonicalPath -Path ([string]$sourceProperty.Value))
    }
    $getEntryBundleId = {
        param([AllowNull()][object]$Entry)

        if ($null -eq $Entry) {
            return ''
        }
        $bundleProperty = $Entry.PSObject.Properties['BundleId']
        if ($null -eq $bundleProperty) {
            return ''
        }

        return [string]$bundleProperty.Value
    }
    $testEntryRequiresReview = {
        param([AllowNull()][object]$Entry)

        if ($null -eq $Entry) {
            return $false
        }
        if ([string]$Entry.Action -ieq 'review') {
            return $true
        }
        $reviewProperty = $Entry.PSObject.Properties['ReviewRequired']
        return (
            $null -ne $reviewProperty -and
            [bool]$reviewProperty.Value
        )
    }
    $setEntryProperty = {
        param(
            [Parameter(Mandatory)]
            [object]$Entry,

            [Parameter(Mandatory)]
            [string]$Name,

            [AllowNull()]
            [object]$Value
        )

        $property = $Entry.PSObject.Properties[$Name]
        if ($null -eq $property) {
            $Entry |
                Add-Member `
                    -MemberType NoteProperty `
                    -Name $Name `
                    -Value $Value
        }
        else {
            $property.Value = $Value
        }
    }

    foreach ($entry in $Plan) {
        if (-not (& $testEntryRequiresReview $entry)) {
            continue
        }
        $canonicalSource = & $getCanonicalEntrySource $entry
        if ($canonicalSource) {
            [void]$reviewSourceSet.Add($canonicalSource)
        }
        $bundleId = & $getEntryBundleId $entry
        if (-not [string]::IsNullOrWhiteSpace($bundleId)) {
            [void]$reviewBundleSet.Add($bundleId)
        }
    }

    do {
        $reviewSetChanged = $false
        foreach ($entry in $Plan) {
            if ($null -eq $entry) {
                continue
            }
            $canonicalSource = & $getCanonicalEntrySource $entry
            $bundleId = & $getEntryBundleId $entry
            $entryRequiresReview = (
                (& $testEntryRequiresReview $entry) -or
                (
                    $canonicalSource -and
                    $reviewSourceSet.Contains($canonicalSource)
                ) -or
                (
                    -not [string]::IsNullOrWhiteSpace($bundleId) -and
                    $reviewBundleSet.Contains($bundleId)
                )
            )
            if (-not $entryRequiresReview) {
                continue
            }
            if (
                $canonicalSource -and
                $reviewSourceSet.Add($canonicalSource)
            ) {
                $reviewSetChanged = $true
            }
            if (
                -not [string]::IsNullOrWhiteSpace($bundleId) -and
                $reviewBundleSet.Add($bundleId)
            ) {
                $reviewSetChanged = $true
            }
        }
    } while ($reviewSetChanged)

    foreach ($entry in $Plan) {
        if ($null -eq $entry) {
            continue
        }
        $canonicalSource = & $getCanonicalEntrySource $entry
        $bundleId = & $getEntryBundleId $entry
        $entryRequiresReview = (
            (& $testEntryRequiresReview $entry) -or
            (
                $canonicalSource -and
                $reviewSourceSet.Contains($canonicalSource)
            ) -or
            (
                -not [string]::IsNullOrWhiteSpace($bundleId) -and
                $reviewBundleSet.Contains($bundleId)
            )
        )
        if (-not $entryRequiresReview) {
            continue
        }

        & $setEntryProperty $entry 'Action' 'review'
        & $setEntryProperty `
            $entry `
            'Reason' `
            'tmdb_correspondance_ambigue'
        & $setEntryProperty $entry 'ReviewRequired' $true
        & $setEntryProperty $entry 'TmdbStatus' 'Ambiguous'
        if ($null -eq $entry.PSObject.Properties['TmdbConfidence']) {
            & $setEntryProperty $entry 'TmdbConfidence' 'None'
        }
        if ($null -eq $entry.PSObject.Properties['TmdbMatchReason']) {
            & $setEntryProperty `
                $entry `
                'TmdbMatchReason' `
                'tmdb_correspondance_ambigue'
        }
        & $setEntryProperty $entry 'RelativeClass' '99_a_trier'
        if ($entry.PSObject.Properties['Source']) {
            & $setEntryProperty `
                $entry `
                'Destination' `
                ([string]$entry.Source)
        }
    }

    $winnerBySource = [System.Collections.Generic.Dictionary[string, object]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    foreach ($entry in $Plan) {
        if ($null -eq $entry -or $entry.Action -ne 'move') {
            continue
        }

        $sourceProperty = $entry.PSObject.Properties['Source']
        if ($null -eq $sourceProperty -or
            [string]::IsNullOrWhiteSpace([string]$sourceProperty.Value)) {
            throw 'Plan invalide : source absente pour une entrée mobile.'
        }

        $canonicalSource = Resolve-CanonicalPath -Path $entry.Source
        if (-not $winnerBySource.ContainsKey($canonicalSource)) {
            $winnerBySource[$canonicalSource] = $entry
            continue
        }

        $currentWinner = $winnerBySource[$canonicalSource]
        $entryIsSaga = $entry.Phase -ieq 'fusion_saga'
        $winnerIsSaga = $currentWinner.Phase -ieq 'fusion_saga'
        if ($entryIsSaga -and -not $winnerIsSaga) {
            $currentWinner.Action = 'skip'
            $currentWinner.Reason = 'source_duplique_priorite_fusion_saga'
            $winnerBySource[$canonicalSource] = $entry
            continue
        }

        $entry.Action = 'skip'
        $entry.Reason = if ($winnerIsSaga -and -not $entryIsSaga) {
            'source_duplique_priorite_fusion_saga'
        }
        else {
            'source_duplique_plan'
        }
    }

    return @($Plan)
}

function Test-NewerReplacementSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Source,
        [Parameter(Mandatory)] [string]$Destination
    )

    $sourceItem = Get-Item -LiteralPath $Source -Force -ErrorAction Stop
    $destinationItem = Get-Item -LiteralPath $Destination -Force -ErrorAction Stop
    if ($sourceItem.PSIsContainer -or $destinationItem.PSIsContainer -or
        (Test-IsReparsePoint -Item $sourceItem) -or
        (Test-IsReparsePoint -Item $destinationItem) -or
        $sourceItem.FullName -ieq $destinationItem.FullName) {
        return $false
    }
    return $sourceItem.LastWriteTimeUtc -gt $destinationItem.LastWriteTimeUtc
}

function Resolve-PlanCollision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Plan
    )

    if ($null -eq $Plan -or $Plan.Count -eq 0) {
        return @()
    }

    for ($index = 0; $index -lt $Plan.Count; $index++) {
        $entry = $Plan[$index]
        $bundleIdProperty = if ($null -eq $entry) {
            $null
        }
        else {
            $entry.PSObject.Properties['BundleId']
        }

        if ($null -eq $bundleIdProperty) {
            throw "Plan invalide : propriété BundleId absente pour l'entrée $($index + 1)."
        }
        if ([string]::IsNullOrWhiteSpace([string]$bundleIdProperty.Value)) {
            throw "Plan invalide : BundleId nul ou vide pour l'entrée $($index + 1)."
        }
    }

    $reserved = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    $result = [System.Collections.Generic.List[object]]::new()

    foreach ($bundle in ($Plan | Group-Object BundleId | Sort-Object { $_.Group[0].Source })) {
        $entries = @($bundle.Group)
        $hasCollision = $false
        $bundleDestinations = [System.Collections.Generic.HashSet[string]]::new(
            [System.StringComparer]::OrdinalIgnoreCase
        )

        foreach ($entry in $entries | Where-Object Action -eq 'move') {
            $destination = Resolve-CanonicalPath -Path $entry.Destination
            $destinationExists = Test-Path -LiteralPath $destination
            $replaceExisting = $false
            if ($destinationExists -and $entry.Reason -eq 'source_plus_recente' -and
                $entry.Phase -eq 'classement') {
                $replaceExisting = Test-NewerReplacementSource -Source $entry.Source -Destination $entry.Destination
                if (-not $replaceExisting) {
                    $entry.Action = 'skip'
                    $entry.Reason = 'destination_deja_existante'
                    continue
                }
            }
            $isDuplicateInBundle = -not $bundleDestinations.Add($destination)
            if (
                ($destinationExists -and -not $replaceExisting) -or
                $reserved.Contains($destination) -or
                $isDuplicateInBundle
            ) {
                $hasCollision = $true
                break
            }
        }

        if ($hasCollision) {
            foreach ($entry in $entries) {
                if ($entry.Action -eq 'move') {
                    $entry.Action = 'skip'
                    $entry.Reason = 'destination_deja_existante'
                }
                $result.Add($entry)
            }
            continue
        }

        foreach ($entry in $entries) {
            if ($entry.Action -eq 'move') {
                [void]$reserved.Add((Resolve-CanonicalPath -Path $entry.Destination))
            }
            $result.Add($entry)
        }
    }

    return @($result)
}

function Assert-PlatformPrerequisite {
    [CmdletBinding()]
    param()

    if ($PSVersionTable.PSEdition -ne 'Core' -or $PSVersionTable.PSVersion.Major -lt 7) {
        throw "PowerShell 7 est obligatoire. Version actuelle : $($PSVersionTable.PSVersion)"
    }
    if ($PSVersionTable.Platform -ne 'Win32NT') {
        throw "Plateforme non prise en charge : $($PSVersionTable.Platform)"
    }

    $operatingSystem = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $build = [int]$operatingSystem.BuildNumber
    if ($build -lt 26200) {
        throw "Windows 11 25H2 build 26200 ou supérieur est requis. Build actuel : $build"
    }
}

function Assert-DirectoryAccess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [ValidateSet('Read', 'Write')]
        [string]$Access
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "Dossier absent ou inaccessible : $Path"
    }

    [void](Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop | Select-Object -First 1)
    if ($Access -eq 'Read') {
        return
    }

    $probe = Join-Path $Path ".classement-write-probe-$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [System.IO.File]::WriteAllText(
            $probe,
            'write-test',
            [System.Text.UTF8Encoding]::new($false)
        )
    }
    finally {
        if (Test-Path -LiteralPath $probe -PathType Leaf) {
            Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
        }
    }
}

function Get-StorageRootIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $canonicalPath = Resolve-CanonicalPath -Path $Path
    if ($canonicalPath -match '^(?<root>\\\\[^\\]+\\[^\\]+)') {
        return $Matches['root'].TrimEnd('\').ToUpperInvariant()
    }

    $root = [System.IO.Path]::GetPathRoot($canonicalPath)
    if ([string]::IsNullOrWhiteSpace($root)) {
        throw "Racine de stockage indéterminable : $Path"
    }
    return $root.TrimEnd('\').ToUpperInvariant()
}

function Get-AvailableStorageByte {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$StorageRoot
    )

    if ($StorageRoot.StartsWith('\\', [System.StringComparison]::Ordinal)) {
        $drive = Get-PSDrive -PSProvider FileSystem |
            Where-Object {
                $_.DisplayRoot -and
                $_.DisplayRoot.TrimEnd('\').Equals(
                    $StorageRoot.TrimEnd('\'),
                    [System.StringComparison]::OrdinalIgnoreCase
                )
            } |
            Select-Object -First 1

        if ($drive -and $null -ne $drive.Free) {
            return [long]$drive.Free
        }
        return $null
    }

    $driveInfo = [System.IO.DriveInfo]::new(($StorageRoot.TrimEnd('\') + '\'))
    if (-not $driveInfo.IsReady) {
        return $null
    }
    return [long]$driveInfo.AvailableFreeSpace
}

function Assert-PlanCapacity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Plan,

        [Parameter(Mandatory)]
        [string]$SourceStorageRoot,

        [Parameter(Mandatory)]
        [string]$DestinationStorageRoot,

        [Nullable[long]]$AvailableBytes
    )

    if ($SourceStorageRoot.Equals(
            $DestinationStorageRoot,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
        return
    }

    if ($null -eq $Plan -or @($Plan).Count -eq 0) {
        return
    }

    $moveEntries = @($Plan | Where-Object Action -eq 'move')
    if ($moveEntries.Count -eq 0) {
        return
    }

    if ($null -eq $AvailableBytes) {
        throw "Espace libre indéterminable pour le stockage destination : $DestinationStorageRoot"
    }

    [long]$availableBytesValue = $AvailableBytes

    [long]$sourceBytes = 0
    $seenSources = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    foreach ($entry in $moveEntries) {
        if ($seenSources.Add($entry.Source)) {
            $sourceBytes += (Get-Item -LiteralPath $entry.Source -ErrorAction Stop).Length
        }
    }

    [long]$reserveBytes = [Math]::Max(
        1GB,
        [Math]::Ceiling($sourceBytes * 0.05)
    )
    [long]$requiredBytes = $sourceBytes + $reserveBytes
    if ($availableBytesValue -lt $requiredBytes) {
        throw "Espace insuffisant : requis=$requiredBytes; disponible=$availableBytesValue"
    }
}

function Test-PathWithinRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Root,

        [switch]$AllowRoot
    )

    $candidatePath = Resolve-CanonicalPath -Path $Path
    $rootPath = Resolve-CanonicalPath -Path $Root
    $relativePath = [System.IO.Path]::GetRelativePath($rootPath, $candidatePath)

    if ($relativePath -eq '.') {
        return [bool]$AllowRoot
    }
    if ([System.IO.Path]::IsPathRooted($relativePath)) {
        return $false
    }
    if ($relativePath -eq '..' -or
        $relativePath.StartsWith('..\', [System.StringComparison]::Ordinal) -or
        $relativePath.StartsWith('../', [System.StringComparison]::Ordinal)) {
        return $false
    }

    return $true
}

function Test-IsReparsePoint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.IO.FileSystemInfo]$Item
    )

    return [bool]($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
}

function Initialize-DirectoryHandleInterop {
    [CmdletBinding()]
    param()

    if ($null -ne ('ClassementFilms.DirectoryHandleNative' -as [type])) {
        return
    }

    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace ClassementFilms
{
    public static class DirectoryHandleNative
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct NativeFileTime
        {
            public uint LowDateTime;
            public uint HighDateTime;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ByHandleFileInformation
        {
            public uint FileAttributes;
            public NativeFileTime CreationTime;
            public NativeFileTime LastAccessTime;
            public NativeFileTime LastWriteTime;
            public uint VolumeSerialNumber;
            public uint FileSizeHigh;
            public uint FileSizeLow;
            public uint NumberOfLinks;
            public uint FileIndexHigh;
            public uint FileIndexLow;
        }

        [DllImport(
            "kernel32.dll",
            CharSet = CharSet.Unicode,
            SetLastError = true,
            EntryPoint = "CreateFileW"
        )]
        public static extern SafeFileHandle CreateFile(
            string fileName,
            uint desiredAccess,
            uint shareMode,
            IntPtr securityAttributes,
            uint creationDisposition,
            uint flagsAndAttributes,
            IntPtr templateFile
        );

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetFileInformationByHandle(
            SafeFileHandle file,
            out ByHandleFileInformation information
        );

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetFileInformationByHandleEx(
            SafeFileHandle file,
            int informationClass,
            IntPtr information,
            uint bufferSize
        );

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetFileInformationByHandle(
            SafeFileHandle file,
            int informationClass,
            byte[] information,
            uint bufferSize
        );

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetFileInformationByHandle(
            SafeFileHandle file,
            int informationClass,
            IntPtr information,
            uint bufferSize
        );

        [DllImport(
            "kernel32.dll",
            CharSet = CharSet.Unicode,
            SetLastError = true,
            EntryPoint = "CopyFileExW"
        )]
        private static extern bool CopyFileEx(
            string existingFileName,
            string newFileName,
            IntPtr progressRoutine,
            IntPtr data,
            IntPtr cancel,
            uint copyFlags
        );

        [DllImport(
            "kernel32.dll",
            CharSet = CharSet.Unicode,
            SetLastError = true,
            EntryPoint = "CreateDirectoryW"
        )]
        private static extern bool CreateDirectory(
            string path,
            IntPtr securityAttributes
        );

        [DllImport(
            "kernel32.dll",
            CharSet = CharSet.Unicode,
            SetLastError = true,
            EntryPoint = "RemoveDirectoryW"
        )]
        private static extern bool RemoveDirectory(string path);

        [DllImport(
            "kernel32.dll",
            CharSet = CharSet.Unicode,
            SetLastError = true,
            EntryPoint = "DeleteFileW"
        )]
        private static extern bool DeleteFile(string path);

        public sealed class TemporaryDirectoryLock
        {
            public string Path { get; private set; }
            public SafeFileHandle Handle { get; private set; }

            internal TemporaryDirectoryLock(
                string path,
                SafeFileHandle handle
            )
            {
                Path = path;
                Handle = handle;
            }
        }

        public sealed class TemporaryFileLock
        {
            public string Path { get; private set; }
            public SafeFileHandle Handle { get; private set; }

            internal TemporaryFileLock(
                string path,
                SafeFileHandle handle
            )
            {
                Path = path;
                Handle = handle;
            }
        }

        private static System.IO.IOException NewTemporaryIntegrityException(
            string path,
            Exception originalError,
            Exception cleanupError
        )
        {
            string redactedPath = System.IO.Path.GetFileName(path);
            AggregateException aggregate = new AggregateException(
                "Échec initial et échec du nettoyage du temporaire.",
                originalError,
                cleanupError
            );
            System.IO.IOException integrityError =
                new System.IO.IOException(
                    "Intégrité non restaurée : le temporaire '" +
                    redactedPath +
                    "' peut subsister. Erreur initiale : " +
                    originalError.Message +
                    " Erreur de nettoyage : " +
                    cleanupError.Message,
                    aggregate
                );
            integrityError.Data["RequiresManualIntervention"] = true;
            integrityError.Data["IntegrityFailure"] = true;
            integrityError.Data["TemporaryPath"] = redactedPath;
            return integrityError;
        }

        private static void CleanupTemporaryObjectOrThrow(
            SafeFileHandle handle,
            string path,
            bool isDirectory,
            Exception originalError
        )
        {
            Exception cleanupError = null;
            if (handle != null && !handle.IsInvalid && !handle.IsClosed)
            {
                try
                {
                    MarkForDeletion(handle);
                }
                catch (Exception error)
                {
                    cleanupError = error;
                }
                finally
                {
                    handle.Dispose();
                }
            }
            else
            {
                const int ErrorFileNotFound = 2;
                const int ErrorPathNotFound = 3;
                bool removed = isDirectory
                    ? RemoveDirectory(path)
                    : DeleteFile(path);
                if (!removed)
                {
                    int nativeError = Marshal.GetLastWin32Error();
                    bool stillExists = isDirectory
                        ? System.IO.Directory.Exists(path)
                        : System.IO.File.Exists(path);
                    if (
                        nativeError != ErrorFileNotFound &&
                        nativeError != ErrorPathNotFound
                    )
                    {
                        cleanupError = new Win32Exception(
                            nativeError,
                            "Suppression du temporaire par nom impossible."
                        );
                    }
                    else if (stillExists)
                    {
                        cleanupError = new System.IO.IOException(
                            "Le temporaire reste présent après le nettoyage."
                        );
                    }
                }
            }

            bool remains = isDirectory
                ? System.IO.Directory.Exists(path)
                : System.IO.File.Exists(path);
            if (cleanupError != null || remains)
            {
                if (cleanupError == null)
                {
                    cleanupError = new System.IO.IOException(
                        "Le temporaire reste présent après le nettoyage."
                    );
                }
                throw NewTemporaryIntegrityException(
                    path,
                    originalError,
                    cleanupError
                );
            }
        }

        private static ByHandleFileInformation GetInformation(
            SafeFileHandle handle
        )
        {
            ByHandleFileInformation information;
            if (!GetFileInformationByHandle(handle, out information))
            {
                throw new Win32Exception(
                    Marshal.GetLastWin32Error(),
                    "Impossible de lire l'identité de l'objet verrouillé."
                );
            }
            return information;
        }

        public static uint GetAttributes(SafeFileHandle handle)
        {
            return GetInformation(handle).FileAttributes;
        }

        public static uint GetVolumeSerialNumber(SafeFileHandle handle)
        {
            return GetInformation(handle).VolumeSerialNumber;
        }

        public static long GetFileIndex(SafeFileHandle handle)
        {
            ByHandleFileInformation information = GetInformation(handle);
            return ((long)information.FileIndexHigh << 32)
                | information.FileIndexLow;
        }

        public static long GetLength(SafeFileHandle handle)
        {
            ByHandleFileInformation information = GetInformation(handle);
            return ((long)information.FileSizeHigh << 32)
                | information.FileSizeLow;
        }

        public static bool IsDirectoryEmpty(SafeFileHandle handle)
        {
            const int FileFullDirectoryRestartInfo = 15;
            const int ErrorNoMoreFiles = 18;
            const int BufferSize = 65536;
            const int FileNameLengthOffset = 60;
            const int FileNameOffset = 68;
            IntPtr buffer = IntPtr.Zero;
            try
            {
                buffer = Marshal.AllocHGlobal(BufferSize);
                if (!GetFileInformationByHandleEx(
                    handle,
                    FileFullDirectoryRestartInfo,
                    buffer,
                    BufferSize
                ))
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error == ErrorNoMoreFiles)
                    {
                        return true;
                    }
                    throw new Win32Exception(
                        error,
                        "Impossible d'énumérer le dossier verrouillé."
                    );
                }

                int offset = 0;
                while (true)
                {
                    IntPtr entry = IntPtr.Add(buffer, offset);
                    int nameLength = Marshal.ReadInt32(
                        entry,
                        FileNameLengthOffset
                    );
                    string name = Marshal.PtrToStringUni(
                        IntPtr.Add(entry, FileNameOffset),
                        nameLength / 2
                    );
                    if (name != "." && name != "..")
                    {
                        return false;
                    }

                    int nextOffset = Marshal.ReadInt32(entry, 0);
                    if (nextOffset == 0)
                    {
                        return true;
                    }
                    offset += nextOffset;
                }
            }
            finally
            {
                if (buffer != IntPtr.Zero)
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }
        }

        public static bool IsDeletePending(SafeFileHandle handle)
        {
            const int FileStandardInfo = 1;
            const int BufferSize = 24;
            const int DeletePendingOffset = 20;
            IntPtr buffer = IntPtr.Zero;
            try
            {
                buffer = Marshal.AllocHGlobal(BufferSize);
                if (!GetFileInformationByHandleEx(
                    handle,
                    FileStandardInfo,
                    buffer,
                    BufferSize
                ))
                {
                    throw new Win32Exception(
                        Marshal.GetLastWin32Error(),
                        "Impossible de lire l'état de suppression du handle."
                    );
                }
                return Marshal.ReadByte(
                    buffer,
                    DeletePendingOffset
                ) != 0;
            }
            finally
            {
                if (buffer != IntPtr.Zero)
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }
        }

        public static void MarkForDeletion(SafeFileHandle handle)
        {
            byte[] disposition = new byte[] { 1 };
            if (!SetFileInformationByHandle(
                handle,
                4,
                disposition,
                (uint)disposition.Length
            ))
            {
                throw new Win32Exception(
                    Marshal.GetLastWin32Error(),
                    "Impossible de marquer l'objet verrouillé pour suppression."
                );
            }
        }

        public static void Rename(
            SafeFileHandle handle,
            string destination
        )
        {
            byte[] nameBytes = Encoding.Unicode.GetBytes(destination);
            int rootDirectoryOffset = IntPtr.Size == 8 ? 8 : 4;
            int fileNameLengthOffset = IntPtr.Size == 8 ? 16 : 8;
            int fileNameOffset = IntPtr.Size == 8 ? 20 : 12;
            int bufferSize = fileNameOffset + nameBytes.Length + 2;
            IntPtr buffer = IntPtr.Zero;
            try
            {
                buffer = Marshal.AllocHGlobal(bufferSize);
                for (int index = 0; index < bufferSize; index++)
                {
                    Marshal.WriteByte(buffer, index, 0);
                }
                Marshal.WriteInt32(buffer, 0, 0);
                Marshal.WriteIntPtr(
                    buffer,
                    rootDirectoryOffset,
                    IntPtr.Zero
                );
                Marshal.WriteInt32(
                    buffer,
                    fileNameLengthOffset,
                    nameBytes.Length
                );
                Marshal.Copy(
                    nameBytes,
                    0,
                    IntPtr.Add(buffer, fileNameOffset),
                    nameBytes.Length
                );
                if (!SetFileInformationByHandle(
                    handle,
                    3,
                    buffer,
                    (uint)bufferSize
                ))
                {
                    throw new Win32Exception(
                        Marshal.GetLastWin32Error(),
                        "Impossible de renommer l'objet verrouillé."
                    );
                }
            }
            finally
            {
                if (buffer != IntPtr.Zero)
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }
        }

        public static TemporaryDirectoryLock CreateTemporaryDirectoryLocked(
            string parent
        )
        {
            const uint FileListDirectory = 0x00000001;
            const uint Delete = 0x00010000;
            const uint FileReadAttributes = 0x00000080;
            const uint FileShareRead = 0x00000001;
            const uint FileShareWrite = 0x00000002;
            const uint OpenExisting = 3;
            const uint FileFlagBackupSemantics = 0x02000000;
            const uint FileFlagOpenReparsePoint = 0x00200000;
            const int ErrorAlreadyExists = 183;

            for (int attempt = 0; attempt < 16; attempt++)
            {
                string temporaryPath = System.IO.Path.Combine(
                    parent,
                    ".classement-" + Guid.NewGuid().ToString("N") + ".tmp"
                );
                if (!CreateDirectory(temporaryPath, IntPtr.Zero))
                {
                    int createError = Marshal.GetLastWin32Error();
                    if (createError == ErrorAlreadyExists)
                    {
                        continue;
                    }
                    throw new Win32Exception(
                        createError,
                        "Impossible de créer le dossier temporaire exclusif."
                    );
                }

                SafeFileHandle handle = CreateFile(
                    temporaryPath,
                    FileListDirectory | Delete | FileReadAttributes,
                    FileShareRead | FileShareWrite,
                    IntPtr.Zero,
                    OpenExisting,
                    FileFlagBackupSemantics | FileFlagOpenReparsePoint,
                    IntPtr.Zero
                );
                if (handle.IsInvalid)
                {
                    int openError = Marshal.GetLastWin32Error();
                    handle.Dispose();
                    Win32Exception openException = new Win32Exception(
                        openError,
                        "Impossible d'épingler le dossier temporaire créé."
                    );
                    CleanupTemporaryObjectOrThrow(
                        null,
                        temporaryPath,
                        true,
                        openException
                    );
                    throw openException;
                }

                try
                {
                    uint attributes = GetAttributes(handle);
                    const uint DirectoryAttribute = 0x00000010;
                    const uint ReparsePointAttribute = 0x00000400;
                    if ((attributes & DirectoryAttribute) == 0)
                    {
                        throw new System.IO.IOException(
                            "L'objet temporaire créé n'est pas un dossier."
                        );
                    }
                    if ((attributes & ReparsePointAttribute) != 0)
                    {
                        throw new System.IO.IOException(
                            "Le dossier temporaire créé est un reparse point."
                        );
                    }
                    return new TemporaryDirectoryLock(
                        temporaryPath,
                        handle
                    );
                }
                catch (Exception originalError)
                {
                    CleanupTemporaryObjectOrThrow(
                        handle,
                        temporaryPath,
                        true,
                        originalError
                    );
                    throw;
                }
            }

            throw new System.IO.IOException(
                "Impossible de réserver un nom de dossier temporaire unique."
            );
        }

        public static TemporaryDirectoryLock CreateDirectoryLocked(
            string path
        )
        {
            const uint FileListDirectory = 0x00000001;
            const uint Delete = 0x00010000;
            const uint FileReadAttributes = 0x00000080;
            const uint FileShareRead = 0x00000001;
            const uint FileShareWrite = 0x00000002;
            const uint OpenExisting = 3;
            const uint FileFlagBackupSemantics = 0x02000000;
            const uint FileFlagOpenReparsePoint = 0x00200000;

            if (!CreateDirectory(path, IntPtr.Zero))
            {
                throw new Win32Exception(
                    Marshal.GetLastWin32Error(),
                    "Impossible de créer le dossier destination exclusif."
                );
            }

            SafeFileHandle handle = CreateFile(
                path,
                FileListDirectory | Delete | FileReadAttributes,
                FileShareRead | FileShareWrite,
                IntPtr.Zero,
                OpenExisting,
                FileFlagBackupSemantics | FileFlagOpenReparsePoint,
                IntPtr.Zero
            );
            if (handle.IsInvalid)
            {
                int openError = Marshal.GetLastWin32Error();
                handle.Dispose();
                Win32Exception openException = new Win32Exception(
                    openError,
                    "Impossible d'épingler le dossier destination créé."
                );
                CleanupTemporaryObjectOrThrow(
                    null,
                    path,
                    true,
                    openException
                );
                throw openException;
            }

            try
            {
                uint attributes = GetAttributes(handle);
                const uint DirectoryAttribute = 0x00000010;
                const uint ReparsePointAttribute = 0x00000400;
                if ((attributes & DirectoryAttribute) == 0)
                {
                    throw new System.IO.IOException(
                        "L'objet destination créé n'est pas un dossier."
                    );
                }
                if ((attributes & ReparsePointAttribute) != 0)
                {
                    throw new System.IO.IOException(
                        "Le dossier destination créé est un reparse point."
                    );
                }
                return new TemporaryDirectoryLock(path, handle);
            }
            catch (Exception originalError)
            {
                CleanupTemporaryObjectOrThrow(
                    handle,
                    path,
                    true,
                    originalError
                );
                throw;
            }
        }

        public static TemporaryFileLock CopyAllStreamsToTemporary(
            SafeFileHandle source,
            string sourcePath,
            string destinationParent
        )
        {
            const uint GenericRead = 0x80000000;
            const uint Delete = 0x00010000;
            const uint FileReadAttributes = 0x00000080;
            const uint FileShareRead = 0x00000001;
            const uint FileShareWrite = 0x00000002;
            const uint OpenExisting = 3;
            const uint FileFlagOpenReparsePoint = 0x00200000;
            const uint CopyFileFailIfExists = 0x00000001;
            const int ErrorFileExists = 80;
            const int ErrorAlreadyExists = 183;

            string temporaryPath = null;
            SafeFileHandle target = null;
            bool copied = false;
            try
            {
                long expectedLength = GetLength(source);
                for (int attempt = 0; attempt < 16; attempt++)
                {
                    temporaryPath = System.IO.Path.Combine(
                        destinationParent,
                        ".classement-" + Guid.NewGuid().ToString("N") + ".tmp"
                    );
                    if (CopyFileEx(
                        sourcePath,
                        temporaryPath,
                        IntPtr.Zero,
                        IntPtr.Zero,
                        IntPtr.Zero,
                        CopyFileFailIfExists
                    ))
                    {
                        copied = true;
                        break;
                    }

                    int copyError = Marshal.GetLastWin32Error();
                    if (
                        copyError == ErrorFileExists ||
                        copyError == ErrorAlreadyExists
                    )
                    {
                        temporaryPath = null;
                        continue;
                    }
                    Win32Exception copyException = new Win32Exception(
                        copyError,
                        "Copie de tous les flux vers le temporaire impossible."
                    );
                    CleanupTemporaryObjectOrThrow(
                        null,
                        temporaryPath,
                        false,
                        copyException
                    );
                    throw copyException;
                }

                if (!copied)
                {
                    throw new System.IO.IOException(
                        "Impossible de réserver un nom de fichier temporaire unique."
                    );
                }

                target = CreateFile(
                    temporaryPath,
                    GenericRead | Delete | FileReadAttributes,
                    FileShareRead | FileShareWrite,
                    IntPtr.Zero,
                    OpenExisting,
                    FileFlagOpenReparsePoint,
                    IntPtr.Zero
                );
                if (target.IsInvalid)
                {
                    int openError = Marshal.GetLastWin32Error();
                    target.Dispose();
                    target = null;
                    Win32Exception openException = new Win32Exception(
                        openError,
                        "Impossible d'épingler le fichier temporaire copié."
                    );
                    CleanupTemporaryObjectOrThrow(
                        null,
                        temporaryPath,
                        false,
                        openException
                    );
                    throw openException;
                }

                try
                {
                    uint attributes = GetAttributes(target);
                    const uint DirectoryAttribute = 0x00000010;
                    const uint ReparsePointAttribute = 0x00000400;
                    if ((attributes & DirectoryAttribute) != 0)
                    {
                        throw new System.IO.IOException(
                            "Le fichier temporaire copié est un dossier."
                        );
                    }
                    if ((attributes & ReparsePointAttribute) != 0)
                    {
                        throw new System.IO.IOException(
                            "Le fichier temporaire copié est un reparse point."
                        );
                    }
                    if (GetLength(target) != expectedLength)
                    {
                        throw new System.IO.IOException(
                            "Taille destination différente de la source."
                        );
                    }
                    return new TemporaryFileLock(temporaryPath, target);
                }
                catch (Exception originalError)
                {
                    CleanupTemporaryObjectOrThrow(
                        target,
                        temporaryPath,
                        false,
                        originalError
                    );
                    throw;
                }
            }
            catch
            {
                if (
                    target != null &&
                    !target.IsInvalid &&
                    !target.IsClosed
                )
                {
                    target.Dispose();
                }
                throw;
            }
        }
    }
}
'@
}

function ConvertTo-Win32ExtendedPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    if ($fullPath.StartsWith(
        '\\?\',
        [System.StringComparison]::Ordinal
    )) {
        return $fullPath
    }
    if ($fullPath.StartsWith(
        '\\',
        [System.StringComparison]::Ordinal
    )) {
        return "\\?\UNC\$($fullPath.Substring(2))"
    }

    return "\\?\$fullPath"
}

function Get-DirectoryLockChain {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Root,

        [Parameter(Mandatory)]
        [string]$ParentPath
    )

    $canonicalRoot = Resolve-CanonicalPath -Path $Root
    $canonicalParent = Resolve-CanonicalPath -Path $ParentPath
    if ($canonicalParent.Equals(
        $canonicalRoot,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        return @($canonicalRoot)
    }
    if (-not (
        Test-PathWithinRoot `
            -Path $canonicalParent `
            -Root $canonicalRoot
    )) {
        throw "Parent hors racine de verrouillage : $canonicalParent"
    }

    $chain = [System.Collections.Generic.List[string]]::new()
    $chain.Add($canonicalRoot)
    $relativeParent = [System.IO.Path]::GetRelativePath(
        $canonicalRoot,
        $canonicalParent
    )
    $currentPath = $canonicalRoot
    foreach ($segment in $relativeParent.Split(
        [char[]]@(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        ),
        [System.StringSplitOptions]::RemoveEmptyEntries
    )) {
        $currentPath = Join-Path $currentPath $segment
        $chain.Add($currentPath)
    }

    return @($chain)
}

function Open-DirectoryMutationLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$DirectoryPath
    )

    Initialize-DirectoryHandleInterop
    $handles = [System.Collections.Generic.List[
        Microsoft.Win32.SafeHandles.SafeFileHandle
    ]]::new()
    $openedPaths = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )

    try {
        foreach ($path in $DirectoryPath) {
            $canonicalPath = Resolve-CanonicalPath -Path $path
            if (-not $openedPaths.Add($canonicalPath)) {
                continue
            }

            $item = Get-Item `
                -LiteralPath $canonicalPath `
                -Force `
                -ErrorAction Stop
            if (-not $item.PSIsContainer) {
                throw "Chemin de verrouillage non dossier : $canonicalPath"
            }
            if (Test-IsReparsePoint -Item $item) {
                throw "Chemin de verrouillage reparse interdit : $canonicalPath"
            }

            $nativePath = ConvertTo-Win32ExtendedPath -Path $canonicalPath
            $handle = [ClassementFilms.DirectoryHandleNative]::CreateFile(
                $nativePath,
                [uint32]0x00010081,
                [uint32]0x00000007,
                [IntPtr]::Zero,
                [uint32]3,
                [uint32](0x02000000 -bor 0x00200000),
                [IntPtr]::Zero
            )
            if ($handle.IsInvalid) {
                $nativeError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
                $handle.Dispose()
                throw [System.ComponentModel.Win32Exception]::new(
                    $nativeError,
                    "Impossible de verrouiller le dossier : $canonicalPath"
                )
            }
            $handles.Add($handle)

            $lockedItem = Get-Item `
                -LiteralPath $canonicalPath `
                -Force `
                -ErrorAction Stop
            if (Test-IsReparsePoint -Item $lockedItem) {
                throw "Dossier devenu reparse pendant le verrouillage : $canonicalPath"
            }
        }

        return @($handles)
    }
    catch {
        for ($index = $handles.Count - 1; $index -ge 0; $index--) {
            $handles[$index].Dispose()
        }
        throw
    }
}

function Close-DirectoryMutationLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [AllowNull()]
        [object[]]$Handle
    )

    if ($null -eq $Handle) {
        return
    }
    for ($index = $Handle.Count - 1; $index -ge 0; $index--) {
        if ($null -ne $Handle[$index]) {
            $Handle[$index].Dispose()
        }
    }
}

function Close-LeafDirectoryMutationLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Handle,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$LockedPath,

        [Parameter(Mandatory)]
        [string]$LeafPath
    )

    if ($Handle.Count -ne $LockedPath.Count) {
        throw 'Etat incohérent des verrous de répertoire.'
    }

    $canonicalLeaf = Resolve-CanonicalPath -Path $LeafPath
    for ($index = 0; $index -lt $LockedPath.Count; $index++) {
        if (-not $LockedPath[$index].Equals(
            $canonicalLeaf,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            continue
        }

        if (
            $null -ne $Handle[$index] -and
            -not $Handle[$index].IsClosed
        ) {
            $Handle[$index].Dispose()
        }
        return
    }
}

function Assert-DirectoryHandleSafety {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    $attributes = [ClassementFilms.DirectoryHandleNative]::GetAttributes(
        $Handle
    )
    if (-not (
        $attributes -band [uint32][System.IO.FileAttributes]::Directory
    )) {
        throw "L'objet verrouillé n'est pas un dossier."
    }
    if ($attributes -band [uint32][System.IO.FileAttributes]::ReparsePoint) {
        throw 'Le dossier verrouillé est devenu un reparse point.'
    }
}

function Test-DirectoryHandleEmpty {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    return [ClassementFilms.DirectoryHandleNative]::IsDirectoryEmpty($Handle)
}

function Set-FileDispositionByHandle {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    if ($PSCmdlet.ShouldProcess(
        'Objet de système de fichiers verrouillé',
        'Marquer pour suppression par handle'
    )) {
        [ClassementFilms.DirectoryHandleNative]::MarkForDeletion($Handle)
    }
}

function Test-FileHandleDeletePending {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    return [ClassementFilms.DirectoryHandleNative]::IsDeletePending($Handle)
}

function Assert-FileHandleSafety {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    $attributes = [ClassementFilms.DirectoryHandleNative]::GetAttributes(
        $Handle
    )
    if ($attributes -band [uint32][System.IO.FileAttributes]::Directory) {
        throw "L'objet verrouillé n'est pas un fichier."
    }
    if ($attributes -band [uint32][System.IO.FileAttributes]::ReparsePoint) {
        throw 'Le fichier verrouillé est un reparse point.'
    }
}

function Open-FileMutationLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    Initialize-DirectoryHandleInterop
    $canonicalPath = Resolve-CanonicalPath -Path $Path
    $item = Get-Item `
        -LiteralPath $canonicalPath `
        -Force `
        -ErrorAction Stop
    if ($item.PSIsContainer) {
        throw "Source fichier attendue mais dossier reçu : $canonicalPath"
    }
    if (Test-IsReparsePoint -Item $item) {
        throw "Source fichier reparse interdite : $canonicalPath"
    }

    $nativePath = ConvertTo-Win32ExtendedPath -Path $canonicalPath
    $handle = [ClassementFilms.DirectoryHandleNative]::CreateFile(
        $nativePath,
        [uint32]2147549312,
        [uint32]0x00000007,
        [IntPtr]::Zero,
        [uint32]3,
        [uint32]0x00200000,
        [IntPtr]::Zero
    )
    if ($handle.IsInvalid) {
        $nativeError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        $handle.Dispose()
        throw [System.ComponentModel.Win32Exception]::new(
            $nativeError,
            "Impossible de verrouiller le fichier source : $canonicalPath"
        )
    }
    try {
        Assert-FileHandleSafety -Handle $handle
        return $handle
    }
    catch {
        $handle.Dispose()
        throw
    }
}

function Open-FileCopyLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    Initialize-DirectoryHandleInterop
    $canonicalPath = Resolve-CanonicalPath -Path $Path
    $item = Get-Item `
        -LiteralPath $canonicalPath `
        -Force `
        -ErrorAction Stop
    if ($item.PSIsContainer) {
        throw "Source fichier attendue mais dossier reçu : $canonicalPath"
    }
    if (Test-IsReparsePoint -Item $item) {
        throw "Source fichier reparse interdite : $canonicalPath"
    }

    $handle = [ClassementFilms.DirectoryHandleNative]::CreateFile(
        (ConvertTo-Win32ExtendedPath -Path $canonicalPath),
        [uint32]2147483776,
        [uint32]0x00000007,
        [IntPtr]::Zero,
        [uint32]3,
        [uint32]0x00200000,
        [IntPtr]::Zero
    )
    if ($handle.IsInvalid) {
        $nativeError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        $handle.Dispose()
        throw [System.ComponentModel.Win32Exception]::new(
            $nativeError,
            "Impossible de verrouiller le fichier pour copie : $canonicalPath"
        )
    }
    try {
        Assert-FileHandleSafety -Handle $handle
        return $handle
    }
    catch {
        $handle.Dispose()
        throw
    }
}

function Get-FileHandleIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    Assert-FileHandleSafety -Handle $Handle
    return [pscustomobject]@{
        VolumeSerialNumber =
            [ClassementFilms.DirectoryHandleNative]::GetVolumeSerialNumber(
                $Handle
            )
        FileIndex =
            [ClassementFilms.DirectoryHandleNative]::GetFileIndex($Handle)
        Length = [ClassementFilms.DirectoryHandleNative]::GetLength($Handle)
    }
}

function Test-FileHandleIdentity {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$Expected,

        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle
    )

    $actual = Get-FileHandleIdentity -Handle $Handle
    return (
        $actual.VolumeSerialNumber -eq $Expected.VolumeSerialNumber -and
        $actual.FileIndex -eq $Expected.FileIndex -and
        $actual.Length -eq $Expected.Length
    )
}

function Move-TemporaryMutationHandle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle,

        [Parameter(Mandatory)]
        [string]$Destination
    )

    [ClassementFilms.DirectoryHandleNative]::Rename(
        $Handle,
        ([System.IO.Path]::GetFullPath($Destination))
    )
}

function Remove-TemporaryMutationObject {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle,

        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [System.Exception]$OriginalError
    )

    $inspectionPath = if ($Path.StartsWith(
        '\\?\UNC\',
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        '\\' + $Path.Substring(8)
    }
    elseif ($Path.StartsWith(
        '\\?\',
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        $Path.Substring(4)
    }
    else {
        $Path
    }
    $redactedPath = [System.IO.Path]::GetFileName(
        $inspectionPath.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
    )
    $cleanupErrors = [System.Collections.Generic.List[System.Exception]]::new()
    try {
        if (-not $PSCmdlet.ShouldProcess(
            $redactedPath,
            'Nettoyer le temporaire par handle'
        )) {
            throw [System.OperationCanceledException]::new(
                'Le nettoyage du temporaire n a pas été autorisé.'
            )
        }
        Set-FileDispositionByHandle `
            -Handle $Handle `
            -Confirm:$false `
            -ErrorAction Stop
    }
    catch {
        $cleanupErrors.Add($_.Exception)
    }
    finally {
        if (-not $Handle.IsClosed) {
            $Handle.Dispose()
        }
    }

    try {
        if (Test-Path -LiteralPath $inspectionPath) {
            $cleanupErrors.Add([System.IO.IOException]::new(
                'Le temporaire reste présent après le nettoyage.'
            ))
        }
    }
    catch {
        $cleanupErrors.Add($_.Exception)
    }

    if ($cleanupErrors.Count -eq 0) {
        return
    }

    $aggregateInputs = [System.Collections.Generic.List[System.Exception]]::new()
    $aggregateInputs.Add($OriginalError)
    foreach ($cleanupError in $cleanupErrors) {
        $aggregateInputs.Add($cleanupError)
    }
    $aggregate = [System.AggregateException]::new(
        'Échec initial et échec du nettoyage du temporaire.',
        $aggregateInputs
    )
    $integrityError = [System.IO.IOException]::new(
        (
            "Intégrité non restaurée : le temporaire '$redactedPath' peut " +
            "subsister. Erreur initiale : $($OriginalError.Message) " +
            "Erreur de nettoyage : " +
            "$(($cleanupErrors | ForEach-Object { $_.Message }) -join ' | ')"
        ),
        $aggregate
    )
    $integrityError.Data['RequiresManualIntervention'] = $true
    $integrityError.Data['IntegrityFailure'] = $true
    $integrityError.Data['TemporaryPath'] = $redactedPath
    throw $integrityError
}

function Remove-CreatedDirectoryMutationLock {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$CreatedDirectory
    )

    if ($null -eq $CreatedDirectory) {
        return $true
    }
    $allRemoved = $true
    for ($index = $CreatedDirectory.Count - 1; $index -ge 0; $index--) {
        $created = $CreatedDirectory[$index]
        try {
            if (
                $null -ne $created.Handle -and
                -not $created.Handle.IsClosed
            ) {
                Assert-DirectoryHandleSafety -Handle $created.Handle
                if (-not (
                    Test-DirectoryHandleEmpty -Handle $created.Handle
                )) {
                    $allRemoved = $false
                }
                elseif ($PSCmdlet.ShouldProcess(
                        $created.Path,
                        'Nettoyer le dossier créé vide par handle'
                    )) {
                    Set-FileDispositionByHandle `
                        -Handle $created.Handle `
                        -Confirm:$false
                }
                else {
                    $allRemoved = $false
                }
                $created.Handle.Dispose()
                if (Test-Path -LiteralPath $created.Path) {
                    $allRemoved = $false
                }
                continue
            }
            $allRemoved = $false
        }
        catch {
            $allRemoved = $false
            Write-Verbose (
                "Nettoyage du dossier créé ignoré : " +
                "$($created.Path) ; $($_.Exception.Message)"
            )
        }
    }
    return $allRemoved
}

function Open-DestinationDirectoryMutationLock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Root,

        [Parameter(Mandatory)]
        [string]$ParentPath,

        [AllowNull()]
        [object]$LockState
    )

    $canonicalRoot = Resolve-CanonicalPath -Path $Root
    $canonicalParent = Resolve-CanonicalPath -Path $ParentPath
    if (
        -not $canonicalParent.Equals(
            $canonicalRoot,
            [System.StringComparison]::OrdinalIgnoreCase
        ) -and
        -not (Test-PathWithinRoot -Path $canonicalParent -Root $canonicalRoot)
    ) {
        throw "Parent destination hors LibraryRoot : $canonicalParent"
    }

    if ($null -eq $LockState) {
        $handles = [System.Collections.Generic.List[object]]::new()
        $createdDirectories =
            [System.Collections.Generic.List[object]]::new()
        $lockedPaths = [System.Collections.Generic.List[string]]::new()
    }
    else {
        $handles = $LockState.Handles
        $createdDirectories = $LockState.CreatedDirectories
        $lockedPaths = $LockState.LockedPaths
    }
    $newHandles = [System.Collections.Generic.List[object]]::new()
    $newCreatedDirectories = [System.Collections.Generic.List[object]]::new()
    $newLockedPaths = [System.Collections.Generic.List[string]]::new()
    $knownLockedPaths = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    foreach ($lockedPath in $lockedPaths) {
        [void]$knownLockedPaths.Add($lockedPath)
    }
    try {
        if ($null -eq $LockState) {
            $rootHandles = @(
                Open-DirectoryMutationLock -DirectoryPath @($canonicalRoot)
            )
            foreach ($handle in $rootHandles) {
                $newHandles.Add($handle)
            }
            $newLockedPaths.Add($canonicalRoot)
            [void]$knownLockedPaths.Add($canonicalRoot)
        }

        if (-not $canonicalParent.Equals(
            $canonicalRoot,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            $relativeParent = [System.IO.Path]::GetRelativePath(
                $canonicalRoot,
                $canonicalParent
            )
            $currentPath = $canonicalRoot
            foreach ($segment in $relativeParent.Split(
                [char[]]@(
                    [System.IO.Path]::DirectorySeparatorChar,
                    [System.IO.Path]::AltDirectorySeparatorChar
                ),
                [System.StringSplitOptions]::RemoveEmptyEntries
            )) {
                $parentPath = $currentPath
                $currentPath = Join-Path $currentPath $segment
                if ($knownLockedPaths.Contains($currentPath)) {
                    continue
                }

                if (Test-Path -LiteralPath $currentPath) {
                    $pathHandles = @(
                        Open-DirectoryMutationLock `
                            -DirectoryPath @($currentPath)
                    )
                    if ($pathHandles.Count -ne 1) {
                        throw (
                            "Nombre de handles destination inattendu : " +
                            "$currentPath"
                        )
                    }
                    $pathHandle = $pathHandles[0]
                    $newHandles.Add($pathHandle)
                }
                else {
                    $createdDirectory =
                        [ClassementFilms.DirectoryHandleNative]::
                            CreateDirectoryLocked(
                                (ConvertTo-Win32ExtendedPath -Path $currentPath)
                            )
                    $pathHandle = $createdDirectory.Handle
                    try {
                        Assert-DirectoryHandleSafety -Handle $pathHandle
                    }
                    catch {
                        Remove-TemporaryMutationObject `
                            -Handle $pathHandle `
                            -Path $createdDirectory.Path `
                            -OriginalError $_.Exception `
                            -Confirm:$false
                        throw
                    }
                    $created = [pscustomobject]@{
                        Path = $currentPath
                        TemporaryPath = $createdDirectory.Path
                        Handle = $pathHandle
                    }
                    $newCreatedDirectories.Add($created)
                    $newHandles.Add($pathHandle)
                }

                $newLockedPaths.Add($currentPath)
                [void]$knownLockedPaths.Add($currentPath)
            }
        }

        foreach ($handle in $newHandles) {
            $handles.Add($handle)
        }
        foreach ($created in $newCreatedDirectories) {
            $createdDirectories.Add($created)
        }
        foreach ($lockedPath in $newLockedPaths) {
            $lockedPaths.Add($lockedPath)
        }
        if ($null -ne $LockState) {
            return $LockState
        }
        return [pscustomobject]@{
            Handles = $handles
            CreatedDirectories = $createdDirectories
            LockedPaths = $lockedPaths
        }
    }
    catch {
        [void](Remove-CreatedDirectoryMutationLock `
            -CreatedDirectory @($newCreatedDirectories))
        Close-DirectoryMutationLock -Handle @($newHandles)
        throw
    }
}

function Get-ReportSet {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$ReportPath,

        [Parameter(Mandatory)]
        [string]$DefaultLogRoot
    )

    $executionId = '{0}_{1}' -f (
        Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    ), ([guid]::NewGuid().ToString('N'))
    $planPath = if ($ReportPath) {
        Resolve-CanonicalPath -Path $ReportPath
    }
    else {
        Resolve-CanonicalPath -Path (
            Join-Path $DefaultLogRoot "classement_$executionId.plan.csv"
        )
    }
    $parent = Split-Path -Path $planPath -Parent
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        throw "Dossier de rapport absent : $parent"
    }

    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($planPath)
    if ($baseName.EndsWith('.plan', [System.StringComparison]::OrdinalIgnoreCase)) {
        $baseName = $baseName.Substring(0, $baseName.Length - 5)
    }
    $reportSet = [pscustomobject]@{
        ExecutionId = $executionId
        PlanPath = $planPath
        ExecutionPath = Join-Path $parent "$baseName.execution.csv"
        LogPath = Join-Path $parent "$baseName.log"
    }

    $distinctPaths = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    foreach ($path in @(
        $reportSet.PlanPath,
        $reportSet.ExecutionPath,
        $reportSet.LogPath
    )) {
        if (-not $distinctPaths.Add($path)) {
            throw "Chemins de rapport en collision : $path"
        }
        if (Test-Path -LiteralPath $path) {
            throw "Rapport déjà existant : $path"
        }
    }

    return $reportSet
}

function Test-TmdbSecretReplacement {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$SecretPath,

        [Parameter(Mandatory)]
        [string]$ExpectedEncryptedValue
    )

    if (-not (Test-Path -LiteralPath $SecretPath -PathType Leaf)) {
        return $false
    }

    $actualEncryptedValue = [System.IO.File]::ReadAllText($SecretPath)
    return [string]::Equals(
        $actualEncryptedValue,
        $ExpectedEncryptedValue,
        [System.StringComparison]::Ordinal
    )
}

function Set-TmdbApiKeySecret {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'High'
    )]
    param(
        [Parameter(Mandatory)]
        [SecureString]$SecureApiKey,

        [string]$SecretPath = (
            Join-Path $env:LOCALAPPDATA 'ClassementFilms\tmdb-api-key.dat'
        ),

        [switch]$PassThru
    )

    $plainPointer = [IntPtr]::Zero
    $plainKey = $null
    try {
        $plainPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(
            $SecureApiKey
        )
        $plainKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR(
            $plainPointer
        )
        if ([string]::IsNullOrWhiteSpace($plainKey)) {
            throw 'La clé API TMDB ne peut pas être vide.'
        }
    }
    finally {
        $plainKey = $null
        if ($plainPointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($plainPointer)
        }
    }

    $resolvedSecretPath = [System.IO.Path]::GetFullPath($SecretPath)
    if (-not $PSCmdlet.ShouldProcess(
        $resolvedSecretPath,
        'Store TMDB API key with Windows DPAPI CurrentUser'
    )) {
        if ($PassThru) {
            return $false
        }
        return
    }

    $parent = Split-Path -Path $resolvedSecretPath -Parent
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item `
            -ItemType Directory `
            -Path $parent `
            -Force `
            -ErrorAction Stop |
            Out-Null
    }

    # Sans -Key, ConvertFrom-SecureString utilise DPAPI CurrentUser sous Windows.
    $encrypted = ConvertFrom-SecureString `
        -SecureString $SecureApiKey `
        -ErrorAction Stop
    $temporaryPath = (
        '{0}.tmp_{1}' -f
        $resolvedSecretPath,
        [guid]::NewGuid().ToString('N')
    )
    $replacementBackupPath = (
        '{0}.backup_{1}' -f
        $resolvedSecretPath,
        [guid]::NewGuid().ToString('N')
    )
    $primaryError = $null
    $cleanupErrors =
        [System.Collections.Generic.List[string]]::new()
    $replacementConfirmed = $false
    $backupPreserved = $false

    try {
        if (Test-Path -LiteralPath $temporaryPath) {
            throw "Collision de fichier temporaire : $temporaryPath"
        }
        if (Test-Path -LiteralPath $replacementBackupPath) {
            throw "Collision de sauvegarde temporaire : $replacementBackupPath"
        }
        [System.IO.File]::WriteAllText(
            $temporaryPath,
            $encrypted,
            [System.Text.UTF8Encoding]::new($false)
        )

        if (Test-Path -LiteralPath $resolvedSecretPath -PathType Leaf) {
            [System.IO.File]::Replace(
                $temporaryPath,
                $resolvedSecretPath,
                $replacementBackupPath,
                $true
            )
        }
        else {
            [System.IO.File]::Move(
                $temporaryPath,
                $resolvedSecretPath,
                $false
            )
        }

        if (-not (
            Test-TmdbSecretReplacement `
                -SecretPath $resolvedSecretPath `
                -ExpectedEncryptedValue $encrypted
        )) {
            throw 'La vérification du secret TMDB remplacé a échoué.'
        }
        $replacementConfirmed = $true
    }
    catch {
        $primaryError = $_
    }
    finally {
        try {
            if (Test-Path -LiteralPath $temporaryPath) {
                Remove-Item `
                    -LiteralPath $temporaryPath `
                    -Force `
                    -ErrorAction Stop
            }
        }
        catch {
            [void]$cleanupErrors.Add(
                "Nettoyage impossible : $temporaryPath : " +
                $_.Exception.Message
            )
        }

        try {
            if (Test-Path -LiteralPath $replacementBackupPath) {
                if ($replacementConfirmed) {
                    Remove-Item `
                        -LiteralPath $replacementBackupPath `
                        -Force `
                        -ErrorAction Stop
                }
                else {
                    $backupPreserved = $true
                }
            }
        }
        catch {
            [void]$cleanupErrors.Add(
                "Nettoyage impossible : $replacementBackupPath : " +
                $_.Exception.Message
            )
        }
    }

    if ($null -ne $primaryError -or $cleanupErrors.Count -gt 0) {
        $failureParts = [System.Collections.Generic.List[string]]::new()
        if ($null -ne $primaryError) {
            [void]$failureParts.Add($primaryError.Exception.Message)
        }
        if ($backupPreserved) {
            [void]$failureParts.Add(
                "Sauvegarde de récupération conservée : " +
                $replacementBackupPath
            )
        }
        foreach ($cleanupError in $cleanupErrors) {
            [void]$failureParts.Add($cleanupError)
        }

        $failureMessage = $failureParts -join ' | '
        if ($null -ne $primaryError) {
            throw [System.InvalidOperationException]::new(
                $failureMessage,
                $primaryError.Exception
            )
        }
        throw [System.InvalidOperationException]::new($failureMessage)
    }

    if ($PassThru) {
        return $true
    }
}

function Get-TmdbApiKeySecret {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$SecretPath = (
            Join-Path $env:LOCALAPPDATA 'ClassementFilms\tmdb-api-key.dat'
        )
    )

    $resolvedSecretPath = [System.IO.Path]::GetFullPath($SecretPath)
    if (-not (
        Test-Path -LiteralPath $resolvedSecretPath -PathType Leaf
    )) {
        return ''
    }

    $encrypted = Get-Content `
        -LiteralPath $resolvedSecretPath `
        -Raw `
        -ErrorAction Stop
    $secure = $null
    $plainPointer = [IntPtr]::Zero
    try {
        $secure = ConvertTo-SecureString `
            -String $encrypted `
            -ErrorAction Stop
        $plainPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(
            $secure
        )
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR(
            $plainPointer
        )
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

function Resolve-TmdbApiKey {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$ExplicitKey
    )

    if (-not [string]::IsNullOrWhiteSpace($ExplicitKey)) {
        return $ExplicitKey
    }
    if (-not [string]::IsNullOrWhiteSpace($env:TMDB_API_KEY)) {
        return $env:TMDB_API_KEY
    }
    return (Get-TmdbApiKeySecret)
}

function Protect-SensitiveText {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return ''
    }

    $safeText = [regex]::Replace(
        $Text,
        '(?i)(api_key=)[^&\s]+',
        '$1***'
    )

    $resolvedKeyVariable = Get-Variable `
        -Name TmdbApiKeyResolved `
        -Scope Script `
        -ErrorAction SilentlyContinue
    if (
        $null -ne $resolvedKeyVariable -and
        -not [string]::IsNullOrWhiteSpace(
            [string]$resolvedKeyVariable.Value
        )
    ) {
        $safeText = $safeText.Replace(
            [string]$resolvedKeyVariable.Value,
            '***'
        )
    }

    return $safeText
}

function Save-PlanReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IEnumerable]$Records,

        [Parameter(Mandatory)]
        [string]$Path
    )

    $reportColumns = @(
        'BundleId',
        'Phase',
        'Source',
        'Destination',
        'ItemType',
        'RelativeClass',
        'Title',
        'Year',
        'TmdbId',
        'TmdbStatus',
        'TmdbConfidence',
        'TmdbMatchReason',
        'ReviewRequired',
        'Director',
        'TmdbCollection',
        'ClassificationEvidence',
        'Action',
        'Reason'
    )
    $temporaryPath = "$Path.tmp_$([guid]::NewGuid().ToString('N'))"
    try {
        $safeRecords = @(
            foreach ($record in @($Records)) {
                $properties = [ordered]@{}
                foreach ($property in $record.PSObject.Properties) {
                    $value = $property.Value
                    if ($value -is [string]) {
                        $value = Protect-SensitiveText -Text $value
                    }
                    $properties[$property.Name] = $value
                }
                [pscustomobject]$properties
            }
        )
        foreach ($record in $safeRecords) {
            foreach ($property in $record.PSObject.Properties) {
                if ($reportColumns -notcontains $property.Name) {
                    $reportColumns += $property.Name
                }
            }
        }
        if ($safeRecords.Count -eq 0) {
            [System.IO.File]::WriteAllText(
                $temporaryPath,
                (($reportColumns -join ',') + [Environment]::NewLine),
                [System.Text.UTF8Encoding]::new($false)
            )
        }
        else {
            $csvLines = @(
                $safeRecords |
                    Select-Object -Property $reportColumns |
                    ConvertTo-Csv -NoTypeInformation
            )
            [System.IO.File]::WriteAllLines(
                $temporaryPath,
                $csvLines,
                [System.Text.UTF8Encoding]::new($false)
            )
        }
        [System.IO.File]::Move($temporaryPath, $Path, $false)
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item `
                -LiteralPath $temporaryPath `
                -Force `
                -ErrorAction SilentlyContinue `
                -WhatIf:$false
        }
    }
}

function Write-ClassingLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [ValidateSet('INFO', 'WARNING', 'ERROR')]
        [string]$Level,

        [Parameter(Mandatory)]
        [string]$Message
    )

    $safeMessage = Protect-SensitiveText -Text $Message
    $line = '{0:o} [{1}] {2}' -f (Get-Date), $Level, $safeMessage
    Add-Content `
        -LiteralPath $Path `
        -Value $line `
        -Encoding utf8 `
        -ErrorAction Stop `
        -WhatIf:$false
}

function New-ClassingActivityContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateRange(0, [int]::MaxValue)]
        [int]$TotalMoves,

        [Parameter(Mandatory)]
        [ValidateRange(2, 300)]
        [int]$HeartbeatSec,

        [Parameter(Mandatory)]
        [string]$LogPath,

        [Parameter()]
        [datetime]$StartedAt = (Get-Date)
    )

    return [pscustomobject]@{
        TotalMoves = $TotalMoves
        HeartbeatSec = $HeartbeatSec
        LogPath = $LogPath
        StartedAt = $StartedAt
        CurrentKey = ''
        CurrentStage = ''
        StageStartedAt = $StartedAt
        LastEmissionAt = [datetime]::MinValue
        LastSampleAt = [datetime]::MinValue
        LastBytes = [long]0
        SmoothedBytesPerSecond = [double]0
        LastEmittedKey = ''
        LastEmittedBytesProcessed = [long]-1
        LastEmittedBytesTotal = [long]-1
        TelemetryFailureCount = 0
        LastTelemetryError = ''
        VisitedMoves = 0
        CompletedMoves = 0
    }
}

function Format-ClassingActivityDuration {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [timespan]$Duration
    )

    if ($Duration -lt [timespan]::Zero) {
        $Duration = [timespan]::Zero
    }
    if ($Duration.TotalHours -ge 1) {
        return '{0:00}:{1:00}:{2:00}' -f (
            [Math]::Floor($Duration.TotalHours)
        ), $Duration.Minutes, $Duration.Seconds
    }
    return '{0:00}:{1:00}' -f $Duration.Minutes, $Duration.Seconds
}

function Get-ClassingActivitySourceLabel {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Source
    )

    if ([string]::IsNullOrWhiteSpace($Source)) {
        return '[source inconnue]'
    }
    if ($Source -match '^(?i:https?)://') {
        return '[source masquée]'
    }
    $label = [System.IO.Path]::GetFileName($Source)
    if ([string]::IsNullOrWhiteSpace($label)) {
        $label = '[source inconnue]'
    }
    return (Protect-SensitiveText -Text $label)
}

function Write-ClassingActivity {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [object]$Context,

        [Parameter(Mandatory)]
        [ValidateRange(0, [int]::MaxValue)]
        [int]$MoveNumber,

        [Parameter(Mandatory)]
        [string]$Phase,

        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Stage,

        [Parameter()]
        [ValidateRange(0, [long]::MaxValue)]
        [long]$BytesProcessed = 0,

        [Parameter()]
        [ValidateRange(0, [long]::MaxValue)]
        [long]$BytesTotal = 0,

        [Parameter()]
        [datetime]$Now = (Get-Date),

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$PassThru
    )

    $activityKey = '{0}|{1}|{2}|{3}' -f (
        $MoveNumber,
        $Phase,
        $Stage,
        $Source
    )
    $isTransition = $Context.CurrentKey -cne $activityKey
    if ($isTransition) {
        $Context.CurrentKey = $activityKey
        $Context.CurrentStage = $Stage
        $Context.StageStartedAt = $Now
        $Context.LastSampleAt = [datetime]::MinValue
        $Context.LastBytes = [long]0
        $Context.SmoothedBytesPerSecond = [double]0
    }

    $secondsSinceEmission = if (
        $Context.LastEmissionAt -eq [datetime]::MinValue
    ) {
        [double]::PositiveInfinity
    }
    else {
        ($Now - $Context.LastEmissionAt).TotalSeconds
    }
    if (
        -not $Force -and
        -not $isTransition -and
        $secondsSinceEmission -lt $Context.HeartbeatSec
    ) {
        return
    }
    if (
        $Force -and
        -not $isTransition -and
        $Context.LastEmittedKey -ceq $activityKey -and
        $Context.LastEmittedBytesProcessed -eq $BytesProcessed -and
        $Context.LastEmittedBytesTotal -eq $BytesTotal -and
        $secondsSinceEmission -lt 0.5
    ) {
        return
    }

    if ($BytesTotal -gt 0) {
        if ($Context.LastSampleAt -ne [datetime]::MinValue) {
            $sampleSeconds = ($Now - $Context.LastSampleAt).TotalSeconds
            $sampleBytes = $BytesProcessed - $Context.LastBytes
            if ($sampleSeconds -gt 0 -and $sampleBytes -ge 0) {
                $instantSpeed = [double]$sampleBytes / $sampleSeconds
                if ($instantSpeed -gt 0) {
                    if ($Context.SmoothedBytesPerSecond -gt 0) {
                        $Context.SmoothedBytesPerSecond = (
                            (0.35 * $instantSpeed) +
                            (0.65 * $Context.SmoothedBytesPerSecond)
                        )
                    }
                    else {
                        $Context.SmoothedBytesPerSecond = $instantSpeed
                    }
                }
            }
        }
        $Context.LastSampleAt = $Now
        $Context.LastBytes = $BytesProcessed
    }

    $safeStage = Protect-SensitiveText -Text $Stage
    $safePhase = Protect-SensitiveText -Text $Phase
    $sourceLabel = Get-ClassingActivitySourceLabel -Source $Source
    $parts = [System.Collections.Generic.List[string]]::new()
    $parts.Add(('{0}/{1}' -f $MoveNumber, $Context.TotalMoves))
    $parts.Add($safePhase)
    $parts.Add($sourceLabel)
    $parts.Add($safeStage)
    if ($BytesTotal -gt 0) {
        $boundedBytes = [Math]::Min($BytesProcessed, $BytesTotal)
        $percent = [int][Math]::Floor(
            (100.0 * [double]$boundedBytes) / [double]$BytesTotal
        )
        $parts.Add(('{0} %' -f $percent))
        if ($Context.SmoothedBytesPerSecond -gt 0) {
            $speedMebibytes =
                $Context.SmoothedBytesPerSecond / [double]1MB
            if ($speedMebibytes -ge 0.05) {
                $parts.Add((
                    '{0} Mio/s' -f $speedMebibytes.ToString(
                        '0.0',
                        [System.Globalization.CultureInfo]::InvariantCulture
                    )
                ))
                $remainingBytes = [Math]::Max(
                    [long]0,
                    ($BytesTotal - $boundedBytes)
                )
                $eta = [timespan]::FromSeconds(
                    $remainingBytes / $Context.SmoothedBytesPerSecond
                )
                $parts.Add((
                    'ETA {0}' -f (
                        Format-ClassingActivityDuration -Duration $eta
                    )
                ))
            }
        }
    }
    $elapsed = $Now - $Context.StartedAt
    $parts.Add((
        'écoulé {0}' -f (
            Format-ClassingActivityDuration -Duration $elapsed
        )
    ))

    $message = Protect-SensitiveText -Text ($parts -join ' | ')
    try {
        Write-Host $message
    }
    catch {
        $Context.TelemetryFailureCount =
            [int]$Context.TelemetryFailureCount + 1
        $Context.LastTelemetryError =
            Protect-SensitiveText -Text $_.Exception.Message
    }
    try {
        Write-ClassingLog `
            -Path $Context.LogPath `
            -Level INFO `
            -Message "Activité : $message"
    }
    catch {
        $Context.TelemetryFailureCount =
            [int]$Context.TelemetryFailureCount + 1
        $Context.LastTelemetryError =
            Protect-SensitiveText -Text $_.Exception.Message
    }
    $Context.LastEmissionAt = $Now
    $Context.LastEmittedKey = $activityKey
    $Context.LastEmittedBytesProcessed = $BytesProcessed
    $Context.LastEmittedBytesTotal = $BytesTotal
    if ($PassThru) {
        return $message
    }
}

function Get-FileStreamSha256 {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter()]
        [scriptblock]$ProgressCallback
    )

    $buffer = [byte[]]::new(4MB)
    $stream = [System.IO.FileStream]::new(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::Read,
        $buffer.Length,
        [System.IO.FileOptions]::SequentialScan
    )
    $hasher = [System.Security.Cryptography.IncrementalHash]::CreateHash(
        [System.Security.Cryptography.HashAlgorithmName]::SHA256
    )
    try {
        $total = [long]$stream.Length
        $processed = [long]0
        if ($null -ne $ProgressCallback) {
            & $ProgressCallback $processed $total
        }
        while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $hasher.AppendData($buffer, 0, $read)
            $processed += $read
            if ($null -ne $ProgressCallback) {
                & $ProgressCallback $processed $total
            }
        }
        return [System.Convert]::ToHexString($hasher.GetHashAndReset())
    }
    finally {
        $hasher.Dispose()
        $stream.Dispose()
    }
}

function Wait-ProcessWithClassingActivity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Diagnostics.Process]$Process,

        [Parameter(Mandatory)]
        [object]$ActivityContext,

        [Parameter(Mandatory)]
        [int]$MoveNumber,

        [Parameter(Mandatory)]
        [string]$Phase,

        [Parameter(Mandatory)]
        [string]$Source
    )

    try {
        Write-ClassingActivity `
            -Context $ActivityContext `
            -MoveNumber $MoveNumber `
            -Phase $Phase `
            -Source $Source `
            -Stage 'Robocopy'
        while (-not $Process.WaitForExit(250)) {
            Write-ClassingActivity `
                -Context $ActivityContext `
                -MoveNumber $MoveNumber `
                -Phase $Phase `
                -Source $Source `
                -Stage 'Robocopy'
        }
    }
    finally {
        $Process.WaitForExit()
    }
}

function Save-ExecutionReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IEnumerable]$Records,

        [Parameter(Mandatory)]
        [string]$Path
    )

    $temporaryPath = "$Path.tmp_$([guid]::NewGuid().ToString('N'))"
    try {
        $items = @(
            foreach ($record in @($Records)) {
                $tmdbConfidence =
                    $record.PSObject.Properties['TmdbConfidence']
                $tmdbMatchReason =
                    $record.PSObject.Properties['TmdbMatchReason']
                $reviewRequired =
                    $record.PSObject.Properties['ReviewRequired']
                $nativeErrorCode =
                    $record.PSObject.Properties['NativeErrorCode']
                $moveMethod =
                    $record.PSObject.Properties['MoveMethod']
                $robocopyExitCode =
                    $record.PSObject.Properties['RobocopyExitCode']
                $rollbackStatus =
                    $record.PSObject.Properties['RollbackStatus']
                [pscustomobject]@{
                    BundleId = Protect-SensitiveText -Text ([string]$record.BundleId)
                    Phase = Protect-SensitiveText -Text ([string]$record.Phase)
                    Source = Protect-SensitiveText -Text ([string]$record.Source)
                    Destination = Protect-SensitiveText -Text ([string]$record.Destination)
                    Status = Protect-SensitiveText -Text ([string]$record.Status)
                    TmdbConfidence = $(if ($tmdbConfidence) {
                        Protect-SensitiveText `
                            -Text ([string]$tmdbConfidence.Value)
                    }
                    else {
                        ''
                    })
                    TmdbMatchReason = $(if ($tmdbMatchReason) {
                        Protect-SensitiveText `
                            -Text ([string]$tmdbMatchReason.Value)
                    }
                    else {
                        ''
                    })
                    ReviewRequired = $(if ($reviewRequired) {
                        [bool]$reviewRequired.Value
                    }
                    else {
                        $false
                    })
                    NativeErrorCode = $(if ($nativeErrorCode) {
                        $nativeErrorCode.Value
                    }
                    else {
                        ''
                    })
                    MoveMethod = $(if ($moveMethod) {
                        Protect-SensitiveText `
                            -Text ([string]$moveMethod.Value)
                    }
                    else {
                        ''
                    })
                    RobocopyExitCode = $(if ($robocopyExitCode) {
                        $robocopyExitCode.Value
                    }
                    else {
                        ''
                    })
                    RollbackStatus = $(if ($rollbackStatus) {
                        Protect-SensitiveText `
                            -Text ([string]$rollbackStatus.Value)
                    }
                    else {
                        ''
                    })
                    StartedAt = $record.StartedAt
                    EndedAt = $record.EndedAt
                    Error = Protect-SensitiveText -Text ([string]$record.Error)
                    SourceExists = $record.SourceExists
                    DestinationExists = $record.DestinationExists
                }
            }
        )

        if ($items.Count -eq 0) {
            $header = (
                'BundleId,Phase,Source,Destination,Status,' +
                'TmdbConfidence,TmdbMatchReason,ReviewRequired,' +
                'NativeErrorCode,MoveMethod,RobocopyExitCode,RollbackStatus,' +
                'StartedAt,EndedAt,Error,SourceExists,DestinationExists'
            )
            [System.IO.File]::WriteAllText(
                $temporaryPath,
                ($header + [Environment]::NewLine),
                [System.Text.UTF8Encoding]::new($false)
            )
        }
        else {
            $items |
                Export-Csv `
                    -LiteralPath $temporaryPath `
                    -NoTypeInformation `
                    -Encoding utf8 `
                    -ErrorAction Stop `
                    -WhatIf:$false
        }

        [System.IO.File]::Move($temporaryPath, $Path, $true)
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item `
                -LiteralPath $temporaryPath `
                -Force `
                -ErrorAction SilentlyContinue `
                -WhatIf:$false
        }
    }
}

function Get-NativeFailureInfo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Exception]$Exception
    )

    $current = $Exception
    while ($null -ne $current) {
        if ($current -is [System.ComponentModel.Win32Exception]) {
            return [pscustomobject]@{
                NativeErrorCode = $current.NativeErrorCode
                HResult = $current.HResult
                Message = $current.Message
            }
        }
        $current = $current.InnerException
    }

    return [pscustomobject]@{
        NativeErrorCode = $null
        HResult = $Exception.HResult
        Message = $Exception.Message
    }
}

function Test-IsRobocopyFallbackEligible {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter()]
        [int]$NativeErrorCode = -1
    )

    return $NativeErrorCode -in @(17, 32, 33, 50)
}

function Get-FileIntegritySnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter()]
        [AllowNull()]
        [object]$ActivityContext,

        [Parameter()]
        [int]$MoveNumber = 0,

        [Parameter()]
        [string]$Phase = 'classement',

        [Parameter()]
        [string]$Stage = 'SHA-256'
    )

    $canonicalPath = Resolve-CanonicalPath -Path $Path
    $item = Get-Item -LiteralPath $canonicalPath -Force -ErrorAction Stop
    if ($item.PSIsContainer) {
        throw "Snapshot fichier attendu mais dossier reçu : $canonicalPath"
    }

    $streams = @(
        Get-Item `
            -LiteralPath $canonicalPath `
            -Stream * `
            -Force `
            -ErrorAction Stop |
            Sort-Object Stream |
            ForEach-Object {
                $streamPath = if ($_.Stream -eq ':$DATA') {
                    $canonicalPath
                }
                else {
                    '{0}:{1}' -f $canonicalPath, $_.Stream
                }
                $streamStage = if ($_.Stream -eq ':$DATA') {
                    $Stage
                }
                else {
                    '{0} [{1}]' -f $Stage, $_.Stream
                }
                $progressCallback = if ($null -ne $ActivityContext) {
                    {
                        param($processed, $total)
                        Write-ClassingActivity `
                            -Context $ActivityContext `
                            -MoveNumber $MoveNumber `
                            -Phase $Phase `
                            -Source $canonicalPath `
                            -Stage $streamStage `
                            -BytesProcessed $processed `
                            -BytesTotal $total
                    }
                }
                else {
                    $null
                }
                $streamHash = Get-FileStreamSha256 `
                    -Path $streamPath `
                    -ProgressCallback $progressCallback
                if ($null -ne $ActivityContext) {
                    Write-ClassingActivity `
                        -Context $ActivityContext `
                        -MoveNumber $MoveNumber `
                        -Phase $Phase `
                        -Source $canonicalPath `
                        -Stage $streamStage `
                        -BytesProcessed ([long]$_.Length) `
                        -BytesTotal ([long]$_.Length) `
                        -Force
                }
                [pscustomobject]@{
                    Name = $_.Stream
                    Length = [long]$_.Length
                    Sha256 = $streamHash
                }
            }
    )

    return [pscustomobject]@{
        Length = [long]$item.Length
        LastWriteTimeUtc = $item.LastWriteTimeUtc
        Streams = $streams
    }
}

function Test-FileIntegritySnapshot {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [object]$Expected,

        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter()]
        [AllowNull()]
        [object]$ActivityContext,

        [Parameter()]
        [int]$MoveNumber = 0,

        [Parameter()]
        [string]$Phase = 'classement',

        [Parameter()]
        [string]$Stage = 'SHA-256 destination'
    )

    $actual = Get-FileIntegritySnapshot `
        -Path $Path `
        -ActivityContext $ActivityContext `
        -MoveNumber $MoveNumber `
        -Phase $Phase `
        -Stage $Stage
    if ($actual.Length -ne $Expected.Length) {
        return $false
    }
    if (
        [Math]::Abs(
            ($actual.LastWriteTimeUtc - $Expected.LastWriteTimeUtc).
                TotalSeconds
        ) -gt 2
    ) {
        return $false
    }

    $expectedStreams = @($Expected.Streams | Sort-Object Name)
    $actualStreams = @($actual.Streams | Sort-Object Name)
    if ($actualStreams.Count -ne $expectedStreams.Count) {
        return $false
    }
    for ($index = 0; $index -lt $expectedStreams.Count; $index++) {
        if (
            $actualStreams[$index].Name -cne
                $expectedStreams[$index].Name -or
            $actualStreams[$index].Length -ne
                $expectedStreams[$index].Length -or
            $actualStreams[$index].Sha256 -cne
                $expectedStreams[$index].Sha256
        ) {
            return $false
        }
    }
    return $true
}

function Invoke-RobocopyVerifiedCopy {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$DestinationParent,

        [Parameter()]
        [AllowNull()]
        [object]$ActivityContext,

        [Parameter()]
        [int]$MoveNumber = 0,

        [Parameter()]
        [string]$Phase = 'classement'
    )

    $canonicalSource = Resolve-CanonicalPath -Path $Source
    $canonicalDestinationParent =
        [System.IO.Path]::GetFullPath($DestinationParent)
    if (-not (
        Test-Path `
            -LiteralPath $canonicalDestinationParent `
            -PathType Container
    )) {
        throw "Dossier destination absent : $canonicalDestinationParent"
    }

    $sourceSnapshot = Get-FileIntegritySnapshot `
        -Path $canonicalSource `
        -ActivityContext $ActivityContext `
        -MoveNumber $MoveNumber `
        -Phase $Phase `
        -Stage 'SHA-256 source'
    $stagingDirectory = Join-Path `
        $canonicalDestinationParent `
        ('.classement-{0}.robocopy' -f [guid]::NewGuid().ToString('N'))
    if (Test-Path -LiteralPath $stagingDirectory) {
        throw "Répertoire temporaire déjà présent : $stagingDirectory"
    }
    [System.IO.Directory]::CreateDirectory($stagingDirectory) | Out-Null
    $stagedPath = Join-Path `
        $stagingDirectory `
        ([System.IO.Path]::GetFileName($canonicalSource))

    try {
        $robocopy = Get-Command `
            -Name 'robocopy.exe' `
            -CommandType Application `
            -ErrorAction Stop
        $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $robocopy.Source
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        foreach ($argument in @(
                (Split-Path -Path $canonicalSource -Parent),
                $stagingDirectory,
                ([System.IO.Path]::GetFileName($canonicalSource)),
                '/COPY:DAT',
                '/DCOPY:DAT',
                '/Z',
                '/J',
                '/R:2',
                '/W:1',
                '/XJ',
                '/NP',
                '/BYTES',
                '/NJH',
                '/NJS'
            )) {
            [void]$startInfo.ArgumentList.Add($argument)
        }

        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo = $startInfo
        try {
            if (-not $process.Start()) {
                throw 'Robocopy ne peut pas être démarré.'
            }
            $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
            $standardErrorTask = $process.StandardError.ReadToEndAsync()
            if ($null -ne $ActivityContext) {
                Wait-ProcessWithClassingActivity `
                    -Process $process `
                    -ActivityContext $ActivityContext `
                    -MoveNumber $MoveNumber `
                    -Phase $Phase `
                    -Source $canonicalSource
            }
            else {
                $process.WaitForExit()
            }
            $standardOutput = $standardOutputTask.GetAwaiter().GetResult()
            $standardError = $standardErrorTask.GetAwaiter().GetResult()
            $exitCode = $process.ExitCode
        }
        finally {
            $process.Dispose()
        }

        if ($exitCode -ge 8) {
            $copyError = [System.IO.IOException]::new(
                "Robocopy a échoué avec le code $exitCode."
            )
            $copyError.Data['RobocopyExitCode'] = $exitCode
            $copyError.Data['RobocopyStdOut'] = $standardOutput
            $copyError.Data['RobocopyStdErr'] = $standardError
            throw $copyError
        }
        if (-not (
            Test-Path -LiteralPath $stagedPath -PathType Leaf
        )) {
            throw "Robocopy n'a produit aucun fichier temporaire."
        }
        if (-not (
            Test-FileIntegritySnapshot `
                -Expected $sourceSnapshot `
                -Path $stagedPath `
                -ActivityContext $ActivityContext `
                -MoveNumber $MoveNumber `
                -Phase $Phase `
                -Stage 'SHA-256 destination'
        )) {
            throw 'La vérification SHA-256 ou ADS de la copie Robocopy a échoué.'
        }

        return [pscustomobject]@{
            StagingDirectory = $stagingDirectory
            StagedPath = $stagedPath
            SourceSnapshot = $sourceSnapshot
            RobocopyExitCode = $exitCode
        }
    }
    catch {
        if (Test-Path -LiteralPath $stagingDirectory -PathType Container) {
            [System.IO.Directory]::Delete($stagingDirectory, $true)
        }
        throw
    }
}

function Invoke-PrimaryHandleRename {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle,

        [Parameter(Mandatory)]
        [string]$Destination
    )

    [ClassementFilms.DirectoryHandleNative]::Rename(
        $Handle,
        ([System.IO.Path]::GetFullPath($Destination))
    )
}

function Set-MoveHandleMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$Handle,

        [Parameter(Mandatory)]
        [ValidateSet('DirectHandle', 'RobocopyVerified')]
        [string]$MoveMethod,

        [Parameter()]
        [Nullable[int]]$NativeErrorCode,

        [Parameter()]
        [Nullable[int]]$RobocopyExitCode
    )

    $Handle |
        Add-Member `
            -NotePropertyName MoveMethod `
            -NotePropertyValue $MoveMethod `
            -Force
    $Handle |
        Add-Member `
            -NotePropertyName NativeErrorCode `
            -NotePropertyValue $NativeErrorCode `
            -Force
    $Handle |
        Add-Member `
            -NotePropertyName RobocopyExitCode `
            -NotePropertyValue $RobocopyExitCode `
            -Force
    return $Handle
}

function Invoke-RobocopyVerifiedMove {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination,

        [Parameter(Mandatory)]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$SourceHandle,

        [Parameter()]
        [AllowNull()]
        [scriptblock]$BeforeRobocopyPublish,

        [Parameter()]
        [AllowNull()]
        [object]$ActivityContext,

        [Parameter()]
        [int]$MoveNumber = 0,

        [Parameter()]
        [string]$Phase = 'classement',

        [Parameter()]
        [Nullable[int]]$NativeErrorCode,

        [Parameter()]
        [Nullable[int]]$NativeHResult
    )

    $copy = $null
    $copyHandle = $null
    $deletionHandle = $null
    $destinationHandle = $null
    $published = $false
    try {
        $sourceIdentity = Get-FileHandleIdentity -Handle $SourceHandle
        $SourceHandle.Dispose()
        $copyHandle = Open-FileCopyLock -Path $Source
        if (-not (
            Test-FileHandleIdentity `
                -Expected $sourceIdentity `
                -Handle $copyHandle
        )) {
            throw 'Identité source modifiée avant la copie Robocopy.'
        }
        $copy = Invoke-RobocopyVerifiedCopy `
            -Source $Source `
            -DestinationParent (
                Split-Path -Path $Destination -Parent
            ) `
            -ActivityContext $ActivityContext `
            -MoveNumber $MoveNumber `
            -Phase $Phase
        if ($null -ne $BeforeRobocopyPublish) {
            & $BeforeRobocopyPublish
        }
        if ($null -ne $ActivityContext) {
            Write-ClassingActivity `
                -Context $ActivityContext `
                -MoveNumber $MoveNumber `
                -Phase $Phase `
                -Source $Source `
                -Stage 'publication'
        }
        [System.IO.File]::Move(
            $copy.StagedPath,
            ([System.IO.Path]::GetFullPath($Destination)),
            $false
        )
        $published = $true
        [System.IO.Directory]::Delete(
            $copy.StagingDirectory,
            $false
        )
        $destinationHandle = Open-FileMutationLock -Path $Destination
        [void](Set-MoveHandleMetadata `
            -Handle $destinationHandle `
            -MoveMethod RobocopyVerified `
            -NativeErrorCode $NativeErrorCode `
            -RobocopyExitCode $copy.RobocopyExitCode)
        $copyHandle.Dispose()
        $copyHandle = $null
        if ($null -ne $ActivityContext) {
            Write-ClassingActivity `
                -Context $ActivityContext `
                -MoveNumber $MoveNumber `
                -Phase $Phase `
                -Source $Source `
                -Stage 'suppression source'
        }
        $deletionHandle = Open-FileMutationLock -Path $Source
        if (-not (
            Test-FileHandleIdentity `
                -Expected $sourceIdentity `
                -Handle $deletionHandle
        )) {
            throw 'Identité source modifiée avant sa suppression.'
        }
        [ClassementFilms.DirectoryHandleNative]::MarkForDeletion(
            $deletionHandle
        )
        $deletionHandle.Dispose()
        $deletionHandle = $null
        return $destinationHandle
    }
    catch {
        $moveError = $_.Exception
        if ($null -ne $NativeErrorCode) {
            $moveError.Data['NativeErrorCode'] = $NativeErrorCode
        }
        if ($null -ne $NativeHResult) {
            $moveError.Data['NativeHResult'] = $NativeHResult
        }
        if ($null -ne $copy) {
            $moveError.Data['RobocopyExitCode'] =
                $copy.RobocopyExitCode
        }
        if ($null -ne $destinationHandle) {
            $destinationHandle.Dispose()
            $destinationHandle = $null
        }
        if ($null -ne $deletionHandle) {
            $deletionHandle.Dispose()
            $deletionHandle = $null
        }
        if ($null -ne $copyHandle) {
            $copyHandle.Dispose()
            $copyHandle = $null
        }
        if (
            $published -and
            (Test-Path -LiteralPath $Destination -PathType Leaf)
        ) {
            [System.IO.File]::Delete(
                [System.IO.Path]::GetFullPath($Destination)
            )
        }
        if (
            $null -ne $copy -and
            (Test-Path `
                -LiteralPath $copy.StagingDirectory `
                -PathType Container)
        ) {
            [System.IO.Directory]::Delete(
                $copy.StagingDirectory,
                $true
            )
        }
        throw
    }
}

function Invoke-ExactFileMove {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination,

        [AllowNull()]
        [Microsoft.Win32.SafeHandles.SafeFileHandle]$SourceHandle,

        [AllowNull()]
        [scriptblock]$BeforeRobocopyPublish,

        [Parameter()]
        [AllowNull()]
        [object]$ActivityContext,

        [Parameter()]
        [int]$MoveNumber = 0,

        [Parameter()]
        [string]$Phase = 'classement'
    )

    $ownedHandle = $null
    $destinationHandle = $null
    try {
        if ($null -ne $ActivityContext) {
            Write-ClassingActivity `
                -Context $ActivityContext `
                -MoveNumber $MoveNumber `
                -Phase $Phase `
                -Source $Source `
                -Stage 'préparation'
        }
        if ($null -eq $SourceHandle) {
            $ownedHandle = Open-FileMutationLock -Path $Source
            $SourceHandle = $ownedHandle
        }
        Assert-FileHandleSafety -Handle $SourceHandle

        # S'assurer que le dossier parent destination existe physiquement avant le renommage par Handle
        $parentFolder = Split-Path -Path $Destination -Parent
        if (-not (Test-Path -LiteralPath $parentFolder -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $parentFolder -Force -ErrorAction Stop)
        }

        if (
            (Get-StorageRootIdentity -Path $Source) -ieq
            (Get-StorageRootIdentity -Path $Destination)
        ) {
            try {
                if ($null -ne $SourceHandle -and -not $SourceHandle.IsClosed) {
                    $SourceHandle.Dispose()
                }
                if ($null -ne $ownedHandle -and -not $ownedHandle.IsClosed) {
                    $ownedHandle.Dispose()
                }
                $ownedHandle = $null
                $SourceHandle = $null

                # Libérer les verrous feuille source/destination AVANT le Move
                # pour éviter "The process cannot access the file" sur SMB/NAS
                if ($null -ne $BeforeRobocopyPublish) {
                    & $BeforeRobocopyPublish
                }

                [System.IO.File]::Move($Source, $Destination)
                $destinationHandle = Set-MoveHandleMetadata `
                    -Handle (Open-FileMutationLock -Path $Destination) `
                    -MoveMethod DirectHandle
            }
            catch {
                $renameError = $_.Exception
                $nativeFailure = Get-NativeFailureInfo `
                    -Exception $renameError
                $renameError.Data['NativeErrorCode'] =
                    $nativeFailure.NativeErrorCode
                $renameError.Data['NativeHResult'] =
                    $nativeFailure.HResult
                if (-not (
                    Test-IsRobocopyFallbackEligible `
                        -NativeErrorCode $nativeFailure.NativeErrorCode
                )) {
                    throw
                }

                $destinationHandle = Invoke-RobocopyVerifiedMove `
                    -Source $Source `
                    -Destination $Destination `
                    -SourceHandle $SourceHandle `
                    -BeforeRobocopyPublish $BeforeRobocopyPublish `
                    -ActivityContext $ActivityContext `
                    -MoveNumber $MoveNumber `
                    -Phase $Phase `
                    -NativeErrorCode $nativeFailure.NativeErrorCode `
                    -NativeHResult $nativeFailure.HResult
            }
        }
        else {
            $destinationHandle = Invoke-RobocopyVerifiedMove `
                -Source $Source `
                -Destination $Destination `
                -SourceHandle $SourceHandle `
                -BeforeRobocopyPublish $BeforeRobocopyPublish `
                -ActivityContext $ActivityContext `
                -MoveNumber $MoveNumber `
                -Phase $Phase
        }
        return $destinationHandle
    }
    finally {
        if (
            $null -ne $ownedHandle -and
            -not [object]::ReferenceEquals(
                $ownedHandle,
                $destinationHandle
            )
        ) {
            $ownedHandle.Dispose()
        }
    }
}

function Get-PlanEntryTmdbTrace {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Entry
    )

    $confidenceProperty =
        $Entry.PSObject.Properties['TmdbConfidence']
    $matchReasonProperty =
        $Entry.PSObject.Properties['TmdbMatchReason']
    $reviewRequiredProperty =
        $Entry.PSObject.Properties['ReviewRequired']

    return [pscustomobject]@{
        TmdbConfidence = $(if ($confidenceProperty) {
            [string]$confidenceProperty.Value
        }
        else {
            'None'
        })
        TmdbMatchReason = $(if ($matchReasonProperty) {
            [string]$matchReasonProperty.Value
        }
        else {
            'tmdb_non_interroge'
        })
        ReviewRequired = $(if ($reviewRequiredProperty) {
            [bool]$reviewRequiredProperty.Value
        }
        else {
            $false
        })
    }
}

function Invoke-PlannedBundleMove {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [object[]]$Entries,

        [Parameter(Mandatory)]
        [string]$ScanRoot,

        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[object]]$ExecutionRecords,

        [Parameter(Mandatory)]
        [string]$ExecutionReportPath,

        [Parameter()]
        [AllowNull()]
        [object]$ActivityContext
    )

    $moved = [System.Collections.Generic.List[object]]::new()
    $recordBySource = @{}
    $currentEntry = $null
    $destinationLockState = $null
    $destinationFileHandleBySource = @{}
    $moveNumberBySource = @{}
    $currentActivityMoveNumber = 0
    $replacementBackups = @{}

    function Assert-ReplacementDestination {
        param([Parameter(Mandatory)] [object]$Entry)
        if ((Test-Path -LiteralPath $Entry.Destination) -and -not (
            $Entry.Reason -eq 'source_plus_recente' -and
            $Entry.Phase -eq 'classement' -and
            (Test-NewerReplacementSource -Source $Entry.Source -Destination $Entry.Destination)
        )) {
            throw "Destination existante non remplaçable (source non plus récente) : $($Entry.Destination)"
        }
    }

    function Assert-DestinationAncestorSafety {
        param(
            [Parameter(Mandatory)]
            [string]$Destination,

            [Parameter(Mandatory)]
            [string]$Root
        )

        $canonicalRoot = [System.IO.Path]::GetFullPath($Root)
        $rootItem = Get-Item -LiteralPath $canonicalRoot -Force -ErrorAction Stop
        if (Test-IsReparsePoint -Item $rootItem) {
            throw "Racine de bibliothèque interdite car reparse point : $canonicalRoot"
        }

        $destinationParent = Split-Path `
            -Path ([System.IO.Path]::GetFullPath($Destination)) `
            -Parent
        $relativeParent = [System.IO.Path]::GetRelativePath(
            $canonicalRoot,
            $destinationParent
        )
        if (
            $relativeParent -eq '..' -or
            $relativeParent.StartsWith(
                "..$([System.IO.Path]::DirectorySeparatorChar)",
                [System.StringComparison]::Ordinal
            ) -or
            $relativeParent.StartsWith(
                "..$([System.IO.Path]::AltDirectorySeparatorChar)",
                [System.StringComparison]::Ordinal
            )
        ) {
            throw "Destination hors LibraryRoot : $Destination"
        }
        if ($relativeParent -eq '.') {
            return
        }

        $currentPath = $canonicalRoot
        $segments = $relativeParent.Split(
            [char[]]@(
                [System.IO.Path]::DirectorySeparatorChar,
                [System.IO.Path]::AltDirectorySeparatorChar
            ),
            [System.StringSplitOptions]::RemoveEmptyEntries
        )
        foreach ($segment in $segments) {
            $currentPath = Join-Path $currentPath $segment
            if (-not (Test-Path -LiteralPath $currentPath)) {
                break
            }

            $item = Get-Item -LiteralPath $currentPath -Force -ErrorAction Stop
            if (Test-IsReparsePoint -Item $item) {
                throw "Destination interdite via reparse point : $currentPath"
            }
            if (-not $item.PSIsContainer) {
                throw "Ancêtre de destination non dossier : $currentPath"
            }
        }
    }

    function Assert-SourceAncestorSafety {
        param(
            [Parameter(Mandatory)]
            [string]$Source,

            [Parameter(Mandatory)]
            [string]$Root
        )

        $canonicalRoot = Resolve-CanonicalPath -Path $Root
        $canonicalSource = Resolve-CanonicalPath -Path $Source
        $rootItem = Get-Item -LiteralPath $canonicalRoot -Force -ErrorAction Stop
        if (Test-IsReparsePoint -Item $rootItem) {
            throw "Racine de scan interdite car reparse point : $canonicalRoot"
        }

        if (-not (Test-PathWithinRoot -Path $canonicalSource -Root $canonicalRoot)) {
            throw "Source hors ScanRoot : $Source"
        }

        $relativeSource = [System.IO.Path]::GetRelativePath(
            $canonicalRoot,
            $canonicalSource
        )
        $segments = $relativeSource.Split(
            [char[]]@(
                [System.IO.Path]::DirectorySeparatorChar,
                [System.IO.Path]::AltDirectorySeparatorChar
            ),
            [System.StringSplitOptions]::RemoveEmptyEntries
        )
        $currentPath = $canonicalRoot
        for ($index = 0; $index -lt $segments.Count; $index++) {
            $currentPath = Join-Path $currentPath $segments[$index]
            if (-not (Test-Path -LiteralPath $currentPath)) {
                break
            }

            $item = Get-Item -LiteralPath $currentPath -Force -ErrorAction Stop
            if (Test-IsReparsePoint -Item $item) {
                throw "Source interdite via reparse point : $currentPath"
            }
            if ($index -lt ($segments.Count - 1) -and -not $item.PSIsContainer) {
                throw "Ancêtre de source non dossier : $currentPath"
            }
        }
    }

    function Save-CurrentExecutionState {
        try {
            Save-ExecutionReport `
                -Records $ExecutionRecords `
                -Path $ExecutionReportPath
            return $true
        }
        catch {
            return $false
        }
    }

    try {
        foreach ($entry in $Entries) {
            $currentEntry = $entry
            if ($entry.Action -ne 'move') {
                continue
            }
            if (-not (Test-PathWithinRoot -Path $entry.Source -Root $ScanRoot)) {
                throw "Source hors ScanRoot : $($entry.Source)"
            }
            if (-not (Test-PathWithinRoot -Path $entry.Destination -Root $LibraryRoot)) {
                throw "Destination hors LibraryRoot : $($entry.Destination)"
            }

            Assert-SourceAncestorSafety `
                -Source $entry.Source `
                -Root $ScanRoot
            Assert-DestinationAncestorSafety `
                -Destination $entry.Destination `
                -Root $LibraryRoot
            if (-not (Test-Path -LiteralPath $entry.Source -PathType Leaf)) {
                throw "Source absente avant déplacement : $($entry.Source)"
            }
            Assert-ReplacementDestination -Entry $entry
        }

        foreach ($entry in $Entries) {
            $currentEntry = $entry
            if ($entry.Action -ne 'move') {
                continue
            }

            if ($null -ne $ActivityContext) {
                $ActivityContext.VisitedMoves =
                    [int]$ActivityContext.VisitedMoves + 1
                $currentActivityMoveNumber =
                    [int]$ActivityContext.VisitedMoves
                $moveNumberBySource[$entry.Source] =
                    $currentActivityMoveNumber
                Write-ClassingActivity `
                    -Context $ActivityContext `
                    -MoveNumber $currentActivityMoveNumber `
                    -Phase $entry.Phase `
                    -Source $entry.Source `
                    -Stage 'préparation'
            }
            $startedAt = Get-Date
            if ($PSCmdlet.ShouldProcess(
                $entry.Source,
                "Move to $($entry.Destination)"
            )) {
                Assert-SourceAncestorSafety `
                    -Source $entry.Source `
                    -Root $ScanRoot
                Assert-DestinationAncestorSafety `
                    -Destination $entry.Destination `
                    -Root $LibraryRoot
                if (-not (Test-Path -LiteralPath $entry.Source -PathType Leaf)) {
                    throw "Source absente avant déplacement : $($entry.Source)"
                }
                Assert-ReplacementDestination -Entry $entry

                $targetFolder = Split-Path -Path $entry.Destination -Parent
                $sourceDirectoryLocks = @()
                $sourceFileHandle = $null
                $destinationFileHandle = $null
                $moveMethod = ''
                $nativeErrorCode = $null
                $robocopyExitCode = $null
                $replacementPending = $false
                try {
                    $destinationLockState =
                        Open-DestinationDirectoryMutationLock `
                            -Root $LibraryRoot `
                            -ParentPath $targetFolder `
                            -LockState $destinationLockState
                    $destinationLockedPath =
                        [System.Collections.Generic.HashSet[string]]::new(
                            [System.StringComparer]::OrdinalIgnoreCase
                        )
                    foreach ($lockedPath in $destinationLockState.LockedPaths) {
                        [void]$destinationLockedPath.Add($lockedPath)
                    }
                    $sourceLockPaths = @(
                        Get-DirectoryLockChain `
                            -Root $ScanRoot `
                            -ParentPath (
                                Split-Path -Path $entry.Source -Parent
                            ) |
                            Where-Object {
                                -not $destinationLockedPath.Contains($_)
                            }
                    )
                    $sourceDirectoryLocks = @(
                        Open-DirectoryMutationLock `
                            -DirectoryPath $sourceLockPaths
                    )
                    Assert-SourceAncestorSafety `
                        -Source $entry.Source `
                        -Root $ScanRoot
                    Assert-DestinationAncestorSafety `
                        -Destination $entry.Destination `
                        -Root $LibraryRoot
                    if (-not (
                        Test-Path `
                            -LiteralPath $entry.Source `
                            -PathType Leaf
                    )) {
                        throw "Source absente sous verrou : $($entry.Source)"
                    }
                    Assert-ReplacementDestination -Entry $entry
                    $sourceFileHandle = $null

                    $releaseLeafLocks = {
                        Close-LeafDirectoryMutationLock `
                            -Handle $sourceDirectoryLocks `
                            -LockedPath $sourceLockPaths `
                            -LeafPath (
                                Split-Path -Path $entry.Source -Parent
                            )
                        Close-LeafDirectoryMutationLock `
                            -Handle $destinationLockState.Handles `
                            -LockedPath $destinationLockState.LockedPaths `
                            -LeafPath $targetFolder
                    }
                    if (Test-Path -LiteralPath $entry.Destination) {
                        $replacementPending = $true
                        & $releaseLeafLocks
                        Assert-SourceAncestorSafety -Source $entry.Source -Root $ScanRoot
                        Assert-DestinationAncestorSafety -Destination $entry.Destination -Root $LibraryRoot
                        Assert-ReplacementDestination -Entry $entry
                        $backupPath = Join-Path $targetFolder (
                            '.' + [IO.Path]::GetFileName($entry.Destination) + '.' +
                            [guid]::NewGuid().ToString('N') + '.replacement.bak'
                        )
                        Write-ClassingLog -Path ([IO.Path]::ChangeExtension($ExecutionReportPath, 'replacement.log')) `
                            -Level INFO -Message "Remplacement source plus récente : $($entry.Source) -> $($entry.Destination) ; sauvegarde temporaire : $backupPath"
                        [IO.File]::Move($entry.Destination, $backupPath, $false)
                        $replacementBackups[$entry.Source] = [pscustomobject]@{
                            Destination = $entry.Destination
                            Path = $backupPath
                        }
                    }
                    $destinationFileHandle = Invoke-ExactFileMove `
                            -Source $entry.Source `
                            -Destination $entry.Destination `
                            -SourceHandle $null `
                            -BeforeRobocopyPublish $releaseLeafLocks `
                            -ActivityContext $ActivityContext `
                            -MoveNumber $currentActivityMoveNumber `
                            -Phase $entry.Phase `
                            -ErrorAction Stop
                    if ($null -eq $destinationFileHandle) {
                        throw (
                            "Aucun handle destination retourné après le " +
                            "déplacement exact."
                        )
                    }
                    $moveMethodProperty =
                        $destinationFileHandle.PSObject.Properties[
                            'MoveMethod'
                        ]
                    $nativeErrorProperty =
                        $destinationFileHandle.PSObject.Properties[
                            'NativeErrorCode'
                        ]
                    $robocopyExitProperty =
                        $destinationFileHandle.PSObject.Properties[
                            'RobocopyExitCode'
                        ]
                    if ($moveMethodProperty) {
                        $moveMethod = [string]$moveMethodProperty.Value
                    }
                    if ($nativeErrorProperty) {
                        $nativeErrorCode = $nativeErrorProperty.Value
                    }
                    if ($robocopyExitProperty) {
                        $robocopyExitCode = $robocopyExitProperty.Value
                    }
                    $destinationFileHandleBySource[$entry.Source] =
                        $destinationFileHandle
                }
                catch {
                    $moveFailure = $_
                    if ($replacementPending -and -not $replacementBackups.ContainsKey($entry.Source)) {
                        # L'ancien fichier n'a pas encore été mis de côté.
                        throw
                    }
                    $sourceDeletePending = (
                        $null -ne $sourceFileHandle -and
                        -not $sourceFileHandle.IsClosed -and
                        -not $sourceFileHandle.IsInvalid -and
                        (Test-FileHandleDeletePending `
                            -Handle $sourceFileHandle)
                    )
                    $sourceExistsAfterFailure = (
                        -not $sourceDeletePending -and
                        (Test-Path `
                            -LiteralPath $entry.Source `
                            -PathType Leaf)
                    )
                    $destinationExistsAfterFailure = Test-Path `
                        -LiteralPath $entry.Destination `
                        -PathType Leaf

                    if (
                        -not $sourceExistsAfterFailure -and
                        $destinationExistsAfterFailure
                    ) {
                        $moved.Add($entry)
                        throw
                    }

                    if (
                        ($sourceExistsAfterFailure -and
                            $destinationExistsAfterFailure) -or
                        (-not $sourceExistsAfterFailure -and
                            -not $destinationExistsAfterFailure)
                    ) {
                        $physicalState = if ($sourceExistsAfterFailure) {
                            'source et destination présentes'
                        }
                        else {
                            'source et destination absentes'
                        }
                        $stateException = [System.IO.IOException]::new(
                            (
                                "État physique ambigu après échec du déplacement " +
                                "($physicalState) ; intervention requise. " +
                                "Erreur initiale : $($moveFailure.Exception.Message)"
                            ),
                            $moveFailure.Exception
                        )
                        $stateException.Data['RequiresManualIntervention'] = $true
                        throw $stateException
                    }

                    throw
                }
                finally {
                    if (
                        $null -ne $sourceFileHandle -and
                        -not [object]::ReferenceEquals(
                            $sourceFileHandle,
                            $destinationFileHandle
                        )
                    ) {
                        $sourceFileHandle.Dispose()
                    }
                    Close-DirectoryMutationLock `
                        -Handle $sourceDirectoryLocks
                }
                $moved.Add($entry)

                $sourceExists = Test-Path `
                    -LiteralPath $entry.Source `
                    -PathType Leaf
                $destinationExists = Test-Path `
                    -LiteralPath $entry.Destination `
                    -PathType Leaf
                if ($sourceExists -or -not $destinationExists) {
                    throw (
                        "Postconditions de déplacement non satisfaites : " +
                        "SourceExists=$sourceExists; " +
                        "DestinationExists=$destinationExists"
                    )
                }
                Assert-DestinationAncestorSafety `
                    -Destination $entry.Destination `
                    -Root $LibraryRoot

                $tmdbTrace = Get-PlanEntryTmdbTrace -Entry $entry
                $record = [pscustomobject]@{
                    BundleId = $entry.BundleId
                    Phase = $entry.Phase
                    Source = $entry.Source
                    Destination = $entry.Destination
                    Status = 'Succeeded'
                    TmdbConfidence = $tmdbTrace.TmdbConfidence
                    TmdbMatchReason = $tmdbTrace.TmdbMatchReason
                    ReviewRequired = $tmdbTrace.ReviewRequired
                    NativeErrorCode = $nativeErrorCode
                    MoveMethod = $moveMethod
                    RobocopyExitCode = $robocopyExitCode
                    RollbackStatus = 'NotRequired'
                    StartedAt = $startedAt
                    EndedAt = Get-Date
                    Error = ''
                    SourceExists = $sourceExists
                    DestinationExists = $destinationExists
                }
                $ExecutionRecords.Add($record)
                $recordBySource[$entry.Source] = $record
                Save-ExecutionReport `
                    -Records $ExecutionRecords `
                    -Path $ExecutionReportPath
                if ($null -ne $ActivityContext) {
                    $ActivityContext.CompletedMoves =
                        [int]$ActivityContext.CompletedMoves + 1
                    Write-ClassingActivity `
                        -Context $ActivityContext `
                        -MoveNumber $currentActivityMoveNumber `
                        -Phase $entry.Phase `
                        -Source $entry.Source `
                        -Stage 'terminé' `
                        -Force
                }
            }
            else {
                $tmdbTrace = Get-PlanEntryTmdbTrace -Entry $entry
                $record = [pscustomobject]@{
                    BundleId = $entry.BundleId
                    Phase = $entry.Phase
                    Source = $entry.Source
                    Destination = $entry.Destination
                    Status = 'Skipped'
                    TmdbConfidence = $tmdbTrace.TmdbConfidence
                    TmdbMatchReason = $tmdbTrace.TmdbMatchReason
                    ReviewRequired = $tmdbTrace.ReviewRequired
                    NativeErrorCode = $null
                    MoveMethod = ''
                    RobocopyExitCode = $null
                    RollbackStatus = 'NotRequired'
                    StartedAt = $startedAt
                    EndedAt = Get-Date
                    Error = 'ShouldProcess declined'
                    SourceExists = Test-Path -LiteralPath $entry.Source
                    DestinationExists = Test-Path -LiteralPath $entry.Destination
                }
                $ExecutionRecords.Add($record)
                $recordBySource[$entry.Source] = $record
                Save-ExecutionReport `
                    -Records $ExecutionRecords `
                    -Path $ExecutionReportPath
            }
        }

        # Ne supprimer les anciens fichiers qu'après validation de tout le lot.
        foreach ($backup in $replacementBackups.Values) {
            try {
                [IO.File]::Delete($backup.Path)
            }
            catch {
                Write-Warning "Remplacement réussi, sauvegarde temporaire conservée : $($backup.Path) : $($_.Exception.Message)" -WarningAction Continue
            }
        }
        return [pscustomobject]@{
            Success = $true
            ExitCode = 0
            Error = ''
        }
    }
    catch {
        if ($null -ne $ActivityContext -and $null -ne $currentEntry) {
            Write-ClassingActivity `
                -Context $ActivityContext `
                -MoveNumber $currentActivityMoveNumber `
                -Phase $currentEntry.Phase `
                -Source $currentEntry.Source `
                -Stage 'échec' `
                -Force
        }
        $failureInfo = Get-NativeFailureInfo -Exception $_.Exception
        $failureNativeErrorCode = if (
            $_.Exception.Data.Contains('NativeErrorCode')
        ) {
            $_.Exception.Data['NativeErrorCode']
        }
        else {
            $failureInfo.NativeErrorCode
        }
        $failureRobocopyExitCode = if (
            $_.Exception.Data.Contains('RobocopyExitCode')
        ) {
            $_.Exception.Data['RobocopyExitCode']
        }
        else {
            $null
        }
        $originalError = $_.Exception.Message
        $requiresManualIntervention = (
            $_.Exception.Data.Contains('RequiresManualIntervention') -and
            [bool]$_.Exception.Data['RequiresManualIntervention']
        )
        $rollbackFailed = $requiresManualIntervention
        $lastReportRefreshSucceeded = $false
        if (
            $null -ne $currentEntry -and
            -not $recordBySource.ContainsKey($currentEntry.Source)
        ) {
            $tmdbTrace = Get-PlanEntryTmdbTrace -Entry $currentEntry
            $failedRecord = [pscustomobject]@{
                BundleId = $currentEntry.BundleId
                Phase = $currentEntry.Phase
                Source = $currentEntry.Source
                Destination = $currentEntry.Destination
                Status = $(if ($requiresManualIntervention) {
                    'RollbackFailed'
                }
                else {
                    'Failed'
                })
                TmdbConfidence = $tmdbTrace.TmdbConfidence
                TmdbMatchReason = $tmdbTrace.TmdbMatchReason
                ReviewRequired = $tmdbTrace.ReviewRequired
                NativeErrorCode = $failureNativeErrorCode
                MoveMethod = $(if ($null -ne $failureRobocopyExitCode) {
                    'RobocopyVerified'
                }
                else {
                    'DirectHandle'
                })
                RobocopyExitCode = $failureRobocopyExitCode
                RollbackStatus = 'NotRequired'
                StartedAt = Get-Date
                EndedAt = Get-Date
                Error = $originalError
                SourceExists = Test-Path -LiteralPath $currentEntry.Source
                DestinationExists = Test-Path -LiteralPath $currentEntry.Destination
            }
            $ExecutionRecords.Add($failedRecord)
            $recordBySource[$currentEntry.Source] = $failedRecord
            $lastReportRefreshSucceeded = Save-CurrentExecutionState
        }

        for ($index = $moved.Count - 1; $index -ge 0; $index--) {
            $entry = $moved[$index]
            $record = $recordBySource[$entry.Source]
            try {
                $rollbackMoveNumber = if (
                    $moveNumberBySource.ContainsKey($entry.Source)
                ) {
                    [int]$moveNumberBySource[$entry.Source]
                }
                elseif ($null -ne $ActivityContext) {
                    [int]$ActivityContext.CompletedMoves
                }
                else {
                    0
                }
                if ($null -ne $ActivityContext) {
                    Write-ClassingActivity `
                        -Context $ActivityContext `
                        -MoveNumber $rollbackMoveNumber `
                        -Phase 'rollback' `
                        -Source $entry.Destination `
                        -Stage 'rollback' `
                        -Force
                }
                $destinationExists = Test-Path `
                    -LiteralPath $entry.Destination `
                    -PathType Leaf
                $sourceExists = Test-Path `
                    -LiteralPath $entry.Source `
                    -PathType Leaf
                if (-not $destinationExists -or $sourceExists) {
                    throw (
                        "État incohérent avant compensation : " +
                        "SourceExists=$sourceExists; " +
                        "DestinationExists=$destinationExists"
                    )
                }

                $destinationLockedPath =
                    [System.Collections.Generic.HashSet[string]]::new(
                        [System.StringComparer]::OrdinalIgnoreCase
                    )
                if ($null -ne $destinationLockState) {
                    foreach (
                        $lockedPath in $destinationLockState.LockedPaths
                    ) {
                        [void]$destinationLockedPath.Add($lockedPath)
                    }
                }
                $rollbackLockPaths = @(
                    Get-DirectoryLockChain `
                        -Root $ScanRoot `
                        -ParentPath (
                            Split-Path -Path $entry.Source -Parent
                        ) |
                        Where-Object {
                            -not $destinationLockedPath.Contains($_)
                        }
                )
                $rollbackLocks = @()
                $rollbackSourceHandle =
                    $destinationFileHandleBySource[$entry.Source]
                $openedRollbackSourceHandle = $false
                $restoredFileHandle = $null
                try {
                    $rollbackLocks = @(
                        Open-DirectoryMutationLock `
                            -DirectoryPath $rollbackLockPaths
                    )
                    Assert-DestinationAncestorSafety `
                        -Destination $entry.Destination `
                        -Root $LibraryRoot
                    Assert-SourceAncestorSafety `
                        -Source $entry.Source `
                        -Root $ScanRoot
                    $destinationExists = Test-Path `
                        -LiteralPath $entry.Destination `
                        -PathType Leaf
                    $sourceExists = Test-Path `
                        -LiteralPath $entry.Source `
                        -PathType Leaf
                    if (-not $destinationExists -or $sourceExists) {
                        throw (
                            "État incohérent sous verrou avant compensation : " +
                            "SourceExists=$sourceExists; " +
                            "DestinationExists=$destinationExists"
                        )
                    }
                    if ($null -eq $rollbackSourceHandle) {
                        $rollbackSourceHandle = Open-FileMutationLock `
                            -Path $entry.Destination
                        $openedRollbackSourceHandle = $true
                    }

                    $restoredFileHandle = Invoke-ExactFileMove `
                            -Source $entry.Destination `
                            -Destination $entry.Source `
                            -SourceHandle $rollbackSourceHandle `
                            -BeforeRobocopyPublish ({
                                Close-LeafDirectoryMutationLock `
                                    -Handle $rollbackLocks `
                                    -LockedPath $rollbackLockPaths `
                                    -LeafPath (
                                        Split-Path `
                                            -Path $entry.Source `
                                            -Parent
                                    )
                                Close-LeafDirectoryMutationLock `
                                    -Handle $destinationLockState.Handles `
                                    -LockedPath (
                                        $destinationLockState.LockedPaths
                                    ) `
                                    -LeafPath (
                                        Split-Path `
                                            -Path $entry.Destination `
                                            -Parent
                                    )
                            }) `
                            -ActivityContext $ActivityContext `
                            -MoveNumber $rollbackMoveNumber `
                            -Phase 'rollback' `
                            -ErrorAction Stop
                    if ($null -eq $restoredFileHandle) {
                        throw (
                            "Aucun handle source restauré après la " +
                            "compensation exacte."
                        )
                    }
                }
                finally {
                    if (
                        $null -ne $rollbackSourceHandle -and
                        -not [object]::ReferenceEquals(
                            $rollbackSourceHandle,
                            $restoredFileHandle
                        )
                    ) {
                        $rollbackSourceHandle.Dispose()
                    }
                    if ($null -ne $restoredFileHandle) {
                        $restoredFileHandle.Dispose()
                    }
                    if (
                        $openedRollbackSourceHandle -or
                        $destinationFileHandleBySource.ContainsKey(
                            $entry.Source
                        )
                    ) {
                        [void]$destinationFileHandleBySource.Remove(
                            $entry.Source
                        )
                    }
                    Close-DirectoryMutationLock -Handle $rollbackLocks
                }
                $sourceExists = Test-Path `
                    -LiteralPath $entry.Source `
                    -PathType Leaf
                $destinationExists = Test-Path `
                    -LiteralPath $entry.Destination
                if (-not $sourceExists -or $destinationExists) {
                    throw (
                        "Postconditions de compensation non satisfaites : " +
                        "SourceExists=$sourceExists; " +
                        "DestinationExists=$destinationExists"
                    )
                }

                $record.Status = 'RolledBack'
                $record.Error = Protect-SensitiveText -Text $originalError
                $record.RollbackStatus = 'Succeeded'
                if ($null -ne $ActivityContext) {
                    Write-ClassingActivity `
                        -Context $ActivityContext `
                        -MoveNumber $rollbackMoveNumber `
                        -Phase 'rollback' `
                        -Source $entry.Source `
                        -Stage 'rollback terminé' `
                        -Force
                }
            }
            catch {
                $rollbackFailed = $true
                $record.Status = 'RollbackFailed'
                $record.Error = Protect-SensitiveText -Text $_.Exception.Message
                $record.RollbackStatus = 'Failed'
                if ($null -ne $ActivityContext) {
                    Write-ClassingActivity `
                        -Context $ActivityContext `
                        -MoveNumber $rollbackMoveNumber `
                        -Phase 'rollback' `
                        -Source $entry.Source `
                        -Stage 'rollback échoué' `
                        -Force
                }
            }
            finally {
                $record.EndedAt = Get-Date
                $record.SourceExists = Test-Path -LiteralPath $entry.Source
                $record.DestinationExists = Test-Path -LiteralPath $entry.Destination
                $lastReportRefreshSucceeded = Save-CurrentExecutionState
            }
        }

        foreach ($retainedHandle in @(
            $destinationFileHandleBySource.Values
        )) {
            if (
                $null -ne $retainedHandle -and
                -not $retainedHandle.IsClosed
            ) {
                $retainedHandle.Dispose()
            }
        }
        $destinationFileHandleBySource.Clear()
        foreach ($source in $replacementBackups.Keys) {
            $backup = $replacementBackups[$source]
            try {
                if ($null -ne $destinationLockState) {
                    Close-LeafDirectoryMutationLock -Handle $destinationLockState.Handles `
                        -LockedPath $destinationLockState.LockedPaths `
                        -LeafPath (Split-Path -Path $backup.Destination -Parent)
                }
                Assert-DestinationAncestorSafety -Destination $backup.Destination -Root $LibraryRoot
                [IO.File]::Move($backup.Path, $backup.Destination, $false)
                if ($recordBySource.ContainsKey($source)) {
                    $recordBySource[$source].DestinationExists = $true
                    $recordBySource[$source].RollbackStatus = 'Succeeded'
                }
            }
            catch {
                $rollbackFailed = $true
                $originalError += " ; Restauration impossible, ancien fichier conservé dans $($backup.Path) : $($_.Exception.Message)"
                if ($recordBySource.ContainsKey($source)) {
                    $recordBySource[$source].Status = 'RollbackFailed'
                    $recordBySource[$source].RollbackStatus = 'Failed'
                    $recordBySource[$source].Error = Protect-SensitiveText -Text $originalError
                }
            }
        }
        if ($null -ne $destinationLockState) {
            $createdDirectoriesRemoved =
                Remove-CreatedDirectoryMutationLock `
                    -CreatedDirectory (
                        $destinationLockState.CreatedDirectories
                    ) `
                    -Confirm:$false
            if (-not $createdDirectoriesRemoved) {
                $rollbackFailed = $true
            }
        }

        $lastReportRefreshSucceeded = Save-CurrentExecutionState
        $safeError = Protect-SensitiveText -Text $originalError
        if (-not $lastReportRefreshSucceeded) {
            $safeError = (
                "Rapport d'exécution périmé après compensation : " +
                $safeError
            )
        }
        return [pscustomobject]@{
            Success = $false
            ExitCode = $(if (
                $rollbackFailed -or
                -not $lastReportRefreshSucceeded
            ) { 21 } else { 20 })
            Error = $safeError
        }
    }
    finally {
        foreach ($retainedHandle in @(
            $destinationFileHandleBySource.Values
        )) {
            if (
                $null -ne $retainedHandle -and
                -not $retainedHandle.IsClosed
            ) {
                $retainedHandle.Dispose()
            }
        }
        $destinationFileHandleBySource.Clear()
        if ($null -ne $destinationLockState) {
            Close-DirectoryMutationLock `
                -Handle $destinationLockState.Handles
        }
    }
}

function Resolve-FrenchMoviesRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot
    )

    $resolvedLibraryRoot = Resolve-FullPath -Path $LibraryRoot
    $libraryParent = Split-Path -Path $resolvedLibraryRoot -Parent
    if ([string]::IsNullOrWhiteSpace($libraryParent)) {
        throw "Parent de la bibliotheque indeterminable : $resolvedLibraryRoot"
    }

    $resolvedParent = [System.IO.Path]::GetFullPath($libraryParent).TrimEnd('\', '/')
    $frenchMoviesRoot = [System.IO.Path]::GetFullPath(
        (Join-Path -Path $resolvedParent -ChildPath 'films_france')
    ).TrimEnd('\', '/')

    if ([System.IO.Path]::GetFileName($frenchMoviesRoot) -ine 'films_france') {
        throw "Nom de destination francaise invalide : $frenchMoviesRoot"
    }
    if ((Split-Path -Path $frenchMoviesRoot -Parent) -ine $resolvedParent) {
        throw "La destination francaise n'est pas un dossier frere de la bibliotheque : $frenchMoviesRoot"
    }

    return $frenchMoviesRoot
}

function Resolve-AsianMoviesRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot
    )

    $resolvedLibraryRoot = Resolve-FullPath -Path $LibraryRoot
    $libraryParent = Split-Path -Path $resolvedLibraryRoot -Parent
    if ([string]::IsNullOrWhiteSpace($libraryParent)) {
        throw "Parent de la bibliotheque indeterminable : $resolvedLibraryRoot"
    }

    return [System.IO.Path]::GetFullPath(
        (Join-Path -Path $libraryParent -ChildPath 'films_asie')
    ).TrimEnd('\', '/')
}

function Normalize-Token {
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $normalized = $Value.Normalize([System.Text.NormalizationForm]::FormD)
    $normalized = [regex]::Replace($normalized, '\p{Mn}', '')
    $normalized = $normalized.Normalize([System.Text.NormalizationForm]::FormC).ToLowerInvariant()
    $normalized = [regex]::Replace($normalized, '[\[\]\(\)\{\}\._,;:!''"`-]+', ' ')
    $normalized = [regex]::Replace($normalized, '\s+', ' ').Trim()
    return $normalized
}

function Get-NormalizedWordList {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    $normalized = Normalize-Token -Value $Value
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return @()
    }

    return @(
        [regex]::Matches($normalized, '[\p{L}\p{Nd}]+') |
            ForEach-Object { $_.Value }
    )
}

function Test-PathContainsHint {
    param(
        [Parameter(Mandatory)]
        [string]$Text,

        [Parameter(Mandatory)]
        [string[]]$Hints
    )

    $textWords = @(Get-NormalizedWordList -Value $Text)
    foreach ($hint in $Hints) {
        $hintWords = @(Get-NormalizedWordList -Value $hint)
        if (
            $hintWords.Count -eq 0 -or
            $hintWords.Count -gt $textWords.Count
        ) {
            continue
        }

        for (
            $startIndex = 0;
            $startIndex -le ($textWords.Count - $hintWords.Count);
            $startIndex++
        ) {
            $isCompleteSequence = $true
            for (
                $hintIndex = 0;
                $hintIndex -lt $hintWords.Count;
                $hintIndex++
            ) {
                if (-not [string]::Equals(
                        $textWords[$startIndex + $hintIndex],
                        $hintWords[$hintIndex],
                        [System.StringComparison]::Ordinal
                    )) {
                    $isCompleteSequence = $false
                    break
                }
            }
            if ($isCompleteSequence) {
                return $true
            }
        }
    }

    return $false
}

function New-ExactLookup {
    param(
        [Parameter(Mandatory)]
        [hashtable]$Source,

        [Parameter(Mandatory)]
        [string]$Kind
    )

    $lookup = @{}
    foreach ($groupName in $Source.Keys) {
        foreach ($title in $Source[$groupName]) {
            foreach ($key in (Get-TitleCandidateKeys -Title $title)) {
                if (-not $key) {
                    continue
                }

                $lookup[$key] = [pscustomobject]@{
                    Kind  = $Kind
                    Group = $groupName
                }
            }
        }
    }

    return $lookup
}

function Get-DirectorCollectionsWithoutSagaTitles {
    param(
        [Parameter(Mandatory)]
        [hashtable]$Directors,

        [Parameter(Mandatory)]
        [hashtable]$Sagas
    )

    $sagaTitleKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($sagaName in $Sagas.Keys) {
        foreach ($title in $Sagas[$sagaName]) {
            foreach ($candidateKey in (Get-TitleCandidateKeys -Title $title)) {
                if ($candidateKey) {
                    [void]$sagaTitleKeys.Add($candidateKey)
                }
            }
        }
    }

    $filtered = @{}
    foreach ($directorName in $Directors.Keys) {
        $keptTitles = New-Object System.Collections.Generic.List[string]
        foreach ($title in $Directors[$directorName]) {
            $isSagaTitle = $false
            foreach ($candidateKey in (Get-TitleCandidateKeys -Title $title)) {
                if ($candidateKey -and $sagaTitleKeys.Contains($candidateKey)) {
                    $isSagaTitle = $true
                    break
                }
            }

            if (-not $isSagaTitle) {
                $keptTitles.Add($title)
            }
        }
        $filtered[$directorName] = @($keptTitles)
    }

    return $filtered
}

function Get-TitleCandidateKeys {
    param(
        [Parameter(Mandatory)]
        [string]$Title
    )

    $keys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $baseKey = Normalize-Token -Value $Title
    if ($baseKey) {
        [void]$keys.Add($baseKey)
    }

    if ($TitleAliasMap.ContainsKey($Title)) {
        foreach ($alias in $TitleAliasMap[$Title]) {
            $aliasKey = Normalize-Token -Value $alias
            if ($aliasKey) {
                [void]$keys.Add($aliasKey)
            }
        }
    }

    if ($Title -match '^(?<base>.+?)\s+(?<index>[IVX]+|\d+)$') {
        $baseTitle = $Matches['base']
        $baseTitleKey = Normalize-Token -Value $baseTitle
        if ($baseTitleKey) {
            [void]$keys.Add($baseTitleKey)
        }
    }

    return @($keys)
}

function Get-LookupMatchByGroup {
    param(
        [Parameter(Mandatory)]
        [hashtable]$Lookup,

        [Parameter(Mandatory)]
        [string]$GroupName,

        [Parameter(Mandatory)]
        [string]$Kind
    )

    foreach ($entry in $Lookup.Values) {
        if ($entry.Group -eq $GroupName) {
            return $entry
        }
    }

    return [pscustomobject]@{
        Kind  = $Kind
        Group = $GroupName
    }
}

function Test-SagaPrefixContinuation {
    param(
        [Parameter(Mandatory)]
        [string]$SagaName,

        [Parameter(Mandatory)]
        [string]$PrefixKey,

        [Parameter(Mandatory)]
        [string]$NextToken
    )

    if ($NextToken -match '^(?:\d+|[ivxlcdm]+)$') {
        return $true
    }

    if (-not $SagaCollections.ContainsKey($SagaName)) {
        return $false
    }

    foreach ($title in $SagaCollections[$SagaName]) {
        foreach ($candidateKey in (Get-TitleCandidateKeys -Title $title)) {
            if (-not $candidateKey.StartsWith(($PrefixKey + ' '), [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }

            $remaining = $candidateKey.Substring($PrefixKey.Length).Trim()
            if ($remaining -match '^(?<token>\S+)') {
                if ($NextToken -eq $Matches['token']) {
                    return $true
                }
            }
        }
    }

    return $false
}

function Test-TitleSuffixNoise {
    param(
        [AllowEmptyString()]
        [string]$SuffixKey
    )

    if ([string]::IsNullOrWhiteSpace($SuffixKey)) {
        return $false
    }

    $noiseTokens = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($token in @(
        'special', 'edition', 'extended', 'director', 'directors', 'cut', 'final', 'ultimate',
        'theatrical', 'version', 'remaster', 'remastered', 'unrated', 'uncut', 'redux',
        'criterion', 'imax', 'open', 'matte', 'vf', 'vostfr', 'multi', 'french',
        'truefrench', 'vo', 'sub', 'subs', 'bluray', 'blu', 'ray', 'brrip', 'webrip',
        'web', 'webdl', 'dl', 'hdrip', 'dvdrip', 'remux', 'x264', 'x265', 'h264',
        'h265', 'hevc', 'av1', 'hdr', 'uhd', 'dv', 'sdr'
    )) {
        [void]$noiseTokens.Add($token)
    }

    foreach ($token in ($SuffixKey -split '\s+')) {
        if (-not $token) {
            continue
        }

        if ($token -match '^(?:\d{4}|480p|576p|720p|1080p|2160p|4k|8k)$') {
            continue
        }

        if ($noiseTokens.Contains($token)) {
            continue
        }

        return $false
    }

    return $true
}

function Get-SagaKnownTitlePrefixMatch {
    param(
        [Parameter(Mandatory)]
        [string]$TitleKey,

        [Parameter(Mandatory)]
        [hashtable]$SagaLookup
    )

    foreach ($entry in ($SagaLookup.GetEnumerator() | Sort-Object -Property { $_.Key.Length } -Descending)) {
        $knownTitleKey = $entry.Key
        if (-not $knownTitleKey -or -not $TitleKey.StartsWith(($knownTitleKey + ' '), [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }

        $suffixKey = $TitleKey.Substring($knownTitleKey.Length).Trim()
        if (Test-TitleSuffixNoise -SuffixKey $suffixKey) {
            return $entry.Value
        }
    }

    return $null
}

function Get-SagaPrefixMatch {
    param(
        [Parameter(Mandatory)]
        [string]$TitleKey,

        [Parameter(Mandatory)]
        [hashtable]$SagaLookup
    )

    if ([string]::IsNullOrWhiteSpace($TitleKey)) {
        return $null
    }

    foreach ($sagaName in $SagaCollections.Keys) {
        $prefixes = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        $sagaNameKey = Normalize-Token -Value $sagaName
        if ($sagaNameKey) {
            [void]$prefixes.Add($sagaNameKey)
        }

        foreach ($alias in $SagaCanonicalAliases.Keys) {
            if ($SagaCanonicalAliases[$alias] -ne $sagaName) {
                continue
            }

            $aliasKey = Normalize-Token -Value $alias
            if ($aliasKey) {
                [void]$prefixes.Add($aliasKey)
            }
        }

        $sortedPrefixes = foreach ($prefix in $prefixes) {
            $prefix
        }

        foreach ($prefix in ($sortedPrefixes | Sort-Object -Property Length -Descending)) {
            if ($TitleKey -eq $prefix) {
                return (Get-LookupMatchByGroup -Lookup $SagaLookup -GroupName $sagaName -Kind 'saga')
            }

            if (-not $TitleKey.StartsWith(($prefix + ' '), [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }

            $remaining = $TitleKey.Substring($prefix.Length).Trim()
            if ($remaining -notmatch '^(?<token>\S+)') {
                continue
            }

            if (Test-SagaPrefixContinuation -SagaName $sagaName -PrefixKey $prefix -NextToken $Matches['token']) {
                return (Get-LookupMatchByGroup -Lookup $SagaLookup -GroupName $sagaName -Kind 'saga')
            }
        }
    }

    return $null
}

function Get-SagaMatch {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Movie,

        [Parameter(Mandatory)]
        [hashtable]$SagaLookup
    )

    foreach ($candidateKey in (Get-TitleCandidateKeys -Title $Movie.Title)) {
        if ($SagaLookup.ContainsKey($candidateKey)) {
            return $SagaLookup[$candidateKey]
        }
    }

    $normalizedTitle = Normalize-Token -Value $Movie.Title
    $knownTitlePrefixMatch = Get-SagaKnownTitlePrefixMatch -TitleKey $normalizedTitle -SagaLookup $SagaLookup
    if ($knownTitlePrefixMatch) {
        return $knownTitlePrefixMatch
    }

    $prefixMatch = Get-SagaPrefixMatch -TitleKey $normalizedTitle -SagaLookup $SagaLookup
    if ($prefixMatch) {
        return $prefixMatch
    }

    $romanIndexMatch = [regex]::Match($Movie.Title, '^(?<base>.+?)\s+(?<index>[IVX]+|\d+)$')
    if ($romanIndexMatch.Success) {
        $baseTitleKey = Normalize-Token -Value $romanIndexMatch.Groups['base'].Value
        if ($SagaLookup.ContainsKey($baseTitleKey)) {
            return $SagaLookup[$baseTitleKey]
        }
    }

    if ($Movie.Title -match '^(?<prefix>James Bond|007)\b') {
        $bondKey = Normalize-Token -Value 'James Bond'
        if ($SagaLookup.ContainsKey($bondKey)) {
            return $SagaLookup[$bondKey]
        }
    }

    if ($Movie.Title -match '(?i)jamais plus jamais|never say never again|casino royale 1967|casino royale') {
        $bondKey = Normalize-Token -Value 'James Bond'
        if ($SagaLookup.ContainsKey($bondKey)) {
            return $SagaLookup[$bondKey]
        }
    }

    return $null
}

function Get-MovieInfo {
    param(
        [Parameter(Mandatory)]
        [System.IO.FileInfo]$File
    )

    $baseName = $File.BaseName.Trim()
    $baseName = [regex]::Replace($baseName, '^\s*\d{1,3}\s*[-._]\s*', '')
    $title = $baseName
    $year = $null
    $titleKey = ''
    $distinctKey = ''

    if ($baseName -match '^(?<title>.+?)\s*\((?<year>\d{4})\)$') {
        $title = $Matches['title'].Trim()
        $year = [int]$Matches['year']
    }

    $titleKey = Normalize-Token -Value $title
    if ($titleKey) {
        $distinctKey = if ($year) { '{0}|{1}' -f $titleKey, $year } else { $titleKey }
    }

    [pscustomobject]@{
        File        = $File
        BaseName    = $baseName
        Title       = $title
        TitleKey    = $titleKey
        DistinctKey = $distinctKey
        Year        = $year
        Extension   = $File.Extension
        ParentPath  = $File.DirectoryName
    }
}

function Test-DecadeTitleOverride {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Movie
    )

    foreach ($title in $DecadeTitleOverrides) {
        foreach ($candidateKey in (Get-TitleCandidateKeys -Title $title)) {
            if ($candidateKey -and ($candidateKey -eq $Movie.TitleKey)) {
                return $true
            }
        }
    }

    return $false
}

function ConvertTo-SafeFolderName {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $Value = $Value.Normalize([System.Text.NormalizationForm]::FormC)
    $Value = [regex]::Replace($Value, '\s*:\s*', ' - ')
    $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
    $builder = New-Object System.Text.StringBuilder
    foreach ($char in $Value.ToCharArray()) {
        if ($invalidChars -contains $char) {
            [void]$builder.Append('_')
        }
        else {
            [void]$builder.Append($char)
        }
    }

    $sanitized = $builder.ToString().Trim()
    $sanitized = [regex]::Replace($sanitized, '\s+', ' ')
    return $sanitized.TrimEnd('.')
}

function ConvertFrom-TmdbCollectionName {
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $label = $Value.Trim()
    $label = [regex]::Replace($label, '\s+Collection$', '', 'IgnoreCase')
    $label = [regex]::Replace($label, '^The\s+', '', 'IgnoreCase')
    $label = [regex]::Replace($label, '\s+', ' ').Trim()

    return (ConvertTo-SafeFolderName -Value $label)
}

function Get-CanonicalSagaLabel {
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $normalized = Normalize-Token -Value $Value
    if ($SagaCanonicalAliases.ContainsKey($normalized)) {
        return $SagaCanonicalAliases[$normalized]
    }

    foreach ($knownLabel in $SagaCollections.Keys) {
        if ((Normalize-Token -Value $knownLabel) -eq $normalized) {
            return $knownLabel
        }
    }

    foreach ($trackedLabel in $TrackedTmdbCollections.Values | Select-Object -Unique) {
        if ((Normalize-Token -Value $trackedLabel) -eq $normalized) {
            return $trackedLabel
        }
    }

    $cleanedNormalized = Normalize-Token -Value (ConvertFrom-TmdbCollectionName -Value $Value)
    if ($cleanedNormalized -and $SagaCanonicalAliases.ContainsKey($cleanedNormalized)) {
        return $SagaCanonicalAliases[$cleanedNormalized]
    }

    foreach ($knownLabel in $SagaCollections.Keys) {
        $knownNormalized = Normalize-Token -Value $knownLabel
        if ($knownNormalized -eq $cleanedNormalized) {
            return $knownLabel
        }
    }

    return (ConvertTo-SafeFolderName -Value $Value)
}

function Get-SagaLabelFromPathSegment {
    param(
        [Parameter(Mandatory)]
        [string]$Segment
    )

    $candidateKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $segmentKey = Normalize-Token -Value $Segment
    if ($segmentKey) {
        [void]$candidateKeys.Add($segmentKey)
    }

    $collectionKey = Normalize-Token -Value (ConvertFrom-TmdbCollectionName -Value $Segment)
    if ($collectionKey) {
        [void]$candidateKeys.Add($collectionKey)
    }

    $labelKey = [regex]::Replace($segmentKey, '\s+(?:collection|saga|films?|movies?)$', '').Trim()
    if ($labelKey) {
        [void]$candidateKeys.Add($labelKey)
    }

    $leadingLabelKey = [regex]::Replace($segmentKey, '^(?:collection|saga|films?|movies?)\s+', '').Trim()
    if ($leadingLabelKey) {
        [void]$candidateKeys.Add($leadingLabelKey)
    }

    foreach ($candidateKey in $candidateKeys) {
        if ($SagaCanonicalAliases.ContainsKey($candidateKey)) {
            return $SagaCanonicalAliases[$candidateKey]
        }

        foreach ($sagaName in $SagaCollections.Keys) {
            if ((Normalize-Token -Value $sagaName) -eq $candidateKey) {
                return $sagaName
            }
        }
    }

    return ''
}

function Get-SagaMergePlanEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot
    )

    $resolvedLibraryRoot = Resolve-CanonicalPath -Path $LibraryRoot
    if (-not (Test-Path -LiteralPath $resolvedLibraryRoot -PathType Container)) {
        return @()
    }

    $libraryRootItem = Get-Item `
        -LiteralPath $resolvedLibraryRoot `
        -Force `
        -ErrorAction Stop
    if (Test-IsReparsePoint -Item $libraryRootItem) {
        return @()
    }

    $sagaRoot = Join-Path $resolvedLibraryRoot '01_collections\sagas'
    $currentPath = $resolvedLibraryRoot
    foreach ($segment in @('01_collections', 'sagas')) {
        $currentPath = Join-Path $currentPath $segment
        if (-not (Test-Path -LiteralPath $currentPath -PathType Container)) {
            return @()
        }

        $currentItem = Get-Item `
            -LiteralPath $currentPath `
            -Force `
            -ErrorAction Stop
        if (Test-IsReparsePoint -Item $currentItem) {
            return @()
        }
    }

    function Get-SagaFileWithoutReparseTraversal {
        param(
            [Parameter(Mandatory)]
            [string]$DirectoryPath
        )

        foreach ($item in (
            Get-ChildItem `
                -LiteralPath $DirectoryPath `
                -Force `
                -ErrorAction Stop |
                Sort-Object FullName
        )) {
            if (Test-IsReparsePoint -Item $item) {
                continue
            }
            if ($item.PSIsContainer) {
                Get-SagaFileWithoutReparseTraversal `
                    -DirectoryPath $item.FullName
                continue
            }

            $item
        }
    }

    foreach ($directory in (
        Get-ChildItem `
            -LiteralPath $sagaRoot `
            -Directory `
            -Force `
            -ErrorAction Stop |
            Sort-Object FullName
    )) {
        if (Test-IsReparsePoint -Item $directory) {
            continue
        }

        $canonicalLabel = Get-SagaLabelFromPathSegment -Segment $directory.Name
        if (-not $canonicalLabel -or
            $directory.Name.Equals(
                $canonicalLabel,
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
            continue
        }

        $canonicalPath = Join-Path $sagaRoot $canonicalLabel
        $bundleId = Get-StableBundleId -SourcePath $directory.FullName
        foreach ($file in (
            Get-SagaFileWithoutReparseTraversal `
                -DirectoryPath $directory.FullName
        )) {
            $relativePath = [System.IO.Path]::GetRelativePath(
                $directory.FullName,
                $file.FullName
            )
            [pscustomobject]@{
                BundleId = $bundleId
                Phase = 'fusion_saga'
                Source = $file.FullName
                Destination = Join-Path $canonicalPath $relativePath
                ItemType = 'saga_member'
                RelativeClass = "01_collections\sagas\$canonicalLabel"
                Title = $file.BaseName
                Year = $null
                Action = 'move'
                Reason = "fusion_saga:$canonicalLabel"
            }
        }
    }
}

function Get-SagaHintFromPath {
    param(
        [Parameter(Mandatory)]
        [string]$SourceFullName
    )

    $parentPath = Split-Path -Path $SourceFullName -Parent
    if ([string]::IsNullOrWhiteSpace($parentPath)) {
        return ''
    }

    $segments = $parentPath -split '[\\/]'
    for ($index = $segments.Count - 1; $index -ge 0; $index--) {
        if ([string]::IsNullOrWhiteSpace($segments[$index])) {
            continue
        }

        $sagaLabel = Get-SagaLabelFromPathSegment -Segment $segments[$index]
        if ($sagaLabel) {
            return $sagaLabel
        }
    }

    return ''
}

function Get-DirectorHintFromPath {
    param(
        [Parameter(Mandatory)]
        [string]$SourceFullName
    )

    $normalizedPath = Normalize-Token -Value $SourceFullName

    foreach ($directorName in $TrackedDirectors) {
        $normalizedDirector = Normalize-Token -Value $directorName
        if ($normalizedDirector -and $normalizedPath.Contains($normalizedDirector)) {
            return $directorName
        }
    }

    return ''
}

function Get-SagaFolderMatchKey {
    param(
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ''
    }

    $key = Normalize-Token -Value (ConvertFrom-TmdbCollectionName -Value $Value)
    if (-not $key) {
        $key = Normalize-Token -Value $Value
    }

    $key = [regex]::Replace($key, '\s+(?:collection|saga|films?|movies?)$', '').Trim()
    $key = [regex]::Replace($key, '^(?:collection|saga|films?|movies?)\s+', '').Trim()
    return $key
}

function Get-ExistingSagaFolderLabel {
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [string]$Label
    )

    $targetKey = Get-SagaFolderMatchKey -Value $Label
    if (-not $targetKey) {
        return ''
    }

    $sagaRoot = Join-Path -Path $LibraryRoot -ChildPath '01_collections\sagas'
    if (-not (Test-Path -LiteralPath $sagaRoot -PathType Container)) {
        return ''
    }

    foreach ($directory in (Get-ChildItem -LiteralPath $sagaRoot -Directory -Force)) {
        $directoryKey = Get-SagaFolderMatchKey -Value $directory.Name
        if ($directoryKey -and ($directoryKey -eq $targetKey)) {
            return $directory.Name
        }
    }

    return ''
}

function Initialize-TmdbSagaListIndex {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$ConfigurationPath,
        [Parameter(Mandatory)] [string]$CachePath,
        [Parameter(Mandatory)] [string]$LibraryRoot
    )

    $script:TmdbSagaListMovieIndex = @{}
    $script:TmdbSagaListPolicySignature = ''
    if (-not (Test-Path -LiteralPath $ConfigurationPath -PathType Leaf)) { return }
    $configuration = Get-Content -LiteralPath $ConfigurationPath -Raw | ConvertFrom-Json
    if ($configuration.SchemaVersion -ne 1) { throw "Schema de listes TMDB non pris en charge : $ConfigurationPath" }
    $cachedLists = @{}
    if (Test-Path -LiteralPath $CachePath -PathType Leaf) {
        try {
            $cache = Get-Content -LiteralPath $CachePath -Raw | ConvertFrom-Json -AsHashtable
            if ($cache.SchemaVersion -eq 1 -and $cache.Lists -is [System.Collections.IDictionary]) {
                $cachedLists = $cache.Lists
            }
        }
        catch { Write-Warning "Cache des listes TMDB illisible : $($_.Exception.Message)" }
    }
    $cacheChanged = $false
    foreach ($list in @($configuration.Lists)) {
        $listId = [long](Get-TmdbPropertyValue -InputObject $list -Name ListId -DefaultValue 0)
        if ($listId -le 0) { throw 'Identifiant de liste TMDB invalide dans la configuration.' }
        $key = [string]$listId
        $data = if ($cachedLists.Contains($key)) { $cachedLists[$key] } else { $null }
        $fetchedAt = [DateTimeOffset]::MinValue
        $cacheValid = ($null -ne $data -and
            [DateTimeOffset]::TryParse([string]$data.FetchedAtUtc, [ref]$fetchedAt) -and
            @($data.MovieIds).Count -ge 2 -and -not [string]::IsNullOrWhiteSpace([string]$data.Name))
        if (-not $cacheValid -or $fetchedAt -lt [DateTimeOffset]::UtcNow.AddDays(-7)) {
            $response = Invoke-TmdbRequest -RelativePath "list/$listId" -Query @{}
            if ($response.Status -eq 'Success') {
                $movieIds = @($response.Data.items | Where-Object {
                    (Get-TmdbPropertyValue -InputObject $_ -Name media_type -DefaultValue movie) -eq 'movie'
                } | ForEach-Object { [long]$_.id } | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
                if ($movieIds.Count -lt 2 -or [string]::IsNullOrWhiteSpace([string]$response.Data.name)) {
                    throw "Liste TMDB $listId invalide : au moins deux films distincts et un nom sont requis."
                }
                $data = @{Name=[string]$response.Data.name;MovieIds=$movieIds;FetchedAtUtc=[DateTimeOffset]::UtcNow.ToString('o')}
                $cachedLists[$key] = $data
                $cacheChanged = $true
            }
            elseif ($cacheValid) {
                Write-Warning "Liste TMDB $listId : $($response.Status), cache ancien conserve. $($response.Error)"
            }
            else { throw "Liste TMDB $listId indisponible sans cache valide : $($response.Status). $($response.Error)" }
        }
        $folderName = [string](Get-TmdbPropertyValue -InputObject $list -Name FolderName -DefaultValue '')
        if ([string]::IsNullOrWhiteSpace($folderName)) {
            $folderName = ConvertTo-SafeFolderName -Value $data.Name
            if ($folderName -notmatch '(?i)(?:^|\s)saga$') { $folderName += ' - Saga' }
        }
        if ($folderName -in @('.', '..') -or $folderName -ne (ConvertTo-SafeFolderName -Value $folderName)) {
            throw "Nom de dossier invalide pour la liste TMDB $listId : $folderName"
        }
        $existing = Get-ExistingSagaFolderLabel -LibraryRoot $LibraryRoot -Label $folderName
        if ($existing) { $folderName = $existing }
        foreach ($movieId in @($data.MovieIds)) {
            $movieKey = [string]$movieId
            if ($script:TmdbSagaListMovieIndex.ContainsKey($movieKey) -and
                $script:TmdbSagaListMovieIndex[$movieKey].Label -ine $folderName) {
                throw "Film TMDB $movieId associe a plusieurs sagas validees : verifier les listes."
            }
            $script:TmdbSagaListMovieIndex[$movieKey] = [pscustomobject]@{Label=$folderName;ListId=$listId}
        }
        Write-Host "Saga par liste TMDB : $($data.Name) -> $folderName ($(@($data.MovieIds).Count) films)." -ForegroundColor DarkGray
    }
    if ($cacheChanged) {
        $stagingRoot = 'C:\TMP\Codex\ClassementFilms\cache'
        New-Item -ItemType Directory -Path $stagingRoot -Force | Out-Null
        $stagingPath = Join-Path $stagingRoot ("lists-$([guid]::NewGuid().ToString('N')).json")
        try {
            @{SchemaVersion=1;Lists=$cachedLists} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $stagingPath -Encoding utf8
            [System.IO.File]::Move($stagingPath, [System.IO.Path]::GetFullPath($CachePath), $true)
        }
        catch { Write-Warning "Sauvegarde du cache des listes TMDB impossible : $($_.Exception.Message)" }
        finally { if (Test-Path -LiteralPath $stagingPath) { Remove-Item -LiteralPath $stagingPath -Force } }
    }
    $signatureText = @($script:TmdbSagaListMovieIndex.Keys | Sort-Object | ForEach-Object {
        '{0}|{1}' -f $_, $script:TmdbSagaListMovieIndex[$_].Label
    }) -join "`n"
    $script:TmdbSagaListPolicySignature = [Convert]::ToHexString(
        [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($signatureText)))
}

function Get-TmdbSagaListMatch {
    [CmdletBinding()]
    param([AllowNull()] [object]$TmdbMetadata)
    $indexVariable = Get-Variable -Name TmdbSagaListMovieIndex -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $indexVariable -or $null -eq $TmdbMetadata) { return $null }
    $movieId = [string](Get-TmdbPropertyValue -InputObject $TmdbMetadata -Name TmdbId -DefaultValue '')
    if ($indexVariable.Value.ContainsKey($movieId)) { return $indexVariable.Value[$movieId] }
    return $null
}

function Get-SagaDistinctMovieKey {
    [CmdletBinding()]
    param([Parameter(Mandatory)] [object]$Movie, [AllowNull()] [object]$TmdbMetadata)
    if ($null -eq $TmdbMetadata) {
        $cacheVariable = Get-Variable -Name TmdbMovieCache -Scope Script -ErrorAction SilentlyContinue
        if ($null -ne $cacheVariable -and $cacheVariable.Value.ContainsKey($Movie.DistinctKey)) {
            $entry = $cacheVariable.Value[$Movie.DistinctKey]
            if ($entry.State -eq 'Found' -and -not $entry.NeedsRefresh) { $TmdbMetadata = $entry.Metadata }
        }
    }
    if ($null -ne (Get-TmdbSagaListMatch -TmdbMetadata $TmdbMetadata)) { return "tmdb:$($TmdbMetadata.TmdbId)" }
    return $Movie.DistinctKey
}

function Confirm-NewSagaFolders {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Plan,
        [Parameter(Mandatory)] [string[]]$LibraryRoots,
        [switch]$Apply
    )
    $groups = @{}
    foreach ($entry in $Plan) {
        if ($entry.Action -ne 'move') { continue }
        foreach ($root in $LibraryRoots) {
            $sagaRoot = Join-Path $root '01_collections\sagas'
            if (-not (Test-PathWithinRoot -Path $entry.Destination -Root $sagaRoot)) { continue }
            $relative = [System.IO.Path]::GetRelativePath($sagaRoot, $entry.Destination)
            $segment = ($relative -split '[\\/]')[0]
            $folder = Join-Path $sagaRoot $segment
            if (Test-Path -LiteralPath $folder -PathType Container) { break }
            if (-not $groups.ContainsKey($folder)) { $groups[$folder] = [System.Collections.Generic.List[object]]::new() }
            $groups[$folder].Add($entry)
            break
        }
    }
    foreach ($folder in @($groups.Keys | Sort-Object)) {
        Write-Host "Nouveau dossier de saga propose : $folder" -ForegroundColor Yellow
        foreach ($title in @($groups[$folder] | ForEach-Object { $_.Title } | Sort-Object -Unique)) { Write-Host "  $title" }
        if (-not $Apply) { Write-Host 'Creation soumise a validation en mode Application.'; continue }
        $approved = $false
        $canPrompt = Test-TmdbInteractiveConsole
        if ($canPrompt) {
            $answer = Read-Host 'Autoriser la creation de ce dossier et le classement de ces films ? (O/N, defaut N)'
            $approved = $answer -match '^(?i:o|oui)$'
        }
        if (-not $approved) {
            foreach ($entry in $groups[$folder]) {
                $entry.Action = 'review'
                $entry.Reason = if ($canPrompt) { 'creation_saga_validation_refusee' } else { 'creation_saga_validation_requise' }
                $entry | Add-Member -NotePropertyName ReviewRequired -NotePropertyValue $true -Force
            }
        }
    }
    return @($Plan)
}

function Get-TmdbSagaLabel {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$TmdbMetadata,

        [Parameter()]
        [string]$LibraryRoot = ''
    )

    $listMatch = Get-TmdbSagaListMatch -TmdbMetadata $TmdbMetadata
    if ($null -ne $listMatch) { return $listMatch.Label }
    if (-not $TmdbMetadata.BelongsToCollection -or -not $TmdbMetadata.BelongsToCollection.name) {
        return ''
    }

    # 1. Collection connue dans la table de correspondance explicite
    if ($TrackedTmdbCollections.ContainsKey($TmdbMetadata.BelongsToCollection.name)) {
        return $TrackedTmdbCollections[$TmdbMetadata.BelongsToCollection.name]
    }

    $cleanLabel = ConvertFrom-TmdbCollectionName -Value $TmdbMetadata.BelongsToCollection.name
    if (-not $cleanLabel) {
        return ''
    }

    # 2. Alias canonique connu
    $cleanKey = Normalize-Token -Value $cleanLabel
    if ($cleanKey -and $SagaCanonicalAliases.ContainsKey($cleanKey)) {
        return $SagaCanonicalAliases[$cleanKey]
    }

    # 3. Saga codee en dur connue
    foreach ($knownLabel in $SagaCollections.Keys) {
        if ((Normalize-Token -Value $knownLabel) -eq $cleanKey) {
            return $knownLabel
        }
    }

    # 4. Dossier saga existant dans la bibliotheque
    if ($LibraryRoot) {
        $existingLabel = Get-ExistingSagaFolderLabel -LibraryRoot $LibraryRoot -Label $cleanLabel
        if ($existingLabel) {
            return $existingLabel
        }
    }

    # 5. Collection TMDB inconnue : retourner le label nettoye pour detection dynamique
    # (le seuil MinSagaSize filtrera si la collection n'a qu'un seul film dans la bibliotheque)
    return (ConvertTo-SafeFolderName -Value $cleanLabel)
}

function Get-SagaDirectoryCanonicalLabel {
    param(
        [Parameter(Mandatory)]
        [System.IO.DirectoryInfo]$Directory,

        [Parameter()]
        [AllowEmptyCollection()]
        [System.IO.FileInfo[]]$Files
    )

    $directLabel = Get-CanonicalSagaLabel -Value $Directory.Name
    $safeDirectLabel = ConvertTo-SafeFolderName -Value $Directory.Name
    if ($directLabel -and ($directLabel -ne $safeDirectLabel)) {
        return $directLabel
    }

    $normalizedDirectoryName = Normalize-Token -Value $Directory.Name
    foreach ($knownLabel in $SagaCollections.Keys) {
        $normalizedKnownLabel = Normalize-Token -Value $knownLabel
        if (-not $normalizedKnownLabel) {
            continue
        }

        if ($normalizedDirectoryName.Contains($normalizedKnownLabel) -or $normalizedKnownLabel.Contains($normalizedDirectoryName)) {
            return $knownLabel
        }
    }

    $scoreBySaga = @{}
    $filesForScoring = if ($PSBoundParameters.ContainsKey('Files')) {
        $Files
    } else {
        @(Get-ChildItem -LiteralPath $Directory.FullName -File -Recurse -ErrorAction SilentlyContinue)
    }
    foreach ($file in $filesForScoring) {
        $movie = Get-MovieInfo -File $file
        if ($SagaCollections.ContainsKey('Alien') -and $movie.TitleKey -eq 'prometheus') {
            if (-not $scoreBySaga.ContainsKey('Alien')) {
                $scoreBySaga['Alien'] = 0
            }
            $scoreBySaga['Alien']++
            continue
        }

        foreach ($sagaName in $SagaCollections.Keys) {
            foreach ($title in $SagaCollections[$sagaName]) {
                if ($movie.TitleKey -eq (Normalize-Token -Value $title)) {
                    if (-not $scoreBySaga.ContainsKey($sagaName)) {
                        $scoreBySaga[$sagaName] = 0
                    }
                    $scoreBySaga[$sagaName]++
                    break
                }
            }
        }
    }

    if ($scoreBySaga.Count -eq 0) {
        return $safeDirectLabel
    }

    $bestSaga = $scoreBySaga.GetEnumerator() |
        Sort-Object -Property Value -Descending |
        Select-Object -First 1

    if ($bestSaga -and $bestSaga.Value -gt 0) {
        return $bestSaga.Key
    }

    return $safeDirectLabel
}

function Get-SagaCandidate {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Movie,

        [Parameter(Mandatory)]
        [string]$SourceFullName,

        [Parameter(Mandatory)]
        [hashtable]$SagaLookup,

        [Parameter()]
        [pscustomobject]$TmdbMetadata,

        [Parameter()]
        [string]$LibraryRoot = ''
    )

    $sagaMatch = Get-SagaMatch -Movie $Movie -SagaLookup $SagaLookup
    if ($sagaMatch) {
        return [pscustomobject]@{
            Label  = (Get-CanonicalSagaLabel -Value $sagaMatch.Group)
            Reason = ('saga:{0}' -f $sagaMatch.Group)
        }
    }

    $pathSagaHint = Get-SagaHintFromPath -SourceFullName $SourceFullName
    if ($pathSagaHint) {
        return [pscustomobject]@{
            Label  = $pathSagaHint
            Reason = ('saga_path:{0}' -f $pathSagaHint)
        }
    }

    if ($TmdbMetadata) {
        $tmdbSagaLabel = Get-TmdbSagaLabel -TmdbMetadata $TmdbMetadata -LibraryRoot $LibraryRoot
        if ($tmdbSagaLabel) {
            return [pscustomobject]@{
                Label  = $tmdbSagaLabel
                Reason = ('saga_tmdb:{0}' -f $tmdbSagaLabel)
            }
        }
    }

    return $null
}

function Add-SagaMovieKey {
    param(
        [Parameter(Mandatory)]
        [hashtable]$SagaMovieKeyIndex,

        [Parameter()]
        [AllowEmptyString()]
        [string]$SagaLabel,

        [Parameter()]
        [AllowEmptyString()]
        [string]$MovieKey
    )

    if ([string]::IsNullOrWhiteSpace($SagaLabel) -or [string]::IsNullOrWhiteSpace($MovieKey)) {
        return
    }

    $canonicalLabel = Get-CanonicalSagaLabel -Value $SagaLabel
    if (-not $canonicalLabel) {
        $canonicalLabel = ConvertTo-SafeFolderName -Value $SagaLabel
    }

    if (-not $SagaMovieKeyIndex.ContainsKey($canonicalLabel)) {
        $SagaMovieKeyIndex[$canonicalLabel] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }

    [void]$SagaMovieKeyIndex[$canonicalLabel].Add($MovieKey)
}

function Get-SagaEffectiveMovieCount {
    param(
        [Parameter(Mandatory)]
        [hashtable]$SagaMovieKeyIndex,

        [Parameter()]
        [AllowEmptyString()]
        [string]$SagaLabel
    )

    if ([string]::IsNullOrWhiteSpace($SagaLabel)) {
        return 0
    }

    $canonicalLabel = Get-CanonicalSagaLabel -Value $SagaLabel
    if (-not $SagaMovieKeyIndex.ContainsKey($canonicalLabel)) {
        return 0
    }

    return $SagaMovieKeyIndex[$canonicalLabel].Count
}

function Test-SagaIsEffective {
    param(
        [Parameter(Mandatory)]
        [hashtable]$SagaMovieKeyIndex,

        [Parameter()]
        [AllowEmptyString()]
        [string]$SagaLabel,

        [Parameter()]
        [int]$MinSize = 2
    )

    return ((Get-SagaEffectiveMovieCount -SagaMovieKeyIndex $SagaMovieKeyIndex -SagaLabel $SagaLabel) -ge [Math]::Max(2, $MinSize))
}

function Get-ExistingSagaMovieKeyIndex {
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter()]
        [string[]]$AllowedExtensions = @('.mkv', '.mp4', '.m4v', '.avi', '.mov', '.ts', '.m2ts'),

        [Parameter()]
        [AllowEmptyCollection()]
        [System.IO.FileInfo[]]$LibraryFiles
    )

    $sagaMovieKeyIndex = @{}
    $normalizedExtensions = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::OrdinalIgnoreCase
    )
    foreach ($extension in $AllowedExtensions) {
        $value = [string]$extension
        if (-not $value.StartsWith('.')) { $value = ".$value" }
        [void]$normalizedExtensions.Add($value)
    }
    $sagaRoot = Join-Path -Path $LibraryRoot -ChildPath '01_collections\sagas'
    if (-not (Test-Path -LiteralPath $sagaRoot -PathType Container)) {
        return $sagaMovieKeyIndex
    }

    if ($PSBoundParameters.ContainsKey('LibraryFiles') -and $null -ne $LibraryFiles) {
        $filesByFolder = @{}
        $sagaPrefix = $sagaRoot.TrimEnd('\') + '\'
        foreach ($file in $LibraryFiles) {
            if (-not $file.FullName.StartsWith($sagaPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }
            $relative = $file.FullName.Substring($sagaPrefix.Length)
            $separator = $relative.IndexOf('\')
            if ($separator -lt 1) { continue }
            $folderName = $relative.Substring(0, $separator)
            if (-not $filesByFolder.ContainsKey($folderName)) {
                $filesByFolder[$folderName] = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
            }
            $filesByFolder[$folderName].Add($file)
        }
        foreach ($folderName in $filesByFolder.Keys) {
            $directory = [System.IO.DirectoryInfo]::new((Join-Path $sagaRoot $folderName))
            $canonicalLabel = Get-SagaDirectoryCanonicalLabel -Directory $directory `
                -Files $filesByFolder[$folderName].ToArray()
            foreach ($file in $filesByFolder[$folderName]) {
                if (-not $normalizedExtensions.Contains($file.Extension) -or (Test-IsReparsePoint -Item $file)) {
                    continue
                }
                $movie = Get-MovieInfo -File $file
                Add-SagaMovieKey -SagaMovieKeyIndex $sagaMovieKeyIndex -SagaLabel $canonicalLabel -MovieKey (Get-SagaDistinctMovieKey -Movie $movie)
            }
        }
        return $sagaMovieKeyIndex
    }

    foreach ($directory in (Get-ChildItem -LiteralPath $sagaRoot -Directory -Force -ErrorAction SilentlyContinue)) {
        $canonicalLabel = Get-SagaDirectoryCanonicalLabel -Directory $directory
        if (-not $canonicalLabel) {
            continue
        }

        foreach ($file in (Get-ChildItem -LiteralPath $directory.FullName -File -Recurse -ErrorAction SilentlyContinue)) {
            if (-not $normalizedExtensions.Contains($file.Extension) -or (Test-IsReparsePoint -Item $file)) {
                continue
            }
            $movie = Get-MovieInfo -File $file
            Add-SagaMovieKey -SagaMovieKeyIndex $sagaMovieKeyIndex -SagaLabel $canonicalLabel -MovieKey (Get-SagaDistinctMovieKey -Movie $movie)
        }
    }

    return $sagaMovieKeyIndex
}

function Get-EffectiveSagaMovieKeyIndex {
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$FileAnalyses,

        # Index dynamique construit depuis toute la bibliotheque (Build-DynamicLibraryTmdbIndex)
        [Parameter()]
        [hashtable]$DynamicSagaIndex = @{},

        [Parameter()]
        [string[]]$AllowedExtensions = @('.mkv', '.mp4', '.m4v', '.avi', '.mov', '.ts', '.m2ts'),

        [Parameter()]
        [AllowEmptyCollection()]
        [System.IO.FileInfo[]]$LibraryFiles
    )

    $sagaMovieKeyIndex = Get-ExistingSagaMovieKeyIndex `
        -LibraryRoot $LibraryRoot -AllowedExtensions $AllowedExtensions `
        -LibraryFiles $LibraryFiles

    # Incorporer l'index dynamique TMDB issu du scan de la bibliotheque complete
    foreach ($label in $DynamicSagaIndex.Keys) {
        foreach ($key in $DynamicSagaIndex[$label]) {
            Add-SagaMovieKey -SagaMovieKeyIndex $sagaMovieKeyIndex -SagaLabel $label -MovieKey $key
        }
    }

    # Incorporer les candidats sagas des fichiers en cours d'analyse
    foreach ($analysis in $FileAnalyses) {
        if (($null -eq $analysis) -or $analysis.IsSeries -or $analysis.IsDecadeOverride -or -not $analysis.SagaCandidate) {
            continue
        }

        Add-SagaMovieKey -SagaMovieKeyIndex $sagaMovieKeyIndex -SagaLabel $analysis.SagaCandidate.Label -MovieKey (Get-SagaDistinctMovieKey -Movie $analysis.Movie -TmdbMetadata $analysis.TmdbMetadata)
    }

    return $sagaMovieKeyIndex
}

# ─────────────────────────────────────────────────────────────────────────────
# Detection dynamique : scan de la bibliotheque complete
# ─────────────────────────────────────────────────────────────────────────────

function Get-TmdbCacheMetadataSignature {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [pscustomobject]$Movie)

    $cacheKey = '{0}|{1}' -f $Movie.TitleKey, $(if ($Movie.Year) { $Movie.Year } else { '' })
    if (-not $script:TmdbMovieCache.ContainsKey($cacheKey)) { return '' }
    $entry = $script:TmdbMovieCache[$cacheKey]
    if ($entry.State -ne 'Found' -or -not $entry.Metadata) { return '' }
    $payload = [pscustomobject]@{
        FetchedAtUtc = $entry.FetchedAtUtc
        NeedsRefresh = $entry.NeedsRefresh
        Metadata = $entry.Metadata
    } | ConvertTo-Json -Depth 8 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
    return [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes))
}

function Build-DynamicLibraryTmdbIndex {
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AllowedExtensions,

        [Parameter()]
        [string[]]$ExcludedFolders = @('00_a_encoder', 'a_encoder', '99_a_trier', '06_series'),

        [Parameter()]
        [hashtable]$PreviousFileRecords = @{},

        [Parameter()]
        [hashtable]$SagaLookup = @{},

        [Parameter()]
        [hashtable]$DirectorLookup = @{}
    )

    $sagaIndex     = @{}   # label saga → HashSet[distinctKey]
    $directorIndex = @{}   # nom realisateur → HashSet[distinctKey]
    $sagaFileMap   = @{}   # label saga → List[FileInfo]  (pour consolidation)
    $directorFileMap = @{}
    $staticSagaFileMap = @{}
    $staticDirectorFileMap = @{}
    $fileRecords = @{}
    $indexChanged = $false

    $files = Get-ClassifiableFiles -Root $LibraryRoot `
        -AllowedExtensions $AllowedExtensions `
        -ExcludedFolderNames $ExcludedFolders

    $totalBuild = if ($files) { @($files).Count } else { 0 }
    $idxBuild = 0

    foreach ($file in $files) {
        $idxBuild++
        if ($totalBuild -gt 10) {
            $pct = [math]::Round(($idxBuild / $totalBuild) * 100)
            Write-Progress -Activity 'Scan bibliotheque (detection dynamique)' `
                -Status "$($file.Name) ($idxBuild/$totalBuild)" `
                -PercentComplete $pct
        }

        $movie = Get-MovieInfo -File $file
        if (-not $movie.TitleKey) { continue }
        if ((Test-SeriesPathPattern -Text $file.FullName) -or
            (Test-DecadeTitleOverride -Movie $movie)) { continue }

        $staticSagaMatch = Get-SagaMatch -Movie $movie -SagaLookup $SagaLookup
        $staticDirectorMatch = if ($DirectorLookup.ContainsKey($movie.TitleKey)) {
            $DirectorLookup[$movie.TitleKey]
        } else { $null }

        $signature = '{0}|{1}' -f $file.Length, $file.LastWriteTimeUtc.Ticks
        $metadataSignature = Get-TmdbCacheMetadataSignature -Movie $movie
        $record = $null
        if ($PreviousFileRecords.ContainsKey($file.FullName)) {
            $candidate = $PreviousFileRecords[$file.FullName]
            if ([string]$candidate.Signature -eq $signature -and
                [string]$candidate.MovieKey -eq $movie.DistinctKey -and
                $metadataSignature -and
                [string]$candidate.MetadataSignature -eq $metadataSignature) {
                $record = $candidate
            }
        }
        if ($null -eq $record) {
            $lookup = Get-TmdbMovieLookupResult -Title $movie.Title -Year $movie.Year
            if ($lookup.ReviewRequired -or $lookup.Status -eq 'Ambiguous') {
                if ($PreviousFileRecords.ContainsKey($file.FullName)) {
                    $indexChanged = $true
                }
                continue
            }
            if ($lookup.Status -eq 'Found' -and $lookup.Metadata) {
                $tmdb = $lookup.Metadata
                $isFrench = (Get-FrenchMovieDecision `
                    -TmdbMetadata $tmdb -TmdbStatus Found -Title $movie.Title `
                    -SourceFullName $file.FullName).IsFrench
                $isAsian = (Get-AsianMovieDecision -TmdbMetadata $tmdb).IsAsian
                $isDisney = (Get-DisneyMovieDecision -TmdbMetadata $tmdb).IsDisney
                $label = ''
                if (-not $isFrench -and -not $isAsian -and -not $isDisney) {
                    $label = Get-TmdbSagaLabel -TmdbMetadata $tmdb -LibraryRoot $LibraryRoot
                }
                $record = [pscustomobject]@{
                    Signature = $signature
                    MetadataSignature = Get-TmdbCacheMetadataSignature -Movie $movie
                    MovieKey = $movie.DistinctKey
                    TmdbId = [string]$tmdb.TmdbId
                    SagaLabel = [string]$label
                    Director = [string]$tmdb.Director
                    IsFrench = [bool]$isFrench
                    IsAsian = [bool]$isAsian
                    IsDisney = [bool]$isDisney
                }
                $indexChanged = $true
            }
            elseif ($PreviousFileRecords.ContainsKey($file.FullName)) {
                $indexChanged = $true
            }
        }
        if ($record) {
            $fileRecords[$file.FullName] = $record
            if ($record.IsFrench -or $record.IsAsian -or $record.IsDisney) { continue }
        }
        elseif ($staticSagaMatch -or $staticDirectorMatch) {
            if ((Get-FrenchMovieDecision -TmdbMetadata $lookup.Metadata `
                -TmdbStatus $lookup.Status -Title $movie.Title `
                -SourceFullName $file.FullName).IsFrench -or
                (Get-AsianMovieDecision -TmdbMetadata $lookup.Metadata).IsAsian -or
                (Get-DisneyMovieDecision -TmdbMetadata $lookup.Metadata).IsDisney) { continue }
        }
        else { continue }

        if ($staticSagaMatch) {
            $staticSagaLabel = Get-CanonicalSagaLabel -Value $staticSagaMatch.Group
            Add-SagaMovieKey -SagaMovieKeyIndex $sagaIndex `
                -SagaLabel $staticSagaLabel -MovieKey $movie.DistinctKey
            if (-not $staticSagaFileMap.ContainsKey($staticSagaLabel)) {
                $staticSagaFileMap[$staticSagaLabel] = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
            }
            $staticSagaFileMap[$staticSagaLabel].Add($file)
        }
        if ($staticDirectorMatch) {
            $staticDirector = [string]$staticDirectorMatch.Group
            if (-not $staticDirectorFileMap.ContainsKey($staticDirector)) {
                $staticDirectorFileMap[$staticDirector] = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
            }
            $staticDirectorFileMap[$staticDirector].Add($file)
        }

        if (-not $record) { continue }

        if ($record.SagaLabel) {
            $sagaMovieKey = Get-SagaDistinctMovieKey -Movie $movie -TmdbMetadata ([pscustomobject]@{TmdbId=$record.TmdbId})
            Add-SagaMovieKey -SagaMovieKeyIndex $sagaIndex -SagaLabel $record.SagaLabel -MovieKey $sagaMovieKey
            if (-not $sagaFileMap.ContainsKey($record.SagaLabel)) {
                $sagaFileMap[$record.SagaLabel] = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
            }
            $sagaFileMap[$record.SagaLabel].Add($file)
        }
        if ($record.Director) {
            if (-not $directorIndex.ContainsKey($record.Director)) {
                $directorIndex[$record.Director] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                $directorFileMap[$record.Director] = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
            }
            [void]$directorIndex[$record.Director].Add($record.MovieKey)
            $directorFileMap[$record.Director].Add($file)
        }
    }

    if ($totalBuild -gt 10) {
        Write-Progress -Activity 'Scan bibliotheque (detection dynamique)' -Completed
    }
    if ($fileRecords.Count -ne $PreviousFileRecords.Count) { $indexChanged = $true }
    return [pscustomobject]@{
        SagaIndex     = $sagaIndex
        DirectorIndex = $directorIndex
        SagaFileMap   = $sagaFileMap
        DirectorFileMap = $directorFileMap
        StaticSagaFileMap = $staticSagaFileMap
        StaticDirectorFileMap = $staticDirectorFileMap
        LibraryFiles = @($files)
        FileRecords = $fileRecords
        IndexChanged = $indexChanged
    }
}

function Get-DynamicCollectionConsolidationVideoPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$DynamicLibraryIndex,

        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [hashtable]$EffectiveSagaMovieKeyIndex,

        [Parameter(Mandatory)]
        [hashtable]$EffectiveDirectorIndex,

        [Parameter(Mandatory)]
        [hashtable]$DirectorLookup,

        [Parameter()]
        [hashtable]$SagaLookup = @{},

        [Parameter(Mandatory)]
        [hashtable]$UniverseLookup,

        [Parameter(Mandatory)]
        [string]$FrenchMoviesRoot,

        [Parameter(Mandatory)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$MinSagaSize,

        [Parameter(Mandatory)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$MinDirectorSize
    )

    $candidates = @{}
    $staticCandidates = @{}
    foreach ($label in $DynamicLibraryIndex.SagaFileMap.Keys) {
        $safeLabel = Get-CanonicalSagaLabel -Value $label
        if (-not $safeLabel) { $safeLabel = ConvertTo-SafeFolderName -Value $label }
        $existingFolder = Join-Path $LibraryRoot "01_collections\sagas\$safeLabel"
        if (-not (Test-SagaIsEffective -SagaMovieKeyIndex $EffectiveSagaMovieKeyIndex `
            -SagaLabel $label -MinSize $MinSagaSize) -and
            -not (Test-Path -LiteralPath $existingFolder -PathType Container)) {
            continue
        }
        foreach ($file in $DynamicLibraryIndex.SagaFileMap[$label]) {
            $candidates[$file.FullName] = $file
        }
    }
    foreach ($director in $DynamicLibraryIndex.DirectorFileMap.Keys) {
        if (-not (Test-DirectorIsEffective -DirectorIndex $EffectiveDirectorIndex `
            -DirectorName $director -MinSize $MinDirectorSize) -and
            -not (Test-DirectorFolderExists -LibraryRoot $LibraryRoot -DirectorName $director) -and
            $TrackedDirectors -notcontains $director -and
            -not $DirectorCollections.ContainsKey($director)) {
            continue
        }
        foreach ($file in $DynamicLibraryIndex.DirectorFileMap[$director]) {
            $candidates[$file.FullName] = $file
        }
    }
    if ($DynamicLibraryIndex.PSObject.Properties['StaticSagaFileMap']) {
        foreach ($label in $DynamicLibraryIndex.StaticSagaFileMap.Keys) {
            $existingFolder = Join-Path $LibraryRoot "01_collections\sagas\$label"
            if (-not (Test-SagaIsEffective -SagaMovieKeyIndex $EffectiveSagaMovieKeyIndex `
                -SagaLabel $label -MinSize $MinSagaSize) -and
                -not (Test-Path -LiteralPath $existingFolder -PathType Container)) { continue }
            foreach ($file in $DynamicLibraryIndex.StaticSagaFileMap[$label]) {
                $candidates[$file.FullName] = $file
                $staticCandidates[$file.FullName] = $true
            }
        }
    }
    if ($DynamicLibraryIndex.PSObject.Properties['StaticDirectorFileMap']) {
        foreach ($director in $DynamicLibraryIndex.StaticDirectorFileMap.Keys) {
            foreach ($file in $DynamicLibraryIndex.StaticDirectorFileMap[$director]) {
                $candidates[$file.FullName] = $file
                $staticCandidates[$file.FullName] = $true
            }
        }
    }

    foreach ($file in $candidates.Values) {
        $relativeSource = Get-RelativeParentPath -FilePath $file.FullName -Root $LibraryRoot
        if ($relativeSource -like '01_collections\sagas\*') { continue }
        $movie = Get-MovieInfo -File $file
        $movieLookup = Get-TmdbMovieLookupResult `
            -Title $movie.Title -Year $movie.Year
        if ($movieLookup.ReviewRequired -or $movieLookup.Status -eq 'Ambiguous' -or
            ($movieLookup.Status -ne 'Found' -and
             -not $staticCandidates.ContainsKey($file.FullName))) { continue }

        $sagaCandidate = Get-SagaCandidate -Movie $movie `
            -SourceFullName $file.FullName -SagaLookup $SagaLookup `
            -TmdbMetadata $movieLookup.Metadata -LibraryRoot $LibraryRoot
        $classification = Get-Classification `
            -Movie $movie -SourceFullName $file.FullName `
            -LibraryRoot $LibraryRoot -DirectorLookup $DirectorLookup `
            -EffectiveSagaMovieKeyIndex $EffectiveSagaMovieKeyIndex `
            -UniverseLookup $UniverseLookup -SagaCandidate $sagaCandidate `
            -TmdbMetadata $movieLookup.Metadata -TmdbStatus $movieLookup.Status `
            -FrenchMoviesRoot $FrenchMoviesRoot `
            -EffectiveDirectorIndex $EffectiveDirectorIndex `
            -MinSagaSize $MinSagaSize -MinDirectorSize $MinDirectorSize
        if ($classification.RelativeFolder -notlike '01_collections\sagas\*' -and
            $classification.RelativeFolder -notlike '01_collections\realisateurs\*') {
            continue
        }
        $destination = Join-Path $LibraryRoot (Join-Path $classification.RelativeFolder $file.Name)
        if ($file.FullName -ieq $destination) { continue }
        $isSaga = $classification.RelativeFolder -like '01_collections\sagas\*'
        [pscustomobject]@{
            Source = $file.FullName
            Destination = $destination
            RelativeClass = $classification.RelativeFolder
            Title = $movie.Title
            Year = $movie.Year
            TmdbId = if ($movieLookup.Metadata) { $movieLookup.Metadata.TmdbId } else { '' }
            TmdbStatus = $movieLookup.Status
            TmdbConfidence = $movieLookup.MatchConfidence
            TmdbMatchReason = $movieLookup.MatchReason
            ReviewRequired = $false
            Director = if ($movieLookup.Metadata) { $movieLookup.Metadata.Director } else { '' }
            TmdbCollection = if ($isSaga) { Split-Path $classification.RelativeFolder -Leaf } else { '' }
            ClassificationEvidence = if ($staticCandidates.ContainsKey($file.FullName)) { 'collection_liste_statique' } else { 'collection_tmdb_dynamique' }
            Action = 'move'
            Reason = if ($isSaga) { 'saga_consolidation' } else { 'realisateur_consolidation' }
        }
    }
}

function Add-IncomingDirectorMovieKeys {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$DirectorIndex,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$FileAnalyses
    )

    foreach ($analysis in $FileAnalyses) {
        if ($analysis.IsSeries -or $analysis.IsDecadeOverride -or
            $analysis.ReviewRequired -or $analysis.TmdbStatus -ne 'Found' -or
            -not $analysis.TmdbMetadata -or -not $analysis.TmdbMetadata.Director -or
            -not $analysis.Movie.DistinctKey) { continue }
        if ((Get-FrenchMovieDecision -TmdbMetadata $analysis.TmdbMetadata `
            -TmdbStatus Found -Title $analysis.Movie.Title `
            -SourceFullName $analysis.File.FullName).IsFrench -or
            (Get-AsianMovieDecision -TmdbMetadata $analysis.TmdbMetadata).IsAsian -or
            (Get-DisneyMovieDecision -TmdbMetadata $analysis.TmdbMetadata).IsDisney) {
            continue
        }
        $director = [string]$analysis.TmdbMetadata.Director
        if (-not $DirectorIndex.ContainsKey($director)) {
            $DirectorIndex[$director] = [System.Collections.Generic.HashSet[string]]::new(
                [System.StringComparer]::OrdinalIgnoreCase
            )
        }
        [void]$DirectorIndex[$director].Add($analysis.Movie.DistinctKey)
    }
}

# Verifie si un realisateur atteint le seuil minimum de films pour avoir son propre dossier
function Test-DirectorIsEffective {
    param(
        [Parameter(Mandatory)]
        [hashtable]$DirectorIndex,

        [Parameter(Mandatory)]
        [string]$DirectorName,

        [Parameter(Mandatory)]
        [int]$MinSize
    )

    if ([string]::IsNullOrWhiteSpace($DirectorName)) {
        return $false
    }
    if (-not $DirectorIndex.ContainsKey($DirectorName)) {
        return $false
    }
    return ($DirectorIndex[$DirectorName].Count -ge $MinSize)
}

# Verifie si un dossier realisateur existe deja dans la bibliotheque (cree manuellement ou lors d'une execution precedente)
# Si oui, on continue a l'utiliser meme si le nombre de films est inferieur a MinDirectorSize (Q2)
function Test-DirectorFolderExists {
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [string]$DirectorName
    )

    if ([string]::IsNullOrWhiteSpace($DirectorName)) {
        return $false
    }
    $safeName = ConvertTo-SafeFolderName -Value $DirectorName
    if (-not $safeName) { return $false }
    $directorPath = Join-Path -Path $LibraryRoot -ChildPath "01_collections\realisateurs\$safeName"
    return (Test-Path -LiteralPath $directorPath -PathType Container)
}


function Protect-TmdbErrorMessage {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Text
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return ''
    }

    $safeText = [regex]::Replace($Text, '(?i)(api_key=)[^&\s]+', '$1***')
    if (-not [string]::IsNullOrWhiteSpace($TmdbApiKey)) {
        $safeText = $safeText.Replace($TmdbApiKey, '***')
    }
    return $safeText
}

function Invoke-TmdbJson {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RelativePath,

        [Parameter(Mandatory)]
        [hashtable]$Query
    )

    $response = Invoke-TmdbRequest `
        -RelativePath $RelativePath `
        -Query $Query
    if ($response.Status -eq 'Success') {
        return $response.Data
    }
    return $null
}

function Get-TmdbRetryAfterSeconds {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Exception]$Exception
    )

    $current = $Exception
    $response = $null
    while ($null -ne $current -and $null -eq $response) {
        $responseProperty = $current.PSObject.Properties['Response']
        if ($responseProperty) {
            $response = $responseProperty.Value
        }
        $current = $current.InnerException
    }
    if ($null -eq $response) {
        return $null
    }

    $headersProperty = $response.PSObject.Properties['Headers']
    if (-not $headersProperty -or $null -eq $headersProperty.Value) {
        return $null
    }
    $headers = $headersProperty.Value
    $retryAfterValue = $null
    if ($headers -is [System.Collections.IDictionary]) {
        if ($headers.Contains('Retry-After')) {
            $retryAfterValue = $headers['Retry-After']
        }
    }
    else {
        $retryAfterProperty = $headers.PSObject.Properties['Retry-After']
        if ($retryAfterProperty) {
            $retryAfterValue = $retryAfterProperty.Value
        }
        elseif ($headers.PSObject.Properties['RetryAfter']) {
            $typedRetryAfter = $headers.RetryAfter
            if ($typedRetryAfter) {
                if ($typedRetryAfter.Delta) {
                    return [int][Math]::Ceiling(
                        $typedRetryAfter.Delta.TotalSeconds
                    )
                }
                if ($typedRetryAfter.Date) {
                    return [int][Math]::Ceiling(
                        ($typedRetryAfter.Date.UtcDateTime -
                            [DateTime]::UtcNow).TotalSeconds
                    )
                }
            }
        }
    }
    if ($null -eq $retryAfterValue) {
        return $null
    }
    $retryAfterText = [string](@($retryAfterValue)[0])
    $deltaSeconds = 0
    if ([int]::TryParse($retryAfterText, [ref]$deltaSeconds)) {
        return [Math]::Max(1, $deltaSeconds)
    }

    $retryDate = [DateTimeOffset]::MinValue
    if (
        [DateTimeOffset]::TryParse(
            $retryAfterText,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal,
            [ref]$retryDate
        )
    ) {
        return [Math]::Max(
            1,
            [int][Math]::Ceiling(
                ($retryDate.UtcDateTime - [DateTime]::UtcNow).TotalSeconds
            )
        )
    }
    return $null
}

function Wait-TmdbRequestGate {
    [CmdletBinding()]
    param()

    $now = [DateTime]::UtcNow
    if ($script:TmdbLastRequestStartedUtc -ne [DateTime]::MinValue) {
        $elapsedMilliseconds =
            ($now - $script:TmdbLastRequestStartedUtc).TotalMilliseconds
        $delayMilliseconds = [int][Math]::Ceiling(
            $TmdbMinRequestIntervalMs - $elapsedMilliseconds
        )
        if ($delayMilliseconds -gt 0) {
            Start-Sleep -Milliseconds $delayMilliseconds
            $script:TmdbTotalThrottleDelayMs += $delayMilliseconds
        }
    }
    $script:TmdbLastRequestStartedUtc = [DateTime]::UtcNow
}

function Get-TmdbTelemetrySummary {
    [CmdletBinding()]
    param()

    $remaining = [Math]::Max(
        0,
        $TmdbMaxRequestsPerSession - $script:TmdbRequestCount
    )
    $circuit = if ([string]::IsNullOrWhiteSpace(
        $script:TmdbCircuitBreakerReason
    )) {
        'ouvert'
    }
    else {
        $script:TmdbCircuitBreakerReason
    }
    return ((
        'TMDB : requêtes={0}; cache={1}; retries={2}; 429={3}; ' +
        'attente_ms={4}; budget_restant={5}; circuit={6}'
    ) -f
        $script:TmdbRequestCount,
        $script:TmdbCacheHitCount,
        $script:TmdbRetryCount,
        $script:TmdbRateLimitCount,
        $script:TmdbTotalThrottleDelayMs,
        $remaining,
        $circuit)
}

function Invoke-TmdbRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RelativePath,

        [Parameter(Mandatory)]
        [hashtable]$Query
    )

    if ([string]::IsNullOrWhiteSpace($TmdbApiKey)) {
        return [pscustomobject]@{
            Status     = 'NoApiKey'
            Data       = $null
            Error      = 'Cle TMDB absente.'
            StatusCode = $null
            Attempts   = 0
        }
    }

    if (-not [string]::IsNullOrWhiteSpace(
        $script:TmdbCircuitBreakerReason
    )) {
        $circuitStatus = if (
            $script:TmdbCircuitBreakerReason -eq 'unauthorized'
        ) {
            'Unauthorized'
        }
        else {
            'RateLimited'
        }
        return [pscustomobject]@{
            Status = $circuitStatus
            Data = $null
            Error = $script:TmdbCircuitBreakerReason
            StatusCode = $null
            Attempts = 0
        }
    }

    if ($script:TmdbConnectivityFailure) {
        return [pscustomobject]@{
            Status     = 'Unavailable'
            Data       = $null
            Error      = $script:TmdbConnectivityFailureMessage
            StatusCode = $null
            Attempts   = 0
        }
    }

    $effectiveQuery = @{
        api_key  = $TmdbApiKey
        language = 'fr-FR'
    }
    foreach ($entry in $Query.GetEnumerator()) {
        $effectiveQuery[$entry.Key] = $entry.Value
    }
    $queryParts = foreach ($entry in $effectiveQuery.GetEnumerator() | Sort-Object Key) {
        '{0}={1}' -f [uri]::EscapeDataString([string]$entry.Key), [uri]::EscapeDataString([string]$entry.Value)
    }
    $queryString = ($queryParts -join '&')
    $uri = 'https://api.themoviedb.org/3/{0}?{1}' -f $RelativePath.TrimStart('/'), $queryString

    $maximumAttempts = 3
    for ($attempt = 1; $attempt -le $maximumAttempts; $attempt++) {
        if ($TmdbMaxRequestsPerSession -gt 0 -and $script:TmdbRequestCount -ge $TmdbMaxRequestsPerSession) {
            $script:TmdbCircuitBreakerReason =
                'tmdb_budget_session_epuise'
            return [pscustomobject]@{
                Status = 'RateLimited'
                Data = $null
                Error = 'tmdb_budget_session_epuise'
                StatusCode = $null
                Attempts = $attempt - 1
            }
        }

        Wait-TmdbRequestGate
        $script:TmdbRequestCount++
        try {
            $result = Invoke-RestMethod -Method Get -Uri $uri -TimeoutSec $TmdbTimeoutSec -ErrorAction Stop
            $script:TmdbConsecutiveErrors = 0
            $script:TmdbConnectivityFailure = $false
            $script:TmdbConnectivityFailureMessage = ''
            return [pscustomobject]@{
                Status     = 'Success'
                Data       = $result
                Error      = ''
                StatusCode = 200
                Attempts   = $attempt
            }
        }
        catch {
            $statusCode = $null
            $statusException = $_.Exception
            while ($null -ne $statusException -and $null -eq $statusCode) {
                $responseProperty =
                    $statusException.PSObject.Properties['Response']
                if (
                    $responseProperty -and
                    $null -ne $responseProperty.Value
                ) {
                    $statusCodeProperty =
                        $responseProperty.Value.PSObject.Properties[
                            'StatusCode'
                        ]
                    if (
                        $statusCodeProperty -and
                        $null -ne $statusCodeProperty.Value
                    ) {
                        $statusCode = [int]$statusCodeProperty.Value
                    }
                }
                $statusException = $statusException.InnerException
            }

            $status = switch ($statusCode) {
                401 { 'Unauthorized' }
                403 { 'Unauthorized' }
                429 { 'RateLimited' }
                default { 'Unavailable' }
            }
            $isTemporary = $null -eq $statusCode -or $statusCode -eq 429 -or $statusCode -ge 500
            $safeMessage = Protect-TmdbErrorMessage -Text $_.Exception.Message

            if ($statusCode -in @(401, 403)) {
                $script:TmdbCircuitBreakerReason = 'unauthorized'
                $script:TmdbConnectivityFailure = $true
                $script:TmdbConnectivityFailureMessage = $safeMessage
                return [pscustomobject]@{
                    Status = 'Unauthorized'
                    Data = $null
                    Error = $safeMessage
                    StatusCode = $statusCode
                    Attempts = $attempt
                }
            }

            if ($isTemporary -and $attempt -lt $maximumAttempts) {
                $script:TmdbRetryCount++
                if ($statusCode -eq 429) {
                    $script:TmdbRateLimitCount++
                    $retryAfterSeconds = Get-TmdbRetryAfterSeconds `
                        -Exception $_.Exception
                    if (
                        $null -ne $retryAfterSeconds -and
                        $retryAfterSeconds -gt 120
                    ) {
                        $script:TmdbCircuitBreakerReason =
                            'retry_after_trop_long'
                        return [pscustomobject]@{
                            Status = 'RateLimited'
                            Data = $null
                            Error = 'retry_after_trop_long'
                            StatusCode = 429
                            Attempts = $attempt
                        }
                    }
                    $delaySeconds = if (
                        $null -ne $retryAfterSeconds
                    ) {
                        $retryAfterSeconds
                    }
                    else {
                        [int][Math]::Pow(2, $attempt)
                    }
                    Write-Warning (
                        "TMDB RateLimited pour '$RelativePath' " +
                        "(tentative $attempt/$maximumAttempts); " +
                        "nouvel essai dans ${delaySeconds}s."
                    )
                    Start-Sleep -Seconds $delaySeconds
                    $script:TmdbTotalThrottleDelayMs +=
                        ($delaySeconds * 1000)
                }
                else {
                    $delayMilliseconds =
                        ([int][Math]::Pow(2, $attempt - 1) * 1000) +
                        (Get-Random -Minimum 0 -Maximum 251)
                    Write-Warning (
                        "TMDB $status pour '$RelativePath' " +
                        "(tentative $attempt/$maximumAttempts)."
                    )
                    Start-Sleep -Milliseconds $delayMilliseconds
                    $script:TmdbTotalThrottleDelayMs +=
                        $delayMilliseconds
                }
                continue
            }

            if ($statusCode -eq 429) {
                $script:TmdbRateLimitCount++
                $script:TmdbCircuitBreakerReason =
                    'remote_rate_limit'
            }
            $script:TmdbConsecutiveErrors++
            $script:TmdbConnectivityFailureMessage = $safeMessage
            if ($script:TmdbConsecutiveErrors -ge 3) {
                $script:TmdbConnectivityFailure = $true
            }
            Write-Warning ("TMDB {0} pour '{1}' apres {2} tentative(s) : {3}" -f $status, $RelativePath, $attempt, $safeMessage)
            return [pscustomobject]@{
                Status     = $status
                Data       = $null
                Error      = $(if ($statusCode -eq 429) {
                    'remote_rate_limit'
                }
                else {
                    $safeMessage
                })
                StatusCode = $statusCode
                Attempts   = $attempt
            }
        }
    }

    throw "Etat TMDB inattendu pour '$RelativePath'."
}

function Get-TmdbTitleSimilarity {
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [AllowEmptyString()]
        [string]$RequestedTitle,

        [AllowEmptyString()]
        [string]$CandidateTitle
    )

    $requestedWords = @(
        Get-NormalizedWordList -Value $RequestedTitle |
            Sort-Object -Unique
    )
    $candidateWords = @(
        Get-NormalizedWordList -Value $CandidateTitle |
            Sort-Object -Unique
    )
    if ($requestedWords.Count -eq 0 -or $candidateWords.Count -eq 0) {
        return 0.0
    }

    $requestedSet = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::Ordinal
    )
    foreach ($word in $requestedWords) {
        [void]$requestedSet.Add($word)
    }
    $candidateSet = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::Ordinal
    )
    foreach ($word in $candidateWords) {
        [void]$candidateSet.Add($word)
    }
    $intersection = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::Ordinal
    )
    $intersection.UnionWith($requestedSet)
    $intersection.IntersectWith($candidateSet)
    $union = [System.Collections.Generic.HashSet[string]]::new(
        [System.StringComparer]::Ordinal
    )
    $union.UnionWith($requestedSet)
    $union.UnionWith($candidateSet)
    if ($union.Count -eq 0) {
        return 0.0
    }

    return [double]$intersection.Count / [double]$union.Count
}

function Select-TmdbMatchDecision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Results,

        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter()]
        [Nullable[int]]$Year,

        [Parameter()]
        [string]$DateProperty = 'release_date'
    )

    $normalizedRequestedTitle = Normalize-Token -Value $Title
    $eligibleCandidates = [System.Collections.Generic.List[object]]::new()
    $candidateIndex = 0

    foreach ($result in @($Results)) {
        if ($null -eq $result) {
            $candidateIndex++
            continue
        }

        $localizedTitle = [string](Get-TmdbPropertyValue `
            -InputObject $result `
            -Name 'title' `
            -DefaultValue '')
        $originalTitle = [string](Get-TmdbPropertyValue `
            -InputObject $result `
            -Name 'original_title' `
            -DefaultValue '')
        $normalizedLocalizedTitle = Normalize-Token -Value $localizedTitle
        $normalizedOriginalTitle = Normalize-Token -Value $originalTitle
        $localizedExact = (
            $normalizedRequestedTitle -and
            $normalizedLocalizedTitle -eq $normalizedRequestedTitle
        )
        $originalExact = (
            $normalizedRequestedTitle -and
            $normalizedOriginalTitle -eq $normalizedRequestedTitle
        )

        $localizedSimilarity = Get-TmdbTitleSimilarity `
            -RequestedTitle $Title `
            -CandidateTitle $localizedTitle
        $originalSimilarity = Get-TmdbTitleSimilarity `
            -RequestedTitle $Title `
            -CandidateTitle $originalTitle
        $titleSimilarity = [Math]::Max(
            $localizedSimilarity,
            $originalSimilarity
        )
        $titleScore = if ($localizedExact) {
            100
        }
        elseif ($originalExact) {
            95
        }
        else {
            [int][Math]::Round(
                80.0 * $titleSimilarity,
                0,
                [MidpointRounding]::AwayFromZero
            )
        }
        $matchKind = if ($localizedExact) {
            'LocalizedExact'
        }
        elseif ($originalExact) {
            'OriginalExact'
        }
        else {
            'Similar'
        }
        if (
            -not $localizedExact -and
            -not $originalExact -and
            $titleSimilarity -lt 0.90
        ) {
            $candidateIndex++
            continue
        }

        $yearScore = 0
        $candidateYear = $null
        if ($null -ne $Year) {
            $dateValue = [string](Get-TmdbPropertyValue `
                -InputObject $result `
                -Name $DateProperty `
                -DefaultValue '')
            if ($dateValue -notmatch '^\d{4}') {
                $candidateIndex++
                continue
            }
            $candidateYear = [int]$dateValue.Substring(0, 4)
            $yearDifference = [Math]::Abs(
                $candidateYear - [int]$Year
            )
            if ($yearDifference -gt 1) {
                $candidateIndex++
                continue
            }
            $yearScore = if ($yearDifference -eq 0) { 30 } else { 15 }
        }

        $popularity = 0.0
        $popularityValue = Get-TmdbPropertyValue `
            -InputObject $result `
            -Name 'popularity'
        if ($null -ne $popularityValue) {
            $parsedPopularity = 0.0
            if ([double]::TryParse(
                    [string]$popularityValue,
                    [System.Globalization.NumberStyles]::Float,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [ref]$parsedPopularity
                )) {
                $popularity = $parsedPopularity
            }
        }

        $eligibleCandidates.Add([pscustomobject]@{
            Result        = $result
            TitleScore    = $titleScore
            YearScore     = $yearScore
            TotalScore    = $titleScore + $yearScore
            Popularity    = $popularity
            OriginalIndex = $candidateIndex
            MatchKind     = $matchKind
            CandidateYear = $candidateYear
        })
        $candidateIndex++
    }

    if ($eligibleCandidates.Count -eq 0) {
        return [pscustomobject]@{
            Status         = 'NotFound'
            Result         = $null
            Confidence     = 'None'
            Reason         = 'tmdb_aucun_candidat_admissible'
            ReviewRequired = $false
        }
    }

    $rankedCandidates = @(
        $eligibleCandidates |
            Sort-Object @{
                Expression = { $_.TotalScore }
                Descending = $true
            }, @{
                Expression = { $_.TitleScore }
                Descending = $true
            }, @{
                Expression = { $_.YearScore }
                Descending = $true
            }, @{
                Expression = { $_.Popularity }
                Descending = $true
            }, @{
                Expression = { $_.OriginalIndex }
                Descending = $false
            }
    )
    $topScore = $rankedCandidates[0].TotalScore
    # Un titre exact peut sortir l'annee suivante selon le pays : conserver
    # ces homonymes pour la comparaison des durees ou le choix interactif.
    $ambiguousCandidates = @(
        $rankedCandidates | Where-Object {
            ($topScore - $_.TotalScore) -lt 10 -or
            ($rankedCandidates[0].TitleScore -ge 95 -and $_.TitleScore -ge 95)
        }
    )
    if ($ambiguousCandidates.Count -gt 1) {
        return [pscustomobject]@{
            Status         = 'Ambiguous'
            Result         = $null
            Confidence     = 'None'
            Reason         = 'tmdb_correspondance_ambigue'
            ReviewRequired = $true
            Candidates     = @(
                $ambiguousCandidates |
                    ForEach-Object { $_.Result }
            )
        }
    }

    $accepted = $rankedCandidates[0]
    $isExactRequestedYear = (
        $null -eq $Year -or
        $accepted.CandidateYear -eq [int]$Year
    )
    $confidence = if (
        $accepted.MatchKind -eq 'LocalizedExact' -and
        $isExactRequestedYear
    ) {
        'High'
    }
    else {
        'Medium'
    }
    $reason = switch ($accepted.MatchKind) {
        'LocalizedExact' {
            if ($confidence -eq 'High') {
                'tmdb_titre_localise_exact'
            }
            else {
                'tmdb_titre_localise_annee_proche'
            }
        }
        'OriginalExact' { 'tmdb_titre_original_exact' }
        default { 'tmdb_titre_similaire' }
    }

    return [pscustomobject]@{
        Status         = 'Found'
        Result         = $accepted.Result
        Confidence     = $confidence
        Reason         = $reason
        ReviewRequired = $false
    }
}

function Select-TmdbRuntimeMatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Details,

        [Parameter(Mandatory)]
        [ValidateRange(0.01, [double]::MaxValue)]
        [double]$RuntimeMinutes
    )

    if ($Details.Count -lt 2) {
        return $null
    }

    $ranked = @(
        foreach ($detail in $Details) {
            $runtimeValue = Get-TmdbPropertyValue `
                -InputObject $detail `
                -Name 'runtime'
            $runtime = 0.0
            if (
                $null -eq $runtimeValue -or
                -not [double]::TryParse(
                    [string]$runtimeValue,
                    [System.Globalization.NumberStyles]::Float,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [ref]$runtime
                ) -or
                $runtime -le 0
            ) {
                return $null
            }
            [pscustomobject]@{
                Details    = $detail
                Difference = [Math]::Abs($runtime - $RuntimeMinutes)
            }
        }
    ) | Sort-Object Difference

    $tolerance = [Math]::Max(5.0, $RuntimeMinutes * 0.05)
    if (
        $ranked.Count -lt 2 -or
        $ranked[0].Difference -gt $tolerance -or
        ($ranked[1].Difference - $ranked[0].Difference) -lt 10.0
    ) {
        return $null
    }

    return $ranked[0].Details
}

function Get-VideoDurationMinutes {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Write-Warning "Durée vidéo indisponible : fichier absent : $Path"
        return $null
    }

    $ffprobe = Get-Command ffprobe -CommandType Application -ErrorAction SilentlyContinue
    if (-not $ffprobe) {
        $localFfprobe = Join-Path $PSScriptRoot 'ffprobe.exe'
        if (Test-Path -LiteralPath $localFfprobe -PathType Leaf) {
            $ffprobe = [pscustomobject]@{ Source = $localFfprobe }
        }
    }
    if (-not $ffprobe) {
        Write-Warning 'ffprobe indisponible : correspondance TMDB laissée en revue.'
        return $null
    }

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $ffprobe.Source
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($argument in @(
        '-v', 'error', '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1', $Path
    )) {
        [void]$startInfo.ArgumentList.Add($argument)
    }
    Write-Verbose "ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 `"$Path`""

    $process = $null
    try {
        $process = [System.Diagnostics.Process]::Start($startInfo)
        $stdout = $process.StandardOutput.ReadToEnd().Trim()
        $stderr = $process.StandardError.ReadToEnd().Trim()
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            Write-Warning "ffprobe a échoué (code $($process.ExitCode)) pour '$Path' : $stderr"
            return $null
        }
        $seconds = 0.0
        if (-not [double]::TryParse(
            $stdout,
            [System.Globalization.NumberStyles]::Float,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [ref]$seconds
        ) -or $seconds -le 0) {
            Write-Warning "Durée ffprobe invalide pour '$Path' : $stdout $stderr"
            return $null
        }
        return $seconds / 60.0
    }
    catch {
        Write-Warning "Impossible de lire la durée de '$Path' : $($_.Exception.Message)"
        return $null
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
    }
}

function Test-TmdbInteractiveConsole {
    [CmdletBinding()]
    param()

    if (-not [Environment]::UserInteractive) {
        return $false
    }
    try {
        return -not [Console]::IsInputRedirected
    }
    catch {
        return $false
    }
}

function Select-TmdbCandidateFromMenu {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Candidates,

        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter()]
        [Nullable[int]]$Year,

        [Parameter(Mandatory)]
        [string]$SourceFilePath,

        [Parameter()]
        [double]$SourceRuntimeMinutes = 0
    )

    if ($Candidates.Count -eq 0) {
        return $null
    }

    Write-Host ''
    Write-Host ("Plusieurs fiches TMDB pour '{0}' ({1})." -f $Title, $Year) -ForegroundColor Yellow
    Write-Host "Fichier : $SourceFilePath" -ForegroundColor DarkGray
    if ($SourceRuntimeMinutes -gt 0) {
        Write-Host ("Durée du fichier : {0:N1} min" -f $SourceRuntimeMinutes) -ForegroundColor DarkGray
    }
    foreach ($index in 0..($Candidates.Count - 1)) {
        $candidate = $Candidates[$index]
        $candidateTitle = [string](Get-TmdbPropertyValue -InputObject $candidate -Name 'title' -DefaultValue '')
        $originalTitle = [string](Get-TmdbPropertyValue -InputObject $candidate -Name 'original_title' -DefaultValue '')
        $releaseDate = [string](Get-TmdbPropertyValue -InputObject $candidate -Name 'release_date' -DefaultValue '')
        $runtime = Get-TmdbPropertyValue -InputObject $candidate -Name 'runtime'
        $runtimeText = if ($null -ne $runtime -and [string]$runtime -ne '') {
            "${runtime} min"
        }
        else {
            'durée inconnue'
        }
        $language = [string](Get-TmdbPropertyValue -InputObject $candidate -Name 'original_language' -DefaultValue '')
        Write-Host ("  [{0}] TMDB {1} | {2} | {3} | {4} | {5} | langue {6}" -f `
            ($index + 1), $candidate.id, $candidateTitle, $originalTitle,
            $releaseDate, $runtimeText, $language)
    }
    Write-Host '  [0] Laisser le film en revue (Entrée par défaut)'

    while ($true) {
        try {
            $answer = Read-Host "Choix TMDB [0-$($Candidates.Count)]"
        }
        catch {
            Write-Warning "Choix TMDB indisponible : $($_.Exception.Message)"
            return $null
        }
        if ([string]::IsNullOrWhiteSpace($answer) -or $answer.Trim() -eq '0') {
            return $null
        }
        $selectedIndex = 0
        if (
            [int]::TryParse($answer.Trim(), [ref]$selectedIndex) -and
            $selectedIndex -ge 1 -and
            $selectedIndex -le $Candidates.Count
        ) {
            return $Candidates[$selectedIndex - 1]
        }
        Write-Warning "Choix invalide. Saisissez un numéro entre 0 et $($Candidates.Count)."
    }
}

function Select-TmdbBestResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Results,

        [Parameter()]
        [Nullable[int]]$Year,

        [Parameter(Mandatory)]
        [string]$DateProperty
    )

    if ($Results.Count -eq 0) {
        return $null
    }

    $requestedYear = $Year
    $resultDateProperty = $DateProperty
    return $Results |
        Sort-Object @{
            Expression = {
                $datePropertyValue = $_.PSObject.Properties[$resultDateProperty]
                $dateValue = if ($datePropertyValue) { [string]$datePropertyValue.Value } else { '' }
                if ($requestedYear -and $dateValue -match '^\d{4}') {
                    [Math]::Abs([int]$dateValue.Substring(0, 4) - [int]$requestedYear)
                }
                else {
                    999
                }
            }
        }, @{
            Expression = {
                $popularityProperty = $_.PSObject.Properties['popularity']
                if ($popularityProperty -and $null -ne $popularityProperty.Value) {
                    [double]$popularityProperty.Value
                }
                else {
                    0.0
                }
            }
            Descending = $true
        } |
        Select-Object -First 1
}

function ConvertTo-TmdbMovieMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Details
    )

    $director = $null
    if ($Details.credits -and $Details.credits.crew) {
        $director = $Details.credits.crew |
            Where-Object { $_.job -eq 'Director' } |
            Select-Object -First 1 -ExpandProperty name
    }

    $castNames = @()
    if ($Details.credits -and $Details.credits.cast) {
        $castNames = @($Details.credits.cast | Select-Object -First 10 | ForEach-Object { $_.name })
    }

    $productionCountries = @()
    if ($Details.production_countries) {
        $productionCountries = @($Details.production_countries | ForEach-Object { $_.iso_3166_1 })
    }

    $originCountries = @()
    if ($Details.origin_country) {
        $originCountries = @($Details.origin_country)
    }

    return [pscustomobject]@{
        TmdbId              = $Details.id
        Title               = $Details.title
        OriginalTitle       = $Details.original_title
        ReleaseDate         = $Details.release_date
        Year                = $(if ($Details.release_date -match '^\d{4}') { [int]$Details.release_date.Substring(0, 4) } else { $null })
        Director            = $director
        GenreNames          = @($Details.genres | ForEach-Object { $_.name })
        BelongsToCollection = $Details.belongs_to_collection
        OriginalLanguage    = $Details.original_language
        ProductionCompanies = @(Get-TmdbPropertyValue -InputObject $Details -Name 'production_companies' -DefaultValue @())
        ProductionCountries = $productionCountries
        OriginCountry       = $originCountries
        CastNames           = $castNames
    }
}

function Get-TmdbMovieLookupResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter()]
        [Nullable[int]]$Year,

        [Parameter()]
        [string]$SourceFilePath = ''
    )

    $cacheKey = '{0}|{1}' -f (
        Normalize-Token -Value $Title
    ), $(if ($null -ne $Year) { $Year } else { '' })
    $newLookupResult = {
        param(
            [Parameter(Mandatory)]
            [string]$Status,

            [AllowNull()]
            [object]$Metadata,

            [Parameter(Mandatory)]
            [string]$Source,

            [AllowEmptyString()]
            [string]$ErrorMessage = '',

            [string]$MatchConfidence = 'None',

            [string]$MatchReason = 'tmdb_non_interroge',

            [bool]$ReviewRequired = $false
        )

        [pscustomobject]@{
            Status          = $Status
            Metadata        = $Metadata
            CacheKey        = $cacheKey
            Source          = $Source
            Error           = $ErrorMessage
            MatchConfidence = $MatchConfidence
            MatchReason     = $MatchReason
            ReviewRequired  = $ReviewRequired
        }
    }

    if ($TmdbMovieCache.ContainsKey($cacheKey)) {
        $script:TmdbCacheHitCount++
        $cacheEntry = $TmdbMovieCache[$cacheKey]
        $cacheState = [string](Get-TmdbPropertyValue `
            -InputObject $cacheEntry `
            -Name 'State')
        if ($cacheState -eq 'NotFound') {
            return (& $newLookupResult `
                -Status NotFound `
                -Metadata $null `
                -Source Cache `
                -MatchReason 'tmdb_cache_not_found')
        }

        $cachedMetadata = Get-TmdbPropertyValue `
            -InputObject $cacheEntry `
            -Name 'Metadata'
        if ($null -ne $cachedMetadata) {
            $metadataWasComplete = Test-TmdbMovieMetadataComplete `
                -Metadata $cachedMetadata
            $cachedMetadata = ConvertTo-NormalizedTmdbMovieMetadata `
                -Metadata $cachedMetadata
            $refreshProperty = $cacheEntry.PSObject.Properties['NeedsRefresh']
            $needsRefresh = if ($refreshProperty) {
                [bool]$refreshProperty.Value
            }
            else {
                -not $metadataWasComplete
            }
            if (-not $metadataWasComplete) {
                $needsRefresh = $true
            }
            if (
                -not $metadataWasComplete -or
                $null -eq $refreshProperty
            ) {
                $fetchedAtUtc = [string](Get-TmdbPropertyValue `
                    -InputObject $cacheEntry `
                    -Name 'FetchedAtUtc' `
                    -DefaultValue ([DateTime]::UtcNow.ToString('o')))
                $TmdbMovieCache[$cacheKey] = New-TmdbCacheEntry `
                    -State Found `
                    -Metadata $cachedMetadata `
                    -FetchedAtUtc $fetchedAtUtc `
                    -NeedsRefresh $needsRefresh
                $script:TmdbCacheModified = $true
            }
        }
        else {
            $needsRefresh = $true
        }

        $cacheDecision = $null
        if ($null -ne $cachedMetadata -and $metadataWasComplete) {
            $cacheDecision = Select-TmdbMatchDecision `
                -Results @([pscustomobject]@{
                    id             = $cachedMetadata.TmdbId
                    title          = $cachedMetadata.Title
                    original_title = $cachedMetadata.OriginalTitle
                    release_date   = $cachedMetadata.ReleaseDate
                    popularity     = 0.0
                }) `
                -Title $Title `
                -Year $Year
            if ($cacheDecision.Status -ne 'Found') {
                $fetchedAtUtc = [string](Get-TmdbPropertyValue `
                    -InputObject $cacheEntry `
                    -Name 'FetchedAtUtc' `
                    -DefaultValue ([DateTime]::UtcNow.ToString('o')))
                $TmdbMovieCache[$cacheKey] = New-TmdbCacheEntry `
                    -State Found `
                    -Metadata $cachedMetadata `
                    -FetchedAtUtc $fetchedAtUtc `
                    -NeedsRefresh $true
                $script:TmdbCacheModified = $true
                return (& $newLookupResult `
                    -Status Ambiguous `
                    -Metadata $null `
                    -Source Cache `
                    -MatchConfidence None `
                    -MatchReason 'tmdb_cache_historique_incompatible' `
                    -ReviewRequired $true)
            }
        }

        if (
            $null -ne $cachedMetadata -and
            -not $needsRefresh
        ) {
            return (& $newLookupResult `
                -Status Found `
                -Metadata $cachedMetadata `
                -Source Cache `
                -MatchConfidence $cacheDecision.Confidence `
                -MatchReason $cacheDecision.Reason)
        }

        if (
            $needsRefresh -and
            $script:TmdbRefetchCount -ge (
                $script:TmdbMaxRefetchPerSession
            )
        ) {
            return (& $newLookupResult `
                -Status NotQueried `
                -Metadata $null `
                -Source Cache `
                -ErrorMessage (
                    'Cache TMDB historique non enrichi ; ' +
                    'limite de relecture atteinte.'
                ) `
                -MatchReason 'tmdb_cache_historique_non_enrichi')
        }

        if (
            $script:TmdbRefetchCount -lt (
                $script:TmdbMaxRefetchPerSession
            )
        ) {
            $script:TmdbRefetchCount++
        }
    }

    $searchQuery = @{
        query = $Title
    }
    if ($Year) {
        $searchQuery.year = $Year
    }

    $searchRequest = Invoke-TmdbRequest -RelativePath 'search/movie' -Query $searchQuery
    if ($searchRequest.Status -ne 'Success') {
        return (& $newLookupResult `
            -Status $searchRequest.Status `
            -Metadata $null `
            -Source Api `
            -ErrorMessage $searchRequest.Error `
            -MatchReason 'tmdb_api_indisponible')
    }

    $searchResults = @($searchRequest.Data.results)
    if ($searchResults.Count -eq 0) {
        $TmdbMovieCache[$cacheKey] = New-TmdbCacheEntry -State NotFound -Metadata $null
        $script:TmdbCacheModified = $true
        return (& $newLookupResult `
            -Status NotFound `
            -Metadata $null `
            -Source Api `
            -MatchReason 'tmdb_aucun_resultat')
    }

    $matchDecision = Select-TmdbMatchDecision `
        -Results $searchResults `
        -Title $Title `
        -Year $Year
    if ($matchDecision.Status -eq 'NotFound') {
        $TmdbMovieCache[$cacheKey] = New-TmdbCacheEntry -State NotFound -Metadata $null
        $script:TmdbCacheModified = $true
        return (& $newLookupResult `
            -Status NotFound `
            -Metadata $null `
            -Source Api `
            -MatchReason $matchDecision.Reason)
    }
    if ($matchDecision.Status -eq 'Ambiguous') {
        if (-not [string]::IsNullOrWhiteSpace($SourceFilePath)) {
            $sourceRuntime = Get-VideoDurationMinutes -Path $SourceFilePath
            $canPrompt = Test-TmdbInteractiveConsole
            if ($null -ne $sourceRuntime -or $canPrompt) {
                $candidateDetails = [System.Collections.Generic.List[object]]::new()
                $menuCandidates = [System.Collections.Generic.List[object]]::new()
                $candidateDetailsById = @{}
                $allDetailsAvailable = $true
                foreach ($candidate in $matchDecision.Candidates) {
                    $candidateRequest = Invoke-TmdbRequest `
                        -RelativePath ("movie/{0}" -f $candidate.id) `
                        -Query @{ append_to_response = 'credits' }
                    if ($candidateRequest.Status -ne 'Success') {
                        $allDetailsAvailable = $false
                        $menuCandidates.Add($candidate)
                        continue
                    }
                    $candidateDetails.Add($candidateRequest.Data)
                    $menuCandidates.Add($candidateRequest.Data)
                    $candidateDetailsById[[string]$candidate.id] = $candidateRequest.Data
                }
                if ($allDetailsAvailable -and $null -ne $sourceRuntime) {
                    $matchedDetails = Select-TmdbRuntimeMatch `
                        -Details $candidateDetails.ToArray() `
                        -RuntimeMinutes $sourceRuntime
                    if ($null -ne $matchedDetails) {
                        $metadata = ConvertTo-TmdbMovieMetadata `
                            -Details $matchedDetails
                        return (& $newLookupResult `
                            -Status Found `
                            -Metadata $metadata `
                            -Source Api `
                            -MatchConfidence High `
                            -MatchReason 'tmdb_duree_distinctive')
                    }
                }
                if ($canPrompt) {
                    $selectedCandidate = Select-TmdbCandidateFromMenu `
                        -Candidates $menuCandidates.ToArray() `
                        -Title $Title `
                        -Year $Year `
                        -SourceFilePath $SourceFilePath `
                        -SourceRuntimeMinutes $(if ($null -ne $sourceRuntime) {
                            $sourceRuntime
                        }
                        else {
                            0.0
                        })
                    if ($null -ne $selectedCandidate) {
                        $selectedId = [string]$selectedCandidate.id
                        $selectedDetails = $null
                        if ($candidateDetailsById.ContainsKey($selectedId)) {
                            $selectedDetails = $candidateDetailsById[$selectedId]
                        }
                        else {
                            $selectedRequest = Invoke-TmdbRequest `
                                -RelativePath ("movie/{0}" -f $selectedId) `
                                -Query @{ append_to_response = 'credits' }
                            if ($selectedRequest.Status -eq 'Success') {
                                $selectedDetails = $selectedRequest.Data
                            }
                        }
                        if ($null -ne $selectedDetails) {
                            $metadata = ConvertTo-TmdbMovieMetadata `
                                -Details $selectedDetails
                            Write-Host "Fiche TMDB choisie : $selectedId" -ForegroundColor Green
                            return (& $newLookupResult `
                                -Status Found `
                                -Metadata $metadata `
                                -Source Api `
                                -MatchConfidence Manual `
                                -MatchReason 'tmdb_choix_interactif')
                        }
                        Write-Warning "Fiche TMDB $selectedId indisponible : film laissé en revue."
                    }
                }
            }
        }
        return (& $newLookupResult `
            -Status Ambiguous `
            -Metadata $null `
            -Source Api `
            -MatchConfidence $matchDecision.Confidence `
            -MatchReason $matchDecision.Reason `
            -ReviewRequired $true)
    }
    $best = $matchDecision.Result

    $detailsRequest = Invoke-TmdbRequest -RelativePath ("movie/{0}" -f $best.id) -Query @{ append_to_response = 'credits' }
    if ($detailsRequest.Status -ne 'Success') {
        return (& $newLookupResult `
            -Status $detailsRequest.Status `
            -Metadata $null `
            -Source Api `
            -ErrorMessage $detailsRequest.Error `
            -MatchReason 'tmdb_api_details_indisponibles')
    }

    $metadata = ConvertTo-TmdbMovieMetadata -Details $detailsRequest.Data
    $TmdbMovieCache[$cacheKey] = New-TmdbCacheEntry -State Found -Metadata $metadata
    $script:TmdbCacheModified = $true
    return (& $newLookupResult `
        -Status Found `
        -Metadata $metadata `
        -Source Api `
        -MatchConfidence $matchDecision.Confidence `
        -MatchReason $matchDecision.Reason)
}

function Get-TmdbMovieMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter()]
        [Nullable[int]]$Year
    )

    return (Get-TmdbMovieLookupResult -Title $Title -Year $Year).Metadata
}

function ConvertTo-TmdbTvMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Details
    )

    $creator = $null
    if ($Details.created_by) {
        $creator = $Details.created_by | Select-Object -First 1 -ExpandProperty name
    }

    return [pscustomobject]@{
        TmdbId           = $Details.id
        Name             = $Details.name
        OriginalName     = $Details.original_name
        FirstAirDate     = $Details.first_air_date
        Year             = $(if ($Details.first_air_date -match '^\d{4}') { [int]$Details.first_air_date.Substring(0, 4) } else { $null })
        Creator          = $creator
        GenreNames       = @($Details.genres | ForEach-Object { $_.name })
        NumberOfSeasons  = $Details.number_of_seasons
        NumberOfEpisodes = $Details.number_of_episodes
    }
}

function Get-TmdbTvLookupResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter()]
        [Nullable[int]]$Year
    )

    $cacheKey = '{0}|{1}' -f (Normalize-Token -Value $Title), $(if ($Year) { $Year } else { '' })
    if ($TmdbTvCache.ContainsKey($cacheKey)) {
        $script:TmdbCacheHitCount++
        $cacheEntry = $TmdbTvCache[$cacheKey]
        if ($cacheEntry.State -eq 'NotFound') {
            return [pscustomobject]@{
                Status   = 'NotFound'
                Metadata = $null
                CacheKey = $cacheKey
                Source   = 'Cache'
                Error    = ''
            }
        }
        return [pscustomobject]@{
            Status   = 'Found'
            Metadata = $cacheEntry.Metadata
            CacheKey = $cacheKey
            Source   = 'Cache'
            Error    = ''
        }
    }

    $searchQuery = @{
        query = $Title
    }
    if ($Year) {
        $searchQuery.first_air_date_year = $Year
    }

    $searchRequest = Invoke-TmdbRequest -RelativePath 'search/tv' -Query $searchQuery
    if ($searchRequest.Status -ne 'Success') {
        return [pscustomobject]@{
            Status   = $searchRequest.Status
            Metadata = $null
            CacheKey = $cacheKey
            Source   = 'Api'
            Error    = $searchRequest.Error
        }
    }

    $searchResults = @($searchRequest.Data.results)
    if ($searchResults.Count -eq 0) {
        $TmdbTvCache[$cacheKey] = New-TmdbCacheEntry -State NotFound -Metadata $null
        $script:TmdbCacheModified = $true
        return [pscustomobject]@{
            Status   = 'NotFound'
            Metadata = $null
            CacheKey = $cacheKey
            Source   = 'Api'
            Error    = ''
        }
    }

    $best = Select-TmdbBestResult -Results $searchResults -Year $Year -DateProperty 'first_air_date'

    if (-not $best) {
        $TmdbTvCache[$cacheKey] = New-TmdbCacheEntry -State NotFound -Metadata $null
        $script:TmdbCacheModified = $true
        return [pscustomobject]@{
            Status   = 'NotFound'
            Metadata = $null
            CacheKey = $cacheKey
            Source   = 'Api'
            Error    = ''
        }
    }

    $detailsRequest = Invoke-TmdbRequest -RelativePath ("tv/{0}" -f $best.id) -Query @{ append_to_response = 'credits' }
    if ($detailsRequest.Status -ne 'Success') {
        return [pscustomobject]@{
            Status   = $detailsRequest.Status
            Metadata = $null
            CacheKey = $cacheKey
            Source   = 'Api'
            Error    = $detailsRequest.Error
        }
    }

    $metadata = ConvertTo-TmdbTvMetadata -Details $detailsRequest.Data
    $TmdbTvCache[$cacheKey] = New-TmdbCacheEntry -State Found -Metadata $metadata
    $script:TmdbCacheModified = $true
    return [pscustomobject]@{
        Status   = 'Found'
        Metadata = $metadata
        CacheKey = $cacheKey
        Source   = 'Api'
        Error    = ''
    }
}

function Get-TmdbTvMetadata {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter()]
        [Nullable[int]]$Year
    )

    return (Get-TmdbTvLookupResult -Title $Title -Year $Year).Metadata
}

function Initialize-TmdbPreFetch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Files
    )

    if (
        [string]::IsNullOrWhiteSpace($TmdbApiKey) -or
        $script:TmdbConnectivityFailure -or
        -not [string]::IsNullOrWhiteSpace(
            $script:TmdbCircuitBreakerReason
        )
    ) {
        return
    }

    $uniqueMovies = @{}
    foreach ($file in $Files) {
        $movie = Get-MovieInfo -File $file
        $cacheKey = '{0}|{1}' -f $movie.TitleKey, $(if ($movie.Year) { $movie.Year } else { '' })
        if (-not $uniqueMovies.ContainsKey($cacheKey)) {
            $uniqueMovies[$cacheKey] = [pscustomobject]@{
                Title = $movie.Title
                Year  = $movie.Year
                Key   = $cacheKey
            }
        }
    }

    $itemsToQuery = @($uniqueMovies.Values | Sort-Object Title, Year)
    if ($itemsToQuery.Count -eq 0) {
        return
    }

    Write-Host "Pre-chargement des metadonnees TMDB pour $($itemsToQuery.Count) film(s)..." -ForegroundColor Cyan
    foreach ($item in $itemsToQuery) {
        if (
            $script:TmdbConnectivityFailure -or
            -not [string]::IsNullOrWhiteSpace(
                $script:TmdbCircuitBreakerReason
            )
        ) {
            break
        }
        $movieLookup = Get-TmdbMovieLookupResult -Title $item.Title -Year $item.Year
        if ($movieLookup.Status -eq 'NotFound') {
            [void](Get-TmdbTvLookupResult -Title $item.Title -Year $item.Year)
        }
    }
}



function Test-SeriesPathPattern {
    param(
        [Parameter(Mandatory)]
        [string]$Text
    )

    $patterns = @(
        '(?i)\bS\d{1,2}E\d{1,2}\b',
        '(?i)\bSaison\s*\d{1,2}\b',
        '(?i)\bSeason\s*\d{1,2}\b',
        '(?i)\bEpisode\s*\d{1,3}\b',
        '(?i)\bEp\.?\s*\d{1,3}\b',
        '(?i)\b\d{1,2}x\d{1,2}\b'
    )

    foreach ($pattern in $patterns) {
        if ($Text -match $pattern) {
            return $true
        }
    }

    return $false
}

function Get-StandardFilmsFolder {
    return '02_films'
}

function Ensure-LibraryStructure {
    param(
        [Parameter(Mandatory)]
        [string]$Root
    )

    foreach ($relativePath in $DefaultStructure) {
        $fullPath = Join-Path -Path $Root -ChildPath $relativePath
        if (-not (Test-Path -LiteralPath $fullPath)) {
            New-Item -ItemType Directory -Path $fullPath -Force | Out-Null
        }
    }
}

function Get-FrenchSagaContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$FrenchMoviesRoot,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$FileAnalyses,
        [Parameter(Mandatory)] [System.Collections.Generic.HashSet[string]]$AllowedExtensions,
        [Parameter(Mandatory)] [int]$MinSagaSize
    )

    $targets = @{}
    $destinations = @{}
    $additionalPlan = [System.Collections.Generic.List[object]]::new()
    $incomingPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $sagaRoot = Join-Path $FrenchMoviesRoot '01_collections\sagas'
    $minimum = [Math]::Max(2, $MinSagaSize)

    function Add-FrenchSagaMovie {
        param([object]$Movie, [object]$Candidate, [AllowNull()][object]$LooseItem)
        $key = Get-SagaFolderMatchKey -Value $Candidate.Label
        if (-not $key) { return }
        if (-not $targets.ContainsKey($key)) {
            $label = Get-CanonicalSagaLabel -Value $Candidate.Label
            if (-not $label) { $label = ConvertTo-SafeFolderName -Value $Candidate.Label }
            $targets[$key] = [pscustomobject]@{
                Folder = Join-Path $sagaRoot $label
                Existing = $false
                Keys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                LooseFiles = [System.Collections.Generic.List[object]]::new()
            }
        }
        [void]$targets[$key].Keys.Add($Movie.DistinctKey)
        if ($null -ne $LooseItem) { $targets[$key].LooseFiles.Add($LooseItem) }
    }

    foreach ($analysis in $FileAnalyses) {
        [void]$incomingPaths.Add($analysis.File.FullName)
        if ($analysis.IsSeries -or $analysis.IsDecadeOverride -or $analysis.ReviewRequired -or
            $analysis.TmdbStatus -ne 'Found' -or -not $analysis.SagaCandidate -or
            (Get-DisneyMovieDecision -TmdbMetadata $analysis.TmdbMetadata).IsDisney) { continue }
        if (-not (Get-FrenchMovieDecision -TmdbMetadata $analysis.TmdbMetadata -TmdbStatus Found `
            -Title $analysis.Movie.Title -SourceFullName $analysis.File.FullName).IsFrench) { continue }
        Add-FrenchSagaMovie -Movie $analysis.Movie -Candidate $analysis.SagaCandidate -LooseItem $null
    }

    # Réutiliser uniquement les correspondances fiables du cache pour les volets déjà triés.
    if (Test-Path -LiteralPath $FrenchMoviesRoot -PathType Container) {
        $sagaLookup = New-ExactLookup -Source $SagaCollections -Kind 'saga'
        foreach ($file in @(Get-ClassifiableFiles -Root $FrenchMoviesRoot -AllowedExtensions $AllowedExtensions `
            -ExcludedFolderNames @('00_a_encoder', 'a_encoder', '06_series', '99_a_trier'))) {
            if ($incomingPaths.Contains($file.FullName)) { continue }
            $movie = Get-MovieInfo -File $file
            if (-not $script:TmdbMovieCache.ContainsKey($movie.DistinctKey)) { continue }
            $cached = $script:TmdbMovieCache[$movie.DistinctKey]
            if ($cached.State -ne 'Found' -or $cached.NeedsRefresh -or
                -not (Test-TmdbMovieMetadataComplete -Metadata $cached.Metadata)) { continue }
            $lookup = Get-TmdbMovieLookupResult -Title $movie.Title -Year $movie.Year
            if ($lookup.Status -ne 'Found' -or $lookup.ReviewRequired -or
                (Get-DisneyMovieDecision -TmdbMetadata $lookup.Metadata).IsDisney -or
                (Test-SeriesPathPattern -Text $file.FullName) -or (Test-DecadeTitleOverride -Movie $movie)) { continue }
            if (-not (Get-FrenchMovieDecision -TmdbMetadata $lookup.Metadata -TmdbStatus Found `
                -Title $movie.Title -SourceFullName $file.FullName).IsFrench) { continue }
            $candidate = Get-SagaCandidate -Movie $movie -SourceFullName $file.FullName `
                -SagaLookup $sagaLookup -TmdbMetadata $lookup.Metadata -LibraryRoot $FrenchMoviesRoot
            if (-not $candidate) { continue }
            Add-FrenchSagaMovie -Movie $movie -Candidate $candidate `
                -LooseItem ([pscustomobject]@{File=$file;Movie=$movie;Lookup=$lookup})
        }
    }

    if ($targets.Count -gt 0 -and (Test-Path -LiteralPath $sagaRoot -PathType Container)) {
        foreach ($directory in Get-ChildItem -LiteralPath $sagaRoot -Directory -Force) {
            if (Test-IsReparsePoint -Item $directory) { continue }
            $key = Get-SagaFolderMatchKey -Value $directory.Name
            if (-not $targets.ContainsKey($key) -or $targets[$key].Existing) { continue }
            $targets[$key].Folder = $directory.FullName
            $targets[$key].Existing = $true
            foreach ($file in @(Get-ClassifiableFiles -Root $directory.FullName -AllowedExtensions $AllowedExtensions `
                -ExcludedFolderNames @('00_a_encoder', 'a_encoder'))) {
                [void]$targets[$key].Keys.Add((Get-MovieInfo -File $file).DistinctKey)
            }
        }
    }

    foreach ($key in $targets.Keys) {
        $target = $targets[$key]
        if (-not $target.Existing -and $target.Keys.Count -lt $minimum) { continue }
        $destinations[$key] = $target.Folder
        foreach ($item in $target.LooseFiles) {
            $destination = Join-Path $target.Folder $item.File.Name
            if ($item.File.FullName -ieq $destination) { continue }
            $additionalPlan.Add([pscustomobject]@{
                Source = $item.File.FullName; Destination = $destination
                RelativeClass = 'films_france'
                Title = $item.Movie.Title; Year = $item.Movie.Year
                TmdbId = $item.Lookup.Metadata.TmdbId; TmdbStatus = $item.Lookup.Status
                TmdbConfidence = $item.Lookup.MatchConfidence; TmdbMatchReason = $item.Lookup.MatchReason
                ReviewRequired = $false; Director = $item.Lookup.Metadata.Director
                TmdbCollection = [System.IO.Path]::GetFileName($target.Folder)
                ClassificationEvidence = 'saga_francaise_films_distincts={0}' -f $target.Keys.Count
                Action = 'move'; Reason = 'saga_francaise_regroupement'
            })
        }
    }
    return [pscustomobject]@{Destinations=$destinations;AdditionalVideoPlan=@($additionalPlan.ToArray())}
}

function Get-AsianSagaContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$AsianMoviesRoot,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$FileAnalyses,
        [Parameter(Mandatory)] [System.Collections.Generic.HashSet[string]]$AllowedExtensions,
        [Parameter(Mandatory)] [int]$MinSagaSize
    )

    $targets = @{}
    $destinations = @{}
    $additionalPlan = [System.Collections.Generic.List[object]]::new()
    $incomingPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $sagaRoot = Join-Path $AsianMoviesRoot '01_collections\sagas'
    $minimum = [Math]::Max(2, $MinSagaSize)

    function Add-AsianSagaMovie {
        param([object]$Movie, [object]$Candidate, [AllowNull()][object]$LooseItem)
        $key = Get-SagaFolderMatchKey -Value $Candidate.Label
        if (-not $key) { return }
        if (-not $targets.ContainsKey($key)) {
            $label = Get-CanonicalSagaLabel -Value $Candidate.Label
            if (-not $label) { $label = ConvertTo-SafeFolderName -Value $Candidate.Label }
            $targets[$key] = [pscustomobject]@{
                Folder = Join-Path $sagaRoot $label
                Existing = $false
                Keys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                LooseFiles = [System.Collections.Generic.List[object]]::new()
            }
        }
        [void]$targets[$key].Keys.Add($Movie.DistinctKey)
        if ($null -ne $LooseItem) { $targets[$key].LooseFiles.Add($LooseItem) }
    }

    foreach ($analysis in $FileAnalyses) {
        [void]$incomingPaths.Add($analysis.File.FullName)
        if ($analysis.IsSeries -or $analysis.IsDecadeOverride -or $analysis.ReviewRequired -or
            $analysis.TmdbStatus -ne 'Found' -or -not $analysis.SagaCandidate -or
            (Get-DisneyMovieDecision -TmdbMetadata $analysis.TmdbMetadata).IsDisney) { continue }
        if (-not (Get-AsianMovieDecision -TmdbMetadata $analysis.TmdbMetadata).IsAsian -or (Get-FrenchMovieDecision -TmdbMetadata $analysis.TmdbMetadata -TmdbStatus Found `
            -Title $analysis.Movie.Title -SourceFullName $analysis.File.FullName).IsFrench) { continue }
        Add-AsianSagaMovie -Movie $analysis.Movie -Candidate $analysis.SagaCandidate -LooseItem $null
    }

    # Réutiliser uniquement les correspondances fiables du cache pour les volets déjà triés.
    if (Test-Path -LiteralPath $AsianMoviesRoot -PathType Container) {
        $sagaLookup = New-ExactLookup -Source $SagaCollections -Kind 'saga'
        foreach ($file in @(Get-ClassifiableFiles -Root $AsianMoviesRoot -AllowedExtensions $AllowedExtensions `
            -ExcludedFolderNames @('00_a_encoder', 'a_encoder', '06_series', '99_a_trier'))) {
            if ($incomingPaths.Contains($file.FullName)) { continue }
            $movie = Get-MovieInfo -File $file
            if (-not $script:TmdbMovieCache.ContainsKey($movie.DistinctKey)) { continue }
            $cached = $script:TmdbMovieCache[$movie.DistinctKey]
            if ($cached.State -ne 'Found' -or $cached.NeedsRefresh -or
                -not (Test-TmdbMovieMetadataComplete -Metadata $cached.Metadata)) { continue }
            $lookup = Get-TmdbMovieLookupResult -Title $movie.Title -Year $movie.Year
            if ($lookup.Status -ne 'Found' -or $lookup.ReviewRequired -or
                (Get-DisneyMovieDecision -TmdbMetadata $lookup.Metadata).IsDisney -or
                (Test-SeriesPathPattern -Text $file.FullName) -or (Test-DecadeTitleOverride -Movie $movie)) { continue }
            if (-not (Get-AsianMovieDecision -TmdbMetadata $lookup.Metadata).IsAsian -or (Get-FrenchMovieDecision -TmdbMetadata $lookup.Metadata -TmdbStatus Found `
                -Title $movie.Title -SourceFullName $file.FullName).IsFrench) { continue }
            $candidate = Get-SagaCandidate -Movie $movie -SourceFullName $file.FullName `
                -SagaLookup $sagaLookup -TmdbMetadata $lookup.Metadata -LibraryRoot $AsianMoviesRoot
            if (-not $candidate) { continue }
            Add-AsianSagaMovie -Movie $movie -Candidate $candidate `
                -LooseItem ([pscustomobject]@{File=$file;Movie=$movie;Lookup=$lookup})
        }
    }

    if ($targets.Count -gt 0 -and (Test-Path -LiteralPath $sagaRoot -PathType Container)) {
        foreach ($directory in Get-ChildItem -LiteralPath $sagaRoot -Directory -Force) {
            if (Test-IsReparsePoint -Item $directory) { continue }
            $key = Get-SagaFolderMatchKey -Value $directory.Name
            if (-not $targets.ContainsKey($key) -or $targets[$key].Existing) { continue }
            $targets[$key].Folder = $directory.FullName
            $targets[$key].Existing = $true
            foreach ($file in @(Get-ClassifiableFiles -Root $directory.FullName -AllowedExtensions $AllowedExtensions `
                -ExcludedFolderNames @('00_a_encoder', 'a_encoder'))) {
                [void]$targets[$key].Keys.Add((Get-MovieInfo -File $file).DistinctKey)
            }
        }
    }

    foreach ($key in $targets.Keys) {
        $target = $targets[$key]
        if (-not $target.Existing -and $target.Keys.Count -lt $minimum) { continue }
        $destinations[$key] = $target.Folder
        foreach ($item in $target.LooseFiles) {
            $destination = Join-Path $target.Folder $item.File.Name
            if ($item.File.FullName -ieq $destination) { continue }
            $additionalPlan.Add([pscustomobject]@{
                Source = $item.File.FullName; Destination = $destination
                RelativeClass = 'films_asie'
                Title = $item.Movie.Title; Year = $item.Movie.Year
                TmdbId = $item.Lookup.Metadata.TmdbId; TmdbStatus = $item.Lookup.Status
                TmdbConfidence = $item.Lookup.MatchConfidence; TmdbMatchReason = $item.Lookup.MatchReason
                ReviewRequired = $false; Director = $item.Lookup.Metadata.Director
                TmdbCollection = [System.IO.Path]::GetFileName($target.Folder)
                ClassificationEvidence = 'saga_asiatique_films_distincts={0}' -f $target.Keys.Count
                Action = 'move'; Reason = 'saga_asiatique_regroupement'
            })
        }
    }
    return [pscustomobject]@{Destinations=$destinations;AdditionalVideoPlan=@($additionalPlan.ToArray())}
}

function Get-Classification {
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Movie,

        [Parameter(Mandatory)]
        [string]$SourceFullName,

        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [Parameter(Mandatory)]
        [hashtable]$DirectorLookup,

        [Parameter(Mandatory)]
        [hashtable]$EffectiveSagaMovieKeyIndex,

        [Parameter(Mandatory)]
        [hashtable]$UniverseLookup,

        [Parameter()]
        [pscustomobject]$SagaCandidate,

        [Parameter()]
        [pscustomobject]$TmdbMetadata,

        [Parameter()]
        [pscustomobject]$TmdbTvMetadata,

        [Parameter()]
        [ValidateSet('Found', 'Ambiguous', 'NotFound', 'Unavailable', 'RateLimited', 'Unauthorized', 'NoApiKey', 'NotQueried')]
        [string]$TmdbStatus = 'NotQueried',

        [Parameter(Mandatory)]
        [string]$FrenchMoviesRoot,

        [Parameter()]
        [hashtable]$AsianSagaDestinations = @{},

        [Parameter()]
        [hashtable]$FrenchSagaDestinations = @{},

        # Index dynamique des realisateurs (director → HashSet[keys]) — construit depuis toute la bibliotheque
        [Parameter()]
        [hashtable]$EffectiveDirectorIndex = @{},

        # Seuil minimum de films pour qu'une saga soit effective
        [Parameter()]
        [int]$MinSagaSize = 2,

        # Seuil minimum de films pour qu'un dossier realisateur soit cree dynamiquement
        [Parameter()]
        [int]$MinDirectorSize = 8
    )

    $sourceText = Normalize-Token -Value $SourceFullName
    $singletonSagaLabel = ''

    if ($TmdbStatus -eq 'Ambiguous') {
        return [pscustomobject]@{
            RelativeFolder = '99_a_trier'
            Reason         = 'tmdb_correspondance_ambigue'
        }
    }

    if ((Test-SeriesPathPattern -Text $SourceFullName) -or $TmdbTvMetadata) {
        return [pscustomobject]@{
            RelativeFolder = '06_series'
            Reason         = $(if ($TmdbTvMetadata) { 'serie_tmdb' } else { 'serie_detectee_par_nom' })
        }
    }

    $disneyDecision = Get-DisneyMovieDecision -TmdbMetadata $TmdbMetadata
    if ($disneyDecision.IsDisney) {
        return [pscustomobject]@{
            RelativeFolder = 'Disney_films'
            DestinationFolder = (Resolve-DisneyMoviesRoot -LibraryRoot $LibraryRoot)
            Reason = $disneyDecision.Reason
            ClassificationEvidence = $disneyDecision.Evidence
        }
    }

    $frenchDecision = Get-FrenchMovieDecision `
        -TmdbMetadata $TmdbMetadata `
        -TmdbStatus $TmdbStatus `
        -Title $Movie.Title `
        -SourceFullName $SourceFullName
    if ($frenchDecision.IsFrench) {
        if ($SagaCandidate) {
            $frenchSagaKey = Get-SagaFolderMatchKey -Value $SagaCandidate.Label
            if ($FrenchSagaDestinations.ContainsKey($frenchSagaKey)) {
                return [pscustomobject]@{
                    RelativeFolder = 'films_france'
                    DestinationFolder = $FrenchSagaDestinations[$frenchSagaKey]
                    Reason = 'saga_francaise:{0}' -f $SagaCandidate.Label
                    ClassificationEvidence = $frenchDecision.Evidence
                }
            }
        }
        return [pscustomobject]@{
            RelativeFolder       = 'films_france'
            DestinationFolder    = $FrenchMoviesRoot
            Reason               = $frenchDecision.Reason
            ClassificationEvidence = $frenchDecision.Evidence
        }
    }

    $asianDecision = Get-AsianMovieDecision -TmdbMetadata $TmdbMetadata
    if ($asianDecision.IsAsian) {
        if ($SagaCandidate) {
            $asianSagaKey = Get-SagaFolderMatchKey -Value $SagaCandidate.Label
            if ($AsianSagaDestinations.ContainsKey($asianSagaKey)) {
                return [pscustomobject]@{
                    RelativeFolder = 'films_asie'
                    DestinationFolder = $AsianSagaDestinations[$asianSagaKey]
                    Reason = 'saga_asiatique:{0}' -f $SagaCandidate.Label
                    ClassificationEvidence = $asianDecision.Evidence
                }
            }
        }
        return [pscustomobject]@{
            RelativeFolder = 'films_asie'
            DestinationFolder = (Resolve-AsianMoviesRoot -LibraryRoot $LibraryRoot)
            Reason = $asianDecision.Reason
            ClassificationEvidence = $asianDecision.Evidence
        }
    }

    if (Test-DecadeTitleOverride -Movie $Movie) {
        return [pscustomobject]@{
            RelativeFolder = (Get-StandardFilmsFolder)
            Reason         = 'classement_films_force'
        }
    }

    if ($SagaCandidate) {
        $canonicalSagaLabel = Get-CanonicalSagaLabel -Value $SagaCandidate.Label
        if (-not $canonicalSagaLabel) {
            $canonicalSagaLabel = ConvertTo-SafeFolderName -Value $SagaCandidate.Label
        }
        $existingSagaFolder = Join-Path $LibraryRoot "01_collections\sagas\$canonicalSagaLabel"
        if ((Test-SagaIsEffective -SagaMovieKeyIndex $EffectiveSagaMovieKeyIndex -SagaLabel $SagaCandidate.Label -MinSize $MinSagaSize) -or
            (Test-Path -LiteralPath $existingSagaFolder -PathType Container)) {

            return [pscustomobject]@{
                RelativeFolder = ('01_collections\sagas\{0}' -f $canonicalSagaLabel)
                Reason         = $SagaCandidate.Reason
            }
        }

        $singletonSagaLabel = $SagaCandidate.Label
    }

    if ($DirectorLookup.ContainsKey($Movie.TitleKey)) {
        $match = $DirectorLookup[$Movie.TitleKey]
        return [pscustomobject]@{
            RelativeFolder = ('01_collections\realisateurs\{0}' -f $match.Group)
            Reason         = $(if ($singletonSagaLabel) { 'realisateur_apres_saga_singleton:{0}' -f $match.Group } else { 'realisateur:{0}' -f $match.Group })
        }
    }

    $pathDirectorHint = Get-DirectorHintFromPath -SourceFullName $SourceFullName
    if ($pathDirectorHint) {
        return [pscustomobject]@{
            RelativeFolder = ('01_collections\realisateurs\{0}' -f $pathDirectorHint)
            Reason         = $(if ($singletonSagaLabel) { 'realisateur_apres_saga_singleton:{0}' -f $pathDirectorHint } else { 'realisateur_path:{0}' -f $pathDirectorHint })
        }
    }

    if ($UniverseLookup.ContainsKey($Movie.TitleKey)) {
        $match = $UniverseLookup[$Movie.TitleKey]
        return [pscustomobject]@{
            RelativeFolder = ('01_collections\univers\{0}' -f $match.Group)
            Reason         = ('univers:{0}' -f $match.Group)
        }
    }

    if ($TmdbMetadata -and $TmdbMetadata.Director) {
        $dirName = $TmdbMetadata.Director
        $isEligible = ($TrackedDirectors -contains $dirName) -or
                      (Test-DirectorIsEffective -DirectorIndex $EffectiveDirectorIndex -DirectorName $dirName -MinSize $MinDirectorSize) -or
                      (Test-DirectorFolderExists -LibraryRoot $LibraryRoot -DirectorName $dirName)
        if ($isEligible) {
            $safeDirName = ConvertTo-SafeFolderName -Value $dirName
            return [pscustomobject]@{
                RelativeFolder = ('01_collections\realisateurs\{0}' -f $safeDirName)
                Reason         = $(if ($singletonSagaLabel) { 'realisateur_apres_saga_singleton:{0}' -f $dirName } else { 'realisateur_tmdb:{0}' -f $dirName })
            }
        }
    }

    if ($AnimationTitleHints -contains $Movie.Title -or (Test-PathContainsHint -Text $sourceText -Hints $AnimationPathHints)) {
        return [pscustomobject]@{
            RelativeFolder = '03_animation'
            Reason         = 'animation'
        }
    }

    if ($TmdbMetadata -and ($TmdbMetadata.GenreNames -contains 'Animation')) {
        return [pscustomobject]@{
            RelativeFolder = '03_animation'
            Reason         = 'animation_tmdb'
        }
    }

    if (Test-PathContainsHint -Text $sourceText -Hints $DocumentaryPathHints) {
        return [pscustomobject]@{
            RelativeFolder = '04_documentaires'
            Reason         = 'documentaire'
        }
    }

    if ($TmdbMetadata -and (($TmdbMetadata.GenreNames -contains 'Documentaire') -or ($TmdbMetadata.GenreNames -contains 'Documentary'))) {
        return [pscustomobject]@{
            RelativeFolder = '04_documentaires'
            Reason         = 'documentaire_tmdb'
        }
    }

    if (Test-PathContainsHint -Text $sourceText -Hints $ConcertPathHints) {
        return [pscustomobject]@{
            RelativeFolder = '05_concerts_captations'
            Reason         = 'concert_ou_captation'
        }
    }

    return [pscustomobject]@{
        RelativeFolder = (Get-StandardFilmsFolder)
        Reason         = $(if ($singletonSagaLabel) { 'classement_films_apres_saga_singleton' } else { 'classement_films' })
    }
}

function Test-IsInsideManagedFolders {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,

        [Parameter(Mandatory)]
        [string]$Root
    )

    $normalizedRoot = Resolve-FullPath -Path $Root

    foreach ($folder in $ManagedFolders) {
        $managedPath = Join-Path -Path $normalizedRoot -ChildPath $folder
        if (Test-PathWithinRoot -Path $FilePath -Root $managedPath) {
            return $true
        }
    }

    return $false
}

function Test-IsUnderRootChild {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,

        [Parameter(Mandatory)]
        [string]$Root,

        [Parameter(Mandatory)]
        [string]$ChildName
    )

    $childPath = Join-Path -Path (Resolve-FullPath -Path $Root) -ChildPath $ChildName
    return Test-PathWithinRoot -Path $FilePath -Root $childPath
}

function Test-IsUnderLegacyFilmSubfolder {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,

        [Parameter(Mandatory)]
        [string]$Root
    )

    foreach ($legacyFolder in $LegacyFilmSubfolders) {
        if (Test-IsUnderRootChild -FilePath $FilePath -Root $Root -ChildName ("02_films\{0}" -f $legacyFolder)) {
            return $true
        }
    }

    return $false
}

function Get-RelativeParentPath {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,

        [Parameter(Mandatory)]
        [string]$Root
    )

    $fullFilePath = Resolve-FullPath -Path $FilePath
    $fullRoot = Resolve-FullPath -Path $Root
    $parentPath = Split-Path -Path $fullFilePath -Parent

    if ($parentPath.Equals($fullRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        return ''
    }

    $rootWithSeparator = $fullRoot.TrimEnd('\') + '\'
    if ($parentPath.StartsWith($rootWithSeparator, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $parentPath.Substring($rootWithSeparator.Length)
    }

    return ''
}

function Get-ClassifiableFiles {
    param(
        [Parameter(Mandatory)]
        [string]$Root,

        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$AllowedExtensions,

        [Parameter(Mandatory)]
        [string[]]$ExcludedFolderNames
    )

    $pending = [System.Collections.Generic.Stack[string]]::new()
    $resolvedRoot = Resolve-FullPath -Path $Root
    $rootItem = Get-Item -LiteralPath $resolvedRoot -Force
    if (Test-IsReparsePoint -Item $rootItem) {
        throw "La racine de scan est un point de réanalyse et ne sera pas parcourue : $Root"
    }
    $pending.Push($resolvedRoot)

    while ($pending.Count -gt 0) {
        $currentPath = $pending.Pop()

        foreach ($entry in Get-ChildItem -LiteralPath $currentPath -Force) {
            if ($entry.PSIsContainer) {
                if ((Test-IsReparsePoint -Item $entry) -or
                    ($ExcludedFolderNames -contains $entry.Name)) {
                    continue
                }

                $pending.Push($entry.FullName)
                continue
            }

            if ($AllowedExtensions.Contains($entry.Extension)) {
                $entry
            }
        }
    }
}

function Get-AncestorDirectoriesUntilRoot {
    param(
        [Parameter(Mandatory)]
        [string]$StartPath,

        [Parameter(Mandatory)]
        [string]$StopRoot
    )

    $directories = New-Object System.Collections.Generic.List[string]
    $currentPath = Resolve-CanonicalPath -Path $StartPath
    $resolvedStopRoot = Resolve-CanonicalPath -Path $StopRoot
    while ($currentPath -and
        (Test-PathWithinRoot -Path $currentPath -Root $resolvedStopRoot)) {
        $directories.Add($currentPath)
        $currentPath = Split-Path -Path $currentPath -Parent
    }

    return $directories
}

function Test-IsDirectoryEmpty {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return $false
    }

    return $null -eq (Get-ChildItem -LiteralPath $Path -Force | Select-Object -First 1)
}

function New-MoveExecutionRecord {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('classement', 'fusion_saga', 'fusion_realisateur', 'consolidation_saga')]
        [string]$Phase,

        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination
    )

    return [pscustomobject]@{
        Phase       = $Phase
        Source      = $Source
        Destination = $Destination
    }
}

function Write-MoveExecutionDetails {
    param(
        [Parameter(Mandatory)]
        [string]$Title,

        [Parameter(Mandatory)]
        [System.Collections.IEnumerable]$Entries
    )

    $items = @($Entries)
    if ($items.Count -eq 0) {
        return $false
    }

    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan
    foreach ($item in $items) {
        Write-Host ('  {0} -> {1}' -f $item.Source, $item.Destination)
    }

    return $true
}

function Test-SafeCleanupDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Directory,

        [Parameter(Mandatory)]
        [string]$StopRoot
    )

    try {
        $fullStopRoot = Resolve-FullPath -Path $StopRoot
        $logicalStopRootItem = Get-Item `
            -LiteralPath $fullStopRoot `
            -Force `
            -ErrorAction Stop
        if (Test-IsReparsePoint -Item $logicalStopRootItem) {
            return $false
        }

        $resolvedStopRoot = Resolve-CanonicalPath -Path $fullStopRoot
        $resolvedDirectory = Resolve-CanonicalPath -Path $Directory
        if (-not (Test-Path -LiteralPath $resolvedStopRoot -PathType Container)) {
            return $false
        }
        if (-not (
            Test-PathWithinRoot `
                -Path $resolvedDirectory `
                -Root $resolvedStopRoot
        )) {
            return $false
        }
        if ($resolvedDirectory.Equals(
            $resolvedStopRoot,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            return $false
        }

        $relativeDirectory = [System.IO.Path]::GetRelativePath(
            $resolvedStopRoot,
            $resolvedDirectory
        )
        $segments = $relativeDirectory.Split(
            [char[]]@(
                [System.IO.Path]::DirectorySeparatorChar,
                [System.IO.Path]::AltDirectorySeparatorChar
            ),
            [System.StringSplitOptions]::RemoveEmptyEntries
        )
        $currentPath = $resolvedStopRoot
        foreach ($segment in $segments) {
            $currentPath = Join-Path $currentPath $segment
            if (-not (Test-Path -LiteralPath $currentPath -PathType Container)) {
                return $false
            }

            $currentItem = Get-Item `
                -LiteralPath $currentPath `
                -Force `
                -ErrorAction Stop
            if (Test-IsReparsePoint -Item $currentItem) {
                return $false
            }
        }

        return $true
    }
    catch {
        return $false
    }
}

function Invoke-EmptyDirectoryCleanup {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.HashSet[string]]$CandidateDirectories,

        [Parameter(Mandatory)]
        [string]$StopRoot
    )

    $deleteAll = $false
    $deletedCount = 0
    $processedDirectories = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $logicalStopRoot = (Resolve-FullPath -Path $StopRoot).TrimEnd('\', '/')

    $directories = @(foreach ($candidateDirectory in $CandidateDirectories) {
            try {
                Resolve-CanonicalPath -Path $candidateDirectory
            }
            catch {
                continue
            }
        }) | Sort-Object { $_.Length } -Descending
    foreach ($directory in $directories) {
        if (-not $processedDirectories.Add($directory)) {
            continue
        }

        $resolvedStopRoot = Resolve-CanonicalPath -Path $logicalStopRoot
        $resolvedDirectory = Resolve-CanonicalPath -Path $directory
        if (-not (
            Test-PathWithinRoot `
                -Path $resolvedDirectory `
                -Root $resolvedStopRoot
        )) {
            continue
        }
        if ($resolvedDirectory.Equals(
            $resolvedStopRoot,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            continue
        }
        if (-not (
            Test-SafeCleanupDirectory `
                -Directory $resolvedDirectory `
                -StopRoot $logicalStopRoot
        )) {
            continue
        }
        if (-not (Test-IsDirectoryEmpty -Path $directory)) {
            continue
        }
        if (-not $PSCmdlet.ShouldProcess(
            $resolvedDirectory,
            'Remove empty directory'
        )) {
            continue
        }

        $shouldDelete = $deleteAll
        if (-not $deleteAll) {
            while ($true) {
                $answerHandled = $false
                $answer = Read-Host ("Supprimer le dossier vide '{0}' ? [O]ui/[N]on/[T]ous/[S]top" -f $directory)
                $normalizedAnswer = if ($null -eq $answer) { '' } else { $answer.Trim() }
                switch -Regex ($normalizedAnswer) {
                    '^(?i)o(ui)?$' {
                        $shouldDelete = $true
                        $answerHandled = $true
                    }
                    '^(?i)n(on)?$|^$' {
                        $shouldDelete = $false
                        $answerHandled = $true
                    }
                    '^(?i)t(ous)?$' {
                        $shouldDelete = $true
                        $deleteAll = $true
                        $answerHandled = $true
                    }
                    '^(?i)s(top)?$' {
                        return $deletedCount
                    }
                    default {
                        Write-Host 'Reponse attendue: O, N, T ou S.' -ForegroundColor Yellow
                    }
                }

                if ($answerHandled) {
                    break
                }
            }
        }

        if (-not $shouldDelete) {
            continue
        }

        $cleanupLocks = @()
        $deleteMarked = $false
        try {
            $cleanupLockPaths = @(
                Get-DirectoryLockChain `
                    -Root $resolvedStopRoot `
                    -ParentPath $resolvedDirectory
            )
            $cleanupLocks = @(
                Open-DirectoryMutationLock `
                    -DirectoryPath $cleanupLockPaths
            )
            if (-not (
                $cleanupLocks.Count -gt 0
            )) {
                continue
            }
            $candidateHandle = $cleanupLocks[$cleanupLocks.Count - 1]
            Assert-DirectoryHandleSafety -Handle $candidateHandle
            if (-not (
                Test-SafeCleanupDirectory `
                    -Directory $resolvedDirectory `
                    -StopRoot $resolvedStopRoot
            )) {
                continue
            }
            if (-not (Test-IsDirectoryEmpty -Path $resolvedDirectory)) {
                continue
            }
            if (-not (Test-DirectoryHandleEmpty -Handle $candidateHandle)) {
                continue
            }

            Set-FileDispositionByHandle -Handle $candidateHandle
            $deleteMarked = $true
        }
        catch {
            Write-Verbose (
                "Nettoyage ignoré après échec du verrouillage ou de la " +
                "revérification : $($_.Exception.Message)"
            )
        }
        finally {
            Close-DirectoryMutationLock -Handle $cleanupLocks
        }
        if (
            $deleteMarked -and
            -not (Test-Path -LiteralPath $resolvedDirectory)
        ) {
            $deletedCount++
        }
    }

    return $deletedCount
}

function Move-MergeDirectoryContent {
    param(
        [Parameter(Mandatory)]
        [string]$SourceDirectory,

        [Parameter(Mandatory)]
        [string]$DestinationDirectory,

        [Parameter()]
        [System.Collections.Generic.List[object]]$MoveLog
    )

    $movedItems = 0
    $skippedItems = 0
    if ($null -eq $MoveLog) {
        $MoveLog = [System.Collections.Generic.List[object]]::new()
    }

    if (-not (Test-Path -LiteralPath $DestinationDirectory)) {
        New-Item -ItemType Directory -Path $DestinationDirectory -Force | Out-Null
    }

    $items = Get-ChildItem -LiteralPath $SourceDirectory -Force
    foreach ($item in $items) {
        $destinationPath = Join-Path -Path $DestinationDirectory -ChildPath $item.Name

        if ($item.PSIsContainer) {
            if (Test-Path -LiteralPath $destinationPath -PathType Container) {
                $childResult = Move-MergeDirectoryContent -SourceDirectory $item.FullName -DestinationDirectory $destinationPath -MoveLog $MoveLog
                $movedItems += $childResult.Moved
                $skippedItems += $childResult.Skipped

                if (Test-IsDirectoryEmpty -Path $item.FullName) {
                    Remove-Item -LiteralPath $item.FullName -Force
                }
            }
            elseif (Test-Path -LiteralPath $destinationPath) {
                $skippedItems++
            }
            else {
                Move-Item -LiteralPath $item.FullName -Destination $destinationPath
                [void]$MoveLog.Add((New-MoveExecutionRecord -Phase 'fusion_saga' -Source $item.FullName -Destination $destinationPath))
                $movedItems++
            }
            continue
        }

        if (Test-Path -LiteralPath $destinationPath) {
            $skippedItems++
            continue
        }

        Move-Item -LiteralPath $item.FullName -Destination $destinationPath
        [void]$MoveLog.Add((New-MoveExecutionRecord -Phase 'fusion_saga' -Source $item.FullName -Destination $destinationPath))
        $movedItems++
    }

    return [pscustomobject]@{
        Moved   = $movedItems
        Skipped = $skippedItems
        Moves   = $MoveLog
    }
}

function Invoke-SagaDirectoryMerge {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [string]$LibraryRoot
    )

    $sagaRoot = Join-Path -Path $LibraryRoot -ChildPath '01_collections\sagas'
    if (-not (Test-Path -LiteralPath $sagaRoot -PathType Container)) {
        return [pscustomobject]@{
            MergedDirectories = 0
            MovedItems        = 0
            SkippedItems      = 0
            Moves             = [System.Collections.Generic.List[object]]::new()
        }
    }

    $mergedDirectories = 0
    $movedItems = 0
    $skippedItems = 0
    $moveLog = [System.Collections.Generic.List[object]]::new()

    $directories = Get-ChildItem -LiteralPath $sagaRoot -Directory -Force
    foreach ($directory in $directories) {
        $canonicalLabel = Get-SagaDirectoryCanonicalLabel -Directory $directory
        if (-not $canonicalLabel) {
            continue
        }

        if ($directory.Name.Equals($canonicalLabel, [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }

        $canonicalPath = Join-Path -Path $sagaRoot -ChildPath $canonicalLabel
        if ($PSCmdlet.ShouldProcess($directory.FullName, "Merge saga folder into $canonicalPath")) {
            $result = Move-MergeDirectoryContent -SourceDirectory $directory.FullName -DestinationDirectory $canonicalPath -MoveLog $moveLog
            $movedItems += $result.Moved
            $skippedItems += $result.Skipped

            if (Test-IsDirectoryEmpty -Path $directory.FullName) {
                Remove-Item -LiteralPath $directory.FullName -Force
                $mergedDirectories++
            }
        }
    }

    return [pscustomobject]@{
        MergedDirectories = $mergedDirectories
        MovedItems        = $movedItems
        SkippedItems      = $skippedItems
        Moves             = $moveLog
    }
}

if ($MyInvocation.InvocationName -eq '.') {
    return
}

$applyParameterWasBound = $PSBoundParameters.ContainsKey('Apply')
$script:CurrentPhase = 'initialization'
$script:FinalExitCode = 0
$script:ApplyFailureExitCode = 0
$reportSet = $null

try {
    & {
Assert-PlatformPrerequisite

if ([string]::Equals(
        $script:TmdbCachePath,
        $script:LibraryIndexCachePath,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
    throw (
        'TmdbCachePath et LibraryIndexCachePath doivent désigner ' +
        'des fichiers distincts.'
    )
}

if ($ConfigureTmdbKey) {
    $script:CurrentPhase = 'secret_configuration'
    $secureKey = $null
    try {
        $secureKey = Read-Host 'Clé API TMDB' -AsSecureString
        $secretStored = Set-TmdbApiKeySecret `
            -SecureApiKey $secureKey `
            -PassThru
        if ($secretStored) {
            Write-Information `
                'Clé TMDB chiffrée enregistrée pour le compte Windows courant.' `
                -InformationAction Continue
        }
        else {
            Write-Information `
                'Aucune modification du secret TMDB.' `
                -InformationAction Continue
        }
    }
    finally {
        if ($null -ne $secureKey) {
            $secureKey.Dispose()
        }
    }
    return
}

$script:CurrentPhase = 'secret_loading'
$script:TmdbApiKeyResolved = Resolve-TmdbApiKey `
    -ExplicitKey $TmdbApiKey
$TmdbApiKey = $script:TmdbApiKeyResolved
$script:CurrentPhase = 'planning'

if (-not $ScanRoot) {
    $ScanRoot = Join-Path -Path $LibraryRoot -ChildPath '99_a_trier'
}

$LibraryRoot = Resolve-FullPath -Path $LibraryRoot
$ScanRoot = Resolve-FullPath -Path $ScanRoot
$FrenchMoviesRoot = Resolve-FrenchMoviesRoot -LibraryRoot $LibraryRoot
$AsianMoviesRoot = Resolve-AsianMoviesRoot -LibraryRoot $LibraryRoot
$DisneyMoviesRoot = Resolve-DisneyMoviesRoot -LibraryRoot $LibraryRoot

# Déterminer le mode effectif avant tout précontrôle dépendant de Apply.
if (-not $applyParameterWasBound) {
    Write-Host ''
    Write-Host '=====================================================' -ForegroundColor Cyan
    Write-Host '                CLASSEMENT FILMS' -ForegroundColor Cyan
    Write-Host '=====================================================' -ForegroundColor Cyan
    Write-Host ''
    Write-Host 'Mode d''execution :'
    Write-Host '  [S] Simulation (Par defaut) : Analyse et genere un plan sans deplacer de fichiers'
    Write-Host '  [A] Application             : Deplace reellement les fichiers'
    Write-Host ''
    $modeChoice = Read-Host -Prompt 'Choisissez le mode (S/A)'
    if ($modeChoice -match '^a') {
        $Apply = $true
    }
    Write-Host ''
}

$script:CurrentPhase = 'initialization'
Assert-DirectoryAccess -Path $ScanRoot -Access Read
if ($Apply -or $CreateStructure) {
    Assert-DirectoryAccess -Path $LibraryRoot -Access Write
    if (-not (Test-Path -LiteralPath $FrenchMoviesRoot -PathType Container)) {
        New-Item `
            -ItemType Directory `
            -Path $FrenchMoviesRoot `
            -ErrorAction Stop `
            -WhatIf:$false |
            Out-Null
    }
    Assert-DirectoryAccess -Path $FrenchMoviesRoot -Access Write
    if (-not (Test-Path -LiteralPath $AsianMoviesRoot -PathType Container)) {
        New-Item `
            -ItemType Directory `
            -Path $AsianMoviesRoot `
            -ErrorAction Stop `
            -WhatIf:$false |
            Out-Null
    }
    Assert-DirectoryAccess -Path $AsianMoviesRoot -Access Write
    if (-not (Test-Path -LiteralPath $DisneyMoviesRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $DisneyMoviesRoot -ErrorAction Stop -WhatIf:$false | Out-Null
    }
    Assert-DirectoryAccess -Path $DisneyMoviesRoot -Access Write
}

if (-not (Test-Path -LiteralPath $ScanRoot)) {
    throw ("Le dossier a scanner est introuvable: {0}" -f $ScanRoot)
}

$effectiveDirectorCollections = Get-DirectorCollectionsWithoutSagaTitles -Directors $DirectorCollections -Sagas $SagaCollections
$directorLookup = New-ExactLookup -Source $effectiveDirectorCollections -Kind 'realisateur'
$sagaLookup = New-ExactLookup -Source $SagaCollections -Kind 'saga'
$universeLookup = New-ExactLookup -Source $UniverseCollections -Kind 'univers'

if ($CreateStructure -or $Apply) {
    Ensure-LibraryStructure -Root $LibraryRoot
}

$allowedExtensions = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($extension in $Extensions) {
    if (-not $extension.StartsWith('.')) {
        [void]$allowedExtensions.Add(".{0}" -f $extension)
    }
    else {
        [void]$allowedExtensions.Add($extension)
    }
}

# Chargement du cache TMDB persistant
Load-TmdbCache
Initialize-TmdbSagaListIndex -ConfigurationPath $TmdbSagaListsPath `
    -CachePath (Join-Path (Split-Path $script:TmdbCachePath -Parent) 'sagas_tmdb_lists_cache.json') `
    -LibraryRoot $LibraryRoot
if ($script:TmdbSagaListPolicySignature) {
    $script:LibraryIndexSelectionPolicyVersion += '-lists-' + $script:TmdbSagaListPolicySignature
}

$excludedScanFolders = @('00_a_encoder', 'a_encoder')
$script:CurrentPhase = 'planning'
$files = @(
    Get-ClassifiableFiles `
        -Root $ScanRoot `
        -AllowedExtensions $allowedExtensions `
        -ExcludedFolderNames $excludedScanFolders
)

# Determiner si un fichier necessite une (re)classification
# Centralise la logique utilisee a la fois pour le pre-fetch TMDB et la boucle principale
function Test-NeedsReclassification {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,

        [Parameter(Mandatory)]
        [bool]$AlreadyManaged,

        [Parameter(Mandatory)]
        [string]$LibraryRoot,

        [switch]$FullLibraryScan
    )

    if (-not $AlreadyManaged) {
        return $true
    }

    if ($FullLibraryScan -and -not (Test-SeriesPathPattern -Text $FilePath)) {
        return $true
    }

    if (Test-IsUnderRootChild -FilePath $FilePath -Root $LibraryRoot -ChildName '99_a_trier') {
        return $true
    }

    if (Test-IsUnderLegacyFilmSubfolder -FilePath $FilePath -Root $LibraryRoot) {
        return $true
    }

    if (Test-IsUnderRootChild -FilePath $FilePath -Root $LibraryRoot -ChildName '01_collections\sagas') {
        return $true
    }

    return $false
}

# Filtrer les fichiers qui ont reellement besoin d'une analyse TMDB (nouveaux ou a reclasser)
$filesToAnalyze = @()
if ($files) {
    $filesToAnalyze = @(foreach ($file in $files) {
        $alreadyManaged = Test-IsInsideManagedFolders -FilePath $file.FullName -Root $LibraryRoot
        if (Test-NeedsReclassification -FilePath $file.FullName -AlreadyManaged $alreadyManaged -LibraryRoot $LibraryRoot -FullLibraryScan:($ScanRoot -ieq $LibraryRoot)) {
            $file
        }
    })
}

# ─────────────────────────────────────────────────────────────────────────────
# Phase 1 — Detection dynamique : Scan de la bibliotheque pour indexer sagas & realisateurs
# ─────────────────────────────────────────────────────────────────────────────
$dynamicLibraryIndex = [pscustomobject]@{
    SagaIndex     = @{}
    DirectorIndex = @{}
    SagaFileMap   = @{}
    DirectorFileMap = @{}
    LibraryFiles = $null
    FileRecords = @{}
    IndexChanged = $false
}

if (-not $SkipLibraryScan) {
    Write-Host ''
    Write-Host 'Scan de la bibliotheque pour detection dynamique des sagas et realisateurs...' -ForegroundColor Cyan

    $cachedIndex = if ($ForceLibraryIndexRebuild) { $null } else {
        Load-LibraryIndexCache `
            -LibraryRoot $LibraryRoot `
            -AllowedExtensions $allowedExtensions `
            -CachePath $script:LibraryIndexCachePath
    }
    $previousFileRecords = if ($cachedIndex) { $cachedIndex.FileRecords } else { @{} }
    $dynamicLibraryIndex = Build-DynamicLibraryTmdbIndex `
        -LibraryRoot $LibraryRoot `
        -AllowedExtensions $allowedExtensions `
        -PreviousFileRecords $previousFileRecords `
        -SagaLookup $sagaLookup `
        -DirectorLookup $directorLookup
    if (-not $cachedIndex -or $dynamicLibraryIndex.IndexChanged) {
        Save-LibraryIndexCache `
            -Index $dynamicLibraryIndex `
            -LibraryRoot $LibraryRoot `
            -AllowedExtensions $allowedExtensions `
            -CachePath $script:LibraryIndexCachePath
    }
}

# ─────────────────────────────────────────────────────────────────────────────
# Phase 2 — Films réellement présents par réalisateur
# ─────────────────────────────────────────────────────────────────────────────
$effectiveDirectorIndex = @{}

foreach ($dirName in $dynamicLibraryIndex.DirectorIndex.Keys) {
    if (-not $effectiveDirectorIndex.ContainsKey($dirName)) {
        $effectiveDirectorIndex[$dirName] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }
    foreach ($k in $dynamicLibraryIndex.DirectorIndex[$dirName]) {
        [void]$effectiveDirectorIndex[$dirName].Add($k)
    }
}

if ($filesToAnalyze) {
    Initialize-TmdbPreFetch -Files $filesToAnalyze
}

$totalFiles = if ($files) { $files.Count } else { 0 }
$currentIndex = 0

$fileAnalyses = @(
foreach ($file in $files) {
    $currentIndex++
    if ($totalFiles -gt 5) {
        $percent = [math]::Round(($currentIndex / $totalFiles) * 100)
        Write-Progress -Activity "Analyse des films" -Status "Traitement de $($file.Name) ($currentIndex/$totalFiles)" -PercentComplete $percent
    }

    $movie = Get-MovieInfo -File $file
    $alreadyManaged = Test-IsInsideManagedFolders -FilePath $file.FullName -Root $LibraryRoot
    $needsReclassification = Test-NeedsReclassification -FilePath $file.FullName -AlreadyManaged $alreadyManaged -LibraryRoot $LibraryRoot -FullLibraryScan:($ScanRoot -ieq $LibraryRoot)

    $tmdbMetadata = $null
    $tmdbTvMetadata = $null
    $tmdbStatus = 'NotQueried'
    $tmdbConfidence = 'None'
    $tmdbMatchReason = 'tmdb_non_interroge'
    $reviewRequired = $false
    $isSeries = $false
    $isDecadeOverride = $false
    $sagaCandidate = $null

    if ($needsReclassification) {
        $movieLookup = Get-TmdbMovieLookupResult `
            -Title $movie.Title `
            -Year $movie.Year `
            -SourceFilePath $file.FullName
        $tmdbMetadata = $movieLookup.Metadata
        $tmdbStatus = $movieLookup.Status
        $tmdbConfidence = $movieLookup.MatchConfidence
        $tmdbMatchReason = $movieLookup.MatchReason
        $reviewRequired = $movieLookup.ReviewRequired
        if ($movieLookup.Status -eq 'NotFound') {
            $tvLookup = Get-TmdbTvLookupResult -Title $movie.Title -Year $movie.Year
            $tmdbTvMetadata = $tvLookup.Metadata
        }
        $isSeries = (Test-SeriesPathPattern -Text $file.FullName) -or ($null -ne $tmdbTvMetadata)
        $isDecadeOverride = Test-DecadeTitleOverride -Movie $movie
        if (-not $isSeries -and -not $isDecadeOverride) {
            $sagaCandidate = Get-SagaCandidate -Movie $movie -SourceFullName $file.FullName -SagaLookup $sagaLookup -TmdbMetadata $tmdbMetadata -LibraryRoot $LibraryRoot
        }
    }

    [pscustomobject]@{
        File             = $file
        Movie            = $movie
        AlreadyManaged   = $alreadyManaged
        TmdbMetadata     = $tmdbMetadata
        TmdbTvMetadata   = $tmdbTvMetadata
        TmdbStatus       = $tmdbStatus
        TmdbConfidence   = $tmdbConfidence
        TmdbMatchReason  = $tmdbMatchReason
        ReviewRequired   = $reviewRequired
        IsSeries         = $isSeries
        IsDecadeOverride = $isDecadeOverride
        SagaCandidate    = $sagaCandidate
    }
}
)

if ($totalFiles -gt 5) {
    Write-Progress -Activity "Analyse des films" -Completed
}

Add-IncomingDirectorMovieKeys `
    -DirectorIndex $effectiveDirectorIndex `
    -FileAnalyses $fileAnalyses

$asianSagaContext = Get-AsianSagaContext -AsianMoviesRoot $AsianMoviesRoot `
    -FileAnalyses $fileAnalyses -AllowedExtensions $allowedExtensions -MinSagaSize $MinSagaSize
$frenchSagaContext = Get-FrenchSagaContext -FrenchMoviesRoot $FrenchMoviesRoot `
    -FileAnalyses $fileAnalyses -AllowedExtensions $allowedExtensions -MinSagaSize $MinSagaSize
$generalSagaAnalyses = @($fileAnalyses | Where-Object {
    -not (Get-DisneyMovieDecision -TmdbMetadata $_.TmdbMetadata).IsDisney -and
    -not (Get-AsianMovieDecision -TmdbMetadata $_.TmdbMetadata).IsAsian -and
    -not (Get-FrenchMovieDecision -TmdbMetadata $_.TmdbMetadata `
        -TmdbStatus $_.TmdbStatus -Title $_.Movie.Title `
        -SourceFullName $_.File.FullName).IsFrench
})
$effectiveSagaMovieKeyIndex = if ($generalSagaAnalyses.Count -gt 0 -or $dynamicLibraryIndex.SagaIndex.Count -gt 0) {
    Get-EffectiveSagaMovieKeyIndex -LibraryRoot $LibraryRoot -FileAnalyses $generalSagaAnalyses -DynamicSagaIndex $dynamicLibraryIndex.SagaIndex -AllowedExtensions $Extensions -LibraryFiles $dynamicLibraryIndex.LibraryFiles
}
else {
    @{}
}

$videoPlan = foreach ($analysis in $fileAnalyses) {
    $file = $analysis.File
    $movie = $analysis.Movie
    $alreadyManaged = $analysis.AlreadyManaged
    $tmdbMetadata = $analysis.TmdbMetadata
    $tmdbTvMetadata = $analysis.TmdbTvMetadata
    $tmdbStatus = $analysis.TmdbStatus
    $tmdbConfidence = $analysis.TmdbConfidence
    $tmdbMatchReason = $analysis.TmdbMatchReason
    $reviewRequired = $analysis.ReviewRequired
    $singletonSagaToReclassify = $false
    $legacyFilmFolderToReclassify = $false

    if (
        (Test-IsUnderRootChild -FilePath $file.FullName -Root $LibraryRoot -ChildName '00_a_encoder') -or
        (Test-IsUnderRootChild -FilePath $file.FullName -Root $LibraryRoot -ChildName 'a_encoder')
    ) {
        [pscustomobject]@{
            Source        = $file.FullName
            Destination   = $file.FullName
            RelativeClass = ''
            Title         = $movie.Title
            Year          = $movie.Year
            TmdbStatus    = $tmdbStatus
            TmdbConfidence = $tmdbConfidence
            TmdbMatchReason = $tmdbMatchReason
            ReviewRequired = $reviewRequired
            Action        = 'skip'
            Reason        = 'zone_00_a_encoder_exclue'
        }
        continue
    }

    if (
        $alreadyManaged -and
        ($ScanRoot -ieq $LibraryRoot) -and
        (Test-IsUnderRootChild -FilePath $file.FullName -Root $LibraryRoot -ChildName '01_collections\sagas') -and
        $analysis.SagaCandidate -and
        (-not (Test-SagaIsEffective -SagaMovieKeyIndex $effectiveSagaMovieKeyIndex -SagaLabel $analysis.SagaCandidate.Label))
    ) {
        $singletonSagaToReclassify = $true
    }

    if (
        $alreadyManaged -and
        ($ScanRoot -ieq $LibraryRoot) -and
        (Test-IsUnderLegacyFilmSubfolder -FilePath $file.FullName -Root $LibraryRoot)
    ) {
        $legacyFilmFolderToReclassify = $true
    }

    if (
        $alreadyManaged -and
        ($ScanRoot -ieq $LibraryRoot) -and
        -not $reviewRequired
    ) {
        $frenchSagaToReclassify = $analysis.SagaCandidate -and
            $frenchSagaContext.Destinations.ContainsKey((Get-SagaFolderMatchKey -Value $analysis.SagaCandidate.Label)) -and
            (Get-FrenchMovieDecision -TmdbMetadata $tmdbMetadata -TmdbStatus $tmdbStatus `
                -Title $movie.Title -SourceFullName $file.FullName).IsFrench
        $asianSagaToReclassify = $analysis.SagaCandidate -and
            $asianSagaContext.Destinations.ContainsKey((Get-SagaFolderMatchKey -Value $analysis.SagaCandidate.Label)) -and
            (Get-AsianMovieDecision -TmdbMetadata $tmdbMetadata).IsAsian
        if (-not ($singletonSagaToReclassify -or $legacyFilmFolderToReclassify -or $frenchSagaToReclassify -or $asianSagaToReclassify -or
            (Get-DisneyMovieDecision -TmdbMetadata $tmdbMetadata).IsDisney)) {
            [pscustomobject]@{
                Source        = $file.FullName
                Destination   = $file.FullName
                RelativeClass = ''
                Title         = $movie.Title
                Year          = $movie.Year
                TmdbId        = if ($tmdbMetadata) { $tmdbMetadata.TmdbId } else { '' }
                TmdbStatus    = $tmdbStatus
                TmdbConfidence = $tmdbConfidence
                TmdbMatchReason = $tmdbMatchReason
                ReviewRequired = $reviewRequired
                Director      = if ($tmdbMetadata) { $tmdbMetadata.Director } else { '' }
                TmdbCollection= if ($tmdbMetadata -and $tmdbMetadata.BelongsToCollection) { $tmdbMetadata.BelongsToCollection.name } else { '' }
                Action        = 'skip'
                Reason        = 'deja_dans_un_dossier_gere'
            }
            continue
        }
    }

    $classification = Get-Classification -Movie $movie -SourceFullName $file.FullName `
        -LibraryRoot $LibraryRoot -DirectorLookup $directorLookup `
        -EffectiveSagaMovieKeyIndex $effectiveSagaMovieKeyIndex -UniverseLookup $universeLookup `
        -SagaCandidate $analysis.SagaCandidate -TmdbMetadata $tmdbMetadata -TmdbTvMetadata $tmdbTvMetadata `
        -TmdbStatus $tmdbStatus -FrenchMoviesRoot $FrenchMoviesRoot `
        -AsianSagaDestinations $asianSagaContext.Destinations `
        -FrenchSagaDestinations $frenchSagaContext.Destinations `
        -EffectiveDirectorIndex $effectiveDirectorIndex -MinSagaSize $MinSagaSize -MinDirectorSize $MinDirectorSize
    $destinationOverride = $classification.PSObject.Properties['DestinationFolder']
    if ($destinationOverride -and -not [string]::IsNullOrWhiteSpace([string]$destinationOverride.Value)) {
        $destinationFolder = Resolve-FullPath -Path ([string]$destinationOverride.Value)
    }
    else {
        $destinationFolder = Join-Path -Path $LibraryRoot -ChildPath $classification.RelativeFolder
        $destinationFolder = [System.IO.Path]::GetFullPath($destinationFolder)
    }
    if (($classification.RelativeFolder -eq '99_a_trier') -or ($classification.RelativeFolder -eq '06_series')) {
        $relativeParent = Get-RelativeParentPath -FilePath $file.FullName -Root $ScanRoot
        if ($relativeParent) {
            $destinationFolder = Join-Path -Path $destinationFolder -ChildPath $relativeParent
        }
    }
    $destinationFile = Join-Path -Path $destinationFolder -ChildPath $file.Name

    $action = 'move'
    $reason = $classification.Reason

    if ($reviewRequired -or $tmdbStatus -eq 'Ambiguous') {
        $destinationFile = $file.FullName
        $action = 'review'
        $reason = 'tmdb_correspondance_ambigue'
    }
    elseif ($file.FullName -ieq $destinationFile) {
        $action = 'skip'
        $reason = 'deja_au_bon_endroit'
    }
    elseif (Test-Path -LiteralPath $destinationFile) {
        if (Test-NewerReplacementSource -Source $file.FullName -Destination $destinationFile) {
            $reason = 'source_plus_recente'
        }
        else {
            $action = 'skip'
            $reason = 'destination_deja_existante'
        }
    }

    [pscustomobject]@{
        Source        = $file.FullName
        Destination   = $destinationFile
        RelativeClass = $classification.RelativeFolder
        Title         = $movie.Title
        Year          = $movie.Year
        TmdbId        = if ($tmdbMetadata) { $tmdbMetadata.TmdbId } else { '' }
        TmdbStatus    = $tmdbStatus
        TmdbConfidence = $tmdbConfidence
        TmdbMatchReason = $tmdbMatchReason
        ReviewRequired = $reviewRequired
        Director      = if ($tmdbMetadata) { $tmdbMetadata.Director } else { '' }
        TmdbCollection= if ($tmdbMetadata -and $tmdbMetadata.BelongsToCollection) { $tmdbMetadata.BelongsToCollection.name } else { '' }
        ClassificationEvidence = if ($classification.PSObject.Properties['ClassificationEvidence']) { $classification.ClassificationEvidence } else { '' }
        Action        = $action
        Reason        = $reason
    }
}

$videoPlan = @($videoPlan) + @($asianSagaContext.AdditionalVideoPlan) + @($frenchSagaContext.AdditionalVideoPlan)
$associatedExtensions = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
foreach ($extension in @('.srt', '.ass', '.ssa', '.sub', '.idx', '.nfo', '.jpg', '.jpeg', '.png')) {
    [void]$associatedExtensions.Add($extension)
}

$expandedPlan = @(
    foreach ($videoEntry in $videoPlan) {
        Expand-VideoPlanEntry `
            -VideoPlan $videoEntry `
            -AssociatedExtensions $associatedExtensions
    }
)
$consolidationPlan = @(
    Get-DynamicCollectionConsolidationVideoPlan `
        -DynamicLibraryIndex $dynamicLibraryIndex `
        -LibraryRoot $LibraryRoot `
        -EffectiveSagaMovieKeyIndex $effectiveSagaMovieKeyIndex `
        -EffectiveDirectorIndex $effectiveDirectorIndex `
        -SagaLookup $sagaLookup `
        -DirectorLookup $directorLookup `
        -UniverseLookup $universeLookup `
        -FrenchMoviesRoot $FrenchMoviesRoot `
        -MinSagaSize $MinSagaSize `
        -MinDirectorSize $MinDirectorSize
)
$expandedConsolidationPlan = @(
    foreach ($videoEntry in $consolidationPlan) {
        foreach ($entry in @(
            Expand-VideoPlanEntry `
                -VideoPlan $videoEntry `
                -AssociatedExtensions $associatedExtensions
        )) {
            $entry.Phase = if ($videoEntry.RelativeClass -like '01_collections\sagas\*') {
                'fusion_saga'
            } else { 'fusion_realisateur' }
            $entry
        }
    }
)
$expandedPlan = @($expandedPlan) + $expandedConsolidationPlan
$sagaPlan = @()
if ($MergeSagaDuplicates) {
    $sagaPlan = @(Get-SagaMergePlanEntry -LibraryRoot $LibraryRoot)
    $expandedPlan = @($expandedPlan) + $sagaPlan
}
$expandedPlan = @(Resolve-PlanSourceDuplicate -Plan $expandedPlan)
$plan = @(Resolve-PlanCollision -Plan $expandedPlan)
$plan = @(Confirm-NewSagaFolders -Plan $plan `
    -LibraryRoots @($LibraryRoot, $FrenchMoviesRoot, $AsianMoviesRoot) -Apply:($Apply -and -not $WhatIfPreference))
$completePlan = $plan

if ($Apply) {
    $sourceStorageRoot = Get-StorageRootIdentity -Path $ScanRoot
    $destinationStorageRoot = Get-StorageRootIdentity -Path $LibraryRoot
    $availableBytes = if ($sourceStorageRoot -ieq $destinationStorageRoot) {
        $null
    }
    else {
        Get-AvailableStorageByte -StorageRoot $destinationStorageRoot
    }

    Assert-PlanCapacity `
        -Plan $plan `
        -SourceStorageRoot $sourceStorageRoot `
        -DestinationStorageRoot $destinationStorageRoot `
        -AvailableBytes $availableBytes
}

$defaultLogRoot = Join-Path $PSScriptRoot 'logs'
if (
    -not $ReportPath -and
    -not (Test-Path -LiteralPath $defaultLogRoot -PathType Container)
) {
    New-Item `
        -ItemType Directory `
        -Path $defaultLogRoot `
        -Force `
        -ErrorAction Stop `
        -WhatIf:$false |
        Out-Null
}
$reportSet = Get-ReportSet `
    -ReportPath $ReportPath `
    -DefaultLogRoot $defaultLogRoot
$ReportPath = $reportSet.PlanPath
Assert-DirectoryAccess `
    -Path (Split-Path -Path $reportSet.PlanPath -Parent) `
    -Access Write
Save-PlanReport `
    -Records $plan `
    -Path $reportSet.PlanPath
$executionRecords = [System.Collections.Generic.List[object]]::new()
foreach ($entry in $plan | Where-Object {
        $_.Action -in @('skip', 'review')
    }) {
    $tmdbTrace = Get-PlanEntryTmdbTrace -Entry $entry
    $executionRecords.Add([pscustomobject]@{
        BundleId = $entry.BundleId
        Phase = $entry.Phase
        Source = $entry.Source
        Destination = $entry.Destination
        Status = $(if ($entry.Action -eq 'review') {
            'ReviewRequired'
        }
        else {
            'Skipped'
        })
        TmdbConfidence = $tmdbTrace.TmdbConfidence
        TmdbMatchReason = $tmdbTrace.TmdbMatchReason
        ReviewRequired = $tmdbTrace.ReviewRequired
        StartedAt = Get-Date
        EndedAt = Get-Date
        Error = $entry.Reason
        SourceExists = Test-Path -LiteralPath $entry.Source
        DestinationExists = Test-Path -LiteralPath $entry.Destination
    })
}
Save-ExecutionReport `
    -Records $executionRecords `
    -Path $reportSet.ExecutionPath
Write-ClassingLog `
    -Path $reportSet.LogPath `
    -Level INFO `
    -Message "Plan créé : $($reportSet.PlanPath)"

$grouped = $completePlan | Group-Object -Property Action | Sort-Object Name
Write-Host ''
Write-Host 'Plan de classement'
Write-Host ('  Bibliotheque : {0}' -f $LibraryRoot)
Write-Host ('  Scan         : {0}' -f $ScanRoot)
Write-Host ('  Rapport      : {0}' -f $ReportPath)
foreach ($group in $grouped) {
    Write-Host ('  {0,-18}: {1}' -f $group.Name, $group.Count)
}
if ($consolidationPlan.Count -gt 0) {
    Write-Host '  Consolidations de collections :' -ForegroundColor Cyan
    foreach ($group in ($consolidationPlan | Group-Object RelativeClass | Sort-Object Name)) {
        Write-Host "    → $($group.Name) ($($group.Count) film(s))" -ForegroundColor Cyan
    }
}

if (-not $Apply) {
    Write-Host ''
    Write-Host 'Mode simulation actif. Ajoutez -Apply pour deplacer les fichiers.' -ForegroundColor Yellow
    return
}

$script:CurrentPhase = 'apply'

$movedCount = 0
$skippedCount = @($plan | Where-Object Action -ne 'move').Count
$activityContext = New-ClassingActivityContext `
    -TotalMoves @($plan | Where-Object Action -eq 'move').Count `
    -HeartbeatSec $ActivityHeartbeatSec `
    -LogPath $reportSet.LogPath
$executedMoves = [System.Collections.Generic.List[object]]::new()
$cleanupCandidates = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$classificationBundles = @(
    $plan |
        Where-Object {
            $_.Phase -eq 'classement' -and
            $_.Action -eq 'move'
        } |
        Group-Object BundleId
)

foreach ($bundle in $classificationBundles) {
    $recordStart = $executionRecords.Count
    $bundleDestinationRoot = if (
        Test-PathWithinRoot `
            -Path $bundle.Group[0].Destination `
            -Root $FrenchMoviesRoot
    ) {
        $FrenchMoviesRoot
    }
    elseif (
        Test-PathWithinRoot `
            -Path $bundle.Group[0].Destination `
            -Root $AsianMoviesRoot
    ) {
        $AsianMoviesRoot
    }
    else {
        $LibraryRoot
    }
    if (Test-PathWithinRoot -Path $bundle.Group[0].Destination -Root $DisneyMoviesRoot) {
        $bundleDestinationRoot = $DisneyMoviesRoot
    }
    $bundleScanRoot = if (Test-PathWithinRoot -Path $bundle.Group[0].Source -Root $AsianMoviesRoot) {
        $AsianMoviesRoot
    }
    elseif (Test-PathWithinRoot -Path $bundle.Group[0].Source -Root $FrenchMoviesRoot) {
        $FrenchMoviesRoot
    }
    else { $ScanRoot }
    $outcome = Invoke-PlannedBundleMove `
        -Entries @($bundle.Group) `
        -ScanRoot $bundleScanRoot `
        -LibraryRoot $bundleDestinationRoot `
        -ExecutionRecords $executionRecords `
        -ExecutionReportPath $reportSet.ExecutionPath `
        -ActivityContext $activityContext

    if (-not $outcome.Success) {
        $script:ApplyFailureExitCode = $outcome.ExitCode
        Write-ClassingLog `
            -Path $reportSet.LogPath `
            -Level ERROR `
            -Message $outcome.Error
        throw $outcome.Error
    }

    $newRecords = if ($executionRecords.Count -gt $recordStart) {
        @($executionRecords[$recordStart..($executionRecords.Count - 1)])
    }
    else {
        @()
    }
    foreach ($record in $newRecords) {
        if ($record.Status -eq 'Succeeded') {
            $sourceParent = Split-Path -Path $record.Source -Parent
            [void]$executedMoves.Add((
                New-MoveExecutionRecord `
                    -Phase 'classement' `
                    -Source $record.Source `
                    -Destination $record.Destination
            ))
            foreach ($directory in (
                Get-AncestorDirectoriesUntilRoot `
                    -StartPath $sourceParent `
                    -StopRoot $ScanRoot
            )) {
                [void]$cleanupCandidates.Add($directory)
            }
            $movedCount++
        }
        elseif ($record.Status -eq 'Skipped') {
            $skippedCount++
        }
    }

    Write-ClassingLog `
        -Path $reportSet.LogPath `
        -Level INFO `
        -Message "Lot terminé : $($bundle.Name)"
}

$executedSagaMoves = [System.Collections.Generic.List[object]]::new()
$executedDirectorMoves = [System.Collections.Generic.List[object]]::new()
$skippedDirectorMoves = 0
$sagaMergeResult = [pscustomobject]@{
    MergedDirectories = 0
    MovedItems = 0
    SkippedItems = @(
        $plan |
            Where-Object {
                $_.Phase -eq 'fusion_saga' -and
                $_.Action -ne 'move'
            }
    ).Count
    Moves = $executedSagaMoves
}
$sagaDirectorySet = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
$sagaRoot = Join-Path $LibraryRoot '01_collections\sagas'
$collectionBundles = @(
    $plan |
        Where-Object {
            $_.Phase -in @('fusion_saga', 'fusion_realisateur') -and
            $_.Action -eq 'move'
        } |
        Group-Object BundleId
)
foreach ($bundle in $collectionBundles) {
    $bundlePhase = $bundle.Group[0].Phase
    $recordStart = $executionRecords.Count
    $outcome = Invoke-PlannedBundleMove `
        -Entries @($bundle.Group) `
        -ScanRoot $LibraryRoot `
        -LibraryRoot $LibraryRoot `
        -ExecutionRecords $executionRecords `
        -ExecutionReportPath $reportSet.ExecutionPath `
        -ActivityContext $activityContext

    if (-not $outcome.Success) {
        $script:ApplyFailureExitCode = $outcome.ExitCode
        Write-ClassingLog `
            -Path $reportSet.LogPath `
            -Level ERROR `
            -Message $outcome.Error
        throw $outcome.Error
    }

    $newRecords = if ($executionRecords.Count -gt $recordStart) {
        @($executionRecords[$recordStart..($executionRecords.Count - 1)])
    }
    else {
        @()
    }
    foreach ($record in $newRecords) {
        if ($record.Status -eq 'Succeeded') {
            $sourceParent = Split-Path -Path $record.Source -Parent
            $moveRecord = New-MoveExecutionRecord `
                -Phase $bundlePhase `
                -Source $record.Source `
                -Destination $record.Destination
            if ($bundlePhase -eq 'fusion_saga') {
                [void]$executedSagaMoves.Add($moveRecord)
                foreach ($directory in (
                    Get-AncestorDirectoriesUntilRoot `
                        -StartPath $sourceParent `
                        -StopRoot $sagaRoot
                )) {
                    [void]$sagaDirectorySet.Add($directory)
                }
                $sagaMergeResult.MovedItems++
            }
            else {
                [void]$executedDirectorMoves.Add($moveRecord)
            }
        }
        elseif ($record.Status -eq 'Skipped') {
            if ($bundlePhase -eq 'fusion_saga') {
                $sagaMergeResult.SkippedItems++
            } else { $skippedDirectorMoves++ }
        }
    }

    Write-ClassingLog `
        -Path $reportSet.LogPath `
        -Level INFO `
        -Message "Lot collection terminé : $($bundle.Name)"
}

Write-ClassingActivity `
    -Context $activityContext `
    -MoveNumber $activityContext.VisitedMoves `
    -Phase 'apply' `
    -Source 'classement' `
    -Stage 'déplacements terminés' `
    -Force

$sagaSourceDirectories = @($sagaDirectorySet) |
    Sort-Object Length -Descending
if (
    $MergeSagaDuplicates -and
    (Test-Path -LiteralPath $sagaRoot -PathType Container)
) {
    $resolvedSagaRoot = Resolve-CanonicalPath -Path $sagaRoot
    foreach ($directory in $sagaSourceDirectories) {
        $resolvedDirectory = Resolve-CanonicalPath -Path $directory
        if (-not (
            Test-PathWithinRoot `
                -Path $resolvedDirectory `
                -Root $resolvedSagaRoot
        )) {
            continue
        }
        if ($resolvedDirectory.Equals(
            $resolvedSagaRoot,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            continue
        }
        if (-not (
            Test-SafeCleanupDirectory `
                -Directory $resolvedDirectory `
                -StopRoot $resolvedSagaRoot
        )) {
            continue
        }
        if (-not (Test-IsDirectoryEmpty -Path $resolvedDirectory)) {
            continue
        }
        if ($PSCmdlet.ShouldProcess(
            $resolvedDirectory,
            'Remove empty merged saga directory'
        )) {
            $sagaCleanupLocks = @()
            $sagaDeleteMarked = $false
            try {
                $sagaCleanupLockPaths = @(
                    Get-DirectoryLockChain `
                        -Root $resolvedSagaRoot `
                        -ParentPath $resolvedDirectory
                )
                $sagaCleanupLocks = @(
                    Open-DirectoryMutationLock `
                        -DirectoryPath $sagaCleanupLockPaths
                )
                if (-not (
                    Test-SafeCleanupDirectory `
                        -Directory $resolvedDirectory `
                        -StopRoot $resolvedSagaRoot
                )) {
                    continue
                }
                if (-not (Test-IsDirectoryEmpty -Path $resolvedDirectory)) {
                    continue
                }
                if ($sagaCleanupLocks.Count -eq 0) {
                    continue
                }
                $sagaCandidateHandle =
                    $sagaCleanupLocks[$sagaCleanupLocks.Count - 1]
                Assert-DirectoryHandleSafety `
                    -Handle $sagaCandidateHandle
                if (-not (
                    Test-DirectoryHandleEmpty `
                        -Handle $sagaCandidateHandle
                )) {
                    continue
                }

                Set-FileDispositionByHandle `
                    -Handle $sagaCandidateHandle
                $sagaDeleteMarked = $true
            }
            catch {
                Write-ClassingLog `
                    -Path $reportSet.LogPath `
                    -Level WARN `
                    -Message (
                        "Nettoyage saga ignoré après échec du verrouillage " +
                        "ou de la revérification : $($_.Exception.Message)"
                    )
            }
            finally {
                Close-DirectoryMutationLock -Handle $sagaCleanupLocks
            }
            if (
                $sagaDeleteMarked -and
                -not (Test-Path -LiteralPath $resolvedDirectory)
            ) {
                $sagaMergeResult.MergedDirectories++
            }
        }
    }
}

$deletedEmptyDirectories = 0
if ($Apply -and $ConfirmEmptyFolderCleanup) {
    Write-Host ''
    Write-Host 'Verification des dossiers source vides...' -ForegroundColor Cyan
    if ($cleanupCandidates.Count -gt 0) {
        $deletedEmptyDirectories = Invoke-EmptyDirectoryCleanup -CandidateDirectories $cleanupCandidates -StopRoot $ScanRoot
    }
    else {
        Write-Host 'Aucun dossier source vide candidat detecte.' -ForegroundColor DarkGray
    }
}

Write-ClassingActivity `
    -Context $activityContext `
    -MoveNumber $activityContext.VisitedMoves `
    -Phase 'apply' `
    -Source 'classement' `
    -Stage 'classement terminé' `
    -Force

Write-Host ''
Write-Host 'Classement termine'
Write-Host ('  Deplaces : {0}' -f $movedCount)
Write-Host ('  Ignores  : {0}' -f $skippedCount)
if ($ConfirmEmptyFolderCleanup) {
    Write-Host ('  Dossiers vides supprimes : {0}' -f $deletedEmptyDirectories)
}
if ($MergeSagaDuplicates) {
    Write-Host ('  Dossiers saga fusionnes : {0}' -f $sagaMergeResult.MergedDirectories)
    Write-Host ('  Elements saga deplaces  : {0}' -f $sagaMergeResult.MovedItems)
    Write-Host ('  Conflits saga ignores   : {0}' -f $sagaMergeResult.SkippedItems)
}
if ($executedDirectorMoves.Count -gt 0 -or $skippedDirectorMoves -gt 0) {
    Write-Host ('  Films realisateur regroupes : {0}' -f $executedDirectorMoves.Count)
    Write-Host ('  Conflits realisateur ignores : {0}' -f $skippedDirectorMoves)
}

$displayedMoveDetails = $false
if ($executedMoves.Count -gt 0) {
    $displayedMoveDetails = Write-MoveExecutionDetails -Title 'Deplacements executes - classement' -Entries $executedMoves
}
if ($sagaMergeResult.Moves.Count -gt 0) {
    $displayedSagaMoveDetails = Write-MoveExecutionDetails -Title 'Deplacements executes - fusion saga' -Entries $sagaMergeResult.Moves
    if ($displayedSagaMoveDetails) {
        $displayedMoveDetails = $true
    }
}
if ($executedDirectorMoves.Count -gt 0) {
    $displayedDirectorMoveDetails = Write-MoveExecutionDetails -Title 'Deplacements executes - realisateurs' -Entries $executedDirectorMoves
    if ($displayedDirectorMoveDetails) {
        $displayedMoveDetails = $true
    }
}
if (-not $displayedMoveDetails) {
    Write-Host ''
    Write-Host 'Aucun fichier deplace.' -ForegroundColor DarkGray
}
    }
}
catch {
    $safeMessage = Protect-SensitiveText -Text $_.Exception.Message
    [Console]::Error.WriteLine("Échec [$($script:CurrentPhase)] : $safeMessage")

    $script:FinalExitCode = switch -Wildcard ($script:CurrentPhase) {
        'secret*' { 30 }
        'apply*' {
            if ($script:ApplyFailureExitCode -in @(20, 21)) {
                $script:ApplyFailureExitCode
            }
            else {
                20
            }
        }
        default { 10 }
    }
}
finally {
    $tmdbTelemetry = Get-TmdbTelemetrySummary
    Write-Host $tmdbTelemetry -ForegroundColor DarkGray
    if (
        $null -ne $reportSet -and
        -not [string]::IsNullOrWhiteSpace($reportSet.LogPath)
    ) {
        try {
            Write-ClassingLog `
                -Path $reportSet.LogPath `
                -Level INFO `
                -Message $tmdbTelemetry
        }
        catch {
            Write-Warning 'La télémétrie TMDB ne peut pas être journalisée.'
        }
    }
    Save-TmdbCache
}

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

exit $script:FinalExitCode
