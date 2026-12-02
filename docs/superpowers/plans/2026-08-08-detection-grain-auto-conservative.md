# Détection automatique conservative du grain — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ajouter au script compteur un mode Auto qui analyse une source représentative une seule fois, recommande un filtre existant selon une politique Live-action/Anime conservative, demande confirmation et ne perturbe aucun pilote ni job enfant.

**Architecture:** Le menu mémorise la demande et le type de contenu. Après validation et collecte des sources, une couche de mesure neutre produit des scores de zone, une couche de décision pure recommande un filtre, puis une couche interactive affiche, confirme et applique par les mécanismes existants. `CompressionScore` reste nullable et entièrement hors des calculs.

**Tech Stack:** Windows 11 25H2, PowerShell 7.6.3, VapourSynth R76, Python 3.12, DFTTest2 NVRTC avec repli CPU, FFmpeg/FFprobe, Pester 6, PSScriptAnalyzer 1.25.

## Global Constraints

- Fichier de production unique : `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`.
- Créer et vérifier une sauvegarde horodatée avant toute modification du script.
- Aucune refonte globale ni modification du multipilote, VMAF, CRF/CQ, audio, HDR, QTGMC, ETA, `MaxFailures`, mux ou publication.
- Aucune question interactive dans un enfant ou job parallèle.
- `CompressionScore = $null` et aucune lecture décisionnelle de cette propriété en V1.
- `GrainScore = median(ZoneSpatialScore × 0.55 + ZoneTemporalScore × 0.45)`.
- MAD et `Consistency` calculés sur les mêmes `ZoneGrainScore`.
- `SampleCount` est le nombre de zones réellement planifiées après adaptation.
- Les paramètres explicitement liés gardent toujours priorité.
- Les choix manuels hqdn3d, KNLMeansCL et SMDegrain restent fonctionnellement inchangés.
- Toute erreur du nouveau mode Auto est non fatale et applique `None`.
- TDD strict : chaque comportement de production est précédé d'un test observé en échec pour la raison attendue.

---

### Task 1: Créer le harnais cible et le moteur de recommandation

**Files:**
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1` près des helpers interactifs, avant `Invoke-InteractiveConsoleStartup`

**Interfaces:**
- Consumes: valeurs numériques déjà calculées et `ContentType=LiveAction|Anime`.
- Produces: `Resolve-GrainRecommendation` avec les propriétés `Classification`, `RecommendedFilter`, `RecommendedHqdn3d`, `RecommendedThSAD`, `RecommendedTr`, `Reason`.

- [ ] **Step 1: Écrire le harnais d'extraction AST et les premiers tests RED**

Le test charge uniquement les fonctions nommées, sans exécuter le corps principal du script :

```powershell
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'

function Import-FunctionFromScript {
    param([Parameter(Mandatory)][string]$Name)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $scriptPath, [ref]$tokens, [ref]$errors
    )
    if ($errors.Count -ne 0) { throw "Script non analysable : $($errors[0].Message)" }
    $functionAst = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name
    }, $true) | Select-Object -First 1
    if ($null -eq $functionAst) { throw "Fonction absente : $Name" }
    Invoke-Expression $functionAst.Extent.Text
}

