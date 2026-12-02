# QTGMC Interactive and Fixed-Quality Publication Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Garantir que QTGMC choisi dans le menu soit réellement exécuté, publier les sorties CQ/CRF fixes valides quelle que soit leur taille, et isoler les journaux de chaque lancement.

**Architecture:** Ajouter trois helpers purs pour les décisions de désentrelacement et de publication, puis les appeler depuis le menu, la construction des paramètres enfants et la garde de taille existante. Étendre `Get-DefaultLogDirectory` avec un identifiant de lancement stable par processus afin de conserver les anciens journaux sans collision.

**Tech Stack:** Windows 11 25H2, PowerShell 7, Pester 6, FFmpeg, VapourSynth/QTGMC, ab-av1 0.11.5, NVIDIA NVENC AV1.

## Global Constraints

- Utiliser uniquement PowerShell 7 et des chemins Windows natifs.
- Modifier uniquement `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`, son contexte, et une nouvelle suite Pester ciblée.
- Créer et vérifier des sauvegardes horodatées du script et du contexte avant leur première modification.
- Le choix CLI `-DeinterlaceFilter qtgmc` sans `-ForceDeinterlace` conserve l'auto-détection historique.
- Les modes VMAF conservent intégralement les deux protections `NoSizeGain` existantes.
- Aucun journal antérieur et aucun dossier temporaire interrompu ne doit être supprimé.
- Aucun encodage complet des 70 épisodes ne doit être lancé pendant la validation.
- `C:\ffmpeg` n'est pas un dépôt Git : remplacer les étapes de commit par des points de contrôle SHA256 documentés.

---

### Task 1: Verrouiller les décisions par des tests RED

**Files:**
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1`
- Read: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`

**Interfaces:**
- Consumes: fonctions de production importées depuis l'AST, sans exécuter le script principal.
- Produces: attentes contractuelles pour `Resolve-InteractiveDeinterlacePlan`, `Add-DeinterlaceSettingsToChildParameters`, `Test-ShouldSkipFinalOutputWithoutSizeGain` et `Get-DefaultLogDirectory`.

- [ ] **Step 1: Créer la suite Pester avec l'import AST**

```powershell
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Describe 'QTGMC interactif et publication qualite fixe' {
    BeforeAll {
        $productionScriptPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'
        $tokens = $null
        $parseErrors = $null
        $productionAst = [System.Management.Automation.Language.Parser]::ParseFile(
            $productionScriptPath, [ref]$tokens, [ref]$parseErrors
        )
        if ($parseErrors.Count -ne 0) { throw $parseErrors[0].Message }

        function Import-ProductionFunction {
            param([Parameter(Mandatory)][string]$Name)
            $functionAst = $productionAst.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name
            }, $true) | Select-Object -First 1
            if ($null -eq $functionAst) { throw "Fonction absente : $Name" }
            Invoke-Expression ("function global:{0} {1}" -f $Name,$functionAst.Body.Extent.Text)
        }
    }
}
```

- [ ] **Step 2: Ajouter les tests QTGMC et propagation enfant**

```powershell
It 'force chacun des trois profils QTGMC choisis dans le menu' {
    $cases = @(
        @{ Choice='1'; Preset='slow'; Ultra=$false },
        @{ Choice='2'; Preset='slow'; Ultra=$true },
        @{ Choice='3'; Preset='fast'; Ultra=$false }
    )
    foreach ($case in $cases) {
        $plan = Resolve-InteractiveDeinterlacePlan -DeinterlaceChoice '4' -QtgmcChoice $case.Choice
        $plan.Filter | Should -Be 'qtgmc'
        $plan.Force | Should -BeTrue
        $plan.QtgmcPreset | Should -Be $case.Preset
        $plan.QtgmcUltra | Should -Be $case.Ultra
    }
}

It 'conserve bwdif et yadif interactifs en auto-detection' {
    (Resolve-InteractiveDeinterlacePlan -DeinterlaceChoice '2').Force | Should -BeFalse
    (Resolve-InteractiveDeinterlacePlan -DeinterlaceChoice '3').Force | Should -BeFalse
}

It 'propage ForceDeinterlace et le profil QTGMC au job enfant' {
    $parameters = [ordered]@{}
    Add-DeinterlaceSettingsToChildParameters -Parameters $parameters -Filter qtgmc -Force $true -QtgmcPreset slow -QtgmcUltra $false
    $parameters.DeinterlaceFilter | Should -Be 'qtgmc'
    $parameters.ForceDeinterlace | Should -BeTrue
    $parameters.QtgmcPreset | Should -Be 'slow'
}
```

- [ ] **Step 3: Ajouter les tests de publication et d'isolation des logs**

