# Détection automatique conservative du grain — spécification

## Objet

Intégrer dans `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1` un mode interactif qui mesure le grain ou bruit d'une source représentative, recommande un filtre existant, affiche la recommandation et ne l'applique qu'après confirmation explicite.

L'intégration doit rester additive et localisée. Elle ne doit pas modifier le multipilote adaptatif, les pilotes qualité, le clustering et le cache série, la recherche CRF/CQ, VMAF, ab-av1, les encodeurs, l'audio, le HDR, le désentrelacement, QTGMC, le parallélisme, `MaxFailures`, l'ETA, les rapports finaux ni la construction générale des commandes.

## Décisions validées

- Architecture retenue : analyse différée après collecte réelle des sources admissibles, avant tout pilote et tout job enfant.
- Le menu mémorise la demande Auto et le type de contenu ; il ne lance pas la mesure lui-même.
- La première version n'essaie pas de détecter les macroblocs, le ringing ou les artefacts de compression.
- `CompressionScore` vaut `$null`.
- L'interface affiche exactement `Compression          : non mesure`.
- `CompressionScore` n'intervient jamais dans `GrainScore`, `Confidence`, `Classification` ou `RecommendedFilter`.
- `GrainScore` dépend exclusivement de `SpatialScore` et `TemporalScore`.
- Le facteur MAD-vers-sigma est centralisé sous la forme `sqrt(pi / 2)` et documenté comme une estimation fondée sur un résidu approximativement gaussien centré.
- La normalisation temporelle par `sqrt(2)` reste un estimateur heuristique supposant des résidus successifs approximativement indépendants.
- Le mode Auto ne lance qu'une seule analyse par exécution racine.
- Toute recommandation agressive requiert une confiance suffisante et une confirmation utilisateur.

## Non-objectifs de la V1

- Détection automatique Anime/Live-action.
- Mesure des macroblocs, du ringing ou du débit comme substitut de qualité visuelle.
- Analyse intégrale de la vidéo.
- VMAF ou encodage temporaire pour mesurer le grain.
- Nouvelle implémentation de hqdn3d, KNLMeansCL ou SMDegrain.
- Nouvelle base SQLite ou cache persistant.
- Réanalyse dans les jobs enfants déclenchée par le nouveau mode Auto.
- Recalibrage empirique définitif des seuils sans corpus réel validé.

## Situation existante et points d'intégration

- `Invoke-InteractiveConsoleStartup` s'exécute avant la définition de `Measure-SourceNoiseLevel`, du cache FFprobe, des fonctions de durée et de la sélection multipilote.
- Le menu existant construit les filtres FFmpeg dans `$selectedFilters`, puis affecte `$script:VideoFilter = ($selectedFilters -join ',')`.
- KNLMeansCL et SMDegrain utilisent déjà `$script:VapourSynthFilter`.
- SMDegrain utilise déjà `$script:SmDegrainThSAD`, `$script:SmDegrainTr`, `$script:SmDegrainRefineMotion` et `$script:SmDegrainAutoTune`.
- Les paramètres effectifs sont déjà propagés par `Get-ParallelChildParameters`.
- `Get-FFprobeCacheKey` fournit déjà la clé `FullPath|Length|LastWriteTimeUtc.Ticks`.
- `Write-JobTextLog` fournit le mécanisme de log texte existant.
- `Get-MedianDouble` existe et doit être réutilisé côté PowerShell lorsque les fonctions sont disponibles.
- `Measure-SourceNoiseLevel` retourne actuellement une table contenant `Sigma`, `thSAD` et `tr` ; ce contrat doit rester compatible.

## Architecture fonctionnelle

Le flux est strictement séparé :

1. `Measure-SourceGrainProfile` mesure sans connaître le type de contenu.
2. `Resolve-GrainRecommendation` décide en fonction des mesures et du type explicitement choisi.
3. `Invoke-PendingInteractiveGrainAnalysis` orchestre l'affichage, la confirmation et l'application.

Le menu Auto ne fait que :

1. positionner `$script:GrainAnalysisRequested = $true` ;
2. demander `LiveAction` ou `Anime` ;
3. mémoriser le type dans `$script:GrainAnalysisContentType` ;
4. conserver la liste interactive de filtres FFmpeg afin de pouvoir insérer hqdn3d avant vibrance et CAS après l'analyse différée.

