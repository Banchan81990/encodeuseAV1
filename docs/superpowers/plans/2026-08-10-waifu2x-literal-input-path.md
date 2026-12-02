# Waifu2x Literal Input Path Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Corriger la validation et la collecte de dossiers source dont le nom contient `[tvdbid-...]` sans modifier le pipeline multimédia.

**Architecture:** Conserver la structure actuelle et remplacer les huit résolutions wildcard de `$InputDir`, puis les opérations de fichiers portant sur ses chemins dérivés, par leurs variantes littérales PowerShell. Protéger le comportement par un test d'entrée réel dans un processus enfant et par les contrôles de régression existants.

**Tech Stack:** Windows 11 25H2, PowerShell 7, RTK, FFmpeg local, PSScriptAnalyzer.

## Global Constraints

- Utiliser uniquement PowerShell 7 et des chemins Windows.
- Créer et vérifier les trois sauvegardes SHA-256 avant toute modification des fichiers existants.
- Ne modifier aucun réglage QTGMC, CUDA, NVENC, cadence, qualité ou concurrence.
- Ne lancer aucun encodage vidéo complet.
- Préserver toutes les données utilisateur et tous les artefacts de reprise.
- `C:\ffmpeg` n'étant pas un dépôt Git, aucune étape de commit n'est applicable.

---

### Task 1: Protéger le comportement du chemin source

**Files:**
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:878`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:898`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:1140`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:1143`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:1315`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:1319`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:3922`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:3926`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md`

**Interfaces:**
- Consumes: paramètre existant `[string]$InputDir`, `$Extension`, `$Recurse`.
- Produces: chemin canonique littéral et mêmes collections `[System.IO.FileInfo[]]` qu'avant pour les noms ordinaires.

- [x] **Step 1: Créer les sauvegardes**

Copier avec `Copy-Item -LiteralPath` le script, les tests et le contexte vers `C:\ffmpeg\backups`, avec un suffixe commun horodaté, puis comparer chaque paire avec `Get-FileHash -Algorithm SHA256`.

- [x] **Step 2: Écrire le test fonctionnel RED**

Ajouter un test qui crée un dossier temporaire `source [tvdbid-79099]`, lance le script par `rtk pwsh` avec `-AddTempDirDefenderExclusion:$false` et une extension volontairement absente, puis exige un code `0` et l'absence du diagnostic `n'existe pas`.

- [x] **Step 3: Exécuter la suite et vérifier RED**

Run:

```powershell
rtk pwsh -NoLogo -NoProfile -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'
```

Expected: le nouveau test échoue avec le code enfant `1` et le diagnostic du dossier introuvable.

- [x] **Step 4: Appliquer l'implémentation minimale**

Remplacer les trois appels `Test-Path $InputDir` par `Test-Path -LiteralPath $InputDir`, `Resolve-Path $InputDir` par `Resolve-Path -LiteralPath $InputDir`, et les quatre collectes `Get-ChildItem -Path` de `$InputDir` par `Get-ChildItem -LiteralPath`. Pour les branches non récursives, retirer le `\*` ajouté au chemin et passer directement `$InputDir`. Convertir aussi en `-LiteralPath`, sans autre changement, les opérations sur `$GlobalLogFile`, `$detectLog`, `$InputFile`, `$vpyFile`, les fichiers temporaires QTGMC, les journaux workers, `$framesInDir` et `$TempDir`.

- [x] **Step 5: Vérifier GREEN et les invariants**

Relancer la suite complète. Elle doit se terminer par `Tous les tests de regression ont reussi.` et le code `0`. Vérifier ensuite le parseur PowerShell 7 et PSScriptAnalyzer sur le script et les tests.

- [x] **Step 6: Effectuer le smoke test réel sans encodage**

Lancer le script sur `C:\Users\ben\Downloads\a encoder\.hack SIGN (2002) [tvdbid-79099]` avec l'auto-élévation désactivée, une extension absente et un dossier de sortie temporaire géré. Exiger le code `0`, aucune erreur de dossier, puis retirer uniquement les artefacts créés par ce smoke test.

- [x] **Step 7: Documenter et contrôler l'état final**

Ajouter au contexte la cause, les huit corrections, les chemins de sauvegarde, les résultats RED/GREEN, les limites de validation et les nouvelles empreintes SHA-256. Relire les fichiers et vérifier qu'aucune autre logique n'a changé.
