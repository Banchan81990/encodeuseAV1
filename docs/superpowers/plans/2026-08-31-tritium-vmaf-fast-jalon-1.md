# Tritium VMAF Fast Jalon 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Produire une copie V4.2 Tritium dont la recherche VMAF ne descend jamais sous CRF24, execute un Floor Check sur CRF24 et utilise un seek FFmpeg cote input pour les samples.

**Architecture:** Deriver une nouvelle cible de la V4.2 validee et ajouter uniquement des fonctions de politique et de decision Tritium. Le pipeline candidat existant reste l'unique frontiere d'encodage/mesure; il recoit seulement le CRF valide et le sous-echantillonnage VMAF demande.

**Tech Stack:** Windows 11, PowerShell 7, FFmpeg n9.0.1, libvmaf CPU, SVT-AV1-Tritium v4.1.0-54-g80214914c.

## Global Constraints

- Modifier uniquement le mode Tritium VMAF CPU.
- Conserver `C:\ffmpeg\encodeuse.v4.2.mainline-vmaf-fast.ps1` intact.
- Interdire tout CRF Tritium VMAF inferieur a 24.00.
- Ne pas ajouter de cache IVF, supprimer de remux sample, ni introduire le jalon 2.
- Utiliser uniquement PowerShell 7 et des chemins Windows litteraux.
- Creer une sauvegarde horodatee avant toute modification de la copie cible.

---

### Task 1: Derive the dedicated target and capture baselines

**Files:**
- Create: `C:\ffmpeg\encodeuse.v4.2.tritium-vmaf-fast.ps1`
- Create: `C:\ffmpeg\encodeuse.v4.2.tritium-vmaf-fast.Tests.ps1`

**Interfaces:**
- Consumes: la reference V4.2 et la suite Tritium V4.1 existante.
- Produces: deux copies dediees, leurs hashes initiaux et leurs sauvegardes horodatees.

- [ ] **Step 1: Copier la reference et les tests Tritium existants vers les deux cibles dediees.**
- [ ] **Step 2: Mettre a jour uniquement le chemin de production par defaut dans la nouvelle suite.**
- [ ] **Step 3: Creer les sauvegardes horodatees et verifier leurs hashes contre les copies.**
- [ ] **Step 4: Executer parseur, analyse statique, tests Tritium et DryRun Tritium de base.**

### Task 2: Add red tests for the Jalon 1 contract

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v4.2.tritium-vmaf-fast.Tests.ps1`

**Interfaces:**
- Consumes: AST de la cible dediee.
- Produces: tests reproductibles pour le seek, la grille CRF, Floor Fast/Full et l'absence de retry Tritium.

- [ ] **Step 1: Tester que `-ss` precede `-i` pour une fenetre et que l'encodage sans fenetre ne gagne pas de `-ss`.**
- [ ] **Step 2: Tester le rejet de 23.75 et l'acceptation de 24.00/24.25.**
- [ ] **Step 3: Tester `EffectiveMinCrf=24` pour une demande a 20 et l'absence de valeur inferieure dans le chemin de tentative Tritium.**
- [ ] **Step 4: Tester Floor Fast clair, Floor Fast ambigu vers Full, et Floor Full en echec vers `TARGET_VMAF_UNREACHABLE_WITH_CRF_FLOOR`.**
- [ ] **Step 5: Tester `n_subsample=3` sur Fast et `n_subsample=1` par defaut.**
- [ ] **Step 6: Executer la suite et confirmer un echec lie aux fonctions/comportements absents.**

### Task 3: Implement the isolated Tritium policy and Floor Check

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v4.2.tritium-vmaf-fast.ps1`

**Interfaces:**
- Consumes: `New-TritiumVmafSampleWindows`, `Invoke-TritiumVmafCandidate`, le plan utilisateur complet.
- Produces: `Get-TritiumVmafCrfPolicyPlan`, `Assert-TritiumVmafCrf`, `Get-TritiumVmafFloorSamplingPlan`, `Get-TritiumVmafFloorDecision` et orchestration Floor avant recherche.

- [ ] **Step 1: Ajouter les quatre fonctions Tritium dediees avec `MinAllowedCrf=24.0`, grille 0.25 et marge 0.10.**
- [ ] **Step 2: Deplacer `-ss` avant `-i` seulement lorsque `StartSeconds>0`.**
- [ ] **Step 3: Ajouter `VmafSubsample` avec valeur par defaut 1 aux arguments VMAF et au candidat Tritium.**
- [ ] **Step 4: Construire la politique Tritium avant `attemptQualities` et reduire Tritium a une tentative a `EffectiveMinCrf`.**
- [ ] **Step 5: Executer Floor Fast CRF24 puis Floor Full conditionnel avant `Invoke-TritiumVmafSearch`.**
- [ ] **Step 6: Supprimer le clamp post-recherche uniquement du chemin Tritium et conserver la selection bornee.**
- [ ] **Step 7: Executer la suite dediee et corriger uniquement les echecs du jalon 1.**

### Task 4: Verify Jalon 1 gate

**Files:**
- Verify: `C:\ffmpeg\encodeuse.v4.2.tritium-vmaf-fast.ps1`
- Verify: `C:\ffmpeg\encodeuse.v4.2.tritium-vmaf-fast.Tests.ps1`

**Interfaces:**
- Consumes: cible et tests corriges.
- Produces: preuves `JALON 1 PASS` ou blocage documente.

- [ ] **Step 1: Executer parseur PowerShell et PSScriptAnalyzer sur les deux fichiers; attendu zero erreur.**
- [ ] **Step 2: Executer la suite dediee et les suites FrameTiming, ProgressState et Mainline compatibles.**
- [ ] **Step 3: Comparer le DryRun Tritium a la reference et verifier Floor 24, seek input et aucune plage sous 24.**
- [ ] **Step 4: Comparer les lignes de commande du DryRun Mainline avant/apres; attendu aucune difference fonctionnelle.**
- [ ] **Step 5: Sur un media temoin, comparer les fenetres 8 s a 600/3600/6000 s : framemd5, nombre de frames, fps, resolution et temps.**
- [ ] **Step 6: Rechercher statiquement toute valeur Tritium VMAF sous 24 et confirmer qu'aucune branche n'en configure.**
- [ ] **Step 7: Verifier que la reference conserve son hash initial et produire le rapport du jalon sans commencer le jalon 2.**