Le second menu VapourSynth existant est supprimé uniquement quand `$script:GrainAnalysisRequested` est vrai. Les choix manuels 1, 3, 4 et 5 du nouveau menu conservent les comportements actuels.

## Menu

Le menu devient :

```text
Filtre de debruitage / nettoyage grain :

  1. Aucun [defaut]
  2. Auto - analyser la source et recommander
  3. hqdn3d (sous-menu presets + personnalise)
  4. Nettoyage grain pellicule GPU VapourSynth KNLMeansCL
  5. SMDegrain temporel + DFTTest2 CUDA
```

La lecture utilise :

```powershell
$denoiseChoice = Read-ConsoleChoice `
    -Prompt 'Choix debruitage [1-5]' `
    -AllowedValues @('1','2','3','4','5') `
    -Default '1'
```

Le sous-menu hqdn3d reste strictement inchangé :

1. `hqdn3d=0.8:0.6:1.5:1.2`
2. `hqdn3d=1.5:1.5:3:3`
3. `hqdn3d=2.5:2:5:3.5`
4. `hqdn3d=2:1.5:3:2.25`
5. `hqdn3d=4:3:6:4.5`
6. Personnalisé

Le choix du type de contenu n'est demandé que pour le choix 2 :

```text
Type de contenu :

  1. Live-action / film / serie
  2. Anime / animation 2D
```

## Sélection de la source représentative

Après validation des chemins et construction de `$normExts`, une liste dédiée à l'analyse est collectée une seule fois.

- Fichier source : ce fichier est utilisé.
- Dossier : énumération récursive avec les mêmes extensions, suffixes et exclusions de chemins internes que l'encodage.
- `ProcessBySubfolder` avec `SubfolderName` : l'analyse est limitée au sous-dossier explicitement demandé.
- Les sources situées sous la destination récursive sont exclues lorsque nécessaire.
- La liste est triée par `Length`, puis `FullName` pour garantir le déterminisme.
- Le fichier à l'index médian est choisi.
- Une liste vide produit un échec non fatal du mode Auto ; l'encodage principal conserve ensuite sa propre validation historique.

Cette collecte n'est jamais transmise aux enfants et ne change pas la liste réellement encodée.

## Contrat de `Measure-SourceGrainProfile`

Paramètres principaux :

```powershell
param(
    [Parameter(Mandatory)][string]$VideoPath,
    [Parameter(Mandatory)][ValidateSet('lsmas','ffms2')][string]$SourcePlugin,
    [Parameter(Mandatory)][string]$JobTempDir,
    [AllowEmptyString()][string]$LogDir = '',
    [ValidateRange(1,10)][int]$RequestedSampleCount = 10,
    [ValidateRange(3,5)][int]$FramesPerZone = 5
)
```

Retour :

```powershell
[pscustomobject]@{
    GrainScore        = [double]
    SpatialScore      = [double]
    TemporalScore     = [double]
    CompressionScore  = $null
    Confidence        = [double]
    SampleCount       = [int]
    ValidSampleCount  = [int]
    MeasurementStatus = [string]
    ZoneScores        = [object[]]
}
```

`MeasurementStatus` vaut `Success`, `Partial` ou `Failed`. `SampleCount` désigne le nombre de zones réellement planifiées après adaptation à la durée, et non la cible initiale de dix zones.

La fonction ne reçoit aucun `ContentType` et ne produit aucune classification ni recommandation.

## Échantillonnage

Les ratios normaux sont centralisés :

```text
0.08, 0.17, 0.26, 0.35, 0.44, 0.56, 0.65, 0.74, 0.83, 0.92
```

Chaque zone contient cinq images consécutives. Le centre est borné pour conserver toute la fenêtre dans le clip. Les centres dupliqués sont éliminés.

Pour une vidéo courte, le nombre demandé est limité au nombre de fenêtres distinctes calculables. Une seule zone valide reste exploitable avec un statut `Partial` et une confiance volontairement réduite. L'analyse ne lit jamais toutes les images sauf si la source elle-même ne contient que la petite fenêtre minimale nécessaire.

## Mesure spatiale

Pour chaque zone :

1. convertir la luminance en `GRAYS` ;
2. créer une référence DFTTest2 avec le backend NVRTC et repli CPU ;
3. imposer `tbsize=1` afin que la référence de cette métrique reste spatiale ;
4. calculer `core.std.PlaneStats(gray, denoised)` ;
5. lire exclusivement `PlaneStatsDiff` ;
6. convertir chaque différence normalisée en échelle sigma 8 bits ;
7. prendre la médiane des cinq images.

Le facteur de conversion est centralisé :

```text
MadToGaussianSigma = sqrt(pi / 2)
SpatialFrameScore  = PlaneStatsDiff × 255 × MadToGaussianSigma
```

Cette conversion est une estimation sigma fondée sur l'hypothèse que le résidu est approximativement gaussien et centré. Elle ne constitue pas une mesure universelle de bruit pour toute distribution de résidu.

L'absence de `PlaneStatsDiff` invalide la zone ; elle ne produit jamais silencieusement zéro.

`SpatialScore` est la médiane des scores spatiaux des zones valides.

## Mesure temporelle

Le résidu spatial de chaque image est obtenu par différence entre la luminance et sa référence DFTTest2. Quatre comparaisons sont effectuées entre les cinq résidus consécutifs d'une zone.

```text
MadToGaussianSigma        = sqrt(pi / 2)
TemporalIndependenceScale = sqrt(2)
TemporalPairScore         = ResidualPlaneStatsDiff × 255
                          × MadToGaussianSigma / TemporalIndependenceScale
