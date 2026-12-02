# Automatic `_tmp_frames` Purge Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Purger le cache de frames du lot courant au lancement, en fin normale et après interruption/erreur fatale, sans jamais supprimer les sources, journaux, `.partial` ou sorties finales.

**Architecture:** Un helper pur de validation/suppression reçoit le cache et sa racine autorisée, refuse tout chemin qui ne correspond pas à une feuille gérée et retourne un résultat structuré. Le démarrage purge puis recrée le cache et enregistre son identité dans l'état global; la fin normale et `Invoke-ScriptCleanup` réutilisent le même helper, après arrêt des processus pour le cleanup d'urgence.

**Tech Stack:** Windows 11 25H2, PowerShell 7.6, API `System.IO`, Pester léger existant dans `waifu2x-qtgmc-nvidia.Regression.Tests.ps1`, FFmpeg inchangé.

## Global Constraints

- Script canonique : `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1`.
- Tests canoniques : `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`.
- Contexte canonique : `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md`.
- PowerShell 7 uniquement; utiliser des chemins littéraux.
- Créer des sauvegardes horodatées du script, des tests et du contexte, puis vérifier les SHA-256 avant toute modification.
- Ne pas modifier QTGMC, cadence, IA, CUDA, NVENC, qualité, formats de frames ou parallélisme.
- Ne jamais supprimer les sources, journaux, `.partial`, sorties finales ou la racine personnalisée de l'utilisateur.
- Aucun upscale ni encodage vidéo complet pendant la validation.
- `C:\ffmpeg` n'est pas un dépôt Git : remplacer chaque étape de commit par un relevé SHA-256 et une relecture du diff contre la sauvegarde.

---

### Task 1: Helper sécurisé de purge