```powershell
It 'publie une sortie plus grande en qualite fixe' {
    Test-ShouldSkipFinalOutputWithoutSizeGain -SourceSizeBytes 100 -OutputSizeBytes 250 -UseFixedQuality $true | Should -BeFalse
}

It 'conserve le refus sans gain en mode VMAF' {
    Test-ShouldSkipFinalOutputWithoutSizeGain -SourceSizeBytes 100 -OutputSizeBytes 100 -UseFixedQuality $false | Should -BeTrue
}

It 'isole deux lancements de la meme cible sans ecraser le dossier precedent' {
    $script:LogRoot = Join-Path $TestDrive 'logs'
    $target = Join-Path $TestDrive 'episode_av1.mkv'
    $first = Get-DefaultLogDirectory -TargetPath $target -RunId '20260815-230000000-100'
    $second = Get-DefaultLogDirectory -TargetPath $target -RunId '20260815-230100000-200'
    $first | Should -Not -Be $second
    Split-Path $first -Parent | Should -Be (Split-Path $second -Parent)
}
```

- [ ] **Step 4: Exécuter uniquement la nouvelle suite et constater RED**

Run:

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1' -Output Detailed
```

Expected: échec parce que les trois nouveaux helpers n'existent pas et que `Get-DefaultLogDirectory` n'accepte pas encore `RunId`.

- [ ] **Step 5: Enregistrer le point de contrôle**

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1'
```

Expected: un SHA256 non vide consigné dans le journal de travail.

---

### Task 2: Implémenter QTGMC interactif forcé et sa propagation

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:1188`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:11103`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1`

**Interfaces:**
- Consumes: choix `1..4` du menu et choix QTGMC `1..3`.
- Produces: `Resolve-InteractiveDeinterlacePlan(...) -> pscustomobject` et `Add-DeinterlaceSettingsToChildParameters(...) -> void`.

- [ ] **Step 1: Créer les sauvegardes horodatées et vérifier leurs hashes**

```powershell
$stamp = Get-Date -Format 'yyyyMMdd-HHmmssfff'
$scriptPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'
$contextPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.context.md'
$scriptBackup = "$scriptPath.bak-$stamp"
$contextBackup = "$contextPath.bak-$stamp"
Copy-Item -LiteralPath $scriptPath -Destination $scriptBackup
Copy-Item -LiteralPath $contextPath -Destination $contextBackup
Get-FileHash -Algorithm SHA256 -LiteralPath $scriptPath,$scriptBackup,$contextPath,$contextBackup
```

Expected: chaque original et sa sauvegarde ont le même SHA256.

- [ ] **Step 2: Ajouter le plan interactif pur**

```powershell
function Resolve-InteractiveDeinterlacePlan {
    param(
        [Parameter(Mandatory)][ValidateSet('1','2','3','4')][string]$DeinterlaceChoice,
        [ValidateSet('1','2','3')][string]$QtgmcChoice = '1'
    )

    $plan = [ordered]@{ Filter='off'; Force=$false; QtgmcPreset='slow'; QtgmcUltra=$false }
    switch ($DeinterlaceChoice) {
        '2' { $plan.Filter = 'bwdif' }
        '3' { $plan.Filter = 'yadif' }
        '4' {
            $plan.Filter = 'qtgmc'
            $plan.Force = $true
            if ($QtgmcChoice -eq '2') { $plan.QtgmcUltra = $true }
            elseif ($QtgmcChoice -eq '3') { $plan.QtgmcPreset = 'fast' }
        }
    }
    [pscustomobject]$plan
}
```

- [ ] **Step 3: Remplacer la mutation dispersée du menu par le plan**

Après lecture éventuelle du sous-choix QTGMC, appliquer exactement :

```powershell
$deintPlan = Resolve-InteractiveDeinterlacePlan -DeinterlaceChoice $deintChoice -QtgmcChoice $qtgmcChoice
$script:DeinterlaceFilter = $deintPlan.Filter
$script:ForceDeinterlace = [bool]$deintPlan.Force
$script:QtgmcPreset = $deintPlan.QtgmcPreset
$script:QtgmcUltra = [bool]$deintPlan.QtgmcUltra
```

Afficher `force` lorsque `$script:ForceDeinterlace` est vrai; conserver le texte d'auto-détection dans les autres cas.

- [ ] **Step 4: Centraliser la sérialisation vers les enfants**

```powershell
function Add-DeinterlaceSettingsToChildParameters {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Parameters,
        [Parameter(Mandatory)][ValidateSet('off','bwdif','yadif','qtgmc')][string]$Filter,
        [bool]$Force,
        [string]$QtgmcPreset = 'slow',
        [bool]$QtgmcUltra
    )
    if ($Filter -eq 'off') { return }
    $Parameters.DeinterlaceFilter = $Filter
    if ($Force) { $Parameters.ForceDeinterlace = $true }
    if ($Filter -eq 'qtgmc') {
        $Parameters.QtgmcPreset = $QtgmcPreset
        if ($QtgmcUltra) { $Parameters.QtgmcUltra = $true }
    }
}
```

Remplacer le bloc direct de `Get-ParallelChildParameters` par un appel avec les valeurs `$script:*`.

- [ ] **Step 5: Exécuter les tests QTGMC ciblés et constater GREEN**

Run:

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1' -Output Detailed
```

Expected: seuls les éventuels tests publication/logs encore non implémentés échouent; tous les tests QTGMC passent.