Describe 'Resolve-GrainRecommendation' {
    BeforeAll { Import-FunctionFromScript -Name 'Resolve-GrainRecommendation' }

    It 'retourne Clean et None pour une source Live-action propre' {
        $r = Resolve-GrainRecommendation -GrainScore 1.5 -SpatialScore 1.6 `
            -TemporalScore 1.4 -CompressionScore $null -Confidence 0.9 -ContentType LiveAction
        $r.Classification | Should -Be 'Clean'
        $r.RecommendedFilter | Should -Be 'None'
    }

    It 'différencie Anime et Live-action avec les mêmes mesures' {
        $live = Resolve-GrainRecommendation -GrainScore 6 -SpatialScore 6 `
            -TemporalScore 5 -CompressionScore $null -Confidence 0.9 -ContentType LiveAction
        $anime = Resolve-GrainRecommendation -GrainScore 6 -SpatialScore 6 `
            -TemporalScore 5 -CompressionScore $null -Confidence 0.9 -ContentType Anime
        $live.RecommendedHqdn3d | Should -Be 'hqdn3d=2:1.5:3:2.25'
        $anime.RecommendedHqdn3d | Should -Be 'hqdn3d=0.8:0.6:1.5:1.2'
    }

    It 'n utilise jamais CompressionScore pour changer la décision' {
        $without = Resolve-GrainRecommendation -GrainScore 6 -SpatialScore 6 `
            -TemporalScore 5 -CompressionScore $null -Confidence 0.9 -ContentType Anime
        $with = Resolve-GrainRecommendation -GrainScore 6 -SpatialScore 6 `
            -TemporalScore 5 -CompressionScore 99 -Confidence 0.9 -ContentType Anime
        ($with | Select-Object Classification,RecommendedFilter,RecommendedHqdn3d,RecommendedThSAD,RecommendedTr | ConvertTo-Json -Compress) |
            Should -Be ($without | Select-Object Classification,RecommendedFilter,RecommendedHqdn3d,RecommendedThSAD,RecommendedTr | ConvertTo-Json -Compress)
    }
}
```

- [ ] **Step 2: Exécuter et constater l'échec RED**

```powershell
rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -Output Detailed"
```

Attendu : échec explicite `Fonction absente : Resolve-GrainRecommendation`.

- [ ] **Step 3: Implémenter la fonction pure minimale**

La fonction contient une table locale unique de seuils et applique d'abord le repli faible confiance/proximité, puis les politiques Anime et Live-action. Les valeurs de retour nullables sont construites explicitement :

```powershell
function Resolve-GrainRecommendation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][double]$GrainScore,
        [Parameter(Mandatory)][double]$SpatialScore,
        [Parameter(Mandatory)][double]$TemporalScore,
        [AllowNull()][Nullable[double]]$CompressionScore,
        [Parameter(Mandatory)][ValidateRange(0.0,1.0)][double]$Confidence,
        [Parameter(Mandatory)][ValidateSet('LiveAction','Anime')][string]$ContentType
    )

    $policy = [ordered]@{
        VeryLight = 2.5; Light = 4.5; Moderate = 7.0; Heavy = 11.0
        LowConfidence = 0.60; HighConfidence = 0.80; ThresholdMargin = 0.35
        DominanceRatio = 1.35; DominanceDelta = 1.50
    }
    # CompressionScore est volontairement ignoré en V1.
    $baseClassification = if ($GrainScore -lt $policy.VeryLight) { 'Clean' }
        elseif ($GrainScore -lt $policy.Light) { 'VeryLightGrain' }
        elseif ($GrainScore -lt $policy.Moderate) { 'LightGrain' }
        elseif ($GrainScore -lt $policy.Heavy) { 'ModerateFilmGrain' }
        else { 'HeavyGrain' }

    $temporalDominant = $TemporalScore -ge $policy.Light -and
        $TemporalScore -ge ($SpatialScore * $policy.DominanceRatio) -and
        ($TemporalScore - $SpatialScore) -ge $policy.DominanceDelta
    $spatialDominant = $SpatialScore -ge $policy.Light -and
        $SpatialScore -ge ($TemporalScore * $policy.DominanceRatio) -and
        ($SpatialScore - $TemporalScore) -ge $policy.DominanceDelta

    $classification = if ($baseClassification -eq 'HeavyGrain') { 'HeavyGrain' }
        elseif ($temporalDominant) { 'TemporalGrain' }
        elseif ($spatialDominant) { 'SpatialNoise' }
        else { $baseClassification }
    $nearThreshold = @($policy.VeryLight,$policy.Light,$policy.Moderate,$policy.Heavy |
        Where-Object { [Math]::Abs($GrainScore - [double]$_) -le $policy.ThresholdMargin }).Count -gt 0

    $filter = 'None'; $hqdn3d = ''; $thSAD = $null; $tr = $null
    if ($Confidence -lt $policy.LowConfidence -or $nearThreshold) {
        if ($GrainScore -ge $policy.Light) {
            $filter = 'hqdn3d'
            $hqdn3d = if ($ContentType -eq 'Anime') {
                'hqdn3d=0.8:0.6:1.5:1.2'
            } else {
                'hqdn3d=2:1.5:3:2.25'
            }
        }
        $reason = 'Confiance faible ou score proche d un seuil : traitement prudent.'
    } elseif ($ContentType -eq 'Anime') {
        if ($GrainScore -lt $policy.Light) {
            $reason = 'Source Anime propre ou grain tres leger.'
        } elseif ($temporalDominant -and $TemporalScore -ge 11.0 -and $Confidence -ge $policy.HighConfidence) {
            $filter = 'SMDegrain'; $thSAD = 250; $tr = 2
            $reason = 'Bruit temporel Anime fort, dominant et coherent.'
        } elseif ($temporalDominant -and $TemporalScore -ge 7.0 -and $Confidence -ge $policy.HighConfidence) {
            $filter = 'SMDegrain'; $thSAD = 225; $tr = 1
            $reason = 'Bruit temporel Anime confirme ; SMDegrain leger uniquement.'
        } elseif ($spatialDominant) {
            $filter = 'hqdn3d'; $hqdn3d = 'hqdn3d=1.5:1.5:3:3'
            $reason = 'Composante spatiale dominante ; profil Anime compression.'
        } else {
            $filter = 'hqdn3d'; $hqdn3d = 'hqdn3d=0.8:0.6:1.5:1.2'
            $reason = 'Politique Anime conservative : preservation des contours et aplats.'
        }
    } else {
        if ($GrainScore -lt $policy.Light) {
            $reason = 'Source Live-action propre ou grain tres leger.'
        } elseif ($GrainScore -ge 14.0 -and $temporalDominant -and $Confidence -ge $policy.HighConfidence) {
            $filter = 'SMDegrain'; $thSAD = 500; $tr = 3
            $reason = 'Grain temporel tres fort, dominant et coherent.'
        } elseif ($GrainScore -ge $policy.Heavy) {
            $filter = 'SMDegrain'; $thSAD = 400; $tr = 2
            $reason = 'Grain Live-action fort avec confiance suffisante.'
        } elseif ($GrainScore -ge $policy.Moderate) {
            $filter = 'SMDegrain'; $thSAD = 300; $tr = 2
            $reason = 'Grain Live-action modere avec confiance suffisante.'
        } elseif ($spatialDominant) {
            $filter = 'KNLMeansCL'
            $reason = 'Bruit spatial nettement dominant.'
        } else {
            $filter = 'hqdn3d'
            $hqdn3d = if ($SpatialScore -ge 6.0 -and $TemporalScore -ge 6.0) {
                'hqdn3d=2.5:2:5:3.5'
            } else {
                'hqdn3d=2:1.5:3:2.25'
            }
            $reason = 'Grain Live-action leger ; hqdn3d avant un filtre VapourSynth.'
        }
    }
    return [pscustomobject]@{
        Classification = $classification
        RecommendedFilter = $filter
        RecommendedHqdn3d = $hqdn3d
        RecommendedThSAD = $thSAD
        RecommendedTr = $tr
        Reason = $reason
    }
}
```

La mise en œuvre GREEN doit coder toutes les branches de la table validée, sans lire `$CompressionScore`.

- [ ] **Step 4: Ajouter les cas numériques complets avant chaque branche de production restante**

Ajouter successivement un test, constater son échec, puis coder la branche minimale pour : Live-action léger, temporel modéré, fort, escalade très forte ; Anime propre, léger, spatial, temporel léger/fort ; faible confiance ; marge de seuil. Les attentes littérales sont celles de la spécification, notamment Anime jamais `400`, `500` ou `tr=3`.

- [ ] **Step 5: Exécuter la suite et confirmer GREEN**

Attendu : tous les tests `Resolve-GrainRecommendation` passent sans avertissement.

---

### Task 2: Agréger les scores de zone et calculer la confiance

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`

**Interfaces:**
- Consumes: objets de zone `{ SpatialScore, TemporalScore }`, `SampleCount` planifié.
- Produces: `Get-GrainProfileAggregate` avec `GrainScore`, `SpatialScore`, `TemporalScore`, `CompressionScore=$null`, `Confidence`, comptes, statut et `ZoneScores`.

- [ ] **Step 1: Écrire les tests RED de médiane, MAD, SampleCount et CompressionScore**

```powershell
Describe 'Get-GrainProfileAggregate' {
    BeforeAll { Import-FunctionFromScript -Name 'Get-GrainProfileAggregate' }

    It 'utilise la médiane des ZoneGrainScore et non les médianes recombinées' {
        $zones = @(
            [pscustomobject]@{ SpatialScore = 1.0; TemporalScore = 9.0 },
            [pscustomobject]@{ SpatialScore = 5.0; TemporalScore = 5.0 },
            [pscustomobject]@{ SpatialScore = 9.0; TemporalScore = 1.0 }
        )
        $p = Get-GrainProfileAggregate -ZoneScores $zones -SampleCount 3
        $p.GrainScore | Should -Be 5.0
        $p.CompressionScore | Should -BeNullOrEmpty
    }

    It 'ne pénalise Coverage que pour les zones planifiées invalides' {
        $zones = @(
            [pscustomobject]@{ SpatialScore = 4.0; TemporalScore = 4.0 },
            [pscustomobject]@{ SpatialScore = 4.0; TemporalScore = 4.0 }
        )
        $p = Get-GrainProfileAggregate -ZoneScores $zones -SampleCount 2
        $p.SampleCount | Should -Be 2
        $p.ValidSampleCount | Should -Be 2
        $p.Confidence | Should -Be 0.64
        $p.MeasurementStatus | Should -Be 'Partial'
    }

    It 'réduit Confidence lorsque la distribution de zone est dispersée' {
        $stable = Get-GrainProfileAggregate -ZoneScores @(
            [pscustomobject]@{ SpatialScore=5.0;TemporalScore=5.0 },
            [pscustomobject]@{ SpatialScore=5.0;TemporalScore=5.0 },
            [pscustomobject]@{ SpatialScore=5.0;TemporalScore=5.0 },
            [pscustomobject]@{ SpatialScore=5.0;TemporalScore=5.0 },
            [pscustomobject]@{ SpatialScore=5.0;TemporalScore=5.0 }
        ) -SampleCount 5
        $dispersed = Get-GrainProfileAggregate -ZoneScores @(
            [pscustomobject]@{ SpatialScore=1.0;TemporalScore=1.0 },
            [pscustomobject]@{ SpatialScore=3.0;TemporalScore=3.0 },
            [pscustomobject]@{ SpatialScore=5.0;TemporalScore=5.0 },
            [pscustomobject]@{ SpatialScore=9.0;TemporalScore=9.0 },
            [pscustomobject]@{ SpatialScore=15.0;TemporalScore=15.0 }
        ) -SampleCount 5
        $stable.Confidence | Should -BeGreaterThan $dispersed.Confidence
    }
}
```

- [ ] **Step 2: Vérifier RED**

Attendu : fonction absente.

- [ ] **Step 3: Implémenter l'agrégateur minimal**

Réutiliser `Get-MedianDouble`. Pour que l'extraction de test reste autonome, importer aussi cette fonction et `ConvertTo-NullableDoubleInvariant` dans `BeforeAll`.

Le calcul de chaque zone est exactement :

```powershell
$zoneGrain = ([double]$zone.SpatialScore * 0.55) + ([double]$zone.TemporalScore * 0.45)
```

Le MAD utilise les `ZoneGrainScore` déjà matérialisés. `Coverage`, `Quantity`, `Consistency` et `Confidence` suivent la spécification sans arrondi interne ; seuls les affichages sont arrondis.

- [ ] **Step 4: Vérifier GREEN et les mutations**

Modifier mentalement `0.55`, remplacer la médiane par la moyenne, utiliser `10` au dénominateur de Coverage ou attribuer `0.0` à CompressionScore : au moins un test doit échouer pour chaque mutation.

---

### Task 3: Mesurer les zones VapourSynth et conserver le wrapper historique

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:5331` (`Measure-SourceNoiseLevel`)

**Interfaces:**
- Consumes: chemin vidéo, plugin source, dossier temporaire, dossier de logs.
- Produces: `Measure-SourceGrainProfile`; wrapper compatible `{ Sigma, thSAD, tr }`.

- [ ] **Step 1: Écrire le test RED du contrat d'échec et du wrapper**

Importer `Measure-SourceGrainProfile` et `Measure-SourceNoiseLevel`. Appeler la fonction avec un chemin inexistant et vérifier un objet `Failed` non fatal, `CompressionScore=$null`, scores nuls et confiance nulle. Le wrapper doit retourner `thSAD=300`, `tr=2`.

- [ ] **Step 2: Vérifier RED**

Attendu : `Measure-SourceGrainProfile` absente.

- [ ] **Step 3: Implémenter la génération Python de mesure**

Le script Python embarqué :

- charge la source avec FFMS2 ou L-SMASH ;
- calcule les centres uniques à partir des ratios validés ;
- adapte `planned_count` avant toute mesure ;
- extrait cinq images consécutives par zone ;
- convertit en GRAYS ;
- appelle `dfttest2.DFTTest(gray_zone, sigma=30.0, tbsize=1, backend=dfttest2.Backend.NVRTC())` avec le même appel utilisant `dfttest2.Backend.CPU()` en repli ;
- lit `PlaneStatsDiff` pour le spatial ;
- construit le résidu avec `MakeDiff` et compare les quatre paires successives ;
- centralise `MAD_TO_GAUSSIAN_SIGMA = math.sqrt(math.pi / 2.0)` et `TEMPORAL_INDEPENDENCE_SCALE = math.sqrt(2.0)` ;
- retourne une seule ligne JSON préfixée `RESULT_GRAIN_PROFILE:` avec `sample_count` et les zones valides ;
- écrit une ligne `ZONE_ERROR:` par zone invalide sans arrêter les autres zones.

La fonction PowerShell parse le JSON, appelle `Get-GrainProfileAggregate`, complète le statut et met en cache le résultat.

- [ ] **Step 4: Transformer `Measure-SourceNoiseLevel` en wrapper compatible**

Le wrapper appelle la nouvelle mesure, mappe `GrainScore` vers `Sigma`, conserve les paliers historiques et le repli `300/2`. Aucun appel existant ne change de signature.

- [ ] **Step 5: Test fonctionnel synthétique RED/GREEN**

Créer dans un dossier temporaire marqué par le test :

```powershell
$fixtureRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("grain-tests-{0:N}" -f [guid]::NewGuid())
New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
$cleanPath = Join-Path $fixtureRoot 'clean.mkv'
$noisePath = Join-Path $fixtureRoot 'temporal-noise.mkv'
rtk ffmpeg -y -f lavfi -i 'testsrc2=size=640x360:rate=24:duration=8' -pix_fmt yuv420p $cleanPath
rtk ffmpeg -y -f lavfi -i 'testsrc2=size=640x360:rate=24:duration=8' -vf 'noise=alls=18:allf=t' -pix_fmt yuv420p $noisePath
```

Vérifier pour les deux sources : statut non `Failed`, `SampleCount` adapté, cinq images par zone, Compression null. Vérifier que la source bruitée a un `TemporalScore` supérieur à la source propre sans figer une valeur dépendante du backend.

---

### Task 4: Intégrer le menu, la source représentative et l'interaction différée

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:883-1167`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:10554-10773`

**Interfaces:**
- Consumes: choix Auto, type de contenu, `$inputItem`, `$normExts`, chemins source/sortie.
- Produces: une analyse racine unique et paramètres effectifs appliqués avant tout appel série ou encodage.

- [ ] **Step 1: Écrire les tests RED de sélection et d'application**

Ajouter des fonctions pures testables :

```powershell
function Select-GrainAnalysisRepresentativeSource {
    param([Parameter(Mandatory)][System.IO.FileInfo[]]$Candidates)
}

function Apply-GrainRecommendation {
    param(
        [Parameter(Mandatory)][object]$Recommendation,
        [Parameter(Mandatory)][System.Collections.Generic.List[string]]$SelectedFilters,
        [AllowEmptyCollection()][string[]]$InitialParameterNames = @()
    )
}
```

Tests : tri taille puis chemin, sélection médiane déterministe ; hqdn3d inséré avant vibrance/CAS ; `None` ne change rien ; recommandation SMDegrain positionne AutoTune Off et respecte les noms explicitement liés.

- [ ] **Step 2: Vérifier RED**

Attendu : fonctions absentes.

- [ ] **Step 3: Modifier le menu minimalement**

- renuméroter hqdn3d/KNLMeansCL/SMDegrain en 3/4/5 ;
- ajouter le choix 2 Auto et la question de type ;
- mémoriser la liste `$selectedFilters` dans une variable script uniquement pour cette exécution interactive ;
- empêcher le second menu VapourSynth quand Auto est en attente ;
- ne changer aucune valeur du sous-menu hqdn3d ni des profils SMDegrain manuels.

- [ ] **Step 4: Collecter les candidats et appeler l'interaction une seule fois**

Après `$normExts` et avant les branches de traitement, collecter les candidats avec les filtres existants, choisir la médiane, puis appeler :

```powershell
Invoke-PendingInteractiveGrainAnalysis `
    -Candidates $grainCandidates `
    -JobTempDir $effectiveWorkRoot `
    -LogDir $grainLogDir
```

Le marqueur `$script:GrainAnalysisCompleted` est posé dans un `finally` afin qu'un échec ne provoque jamais une seconde tentative plus loin.

- [ ] **Step 5: Afficher, confirmer et appliquer**

L'affichage contient `Compression          : non mesure`. La confirmation utilise `Read-ConsoleYesNo -Default $true`. Le refus laisse tous les filtres inchangés.

Pour SMDegrain Auto recommandé, appliquer `SmDegrainAutoTune='Off'` et les valeurs recommandées, sous réserve des paramètres explicitement liés. Pour un `VapourSynthFilter` explicite incompatible, avertir et ne pas l'écraser.

- [ ] **Step 6: Vérifier GREEN avec tests unitaires puis dry-run interactif**

Le dry-run utilise `-PathPicker Console`, une source synthétique et des entrées redirigées. Vérifier dans la sortie : menu 1-5, question Anime/Live-action uniquement en Auto, scores, compression non mesurée, confirmation, et chaîne finale sans espaces.

---

### Task 5: Logs, cache, prérequis et propagation

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`

**Interfaces:**
- Consumes: profil, recommandation, répertoire de log existant, paramètres liés.
- Produces: log `[GrainAnalysis]`, cache mémoire, fallback de prérequis non fatal et paramètres enfants inchangés.

- [ ] **Step 1: Écrire les tests RED cache/log/fallback**

Tester le comportement observable : deux invocations avec la même clé retournent le même profil et un seul fichier de mesure Python est exécuté ; le log contient `Compression=NotMeasured` ; une validation VapourSynth simulée en échec par une dépendance injectée au niveau de l'orchestrateur Auto retourne `Off` et un avertissement, sans throw.

- [ ] **Step 2: Implémenter en réutilisant les helpers existants**

- clé via `Get-FFprobeCacheKey` ;
- dictionnaire `$script:GrainProfileCache` ;
- log via `Write-JobTextLog` ;
- console avec le même tableau de lignes ;
- `Assert-VapourSynthPrerequisites` conservé fatal pour les demandes manuelles ; appel Auto entouré d'un repli local non fatal ;
- aucune nouvelle écriture de paramètres dans les jobs.

- [ ] **Step 3: Tester la propagation réelle**

Exécuter un dry-run `Jobs=2` avec recommandation hqdn3d puis SMDegrain et vérifier les paramètres effectifs passés par `Get-ParallelChildParameters`. Confirmer que `SmDegrainAutoTune=Off` évite `Measure-SourceGrainProfile` dans les enfants.

---

### Task 6: Gate complet et rapport de conformité

**Files:**
- Verify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Verify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Verify: sauvegarde horodatée créée avant production

**Interfaces:**
- Consumes: implémentation complète.
- Produces: preuves de parse, analyse statique, tests et diff limité.

- [ ] **Step 1: Parseur PowerShell**

Exécuter `Parser.ParseFile` sur production et test ; attendu zéro erreur pour chacun.

- [ ] **Step 2: PSScriptAnalyzer**

Exécuter `Invoke-ScriptAnalyzer -Severity Error` séparément sur chaque fichier ; attendu zéro constat.

- [ ] **Step 3: Suite cible complète**

Exécuter Pester avec sortie détaillée ; attendu zéro test échoué.

- [ ] **Step 4: Tests existants pertinents**

Exécuter au minimum `encodeuse.v3.vapoursynth.AutoCalibration.Tests.ps1` après l'avoir rendu paramétrable pour la cible sans modifier son contrôle de `PlaneStatsDiff`, puis les suites Encodeuse présentes et applicables au script compteur.

- [ ] **Step 5: Dry-runs obligatoires**

Valider : menu, Live-action, Anime, faible confiance, paramètres explicites, échec analyse, combinaison hqdn3d/vibrance/CAS et `Jobs=2`.

- [ ] **Step 6: Diff et invariants**

Comparer le script à la sauvegarde horodatée. Vérifier qu'aucune zone multipilote, VMAF, CRF/CQ, audio, HDR, QTGMC, ETA, mux ou publication n'a changé hors propagation strictement requise.

- [ ] **Step 7: Rapport final en quinze parties**

Présenter les quinze éléments exigés et signaler que le contexte existant suit `multipilot.ps1`, pas la cible compteur.
