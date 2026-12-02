# Live-action Fine Grain Detection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Détecter le grain fin de pellicule dans `L'Arbre de Noël (1969).mkv` et les autres films Live-action sans déclencher de débruitage destructeur.

**Architecture:** Conserver intégralement la mesure par zones et introduire un seuil de visibilité propre au type de contenu dans `Resolve-GrainRecommendation`. La détection (`0,85` Live-action) est séparée du premier seuil de filtrage (`4,5`).

**Tech Stack:** PowerShell 7, Pester, VapourSynth, DFTTest2, FFmpeg/FFprobe via `rtk`.

## Global Constraints

- Windows 11 25H2 et PowerShell 7 uniquement.
- Sauvegarde horodatée avec SHA256 avant modification du script de production.
- Correction minimale ; aucune modification de la mesure, de l'agrégation ou des filtres.
- `CompressionScore` reste `$null` et le fallback reste non fatal.
- L'analyse Auto reste sans interaction et analyse chaque film avant les jobs.

---

### Task 1: Recalibrer la frontière de visibilité

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`

**Interfaces:**
- Consumes: `Resolve-GrainRecommendation(GrainScore, SpatialScore, TemporalScore, CompressionScore, Confidence, ContentType)`.
- Produces: classifications `Clean` ou `VeryLightGrain` recalibrées, sans changement du schéma de retour.

- [x] **Step 1: Créer et vérifier les sauvegardes horodatées**

Copier le script et son test vers des fichiers `.bak-YYYYMMDD-HHmmss`, puis
comparer les SHA256 source/sauvegarde.

- [x] **Step 2: Écrire les tests RED**

Ajouter les cas suivants au premier `Describe` :

```powershell
It 'detecte le grain fin coherent de L Arbre de Noel sans le filtrer' {
    $result = Resolve-GrainRecommendation -GrainScore 1.1177 -SpatialScore 1.1598 `
        -TemporalScore 1.0859 -CompressionScore $null -Confidence 0.9562 `
        -ContentType LiveAction
    $result.Classification | Should -Be 'VeryLightGrain'
    $result.RecommendedFilter | Should -Be 'None'
}

It 'separe le film Live-action propre du grain visible au seuil 0.85' {
    $clean = Resolve-GrainRecommendation -GrainScore 0.8499 -SpatialScore 0.85 `
        -TemporalScore 0.8498 -CompressionScore $null -Confidence 0.95 `
        -ContentType LiveAction
    $visible = Resolve-GrainRecommendation -GrainScore 0.85 -SpatialScore 0.86 `
        -TemporalScore 0.84 -CompressionScore $null -Confidence 0.95 `
        -ContentType LiveAction
    $clean.Classification | Should -Be 'Clean'
    $visible.Classification | Should -Be 'VeryLightGrain'
}

It 'conserve la politique Anime conservative sous 2.5' {
    $result = Resolve-GrainRecommendation -GrainScore 1.5 -SpatialScore 1.6 `
        -TemporalScore 1.4 -CompressionScore $null -Confidence 0.9 `
        -ContentType Anime
    $result.Classification | Should -Be 'Clean'
    $result.RecommendedFilter | Should -Be 'None'
}
```

- [x] **Step 3: Vérifier l'échec attendu**

Run:

```powershell
rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -FullNameFilter '*Resolve-GrainRecommendation*'"
```

Expected: le cas `L Arbre de Noel` échoue avec `Clean` au lieu de
`VeryLightGrain`.

- [x] **Step 4: Implémenter la correction minimale**

Dans `Resolve-GrainRecommendation`, remplacer le seuil partagé de visibilité
par :

```powershell
LiveActionVisibleGrain = 0.85
AnimeVisibleGrain      = 2.5
```

Sélectionner le seuil selon `ContentType`, conserver `Light=4.5`, et limiter
`nearThreshold` à `Light`, `Moderate` et `Heavy`. Adapter la raison de la
branche `< Light` pour indiquer que le grain très léger détecté est préservé.
Garder également `TemporalGrain` et `SpatialNoise` derrière
`GrainScore -ge $policy.Light` afin qu'une médiane de composante dominante ne
contredise pas la classe globale sous `4,5`.

- [x] **Step 5: Vérifier GREEN et l'analyse syntaxique**

Run: le filtre Pester de l'étape 3, puis le parseur PowerShell sur le script.

Expected: tous les tests de recommandation passent et zéro erreur de parsing.

### Task 2: Vérifier tous les films du dossier

**Files:**
- Create: `C:\ffmpeg\grain-calibration\<timestamp>-fine-grain-liveaction\*`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Consumes: inventaire de calibration avec `_av1` exclu et politique corrigée.
- Produces: `profiles.jsonl`, `inventory.csv`, `report.md` et synthèse de classification par film.

- [x] **Step 1: Construire l'inventaire complet des sources**

Créer une campagne avec le runner existant, conserver tous les fichiers
`film` dont le statut est `Included`, exclure les lignes Anime et les sorties
suffixées `_av1`.

- [x] **Step 2: Mesurer chaque film inclus**

Relancer la campagne avec `-CampaignPath`; chaque ligne incluse doit produire
un profil `Success` ou `Partial`, jamais être silencieusement ignorée.

- [x] **Step 3: Vérifier la couverture**

Comparer le nombre de profils au nombre de sources `film` incluses et vérifier
que `L'Arbre de Noël (1969).mkv` est présent exactement une fois avec
`VeryLightGrain` et `RecommendedFilter=None`.

- [x] **Step 4: Exécuter les régressions**

Lancer le fichier GrainAnalysis complet, consigner séparément toute panne de
base préexistante, puis lancer les suites ciblées affectées par la fonction.

- [x] **Step 5: Vérifier les artefacts finaux**

Contrôler les SHA256, le parseur AST, le nombre de fonctions dupliquées et le
rapport de campagne avant d'annoncer la fin.
