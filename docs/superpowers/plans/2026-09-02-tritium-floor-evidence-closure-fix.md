# Tritium Floor Evidence Closure Fix Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Empêcher l’échec parallèle `Get-ObjectPropertyValue is not recognized` lorsque Fine Light ou une autre phase consulte la preuve CRF 25.

**Architecture:** Conserver le closure `$getFloorEvidence` et capturer explicitement les fonctions utilitaires dont il dépend avant `.GetNewClosure()`. Ne modifier ni la recherche CRF, ni les seuils VMAF, ni les jobs déjà chargés en mémoire.

**Tech Stack:** Windows 11, PowerShell 7, FFmpeg/libvmaf, SVT-AV1 Tritium.

## Global Constraints

- Limiter les modifications à l’ancien script de production et à sa suite de tests VMAF.
- Créer une sauvegarde horodatée avant la modification du script de production.
- Ne jamais interrompre un encodage actif.
- Utiliser un test rouge puis le correctif minimal.
- Vérifier parseur PowerShell, suite VMAF et PSScriptAnalyzer.

---

### Task 1: Reproduire l’isolation du closure

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v4.tritium.Vmaf.Tests.ps1`
- Test: `C:\ffmpeg\encodeuse.v4.tritium.Vmaf.Tests.ps1`

**Interfaces:**
- Consumes: AST PowerShell de `Invoke-TritiumVmafCrfSearch`.
- Produces: assertion imposant la capture et l’appel explicites des deux fonctions utilitaires.

- [ ] **Step 1: Ajouter le test de régression**

Vérifier que la fonction capture `${function:Get-ObjectPropertyValue}` et `${function:ConvertTo-NullableDoubleInvariant}`, puis les appelle avec l’opérateur `&` dans `$getFloorEvidence`.

- [ ] **Step 2: Vérifier le rouge**

Run: `pwsh -NoProfile -File C:\ffmpeg\encodeuse.v4.tritium.Vmaf.Tests.ps1`

Expected: FAIL sur l’absence de capture explicite.

### Task 2: Capturer les dépendances du closure

**Files:**
- Modifier l’ancien script de production Tritium.
- Test: `C:\ffmpeg\encodeuse.v4.tritium.Vmaf.Tests.ps1`

**Interfaces:**
- Consumes: `Get-ObjectPropertyValue` et `ConvertTo-NullableDoubleInvariant`.
- Produces: `$getFloorEvidence` autonome dans le module dynamique créé par `.GetNewClosure()`.

- [ ] **Step 1: Créer la sauvegarde horodatée**

Copier littéralement le script courant dans `C:\ffmpeg\backups` et vérifier que les hashes sont identiques.

- [ ] **Step 2: Appliquer le correctif minimal**

Capturer les deux références de fonctions avant `$getFloorEvidence`, puis remplacer leurs appels directs dans ce seul closure par `& $capturedFunction`.

- [ ] **Step 3: Vérifier le vert**

Run: `pwsh -NoProfile -File C:\ffmpeg\encodeuse.v4.tritium.Vmaf.Tests.ps1`

Expected: PASS.

### Task 3: Vérification finale

**Files:**
- Vérifier l’ancien script de production Tritium.
- Verify: `C:\ffmpeg\encodeuse.v4.tritium.Vmaf.Tests.ps1`

**Interfaces:**
- Consumes: script corrigé et témoin local.
- Produces: preuves parser, analyzer et runtime sans modifier les médias de production.

- [ ] **Step 1: Vérifier le parseur et PSScriptAnalyzer**

Expected: zéro erreur de parsing, zéro erreur PSScriptAnalyzer et aucun nouveau Warning.

- [ ] **Step 2: Exécuter un témoin local isolé**

Forcer le chemin Fine Light sous la cible dans la suite ou un témoin local dédié, puis vérifier l’absence de `Get-ObjectPropertyValue is not recognized`.

- [ ] **Step 3: Vérifier les processus et hashes finaux**

Expected: aucun job utilisateur interrompu et hashes consignés.
