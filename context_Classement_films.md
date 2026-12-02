# Contexte — `Classement_films.ps1` & `classer-films.ps1`

## Rôle du projet

Le projet est un système de **tri et classement automatique de fichiers vidéo** dans une médiathèque locale/NAS. Il analyse chaque fichier présent dans la zone de dépôt (`99_a_trier`), détermine la catégorie appropriée via des règles explicites et l'API **TMDB** (The Movie Database), génère un rapport de classement (simulation) ou applique les déplacements réels.

Le lanceur préconisé est **`classer-films.ps1`** (PowerShell 7+), qui enveloppe le script principal **`Classement_films.ps1`**.

---

## Structure de la médiathèque gérée

```
Y:\Movies\films\          ← LibraryRoot (par défaut)
├── 00_a_encoder\         ← Fichiers à encoder (exclus du classement)
├── 01_collections\
│   ├── realisateurs\     ← Dossier par réalisateur (ex: Quentin Tarantino\)
│   ├── sagas\            ← Dossier par saga (ex: Alien\, James Bond\)
│   └── univers\          ← Dossier par univers (ex: MCU\)
├── 02_films\             ← Films standards (classement par défaut)
├── 03_animation\         ← Films d'animation / anime
├── 04_documentaires\     ← Documentaires
├── 05_concerts_captations\ ← Concerts, opéra, captations
├── 06_series\            ← Séries TV
└── 99_a_trier\           ← Zone de dépôt (ScanRoot par défaut)

Y:\Movies\films_france\   ← Destination canonique des films français
Y:\Movies\films_asie\     ← Destination canonique des films asiatiques
```

