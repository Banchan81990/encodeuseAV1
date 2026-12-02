# Grain Analysis Per Film Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Analyser exactement une fois chaque film d'un lot et appliquer exclusivement ses propres paramètres de grain à ses pilotes et jobs.

**Architecture:** Le processus racine produit une table de paramètres effectifs indexée par chemin source avant tout pilote. Les chemins séquentiel et parallèle consomment cette table sans relancer la mesure.

**Tech Stack:** Windows 11 25H2, PowerShell 7, Pester, AST PowerShell, PSScriptAnalyzer, VapourSynth.

## Global Constraints

- Utiliser uniquement PowerShell 7 et les chemins Windows natifs.
- Créer une sauvegarde horodatée avant toute modification du script de production.
- Conserver les filtres explicitement fournis par l'opérateur.
- L'échec d'analyse d'un film est non fatal et ne contamine pas les autres films.
- Ne jamais propager le mode d'analyse aux processus enfants.
- Ne modifier aucun seuil de recommandation du grain.

---

### Task 1: Reproduction comportementale multi-film

**Files:**
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Consumes: fonctions d'import AST existantes du fichier Pester.
- Produces: test qui exige une entrée indépendante pour chaque source.

- [x] **Step 1: Ajouter un test à trois sources**

Créer trois petits fichiers dans `$TestDrive`, simuler trois profils avec des scores conduisant à des recommandations distinctes et appeler l'orchestrateur racine demandé. Vérifier littéralement trois chemins mesurés une fois chacun et trois paramètres effectifs indexés séparément.

- [x] **Step 2: Observer RED**

Exécuter avec `rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -Output Detailed"`. Le nouveau test doit échouer parce que l'orchestrateur par film n'existe pas ou parce qu'une seule source est mesurée.

---

### Task 2: Table racine des paramètres par source

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Produces: `Get-CurrentGrainFilterSettings`, `Set-CurrentGrainFilterSettings`, `Get-GrainFilterSettingsForSource` et `Invoke-PendingGrainAnalysisForSources`.

- [x] **Step 1: Créer et vérifier la sauvegarde horodatée**

Copier le script vers `.bak-YYYYMMDD-HHmmss`, puis comparer les SHA-256 source/sauvegarde avant édition.

- [x] **Step 2: Implémenter la capture et la restauration d'état**

Les objets de paramètres contiennent `VideoFilter`, `VapourSynthFilter`, `SmDegrainThSAD`, `SmDegrainTr`, `SmDegrainRefineMotion` et `SmDegrainAutoTune`. La liste interactive est clonée afin qu'une recommandation hqdn3d d'un film ne soit jamais empilée sur la suivante.

- [x] **Step 3: Implémenter la boucle racine**

Trier les sources par `FullName`, appeler l'analyse existante une fois par source, enregistrer l'état effectif sous le chemin complet normalisé et restaurer l'état de base dans `finally`. Positionner `GrainAnalysisCompleted` après toute la boucle.

- [x] **Step 4: Observer GREEN ciblé**

Relancer le fichier Pester et exiger que les trois sources soient mesurées et isolées.

---

### Task 3: Consommation par les pilotes et jobs

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GrainFilterSettingsForSource -SourcePath <string>`.
- Produces: paramètres par film dans `Invoke-EncodingJobWithSeriesOverride`, `Get-ParallelChildParameters` et `Assert-VapourSynthBatchDiskSpace`.

- [x] **Step 1: Ajouter les tests de consommation**

Vérifier qu'une source A reçoit son hqdn3d, qu'une source B reste sans filtre, que la création des paramètres enfant utilise la source demandée et que l'état racine est restauré après le chemin séquentiel.

- [x] **Step 2: Observer RED**

Relancer le fichier Pester ; les assertions doivent échouer tant que les consommateurs lisent les variables globales communes.

- [x] **Step 3: Corriger les consommateurs**

Résoudre les paramètres par `Job.Source` ou `SourcePath`. Encadrer l'encodage séquentiel avec une restauration `finally`. Sérialiser uniquement les paramètres effectifs dans l'enfant, jamais la demande d'analyse.

- [x] **Step 4: Corriger le précontrôle disque**

Examiner tous les jobs et effectuer le contrôle si au moins un film utilise `KNLMeansCL` ou `SMDegrain`, avec la taille maximale des seules sources concernées.

- [x] **Step 5: Observer GREEN**

Relancer les tests ciblés et vérifier l'absence de contamination entre sources.

---

### Task 4: Intégration du flux principal et porte finale

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Verify: les deux fichiers Pester du grain et les artefacts de preuve.

**Interfaces:**
- Consumes: candidats retournés par `Get-GrainAnalysisCandidateFiles`.
- Produces: analyse complète du lot avant `Initialize-SeriesQualityReusePlan` et avant tout encodage direct.

- [x] **Step 1: Remplacer la source représentative**

Le hook racine transmet toute la collection ordonnée à `Invoke-PendingGrainAnalysisForSources`. Pour chaque source, calculer sa cible réelle avec `Get-OutputForSource` en mode dossier ou la cible résolue en mode fichier.

- [x] **Step 2: Utiliser le wrapper de job pour le fichier unique**

Créer un objet job `{ Source, Target, Index }`, puis appeler `Invoke-EncodingJobWithSeriesOverride` afin que le même contrat s'applique aux modes fichier et dossier.

- [x] **Step 3: Exécuter la régression complète**

Exécuter les deux suites Pester GrainAnalysis et GrainCalibration. Exiger zéro échec.

- [x] **Step 4: Exécuter les portes statiques**

Parser les quatre fichiers PowerShell, détecter les fonctions dupliquées par AST et exiger zéro constat PSScriptAnalyzer de sévérité Error.

- [x] **Step 5: Sceller les preuves**

Créer un JSON de vérification avec le nombre de tests, les SHA-256 du script, de la sauvegarde et des tests. Lire ce JSON et revérifier les empreintes avant livraison.