**Files:**
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:530-565`

**Interfaces:**
- Consumes: `CachePath [string]`, `AllowedRoot [string]`, `Phase [string]`.
- Produces: `Remove-ManagedFrameCache` retournant `Success`, `Removed`, `CachePath`, `FileCount`, `Bytes`, `Error`, `Phase`.

- [ ] **Step 1: Créer les sauvegardes et vérifier les SHA-256**

Exécuter dans PowerShell 7 avec un suffixe `tmp_frames_purge` et arrêter immédiatement si un hash diffère. Sauvegarder les trois fichiers canoniques dans `C:\ffmpeg\backups`.

- [ ] **Step 2: Écrire le test RED du helper**

Ajouter un test qui importe `Remove-ManagedFrameCache`, crée une racine temporaire, un cache `_tmp_frames` avec des descendants, et des fichiers témoins frères :

```powershell
Invoke-RegressionTest -Name 'La purge supprime uniquement un cache frames gere' -Test {
    . (Import-TargetFunction -Name 'Remove-ManagedFrameCache')

    $root = Join-Path ([System.IO.Path]::GetTempPath()) "waifu-purge-$([guid]::NewGuid().ToString('N'))"
    $cache = Join-Path $root '_tmp_frames'
    $partial = Join-Path $root 'episode.partial.1234.fixture.mkv'
    $log = Join-Path $root 'episode.log'
    [System.IO.Directory]::CreateDirectory((Join-Path $cache 'job\nested')) | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $cache 'job\nested\frame.jpg'), [byte[]](1..32))
    [System.IO.File]::WriteAllText($partial, 'partial')
    [System.IO.File]::WriteAllText($log, 'log')
    try {
        $result = Remove-ManagedFrameCache -CachePath $cache -AllowedRoot $root -Phase 'test'
        Assert-True $result.Success "Purge refusee : $($result.Error)"
        Assert-True (-not (Test-Path -LiteralPath $cache)) 'Cache encore present.'
        Assert-True (Test-Path -LiteralPath $partial) 'Le .partial a ete supprime.'
        Assert-True (Test-Path -LiteralPath $log) 'Le journal a ete supprime.'
        Assert-Equal $result.FileCount 1 'Compteur de fichiers incorrect.'
        Assert-Equal $result.Bytes 32 'Compteur d octets incorrect.'
    } finally {
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
    }
}
```

- [ ] **Step 3: Écrire les tests RED des gardes de chemin**

Dans un second test, vérifier : cache absent accepté; `_tmp_frames_w0`, `_tmp_frames_w1`, `_waifu2x_tmp_frames`, `_waifu2x_tmp_frames_w7` acceptés; chemin égal à la racine, feuille `frames`, enfant situé hors racine et reparse point refusés. Pour le reparse point, utiliser un junction créé dans le répertoire temporaire et ignorer uniquement ce sous-cas si la création du junction est refusée par Windows.

- [ ] **Step 4: Exécuter la suite pour constater RED**

```powershell
& (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile `
    -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' `
    -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'
```

Résultat attendu : échec précis `Fonction cible introuvable : Remove-ManagedFrameCache`.

- [ ] **Step 5: Implémenter le helper minimal**

Insérer après `Write-CleanupLog` :

```powershell
function Remove-ManagedFrameCache {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CachePath,
        [Parameter(Mandatory)][string]$AllowedRoot,
        [string]$Phase = 'cleanup'
    )

    $result = [ordered]@{
        Success = $false; Removed = $false; CachePath = ''
        FileCount = [int64]0; Bytes = [int64]0; Error = ''; Phase = $Phase
    }
    try {
        if ([string]::IsNullOrWhiteSpace($CachePath) -or [string]::IsNullOrWhiteSpace($AllowedRoot)) {
            throw 'chemin de cache ou racine autorisee vide'
        }
        $cacheFull = [System.IO.Path]::GetFullPath($CachePath).TrimEnd('\')
        $rootFull = [System.IO.Path]::GetFullPath($AllowedRoot).TrimEnd('\')
        $result.CachePath = $cacheFull
        $leaf = [System.IO.Path]::GetFileName($cacheFull)
        $parent = [System.IO.Path]::GetDirectoryName($cacheFull).TrimEnd('\')
        if ($parent -ne $rootFull) { throw "cache hors racine autorisee : $cacheFull" }
        if ($leaf -notmatch '^_(?:waifu2x_)?tmp_frames(?:_w\d+)?$') {
            throw "nom de cache non gere : $leaf"
        }
        if (-not (Test-Path -LiteralPath $cacheFull)) {
            $result.Success = $true
            return [pscustomobject]$result
        }
        $cacheItem = Get-Item -LiteralPath $cacheFull -Force -ErrorAction Stop
        if (-not $cacheItem.PSIsContainer) { throw 'le cache gere n est pas un dossier' }
        if (($cacheItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'le cache gere est un reparse point'
        }
        foreach ($entry in Get-ChildItem -LiteralPath $cacheFull -Force -Recurse -ErrorAction Stop) {
            if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "reparse point refuse dans le cache : $($entry.FullName)"
            }
            if (-not $entry.PSIsContainer) {
                $result.FileCount++
                $result.Bytes += [int64]$entry.Length
            }
        }
        Remove-Item -LiteralPath $cacheFull -Recurse -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $cacheFull) { throw 'suppression incomplete du cache' }
        $result.Success = $true
        $result.Removed = $true
    } catch {
        $result.Error = $_.Exception.Message
    }
    return [pscustomobject]$result
}
```

- [ ] **Step 6: Exécuter les tests et obtenir GREEN**

Exécuter la suite complète. Les deux nouveaux tests doivent passer, ainsi que les 29 tests existants.

- [ ] **Step 7: Contrôler le diff et les hashes**

Comparer le script et les tests à leurs sauvegardes, vérifier que seules la fonction et les deux tests ont changé, puis relever les SHA-256.

---

### Task 2: Purge et recréation au lancement

**Files:**
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:530-540`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:1526-1546`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:1588-1615`

**Interfaces:**
- Consumes: `Remove-ManagedFrameCache` de Task 1.
- Produces: `$script:ManagedFrameCachePath`, `$script:ManagedFrameCacheRoot`, `$script:ManagedFrameCachePurged`, `$startupTempPurgeResult`.

- [ ] **Step 1: Écrire le test RED de l'ordre de démarrage**

Extraire statiquement le bloc entre `# ── Dossiers de sortie` et `# ── Filtre debruitage`, puis vérifier l'ordre : calcul `$TempDir` → appel `Remove-ManagedFrameCache` → refus bloquant → `New-Item $TempDir` → enregistrement des variables globales. Vérifier aussi que l'appel transmet `-AllowedRoot $tempDirRoot`.

- [ ] **Step 2: Exécuter la suite pour constater RED**

Résultat attendu : échec indiquant que la purge de démarrage est absente avant la recréation.

- [ ] **Step 3: Initialiser l'état global**

Ajouter avec les autres variables de cleanup :

```powershell
$script:ManagedFrameCachePath = ''
$script:ManagedFrameCacheRoot = ''
$script:ManagedFrameCachePurged = $true
```

- [ ] **Step 4: Intégrer la purge de lancement**

Remplacer la création directe de `$TempDir` par :

```powershell
$startupTempPurgeResult = Remove-ManagedFrameCache -CachePath $TempDir -AllowedRoot $tempDirRoot -Phase 'START'
if (-not $startupTempPurgeResult.Success) {
    throw "TEMP PURGE START refusee : $($startupTempPurgeResult.Error)"
}
New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
$script:ManagedFrameCachePath = [System.IO.Path]::GetFullPath($TempDir)
$script:ManagedFrameCacheRoot = [System.IO.Path]::GetFullPath($tempDirRoot)
$script:ManagedFrameCachePurged = $false
```

Après création de `$script:GlobalLogFile`, journaliser le résultat :

```powershell
Write-Log ("TEMP PURGE START : {0} fichier(s), {1:N2} Gio liberes | {2}" -f `
    $startupTempPurgeResult.FileCount,($startupTempPurgeResult.Bytes / 1GB),$startupTempPurgeResult.CachePath) OK
```

- [ ] **Step 5: Exécuter la suite et obtenir GREEN**

Vérifier que le test d'ordre passe et que les autres tests restent verts.

- [ ] **Step 6: Contrôler le diff et les hashes**

Vérifier que le démarrage est le seul chemin fonctionnel ajouté dans cette tâche; relever les SHA-256.

---

### Task 3: Purge en fin normale et cleanup d'urgence

**Files:**
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:781-860`
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:5312-5344`

**Interfaces:**
- Consumes: helper et état global des Tasks 1-2.
- Produces: purge `END` indépendante de `$failCount`; purge `CLEANUP` après arrêt des processus; `$cacheCleanupFailed` inclus dans le code final.

- [ ] **Step 1: Écrire le test RED de fin normale**

Vérifier statiquement que le bloc de nettoyage final appelle le helper sans condition `$failCount -eq 0`, positionne `$script:ManagedFrameCachePurged`, conserve un diagnostic d'échec et que `$finalExitCode` inclut `$cacheCleanupFailed`.

- [ ] **Step 2: Écrire le test RED du cleanup d'urgence**

Importer `Invoke-ScriptCleanup` et les dépendances minimales, initialiser des tables de processus/artefacts vides et un cache temporaire enregistré, appeler `Invoke-ScriptCleanup -Reason 'fixture Ctrl+C' -ExitCode 130`, puis vérifier que le cache est supprimé et le fichier `.partial` frère conservé. Vérifier statiquement que l'appel de purge se trouve après `$script:ManagedProcesses.Clear()` et `$script:PendingEncodeArtifacts.Clear()`.

- [ ] **Step 3: Exécuter la suite pour constater RED**

Résultats attendus : purge de fin encore conditionnée par `$failCount`; cache d'urgence encore présent.

- [ ] **Step 4: Intégrer la purge dans `Invoke-ScriptCleanup`**

Après `$script:PendingEncodeArtifacts.Clear()` et avant `Exit-PipelineInstanceLock` :

```powershell
if (-not $script:ManagedFrameCachePurged -and
    -not [string]::IsNullOrWhiteSpace($script:ManagedFrameCachePath) -and
    -not [string]::IsNullOrWhiteSpace($script:ManagedFrameCacheRoot)) {
    $cleanupPurge = Remove-ManagedFrameCache `
        -CachePath $script:ManagedFrameCachePath `
        -AllowedRoot $script:ManagedFrameCacheRoot `
        -Phase 'CLEANUP'
    if ($cleanupPurge.Success) {
        $script:ManagedFrameCachePurged = $true
        Write-CleanupLog ("TEMP PURGE CLEANUP : {0} fichier(s), {1:N2} Gio liberes | {2}" -f `
            $cleanupPurge.FileCount,($cleanupPurge.Bytes / 1GB),$cleanupPurge.CachePath) OK
    } else {
        Write-CleanupLog "TEMP PURGE CLEANUP ERR : $($cleanupPurge.Error)" ERROR
    }
}
```

- [ ] **Step 5: Remplacer le nettoyage final conditionnel**

```powershell
$cacheCleanupFailed = $false
$finalTempPurge = Remove-ManagedFrameCache -CachePath $TempDir -AllowedRoot $tempDirRoot -Phase 'END'
if ($finalTempPurge.Success) {
    $script:ManagedFrameCachePurged = $true
    Write-Log ("TEMP PURGE END : {0} fichier(s), {1:N2} Gio liberes | {2}" -f `
        $finalTempPurge.FileCount,($finalTempPurge.Bytes / 1GB),$finalTempPurge.CachePath) OK
} else {
    $cacheCleanupFailed = $true
    Write-Log "TEMP PURGE END ERR : $($finalTempPurge.Error)" ERROR
}
```

Calculer ensuite :

```powershell
$finalExitCode = if ($failCount -gt 0 -or $preScanRejectedCount -gt 0 -or $cacheCleanupFailed) { 1 } else { 0 }
```

- [ ] **Step 6: Mettre les messages historiques en cohérence**

Remplacer les messages affirmant que les frames sont conservées après échec par des diagnostics précisant que les `.partial` restent conservés mais que les frames seront purgées à la fin ou par le cleanup. Ne modifier aucune logique de publication atomique.

- [ ] **Step 7: Exécuter la suite et obtenir GREEN**

Vérifier les tests de fin, cleanup d'urgence et les régressions existantes.

- [ ] **Step 8: Contrôler le diff et les hashes**

Vérifier qu'aucun réglage multimédia n'a changé; relever les SHA-256.

---

### Task 4: Validation fonctionnelle et documentation

**Files:**
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md`
- Verify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1`
- Verify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`

**Interfaces:**
- Consumes: comportement complet des Tasks 1-3.
- Produces: preuves finales, hashes et contexte à jour.

- [ ] **Step 1: Exécuter le smoke de démarrage dans un bac à sable**

Créer une racine temporaire avec `_tmp_frames`, un descendant et des fichiers frères `.partial`, `.log`, source et sortie. Appeler le helper comme au démarrage, recréer le cache, puis vérifier : cache vide; quatre témoins intacts; compteurs exacts.

- [ ] **Step 2: Exécuter le smoke de fin normale avec échec simulé**

Créer un cache fixture, positionner un compteur d'échec non nul dans le bloc de test, exécuter le chemin `END`, vérifier que le cache disparaît malgré l'échec et que le `.partial` reste présent.

- [ ] **Step 3: Exécuter le smoke cleanup Ctrl+C simulé**

Enregistrer un cache fixture dans l'état global, appeler le cleanup avec tables de processus vides, vérifier suppression du cache et conservation des témoins. Ne pas envoyer un vrai `Ctrl+C` au pipeline installé.

- [ ] **Step 4: Exécuter toutes les vérifications fraîches**

```powershell
& (Join-Path $PSHOME 'pwsh.exe') -NoLogo -NoProfile `
    -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' `
    -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'

$tokens = $null
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1', [ref]$tokens, [ref]$errors)
if (@($errors).Count -ne 0) { throw 'Erreur de parsing du script.' }

$analysis = @(Invoke-ScriptAnalyzer -Path 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1') +
            @(Invoke-ScriptAnalyzer -Path 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1')
if (@($analysis | Where-Object Severity -eq 'Error').Count -ne 0) {
    throw 'PSScriptAnalyzer signale une erreur.'
}
```

- [ ] **Step 5: Vérifier l'état des processus et des données réelles**

Confirmer qu'aucun FFmpeg, NCNN ou script Waifu2x du lot n'est actif. Ne pas lancer le script réel, car son démarrage supprimerait immédiatement les 98,58 Gio conformément à la nouvelle politique. Confirmer que le cache réel, les `.partial`, sources et sorties n'ont pas été touchés pendant les tests.

- [ ] **Step 6: Mettre à jour le contexte**

Documenter : option B approuvée; cause; helper et gardes; purge START/END/CLEANUP; suppression volontaire de la reprise par frames; sauvegardes et SHA-256; résultats RED-GREEN; limites de validation; cache réel non purgé avant un véritable prochain lancement.

- [ ] **Step 7: Relecture finale**

Relire le script, les tests et le contexte contre la spécification. Vérifier chaque exigence une par une, puis relever les SHA-256 finaux. Aucun commit n'est possible car `C:\ffmpeg` n'est pas un dépôt Git.