> **Note :** Les sous-dossiers décennaux `02_films\1980\`, `02_films\1990\` etc. sont considérés comme **legacy** et leur contenu est automatiquement reclassé.

> **Note :** Le dossier `a_encoder` (sans préfixe numérique) est un alias legacy de `00_a_encoder` et son contenu est également exclu du classement.

---

## Lanceur et Sécurité Clé TMDB (`classer-films.ps1`)

### Sécurisation DPAPI (Zero Clé en Clair)
Aucune clé TMDB n'est stockée en clair dans les scripts. La résolution de la clé s'effectue automatiquement dans l'ordre suivant :
1. Paramètre explicite `-TmdbApiKey`
2. Variable d'environnement `$env:TMDB_API_KEY`
3. Magasin chiffré **DPAPI Windows** (`%LOCALAPPDATA%\ClassementFilms\tmdb-api-key.dat`)
4. Fichier `.env` local

Pour configurer ou mettre à jour la clé TMDB de manière chiffrée :
```powershell
.\classer-films.ps1 -ConfigureTmdbKey
```

---

## Paramètres du Lanceur `classer-films.ps1`

| Paramètre | Défaut | Description |
|---|---|---|
| `-LibraryRoot` | `Y:\Movies\films` | Racine de la médiathèque |
| `-ScanRoot` | `<LibraryRoot>\99_a_trier` | Dossier à analyser |
| `-Mode` | `Simulation` | `Simulation` (analyse sans déplacer) ou `Daily` (déplacement réel) |
| `-FullLibraryScan` | `$false` | Reconstruit l'index bibliothèque depuis zéro. Par défaut, le mode Daily et la simulation actualisent l'index incrémental. |
| `-MinSagaSize` | `2` | Seuil de création d'un nouveau dossier saga |
| `-MinDirectorSize` | `8` | Seuil de création d'un nouveau dossier réalisateur |
| `-ConfigureTmdbKey` | `$false` | Invite interactive pour chiffrer la clé TMDB via DPAPI |
| `-ReportPath` | Auto-généré | Rapport CSV généré dans `logs\classement_<runId>.plan.csv` |

---

## Paramètres principaux de `Classement_films.ps1`

| Paramètre | Défaut | Description |
|---|---|---|
| `-LibraryRoot` | `Y:\Movies\films` | Racine de la médiathèque |
| `-ScanRoot` | `<LibraryRoot>\99_a_trier` | Dossier à analyser |
| `-Apply` | `$false` | Déplacer réellement les fichiers (sinon mode simulation) |
| `-CreateStructure` | `$false` | Créer l'arborescence de la médiathèque si absente |
| `-ConfirmEmptyFolderCleanup` | `$false` | Supprimer les dossiers source devenus vides après déplacement |
| `-MergeSagaDuplicates` | `$false` | Fusionner les dossiers de saga en doublon |
| `-Extensions` | `.mkv .mp4 .m4v .avi .mov .ts .m2ts` | Extensions vidéo reconnues |
| `-MinSagaSize` | `2` | Nombre minimum de films pour qu'une saga soit effective |
| `-MinDirectorSize` | `8` | Nombre minimum de films distincts pour créer un dossier réalisateur dynamique |
| `-SkipLibraryScan` | `$false` | Désactiver le scan de toute la bibliothèque pour la détection dynamique |
| `-ForceLibraryIndexRebuild` | `$false` | Ignorer l'ancien index et réanalyser tous les films de la bibliothèque |
| `-TmdbMaxRequestsPerSession` | `0` | Budget de requêtes par session (0 = illimité) |
| `-TmdbMinRequestIntervalMs` | `250` | Intervalle minimum entre requêtes TMDB (ms) |
| `-TmdbTimeoutSec` | `15` | Timeout par requête TMDB (secondes) |
| `-ActivityHeartbeatSec` | `10` | Intervalle d'activité affichée pendant les déplacements |
| `-NoPause` | `$false` | Désactiver la pause interactive en fin d'exécution |

---

## Logique de classification (`Get-Classification`)

Ordre de priorité absolu (premier match applique la destination) :

1. **Correspondance TMDB ambiguë** → `99_a_trier\` (review)
   - Si le match TMDB est ambigu, le film reste dans la zone de dépôt pour vérification manuelle.
2. **Série TV** → `06_series\`
   - Détection par motif de nom (`S01E02`, `Saison 3`...) ou métadonnées TMDB TV.
3. **Films Français (`Get-FrenchMovieDecision`)** → `Y:\Movies\films_france\`
   - Prioritaire sur les sagas, réalisateurs, univers, films asiatiques, animations et documentaires.
   - Critères fiables : `original_language = fr`, `origin_country = FR` (prioritaire sur `production_countries`), `production_countries = FR`, ou marqueurs explicites (`[FR]`, `(FR)`, `[french]`, dossier parent `french`/`francais`).
   - Fallback : liste statique de titres français connus (`$KnownFrenchMovieTitles`).
   - *Règle :* La simple présence d'un acteur français ne rend pas le film français.
4. **Films Asiatiques (`Get-AsianMovieDecision`)** → `Y:\Movies\films_asie\`
   - Un film est classé asiatique si son `origin_country` (ou à défaut `production_countries`) contient un code ISO 3166-1 alpha-2 de la zone Asie ONU M49 (incluant `TW`).
   - Les sagas asiatiques sont regroupées dans des sous-dossiers `<Saga> - Saga\` à l'intérieur de `films_asie\` via `Get-AsianSagaContext`.
   - Un film français d'origine est exclu du classement asiatique (le test français est prioritaire).
5. **Override décennal** (`$DecadeTitleOverrides`) → `02_films\`
   - Certains films sont explicitement forcés dans le classement standard même s'ils appartiennent à une collection TMDB.
6. **Saga effective** (>= `MinSagaSize` films distincts) → `01_collections\sagas\<Label>\`
   - Détection via les listes statiques (`$SagaCollections`), les alias (`$SagaCanonicalAliases`), les collections TMDB (`$TrackedTmdbCollections`), le nom de dossier source, et la correspondance par préfixe.
   - Les films asiatiques sont exclus de l'index de sagas général (traités séparément en étape 4).
7. **Collection réalisateur codée en dur** (`$DirectorCollections`) → `01_collections\realisateurs\<Nom>\`
8. **Réalisateur via le chemin source** → `01_collections\realisateurs\<Nom>\`
9. **Univers** (`$UniverseCollections`) → `01_collections\univers\<Nom>\`
10. **Réalisateur via TMDB** → `01_collections\realisateurs\<Nom>\`
    - Le réalisateur TMDB est retenu si : il est dans `$TrackedDirectors`, ou il possède au moins `MinDirectorSize` films dans l'index dynamique, ou son dossier existe déjà.
11. **Animation** (titre/chemin ou genre TMDB `Animation`) → `03_animation\`
12. **Documentaire** (chemin ou genre TMDB `Documentary`/`Documentaire`) → `04_documentaires\`
13. **Concert/captation** → `05_concerts_captations\`
14. **Fallback** → `02_films\`

---

## Détection d'origine des films (French / Asian)

### Films Français — `Get-FrenchMovieDecision`
Chaîne de décision pour déterminer si un film est français :

1. **Marqueur local explicite** : tags `[FR]`, `(FR)`, `[french]`, `[francais]`, `[français]` dans le nom de fichier ou de dossier, ou dossier parent nommé `french`/`francais`.
2. **TMDB `original_language = fr`** : langue originale française.
3. **TMDB `origin_country`** (prioritaire sur `production_countries`) : si le champ `origin_country` est renseigné, seul ce champ est consulté. `FR` présent → français, absent → non français (les co-productions ne sont pas prises en compte).
4. **TMDB `production_countries`** : si `origin_country` est vide, le fallback utilise `production_countries`. Présence de `FR` → français.
5. **Liste statique** (`$KnownFrenchMovieTitles`) : table de fallback pour les films français connus quand TMDB est indisponible.

### Films Asiatiques — `Get-AsianMovieDecision`
Chaîne de décision pour déterminer si un film est asiatique :

1. **TMDB `origin_country`** (prioritaire) : si renseigné, on vérifie la présence d'un code ISO parmi les 50+ pays de la zone Asie ONU M49 (incluant `TW` pour Taïwan).
2. **TMDB `production_countries`** (fallback) : même vérification si `origin_country` est vide.
3. **Exclusion croisée** : un film détecté comme français n'est jamais classé asiatique.

### Sagas Asiatiques — `Get-AsianSagaContext`
Les sagas asiatiques sont gérées séparément du système de sagas principal :
- Les analyses de fichiers asiatiques avec un `SagaCandidate` valide sont regroupées dans `films_asie\<Saga> - Saga\`.
- Les dossiers de saga existants et les fichiers déjà triés dans `films_asie\` sont reconnus depuis le cache TMDB.
- Le seuil `MinSagaSize` s'applique sauf si le dossier existe déjà.
- Les structures héritées `films_asie\01_collections\sagas\` sont prises en compte.

---

## Performances et Déplacement Instantané SMB (20–30 ms)

### Optimisation des déplacements NAS
- **Renommage SMB direct (`DirectHandle` / `[System.IO.File]::Move`)** : Sur le même volume (`Y:\`), le transfert s'effectue en mise à jour de métadonnées SMB instantanée (~20 à 30 ms par fichier).
- **Pré-création automatique des dossiers destination** : S'assure que le dossier cible existe sur le disque avant le renommage pour éviter toute défaillance Win32 `ERROR_PATH_NOT_FOUND`.
- **Relâchement des verrous SMB** : Le verrou source temporaire est libéré avant la commande `.NET` pour éviter toute violation de partage (`ERROR_SHARING_VIOLATION`).
- **Contournement des lectures SHA-256** : Plus aucun calcul de hash SHA-256 ni copie Robocopy lourde sur le réseau SMB.
- **Fallback Robocopy** : En cas de déplacement cross-volume, Robocopy est utilisé avec vérification SHA-256 de l'intégrité.

### Quotas & Anti-Bannissement TMDB
- **Budget de requêtes illimité par session (`TmdbMaxRequestsPerSession = 0`)** : Aucune limitation arbitraire sur le nombre de films traités dans `99_a_trier`.
- **Portail anti-ban (`Wait-TmdbRequestGate`)** : Période de temporisation de 250 ms entre les requêtes HTTP (max 4 req/sec, soit 12x sous la limite officielle TMDB de 50 req/sec).
- **Gestion dynamique HTTP 429 (`Retry-After`)** : Détection des erreurs 429 avec attente automatique ou disjoncteur en cas de blocage prolongé.
- **Cache persistant (`tmdb_cache.json`)** : Schéma v2 évitant de persister les erreurs réseau. Tout film interrogé une fois n'est plus jamais réinterrogé.

### Cache de l'index bibliothèque (`library_index_cache.json`)
- **Schéma v3** avec version de politique de sélection (`tmdb-match-task12-v1-french-origin-v2-asian-origin-v1`).
- **Actualisation incrémentale** : chemin, taille, date de modification et signature des métadonnées TMDB par fichier ; les entrées supprimées disparaissent de l'index.
- **Contenu** : Enregistrements par film ; les groupes saga et réalisateur sont reconstruits à partir de ces enregistrements et des listes statiques.
- **Parcours réutilisé** : le calcul des films déjà présents dans les dossiers saga utilise la liste de fichiers du scan, sans relire ces dossiers une seconde fois.

---

## Fichiers associés (bundle)

Lors du déplacement d'un fichier vidéo, les fichiers associés portant le même nom de base sont automatiquement inclus dans le bundle :
- Sous-titres : `.srt`, `.ass`, `.ssa`, `.sub`, `.idx`
- Métadonnées : `.nfo`
- Images : `.jpg`, `.jpeg`, `.png`

---

## Phases d'exécution

1. **Initialisation** : Résolution des chemins, vérification des accès, chargement du cache TMDB, création de la structure si demandée.
2. **Phase 1 — Détection dynamique** (active par défaut) : Parcours des chemins de la bibliothèque, réutilisation des métadonnées inchangées et réanalyse des fichiers modifiés.
3. **Phase 2 — Fusion des index** : Ajout des nouveaux films aux comptes des réalisateurs et sagas, avec priorité aux listes statiques et aux dossiers existants.
4. **Analyse** : Pour chaque fichier nécessitant un (re)classement, interrogation TMDB, détermination du `SagaCandidate`, et construction du contexte de sagas asiatiques.
5. **Classification** : Application de `Get-Classification` sur chaque fichier pour déterminer sa destination.
6. **Consolidation dynamique** : Regroupement des films déjà classés et nouveaux vers les dossiers saga ou réalisateur lorsque le seuil est atteint, ou réutilisation d'un dossier existant.
7. **Résolution des collisions** : Gestion des doublons source et destination.
8. **Application** (si `-Apply`) : Déplacements atomiques via le pipeline `Invoke-PlannedBundleMove` → nettoyage dossiers vides → fusion saga.

---

## Utilisation Courante

```powershell
# Simulation avec actualisation de l'index et plan de regroupement
.\classer-films.ps1