```

La division par `√2` ramène la différence de deux résidus successifs vers une échelle comparable à un sigma individuel. Cet estimateur est heuristique et suppose que les deux composantes résiduelles successives sont approximativement indépendantes. Le mouvement, la pluie, la neige ou des changements rapides peuvent également l'augmenter.

Le score temporel d'une zone est la médiane de ses quatre paires. `TemporalScore` est la médiane des zones valides.

## `GrainScore`

Les coefficients sont centralisés et commentés. Pour chaque zone valide :

```text
SpatialWeight  = 0.55
TemporalWeight = 0.45

ZoneGrainScore = ZoneSpatialScore × SpatialWeight
               + ZoneTemporalScore × TemporalWeight
```

Le `GrainScore` global est la médiane des `ZoneGrainScore`, et non la combinaison pondérée des deux médianes globales. `SpatialScore` et `TemporalScore` restent respectivement les médianes des composantes de zone pour l'affichage et la décision de dominance.

La légère priorité spatiale limite les faux positifs dus au mouvement. `CompressionScore` est absent de toutes les formules.

## `Confidence`

Les grandeurs suivantes sont calculées sur la même distribution de `ZoneGrainScore` que celle utilisée pour le score global :

```text
Coverage    = ValidSampleCount / SampleCount
Quantity    = min(1, ValidSampleCount / 5)
GrainScore  = médiane(ZoneGrainScore)
MAD         = médiane(|ZoneGrainScore - GrainScore|)
Consistency = 1 - min(1, MAD / max(GrainScore, 1))
Confidence  = Coverage × (0.60 × Quantity + 0.40 × Consistency)
```

Le résultat est borné entre 0 et 1. Comme `SampleCount` est déjà adapté à la vidéo, `Coverage` mesure seulement les échecs parmi les zones réellement planifiées. La pénalité liée à une petite quantité absolue de données est portée uniquement par `Quantity`, ce qui évite de pénaliser deux fois une vidéo courte.

- `Success` : au moins trois zones et toutes les zones demandées sont valides.
- `Partial` : au moins une zone valide, mais moins de trois zones ou couverture incomplète.
- `Failed` : aucune zone valide.

Seuils de décision :

```text
LowConfidence  = 0.60
HighConfidence = 0.80
ThresholdMargin = 0.35
```

Une distance inférieure ou égale à `ThresholdMargin` d'un seuil déclenche la stratégie la moins agressive entre les deux classes adjacentes.

## Cache mémoire

`$script:GrainProfileCache` est un dictionnaire mémoire insensible à la casse. Sa clé est produite par `Get-FFprobeCacheKey`, donc par chemin complet, taille et `LastWriteTimeUtc.Ticks`.

Le cache stocke uniquement le profil de mesure neutre. La recommandation n'est pas mise en cache, car elle dépend du `ContentType`.

## Contrat de `Resolve-GrainRecommendation`

```powershell
param(
    [double]$GrainScore,
    [double]$SpatialScore,
    [double]$TemporalScore,
    [AllowNull()][Nullable[double]]$CompressionScore,
    [double]$Confidence,
    [ValidateSet('LiveAction','Anime')][string]$ContentType
)
```

Retour :

```powershell
[pscustomobject]@{
    Classification    = [string]
    RecommendedFilter = [string]
    RecommendedHqdn3d = [string]
    RecommendedThSAD  = [Nullable[int]]
    RecommendedTr     = [Nullable[int]]
    Reason            = [string]
}
```

Le paramètre nullable `CompressionScore` est accepté pour conserver le contrat demandé, mais il n'est lu dans aucune branche de décision de la V1.

## Seuils et dominance

Seuils de base :

```text
VeryLight = 2.5
Light     = 4.5
Moderate  = 7.0
Heavy     = 11.0
```

Ils sont heuristiques et devront être recalibrés sur des sources réelles.

Une dominance exige les deux conditions suivantes :

```text
DominanceRatio = 1.35
DominanceDelta = 1.50
```

- `TemporalGrain` : `TemporalScore >= SpatialScore × DominanceRatio` et différence d'au moins `DominanceDelta`.
- `SpatialNoise` : `SpatialScore >= TemporalScore × DominanceRatio` et différence d'au moins `DominanceDelta`.

Ces classifications spécialisées ne remplacent une classe de base que si le score dominant atteint au moins `Light`.

## Politique Live-action

| Situation | Classification | Recommandation |
|---|---|---|
| `GrainScore < 2.5` | `Clean` | `None` |
| `2.5 <= GrainScore < 4.5` | `VeryLightGrain` | `None` |
| `4.5 <= GrainScore < 7`, ambigu ou temporel modéré | `LightGrain` | `hqdn3d=2:1.5:3:2.25` |
| même plage, spatial nettement supérieur et confiance suffisante | `SpatialNoise` | `KNLMeansCL` |
| `7 <= GrainScore < 11`, confiance suffisante | `ModerateFilmGrain` ou `TemporalGrain` | `SMDegrain`, `thSAD=300`, `tr=2` |
| `GrainScore >= 11`, confiance suffisante | `HeavyGrain` | `SMDegrain`, `thSAD=400`, `tr=2` |
| `GrainScore >= 14`, dominance temporelle et confiance >= 0.80 | `HeavyGrain` | `SMDegrain`, `thSAD=500`, `tr=3` |

Le profil `hqdn3d=2.5:2:5:3.5` n'est proposé que lorsque les composantes spatiale et temporelle sont toutes deux clairement élevées et que le score n'est pas proche d'un seuil. Dans le doute, le profil grain pellicule doux est préféré.

## Politique Anime

| Situation | Classification | Recommandation |
|---|---|---|
| `GrainScore < 2.5` | `Clean` | `None` |
| `2.5 <= GrainScore < 4.5` | `VeryLightGrain` | `None` |
| `4.5 <= GrainScore`, sans dominance spatiale forte | `LightGrain` | `hqdn3d=0.8:0.6:1.5:1.2` |
| dominance spatiale forte, temporal relativement faible | `SpatialNoise` | `hqdn3d=1.5:1.5:3:3` |
| temporal fortement dominant, `TemporalScore >= 7`, confiance >= 0.80 | `TemporalGrain` | `SMDegrain`, `thSAD=225`, `tr=1` |
| temporal fortement dominant, `TemporalScore >= 11`, confiance >= 0.80 | `TemporalGrain` | `SMDegrain`, `thSAD=250`, `tr=2` |

Anime ne recommande jamais automatiquement `thSAD=400`, `thSAD=500` ou `tr=3`. Un `GrainScore >= 7` sans dominance temporelle fiable reste hqdn3d.

## Stratégie de faible confiance

Si `Confidence < 0.60` ou si le score est à moins de `0.35` d'un seuil :

- aucun KNLMeansCL ou SMDegrain n'est recommandé ;
- Live-action utilise `None` sous `Light`, sinon `hqdn3d=2:1.5:3:2.25` ;
- Anime utilise `None` sous `Light`, sinon `hqdn3d=0.8:0.6:1.5:1.2`.

L'ordre de prudence est : `None`, hqdn3d léger, hqdn3d renforcé, KNLMeansCL ou SMDegrain.

## Interaction et application

`Invoke-PendingInteractiveGrainAnalysis` :

1. vérifie que l'analyse a été demandée et non encore exécutée ;
2. choisit la source représentative ;
3. consulte le cache puis appelle `Measure-SourceGrainProfile` si nécessaire ;
4. affiche les scores, `Compression : non mesure`, la confiance arrondie en pourcentage et le statut ;
5. appelle `Resolve-GrainRecommendation` uniquement si le statut n'est pas `Failed` ;
6. affiche classification, filtre, paramètres et raison ;
7. demande `Appliquer cette recommandation ? [O/n]` avec le mécanisme existant ;
8. applique uniquement après confirmation ;
9. positionne `$script:GrainAnalysisCompleted = $true` dans tous les cas pour empêcher une seconde analyse.

Application :

- `None` : aucun changement.
- `hqdn3d` : insertion au début de la liste interactive conservée, puis reconstruction par `($selectedFilters -join ',')` ; vibrance et CAS gardent leur ordre.
- `KNLMeansCL` : affectation de l'implémentation existante uniquement si `VapourSynthFilter` n'a pas été fourni explicitement.
- `SMDegrain` : affectation de l'implémentation existante, `SmDegrainAutoTune='Off'`, puis paramètres recommandés uniquement pour les paramètres non explicitement liés.

Si un paramètre explicite empêche l'application fidèle, il reste prioritaire et un avertissement expose le paramètre effectif. Aucun paramètre explicite n'est écrasé.

Le mode manuel SMDegrain avec son choix historique `Auto-calibrage` reste distinct. Son appel existant à `Measure-SourceNoiseLevel` demeure autorisé par compatibilité ; il n'est pas déclenché par le nouveau mode Auto.

## Compatibilité de `Measure-SourceNoiseLevel`

`Measure-SourceNoiseLevel` devient un wrapper de `Measure-SourceGrainProfile` et conserve le retour :

```powershell
@{
    Sigma = [double]
    thSAD = [int]
    tr = [int]
}
```

`Sigma` reçoit `GrainScore`. Les paliers historiques du wrapper restent centralisés pour préserver le comportement attendu du mode manuel SMDegrain Auto. En cas d'échec, le wrapper conserve son repli historique `thSAD=300`, `tr=2`.

## Prérequis et repli

L'échec de la mesure pour une des raisons suivantes n'est jamais fatal :

- source illisible ;
- durée ou nombre d'images indisponible ;
- VapourSynth, source plugin ou DFTTest2 indisponible ;
- backend NVRTC et backend CPU tous deux en échec ;
- aucune zone exploitable ;
- résultat Python absent ou non conforme.

Le message utilisateur est :

```text
Analyse automatique du grain impossible.
Aucun filtre automatique ne sera applique.
```

Si une recommandation KNLMeansCL ou SMDegrain confirmée échoue à la validation des prérequis, le mode Auto avertit, remet le filtre automatique à `Off` et continue. Le comportement fatal historique d'un filtre VapourSynth demandé manuellement ou explicitement reste inchangé.

## Logs

Les lignes console et le fichier texte utilisent le préfixe `[GrainAnalysis]` :

```text
[GrainAnalysis] Source=...
[GrainAnalysis] ContentType=...
[GrainAnalysis] RequestedSamples=...
[GrainAnalysis] ValidSamples=...
[GrainAnalysis] GrainScore=...
[GrainAnalysis] SpatialScore=...
[GrainAnalysis] TemporalScore=...
[GrainAnalysis] Compression=NotMeasured
[GrainAnalysis] Confidence=...
[GrainAnalysis] Classification=...
[GrainAnalysis] RecommendedFilter=...
```

Le fichier est écrit avec `Write-JobTextLog` dans la racine de logs déjà choisie par le script : `LogRoot`, ProgramData pour une sortie réseau, ou `_abav1_logs` sous la destination locale. Aucun second système de logs n'est créé.

## Tests et critères d'acceptation

Un nouveau fichier cible est créé :

`C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

