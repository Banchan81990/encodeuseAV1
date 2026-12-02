# Grain Auto Accept Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Appliquer automatiquement chaque recommandation de grain apres le choix Auto, sans intervention supplementaire.

**Architecture:** Supprimer uniquement la branche de confirmation dans `Invoke-PendingInteractiveGrainAnalysis`. Conserver la resolution, l affichage, les logs, l application, le preflight et les fallbacks existants.

**Tech Stack:** Windows 11 25H2, PowerShell 7, Pester, AST PowerShell, PSScriptAnalyzer.

## Global Constraints

- Creer une sauvegarde horodatee avant la modification du script.
- Ne modifier aucun seuil ni aucun parametre de recommandation.
- Ne pas ajouter de nouveau prompt ou parametre public.
- Conserver le fallback non fatal par film.

---

### Task 1: Test RED sans interaction

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`

**Interfaces:**
- Consumes: `Invoke-PendingInteractiveGrainAnalysis` et `Apply-GrainRecommendation`.
- Produces: un test qui echoue si `Read-ConsoleYesNo` est appele ou si hqdn3d n est pas applique.

- [x] **Step 1: Remplacer le test de refus par le contrat automatique**

Utiliser un profil avec `GrainScore=5.5`, `SpatialScore=5.5`, `TemporalScore=5.0`, `Confidence=0.9`. Faire lever `Read-ConsoleYesNo` et exiger `hqdn3d=2:1.5:3:2.25`.

- [x] **Step 2: Executer le test cible et observer RED**

Executer `rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -FullNameFilter '*sans demander de confirmation*' -Output Detailed"`. L echec attendu mentionne l appel interdit de confirmation.

### Task 2: Correction minimale et verification

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Verify: les deux suites Pester du grain.

**Interfaces:**
- Produces: application directe de `$recommendation` par `Apply-GrainRecommendation`.

- [x] **Step 1: Supprimer la lecture et la branche de refus**

Retirer l appel `Read-ConsoleYesNo`, la variable `$confirmed` et le retour de refus. Ne toucher a aucune autre branche.

- [x] **Step 2: Executer GREEN cible**

Relancer le test cible et exiger un succes.

- [x] **Step 3: Executer la regression et les portes statiques**

Exiger 0 echec Pester, 0 erreur de parseur, 0 fonction dupliquee et 0 erreur PSScriptAnalyzer.

- [x] **Step 4: Sceller les empreintes**

Enregistrer les SHA-256 du script, du test, de la sauvegarde, du rapport et de la preuve JSON dans `checkpoint-sha256.csv`.