# Classement quotidien et regroupement réel sur le NAS
.\classer-films.ps1 -Mode Daily

# Reconstruire l'index et appliquer le classement
.\classer-films.ps1 -Mode Daily -FullLibraryScan

# Configurer / Mettre à jour la clé API TMDB chiffrée
.\classer-films.ps1 -ConfigureTmdbKey
```

---

## Collections et Données Statiques

### Réalisateurs suivis (`$TrackedDirectors`)
J.J. Abrams, James Cameron, John Carpenter, John Woo, Martin Scorsese, Michael Mann, Paul Verhoeven, Quentin Tarantino, Ridley Scott, Steven Spielberg.

### Sagas codées en dur (`$SagaCollections`)
Alien, Batman, Blade Runner, Die Hard, James Bond, Mad Max, Ocean's, Rambo, Rocky, Terminator.

### Collections TMDB suivies (`$TrackedTmdbCollections`)
Mapping des noms TMDB vers les labels de saga locaux (ex: `Alien Collection` → `Alien`).

### Alias de sagas (`$SagaCanonicalAliases`)
Table de normalisation des noms de sagas (ex: `007` → `James Bond`, `creed` → `Rocky`).

### Alias de titres (`$TitleAliasMap`)
Correspondance entre titres officiels et noms alternatifs (principalement pour James Bond en français et Rocky).

---

## Fichiers de référence du projet

| Fichier | Rôle |
|---|---|
| [classer-films.ps1](file:///C:/ffmpeg/classer-films.ps1) | Lanceur PowerShell sécurisé principal |
| [Classement_films.ps1](file:///C:/ffmpeg/Classement_films.ps1) | Script principal de classification et déplacement (~10 600 lignes) |
| [Renommage_film_v85.ps1](file:///C:/ffmpeg/Renommage_film_v85.ps1) | Script de renommage (sécurisé DPAPI) |
| [migrate_tmdb_cache.ps1](file:///C:/ffmpeg/migrate_tmdb_cache.ps1) | Script de migration du cache TMDB (sécurisé DPAPI) |
| [tmdb_cache.json](file:///C:/ffmpeg/tmdb_cache.json) | Base de données de cache TMDB persistant |
| [library_index_cache.json](file:///C:/ffmpeg/library_index_cache.json) | Cache de l'index bibliothèque (sagas, réalisateurs) |