Les tests suivent RED, GREEN, REFACTOR et couvrent :

1. extraction et test indépendant de `Resolve-GrainRecommendation` ;
2. Live-action propre : `1.5` donne `Clean/None` ;
3. Live-action léger : environ `5` donne hqdn3d ;
4. Live-action temporel modéré : environ `8`, temporal dominant, donne SMDegrain `300/2` ;
5. Live-action fort : supérieur à `11` donne SMDegrain sans escalade `500/3` injustifiée ;
6. Anime propre : `None` ;
7. Anime léger : profil `0.8:0.6:1.5:1.2` ;
8. Anime spatial : profil `1.5:1.5:3:3` ;
9. Anime élevé non temporel : aucun SMDegrain agressif ;
10. Anime réellement temporel : uniquement `225/1` ou `250/2` ;
11. mesures identiques `6/6/5/0.9` : paramètres différents entre Live-action et Anime ;
12. confiance `0.4` : aucun filtre agressif ;
13. `CompressionScore=$null` accepté et sans effet ;
14. menu principal `1=None, 2=Auto, 3=hqdn3d, 4=KNLMeansCL, 5=SMDegrain` ;
15. sous-menu hqdn3d et valeurs historiques inchangés ;
16. `-VideoFilter` explicite : aucun menu VideoFilter et valeur inchangée ;
17. `-VapourSynthFilter` explicite : aucune écrasement ;
18. erreur de mesure : avertissement, aucun filtre, poursuite ;
19. analyse partielle : statut et confiance réduite ;
20. hqdn3d Auto combiné avec vibrance et CAS sans espaces ;
21. propagation de VideoFilter, VapourSynthFilter et paramètres SMDegrain aux enfants ;
22. absence d'appel d'analyse Auto dans les enfants ;
23. cache : deux appels racine identiques ne lancent qu'une mesure ;
24. échantillonnage normal dix zones, cinq images et `SampleCount=10` ;
25. vidéo courte : `SampleCount` adapté, `Coverage` calculé sur ce nombre adapté et pénalité portée par `Quantity` ;
26. `Compression : non mesure` et log `Compression=NotMeasured` ;
27. wrapper `Measure-SourceNoiseLevel` compatible ;
28. absence de `PlaneStatsStdDev`, présence obligatoire de `PlaneStatsDiff`, `sqrt(pi/2)` et `sqrt(2)` centralisés ;
29. `GrainScore` égal à la médiane des `ZoneGrainScore`, avec MAD calculé sur cette même distribution.

