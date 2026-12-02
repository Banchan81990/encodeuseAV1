# VeryLightGrain Ultra-Light hqdn3d Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Appliquer automatiquement `hqdn3d=0.8:0.4:2.0:1.0` aux films Live-action classés `VeryLightGrain` sans modifier Anime ni les réglages explicites.

**Architecture:** Modifier uniquement la décision de recommandation dans `Resolve-GrainRecommendation`. Réutiliser sans refonte `Apply-GrainRecommendation`, la table par source et `Add-GrainFilterSettingsToChildParameters` pour l'application effective.

**Tech Stack:** PowerShell 7, Pester, FFmpeg hqdn3d, `rtk`.

## Global Constraints

- Windows 11 25H2 et PowerShell 7 uniquement.
- Sauvegarde horodatée et SHA256 avant modification des fichiers existants.
- TDD RED puis GREEN obligatoire.
- `Anime`, filtres explicites, analyse unique par film et fallback non fatal restent inchangés.
- Aucun cumul hqdn3d avec SMDegrain ou KNLMeansCL.

---

### Task 1: Politique de recommandation

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Consumes: `Resolve-GrainRecommendation` et ses six paramètres actuels.
- Produces: `RecommendedFilter='hqdn3d'` et chaîne ultra-légère pour Live-action `VeryLightGrain`.

- [x] **Step 1: Écrire les tests RED**

Modifier les cas `L'Arbre de Noel` et `Banzai` pour attendre littéralement
`hqdn3d=0.8:0.4:2.0:1.0`. Ajouter un cas Live-action `GrainScore=1.2`,
`Confidence=0.4` qui attend le même filtre, et un Anime `GrainScore=3.0` qui
attend `None`.

- [x] **Step 2: Vérifier RED**

```powershell
rtk pwsh -NoProfile -Command "Import-Module Pester; Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -FullNameFilter '*Resolve-GrainRecommendation*'"
```

Attendu : les attentes Live-action échouent avec `None` au lieu de `hqdn3d`.

- [x] **Step 3: Implémenter la branche minimale**

Avant la politique de confiance, ajouter une branche ciblée :

```powershell
if ($ContentType -eq 'LiveAction' -and $classification -eq 'VeryLightGrain') {
    $filter = 'hqdn3d'
    $hqdn3d = 'hqdn3d=0.8:0.4:2.0:1.0'
    $reason = 'Grain argentique tres leger detecte ; reduction ultra-legere avec preservation de la texture.'
} elseif ($Confidence -lt $policy.LowConfidence -or $nearThreshold) {
    if ($GrainScore -ge $policy.Light) {
        $filter = 'hqdn3d'
        $hqdn3d = if ($ContentType -eq 'Anime') {
            'hqdn3d=0.8:0.6:1.5:1.2'
        } else {
            'hqdn3d=2:1.5:3:2.25'
        }
    }
    $reason = 'Confiance faible ou score proche d un seuil : traitement prudent.'
}
```

- [x] **Step 4: Vérifier GREEN**

Relancer la commande Pester ciblée. Attendu : tous les tests du bloc
`Resolve-GrainRecommendation` passent.

### Task 2: Application effective et régressions

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.context.md`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Consumes: recommandation hqdn3d et réglages par source existants.
- Produces: filtre visible dans les paramètres enfant et pendant le job séquentiel.

- [x] **Step 1: Ajouter la preuve d'intégration**

Utiliser la recommandation réelle de `L'Arbre de Noël`, l'appliquer avec
`Apply-GrainRecommendation`, capturer `Get-CurrentGrainFilterSettings`, puis
vérifier que `Add-GrainFilterSettingsToChildParameters` produit exactement la
chaîne ultra-légère sans paramètre d'analyse enfant.

- [x] **Step 2: Vérifier la priorité utilisateur**

Conserver le test existant qui fournit explicitement `VideoFilter` et vérifier
qu'il reste inchangé. Ajouter un test réel pour `SMDegrain` et `KNLMeansCL`,
puis faire refuser hqdn3d avant toute mutation lorsqu'un de ces filtres
VapourSynth est déjà actif.

- [x] **Step 3: Exécuter toutes les régressions grain**

Lancer les trois fichiers Pester grain/analyse/calibration et exiger zéro
échec.

- [x] **Step 4: Valider FFmpeg et les contrôles statiques**

Exécuter hqdn3d sur un court extrait réel de `L'Arbre de Noël` vers une sortie
nulle, puis vérifier AST, doublons de fonctions et PSScriptAnalyzer `Error`.

- [x] **Step 5: Documenter et vérifier les artefacts**

Mettre à jour le contexte avec la sauvegarde, le hash final et les résultats ;
relire la spécification et le plan sans case non cochée ni placeholder.