---

### Task 3: Restreindre le refus sans gain aux modes VMAF

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:8962`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1`

**Interfaces:**
- Consumes: tailles source/sortie et booléen `$script:UseFixedCrf`.
- Produces: `Test-ShouldSkipFinalOutputWithoutSizeGain(...) -> bool`.

- [ ] **Step 1: Ajouter le helper de décision**

```powershell
function Test-ShouldSkipFinalOutputWithoutSizeGain {
    param(
        [long]$SourceSizeBytes,
        [long]$OutputSizeBytes,
        [bool]$UseFixedQuality
    )
    return (-not $UseFixedQuality -and $SourceSizeBytes -gt 0 -and $OutputSizeBytes -ge $SourceSizeBytes)
}
```

- [ ] **Step 2: Brancher la garde finale sur le helper**

```powershell
if (Test-ShouldSkipFinalOutputWithoutSizeGain -SourceSizeBytes $sizeSrc -OutputSizeBytes $muxSize -UseFixedQuality ([bool]$script:UseFixedCrf)) {
```

Ne modifier ni `Get-NoSizeGainVmafCandidate`, ni la branche `NoSizeGainAtTargetVmaf`.

- [ ] **Step 3: Exécuter la suite ciblée**

Run:

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1' -Output Detailed
```

Expected: tests QTGMC et publication passent; seul le test d'isolation des logs peut encore échouer.

---

### Task 4: Isoler les journaux de chaque lancement

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:250`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:1795`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1`

**Interfaces:**
- Consumes: chemin cible et identifiant de lancement.
- Produces: chemin `_abav1_logs\<cible>\<run-id>` stable dans le processus.

- [ ] **Step 1: Initialiser un identifiant sûr une fois par processus**

```powershell
$script:LogRunId = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmssfff'),$PID
```

- [ ] **Step 2: Étendre Get-DefaultLogDirectory**

```powershell
function Get-DefaultLogDirectory {
    param(
        [Parameter(Mandatory)][string]$TargetPath,
        [AllowEmptyString()][string]$RunId = $script:LogRunId
    )
    # calcul historique de $base, $stem et $safeStem inchangé
    $targetLogRoot = Join-Path $base $safeStem
    if ([string]::IsNullOrWhiteSpace($RunId)) { return $targetLogRoot }
    return (Join-Path $targetLogRoot (Get-SafeFileNamePart $RunId))
}
```

- [ ] **Step 3: Exécuter toute la nouvelle suite et constater GREEN**

Run:

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1' -Output Detailed
```

Expected: tous les tests passent.

---

### Task 5: Documenter et valider globalement

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.context.md`
- Verify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Verify: cinq suites Pester ciblées.

**Interfaces:**
- Consumes: comportement GREEN des Tasks 2 à 4.
- Produces: contexte opérateur et preuves de validation finales.

- [ ] **Step 1: Ajouter une entrée datée au contexte**

Documenter le symptôme, les causes prouvées, le comportement QTGMC interactif/CLI, la publication CQ/CRF fixe, la conservation VMAF, l'isolation des logs, l'interruption `0xC000013A` et l'absence de relance longue.

- [ ] **Step 2: Exécuter les cinq suites Pester**

```powershell
$paths = @(
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioSelection.Tests.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioTimeline.Tests.ps1'
)
$configuration = New-PesterConfiguration
$configuration.Run.Path = $paths
$configuration.Run.PassThru = $true
$result = Invoke-Pester -Configuration $configuration
if ($result.FailedCount -gt 0) { throw "$($result.FailedCount) test(s) en echec" }
```

Expected: 97 tests historiques plus tous les nouveaux tests passent.

- [ ] **Step 3: Vérifier AST et doublons de fonctions**

```powershell
$tokens=$null
$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile(
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1',
    [ref]$tokens,[ref]$errors
)
if ($errors.Count -ne 0) { $errors | Format-List; throw 'Erreurs AST' }
$duplicates = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] },$true) |
    Group-Object Name | Where-Object Count -gt 1
if (@($duplicates).Count -ne 0) { $duplicates | Format-Table; throw 'Fonctions dupliquees' }
```

Expected: 0 erreur AST et 0 fonction dupliquée.

- [ ] **Step 4: Vérifier PSScriptAnalyzer**

```powershell
$analysis = Invoke-ScriptAnalyzer -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1' -Severity Error
if (@($analysis).Count -ne 0) { $analysis | Format-Table -AutoSize; throw 'PSScriptAnalyzer Error' }
```

Expected: 0 diagnostic de sévérité `Error`.

- [ ] **Step 5: Vérifier les hashes finaux et les sauvegardes**

```powershell
$finalPaths = @(
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'
    'C:\ffmpeg\encodeuse.v3.vapoursynth.context.md'
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.DeinterlacePublication.Tests.ps1'
)
Get-FileHash -Algorithm SHA256 -LiteralPath $finalPaths
```

Expected: trois SHA256 non vides; les chemins de sauvegarde créés à la Task 2 existent toujours.