Validation finale obligatoire :

- parseur PowerShell du script et du test : zéro erreur ;
- PSScriptAnalyzer sévérité `Error` : zéro constat ;
- suite cible complète ;
- tests existants pertinents du script ;
- dry-run interactif sur une source synthétique ;
- dry-run paramètres explicites ;
- dry-run `Jobs=2` confirmant la propagation ;
- test fonctionnel court de mesure VapourSynth sur une source synthétique propre et une source à bruit temporel ;
- comparaison du diff avec la sauvegarde horodatée pour confirmer l'absence de refonte globale.

## Sauvegarde et politique de modification

Avant la première modification du script, créer :

```text
C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1.bak-YYYYMMDD-HHMMSS
```

Vérifier la copie par SHA-256 avant d'éditer. Le fichier de test est créé avant le code de production. Les modifications de production suivent les cycles TDD et restent limitées aux fonctions et points d'appel décrits dans cette spécification.

## Documentation et limite de contexte

`C:\ffmpeg\encodeuse.v3.vapoursynth.context.md` décrit actuellement `encodeuse.v3.vapoursynth.multipilot.ps1`, pas le script compteur ciblé. Il sert d'historique mais ne doit pas être réécrit comme s'il suivait la cible. Le rapport final doit signaler explicitement cette limite.

## Rapport final

Le rapport final doit fournir les quinze éléments demandés : fichier modifié, fonctions ajoutées, fonctions modifiées, algorithme, formule de `GrainScore`, calcul de `Confidence`, seuils, politique Live-action, politique Anime, fallback, cache, résultat du parseur, tests exécutés, limitations et diff synthétique des zones importantes.
