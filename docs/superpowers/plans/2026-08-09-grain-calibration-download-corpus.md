# Grain Calibration on Download Corpus Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Mesurer et valider visuellement la politique de détection du grain sur les 74 sources admissibles de `C:\Users\ben\Downloads\a encoder`, séparément pour Live-action et Anime, puis appliquer uniquement les corrections de seuils démontrées.

**Architecture:** Un banc PowerShell 7 autonome importe par AST les fonctions nécessaires du script de production sans exécuter son corps principal. Il inventorie, mesure, sérialise et résume le corpus, puis génère une sélection déterministe et des aperçus sans perte pour la revue humaine. Les modifications de politique sont un jalon conditionnel, développé en TDD seulement après validation explicite du rapport de calibration.

**Tech Stack:** PowerShell 7.6+, Pester 6, PSScriptAnalyzer, AST PowerShell, VapourSynth, Python, DFTTest2, FFmpeg/FFprobe, vspipe, CSV, JSON Lines et Markdown.

## Global Constraints

- Windows 11 25H2 et PowerShell 7 uniquement ; aucune syntaxe Bash, `cmd.exe` ou batch.
- Utiliser les cmdlets PowerShell natives et `rtk` pour les exécutables pris en charge.
- Script cible : `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`.
- Corpus source en lecture seule : `C:\Users\ben\Downloads\a encoder`.
- `film` correspond à `LiveAction` et `anim` correspond à `Anime` uniquement dans le banc hors production.
- Ne jamais écrire de résultat sous le corpus source.
- Ne jamais supprimer les artefacts `__abav1_job_*`, `__abav1_publish_*`, `__abav1_backup_*` ou `_abav1_logs` existants.
- Ne lancer aucun encodage complet ; seuls le décodage d'échantillons, les PNG et de courts extraits sans perte sont autorisés.
- `CompressionScore` reste `$null` et sans effet sur score, confiance ou décision.
- Conserver `ZoneGrainScore = SpatialScore × 0,55 + TemporalScore × 0,45`, sa médiane globale, son MAD et sa `Consistency`.
- `SampleCount` reste le nombre de zones réellement planifiées ; `Coverage=ValidSampleCount/SampleCount` et `Quantity=min(1,ValidSampleCount/5)`.
- Préserver l'analyse racine unique, le fallback non fatal, la politique Anime conservative et `SmDegrainAutoTune='Off'` lorsque Auto fournit `thSAD/tr`.
- Créer une sauvegarde horodatée avant le premier fichier d'implémentation de ce plan.
- `C:\ffmpeg` n'est pas un dépôt Git. Remplacer chaque étape de commit par un relevé SHA256 des fichiers du jalon dans `checkpoint-sha256.csv`.
- Exécuter les tâches dans l'ordre. Ne pas commencer la tâche suivante avant validation du jalon courant.

---

## File Structure

- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1` — inventaire, import AST, mesure, persistance, statistiques, sélection, aperçus et orchestration.
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1` — tests unitaires Pester du banc.
- Modify conditionally: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1` — d'abord métadonnées neutres des zones, puis politique seulement si la revue le justifie.
- Modify conditionally: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1` — régressions des métadonnées et éventuelles nouvelles frontières.
- Create at runtime: `C:\ffmpeg\grain-calibration\<yyyyMMdd-HHmmss>\` — campagne, journaux, profils, statistiques, revue et aperçus.

## Interfaces communes

Le banc expose les fonctions suivantes :

```powershell
Import-GrainCalibrationProductionFunctions(
    [string] $ProductionScriptPath,
    [string[]] $Names
) -> void

Get-GrainCalibrationInventory(
    [string] $CorpusRoot,
    [string[]] $VideoExtensions,
    [string] $OutputSuffix
) -> [object[]]

Invoke-GrainCalibrationMeasurement(
    [object[]] $Inventory,
    [string] $SourcePlugin,
    [string] $CampaignRoot,
    [scriptblock] $MeasureProfile,
    [scriptblock] $ResolveRecommendation
) -> [object[]]

Get-GrainCalibrationDistribution([double[]] $Values) -> [pscustomobject]
Get-GrainCalibrationProfileDiagnostics([object] $Profile) -> [pscustomobject]
Select-GrainCalibrationReviewCases([object[]] $Profiles) -> [object[]]
New-GrainCalibrationContactSheet([object] $Profile, [string] $PreviewRoot) -> [object]
New-GrainCalibrationComparison([object] $Profile, [object[]] $Variants, [string] $PreviewRoot) -> [object[]]
Write-GrainCalibrationReport([object[]] $Inventory, [object[]] $Profiles,
    [object[]] $ReviewSelection, [string] $CampaignRoot) -> [string]
Invoke-GrainCalibrationCampaign(...) -> [pscustomobject]
```

Chaque fonction qui accepte une collection la normalise avec `@(...)` afin de rester correcte avec zéro, un ou plusieurs éléments sous StrictMode.

---

### Task 1: Baseline, preflight and timestamped backup

**Files:**
- Read: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`
- Read: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1.bak-<yyyyMMdd-HHmmss>`
- Create: `C:\ffmpeg\grain-calibration\preflight-<yyyyMMdd-HHmmss>\baseline.json`
- Create: `C:\ffmpeg\grain-calibration\preflight-<yyyyMMdd-HHmmss>\checkpoint-sha256.csv`

**Interfaces:**
- Consumes: production script and existing Pester suite.
- Produces: immutable backup path, baseline hashes and verified tool inventory used by all later tasks.

- [ ] **Step 1: Verify PowerShell, paths, tools, modules and free space without writing implementation files**

```powershell
$scriptPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'
$testPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1'
$corpusRoot = 'C:\Users\ben\Downloads\a encoder'

if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'PowerShell 7 requis.' }
foreach ($path in @($scriptPath, $testPath, $corpusRoot)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Chemin requis absent : $path" }
}
foreach ($command in @('rtk','python','vspipe')) {
    if ($null -eq (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "Executable requis absent du PATH : $command"
    }
}
foreach ($path in @('C:\ffmpeg\ffmpeg.exe','C:\ffmpeg\ffprobe.exe')) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Binaire absent : $path" }
}
$pester = Get-Module -ListAvailable Pester | Sort-Object Version -Descending | Select-Object -First 1
$analyzer = Get-Module -ListAvailable PSScriptAnalyzer | Sort-Object Version -Descending | Select-Object -First 1
if ($null -eq $pester) { throw 'Pester absent.' }
if ($null -eq $analyzer) { throw 'PSScriptAnalyzer absent.' }
$drive = Get-PSDrive -Name C
if ($drive.Free -lt 20GB) { throw 'Moins de 20 Gio libres sur C: avant calibration.' }
```

Expected: aucune exception ; Pester 6.x, PSScriptAnalyzer présent, au moins 20 Gio libres.

- [ ] **Step 2: Verify the real local multimedia capabilities**

```powershell
& rtk ffmpeg -hide_banner -version
if ($LASTEXITCODE -ne 0) { throw 'FFmpeg indisponible.' }
& rtk ffprobe -hide_banner -version
if ($LASTEXITCODE -ne 0) { throw 'FFprobe indisponible.' }
& rtk vspipe --help | Select-String -Pattern '--start N|--end N|--container'
if ($LASTEXITCODE -ne 0) { throw 'vspipe indisponible.' }
& rtk python -c "import vapoursynth as vs; import dfttest2; print(vs.__version__)"
if ($LASTEXITCODE -ne 0) { throw 'VapourSynth ou DFTTest2 indisponible.' }
& rtk ffmpeg -hide_banner -filters | Select-String -Pattern '\bhqdn3d\b'
if ($LASTEXITCODE -ne 0) { throw 'Filtre hqdn3d indisponible.' }
```

Expected: versions imprimées, options `vspipe --start/--end`, imports Python valides et filtre hqdn3d présent. Ne pas exiger `scale_npp`.

- [ ] **Step 3: Run the existing baseline tests before copying**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -Output Detailed"
if ($LASTEXITCODE -ne 0) { throw 'Baseline GrainAnalysis en échec.' }
```

Expected: 36 tests passed, 0 failed. Si le nombre a changé, enregistrer le nombre réel et exiger toujours 0 échec.

- [ ] **Step 4: Create the timestamped backup before any implementation**

```powershell
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupPath = "$scriptPath.bak-$stamp"
if (Test-Path -LiteralPath $backupPath) { throw "Collision de sauvegarde : $backupPath" }
Copy-Item -LiteralPath $scriptPath -Destination $backupPath -ErrorAction Stop
$sourceHash = (Get-FileHash -LiteralPath $scriptPath -Algorithm SHA256).Hash
$backupHash = (Get-FileHash -LiteralPath $backupPath -Algorithm SHA256).Hash
if ($sourceHash -ne $backupHash) { throw 'La sauvegarde ne correspond pas au script source.' }
```

Expected: un nouveau `.bak-<horodatage>` avec le même SHA256 que la production.

- [ ] **Step 5: Write baseline evidence and checkpoint hashes**

Create a preflight directory with `New-Item`, then serialize exact tool versions, free space, test result, source hash and backup path to `baseline.json`. Write one CSV row per baseline file:

```powershell
$preflightRoot = Join-Path 'C:\ffmpeg\grain-calibration' ("preflight-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
if (Test-Path -LiteralPath $preflightRoot) { throw "Collision preflight : $preflightRoot" }
[void](New-Item -ItemType Directory -Path $preflightRoot)
$checkpointPath = Join-Path $preflightRoot 'checkpoint-sha256.csv'
$baselinePath = Join-Path $preflightRoot 'baseline.json'
[pscustomobject]@{
    PowerShell = $PSVersionTable.PSVersion.ToString()
    Pester = $pester.Version.ToString()
    PSScriptAnalyzer = $analyzer.Version.ToString()
    FreeBytesC = [long](Get-PSDrive -Name C).Free
    ProductionSHA256 = $sourceHash
    BackupPath = $backupPath
    BackupSHA256 = $backupHash
    GrainAnalysisFailedCount = 0
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $baselinePath -Encoding utf8

@($scriptPath, $testPath, $backupPath) | ForEach-Object {
    $item = Get-Item -LiteralPath $_
    [pscustomobject]@{
        Task = 1
        Path = $item.FullName
        Length = $item.Length
        SHA256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
    }
} | Export-Csv -LiteralPath $checkpointPath -NoTypeInformation -Encoding utf8
```

Expected: checkpoint lisible et backup vérifié. Stopper ici pour revue du jalon.

---

### Task 2: Preserve zone positions and backend metadata

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:5498-5719`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:9044-9120`

**Interfaces:**
- Consumes: `Measure-SourceGrainProfile(...)` and `Get-GrainProfileAggregate(...)`.
- Produces: every valid `ZoneScores` item exposes `ZoneIndex`, `StartFrame`, `FrameCount`, `Backend`, `SpatialScore`, `TemporalScore`, `GrainScore`. Existing aggregate scores remain numerically identical.

- [ ] **Step 1: Write failing Pester tests for optional metadata preservation**

Add to the `Get-GrainProfileAggregate` describe block:

```powershell
It 'preserve les metadonnees de zone sans changer le score' {
    $profile = Get-GrainProfileAggregate -SampleCount 1 -ZoneScores @(
        [pscustomobject]@{
            ZoneIndex = 3; StartFrame = 125; FrameCount = 5; Backend = 'CPU'
            SpatialScore = 4.0; TemporalScore = 2.0
        }
    )

    $profile.ZoneScores.Count | Should -Be 1
    $profile.ZoneScores[0].ZoneIndex | Should -Be 3
    $profile.ZoneScores[0].StartFrame | Should -Be 125
    $profile.ZoneScores[0].FrameCount | Should -Be 5
    $profile.ZoneScores[0].Backend | Should -Be 'CPU'
    $profile.ZoneScores[0].GrainScore | Should -Be 3.1
}

It 'marque dans le texte Python le backend réellement utilisé' {
    $productionText = Get-Content -LiteralPath $productionScriptPath -Raw
    $productionText | Should -Match "backend_name = 'NVRTC'"
    $productionText | Should -Match "backend_name = 'CPU'"
    $productionText | Should -Match "'backend': backend_name"
}
```

- [ ] **Step 2: Run the focused tests and verify the expected failure**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -FullNameFilter '*metadonnees de zone*','*backend réellement utilisé*' -Output Detailed"
```

Expected: FAIL because metadata/backend are not yet returned. A parser or import failure is not an acceptable RED state.

- [ ] **Step 3: Add backend metadata to the embedded Python payload**

Inside the zone loop, set `backend_name` only after successful full evaluation:

```python
try:
    measured = measure_zone(start, dfttest2.Backend.NVRTC())
    backend_name = 'NVRTC'
except Exception as nvrtc_exc:
    print(f"ZONE_NVRTC_FALLBACK:{zone_index}:{start}:{nvrtc_exc}", file=sys.stderr)
    measured = measure_zone(start, dfttest2.Backend.CPU())
    backend_name = 'CPU'

zones.append({
    'zone_index': zone_index,
    'start_frame': start,
    'frame_count': frames_per_zone,
    'backend': backend_name,
    'spatial_score': measured['spatial_score'],
    'temporal_score': measured['temporal_score']
})
```

- [ ] **Step 4: Carry metadata through PowerShell and the aggregate**

Map JSON fields before calling the aggregate, and make `Get-GrainProfileAggregate` copy them without using them in formulas:

```powershell
[pscustomobject]@{
    ZoneIndex = [int]$_.zone_index
    StartFrame = [int]$_.start_frame
    FrameCount = [int]$_.frame_count
    Backend = [string]$_.backend
    SpatialScore = [double]$_.spatial_score
    TemporalScore = [double]$_.temporal_score
}
```

For compatibility with synthetic callers that omit metadata, use `PSObject.Properties.Name -contains` and defaults `ZoneIndex=-1`, `StartFrame=-1`, `FrameCount=0`, `Backend='Unknown'`. Do not change score, coverage, quantity, MAD, consistency or status logic.

- [ ] **Step 5: Run focused and complete GrainAnalysis tests**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -Output Detailed"
if ($LASTEXITCODE -ne 0) { throw 'Régression GrainAnalysis.' }
```

Expected: all tests pass; previous 36 plus the new tests.

- [ ] **Step 6: Record Task 2 SHA256 checkpoint**

Append the production and GrainAnalysis test hashes to `checkpoint-sha256.csv` with `Task=2`. Stop for review.

---

### Task 3: Calibration harness, AST import and safe inventory

**Files:**
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1`
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1`

**Interfaces:**
- Consumes: production functions named in `Import-GrainCalibrationProductionFunctions`.
- Produces: `Get-GrainCalibrationInventory` rows with `FullPath`, `ContentType`, `Length`, `LastWriteTimeUtcTicks`, `IdentityKey`, `Status`, `Reason`.

- [ ] **Step 1: Create the test file with strict Pester scaffolding and failing inventory cases**

```powershell
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$harnessPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1'
. $harnessPath
$productionScriptPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'
Import-GrainCalibrationProductionFunctions -ProductionScriptPath $productionScriptPath `
    -Names @('Get-FullPathSafe','Test-IsAbAv1InternalPath')

Describe 'Get-GrainCalibrationInventory' {
    It 'classe film et anim et exclut sorties et chemins internes' {
        $root = Join-Path $TestDrive 'a encoder'
        $film = New-Item -ItemType Directory -Path (Join-Path $root 'film') -Force
        $anim = New-Item -ItemType Directory -Path (Join-Path $root 'anim') -Force
        $internal = New-Item -ItemType Directory -Path (Join-Path $film '__abav1_job_1') -Force
        [IO.File]::WriteAllBytes((Join-Path $film 'film.mkv'), [byte[]]::new(8))
        [IO.File]::WriteAllBytes((Join-Path $anim 'episode.mp4'), [byte[]]::new(8))
        [IO.File]::WriteAllBytes((Join-Path $film 'film_av1.mkv'), [byte[]]::new(8))
        [IO.File]::WriteAllBytes((Join-Path $internal 'orphan.mkv'), [byte[]]::new(8))

        $rows = @(Get-GrainCalibrationInventory -CorpusRoot $root `
            -VideoExtensions @('.mkv','.mp4') -OutputSuffix '_av1')

        @($rows | Where-Object Status -eq 'Included').Count | Should -Be 2
        ($rows | Where-Object FullPath -Like '*film.mkv').ContentType | Should -Be 'LiveAction'
        ($rows | Where-Object FullPath -Like '*episode.mp4').ContentType | Should -Be 'Anime'
        ($rows | Where-Object FullPath -Like '*film_av1.mkv').Reason | Should -Be 'OutputSuffix'
        ($rows | Where-Object FullPath -Like '*orphan.mkv').Reason | Should -Be 'InternalPath'
    }

    It 'normalise une source unique en collection' {
        $root = Join-Path $TestDrive 'single corpus'
        $film = New-Item -ItemType Directory -Path (Join-Path $root 'film') -Force
        [void](New-Item -ItemType Directory -Path (Join-Path $root 'anim') -Force)
        [IO.File]::WriteAllBytes((Join-Path $film 'single.mkv'), [byte[]]::new(8))

        $included = @(
            Get-GrainCalibrationInventory -CorpusRoot $root `
                -VideoExtensions @('.mkv') -OutputSuffix '_av1' |
                Where-Object Status -eq 'Included'
        )

        $included.Count | Should -Be 1
        $included[0].ContentType | Should -Be 'LiveAction'
    }
}
```

- [ ] **Step 2: Run tests and verify RED**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1' -Output Detailed"
```

Expected: FAIL because the harness or functions do not exist; failure must be at the missing interface.

- [ ] **Step 3: Create the harness entrypoint and AST importer**

The file begins with:

```powershell
[CmdletBinding()]
param(
    [string]$CorpusRoot = 'C:\Users\ben\Downloads\a encoder',
    [string]$ProductionScriptPath = 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1',
    [string]$OutputRoot = 'C:\ffmpeg\grain-calibration',
    [AllowEmptyString()][string]$CampaignPath = '',
    [ValidateSet('lsmas','ffms2')][string]$SourcePlugin = 'lsmas',
    [switch]$InventoryOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
```

Implement the importer with one AST parse and exact-name uniqueness checks. Import in dependency order:

```powershell
$names = @(
    'Get-FullPathSafe', 'Test-IsAbAv1InternalPath', 'Write-JobTextLog',
    'ConvertTo-NullableDoubleInvariant', 'Get-MedianDouble',
    'Get-GrainProfileAggregate', 'Measure-SourceGrainProfile',
    'Resolve-GrainRecommendation', 'New-VapourSynthScript'
)
Import-GrainCalibrationProductionFunctions `
    -ProductionScriptPath $ProductionScriptPath -Names $names
```

Throw if parsing has errors, a name is absent or a name has more than one AST definition.

- [ ] **Step 4: Implement inventory with exact Windows path rules**

Enumerate only video extensions under exact child roots `film` and `anim`. Build `IdentityKey` as:

```powershell
$identityKey = '{0}|{1}|{2}' -f `
    $file.FullName.ToLowerInvariant(), $file.Length, $file.LastWriteTimeUtc.Ticks
```

Call the imported `Test-IsAbAv1InternalPath`. Apply `OutputSuffix` to the filename without extension using `EndsWith(..., OrdinalIgnoreCase)`. Sort rows by `ContentType,FullPath`. Non-video files are ignored rather than reported as exclusions.

- [ ] **Step 5: Guard the executable body from dot-sourcing**

```powershell
try {
    if ($MyInvocation.InvocationName -ne '.') {
        Invoke-GrainCalibrationCampaign @PSBoundParameters | Out-Null
    }
} catch {
    Write-Error ("Calibration interrompue : {0}" -f $_.Exception.Message)
    exit 1
}
```

During this task, define a temporary `Invoke-GrainCalibrationCampaign` that supports `-InventoryOnly`, writes only `inventory.csv` beneath a collision-free timestamped campaign directory, and returns its path.

- [ ] **Step 6: Run tests, parser and inventory-only dry run**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1' -Output Detailed"
& rtk pwsh -NoProfile -File 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1' -InventoryOnly
```

Expected: tests pass; live inventory reports 74 included if the corpus has not changed, 9 LiveAction and 65 Anime, with all internal artifacts excluded. A changed count is reported, not forced.

- [ ] **Step 7: Record Task 3 SHA256 checkpoint**

Append harness and harness-test hashes with `Task=3`. Stop for review.

---

### Task 4: Measurement persistence, resume and failure isolation

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1`

**Interfaces:**
- Consumes: included inventory rows; injected `MeasureProfile` and `ResolveRecommendation` scriptblocks.
- Produces: one atomic JSON record per source plus a rebuilt `profiles.jsonl`, with identity, neutral profile, diagnostics, current recommendation, timestamps, duration and exact error state.

- [ ] **Step 1: Write failing tests for success, failure continuation, source drift and resume**

Use three fake inventory rows and injected scriptblocks. Assert:

```powershell
$inventory = @(1..3 | ForEach-Object {
    $name = if ($_ -eq 2) { 'bad.mkv' } else { "good-$_.mkv" }
    $path = Join-Path $TestDrive $name
    [IO.File]::WriteAllBytes($path, [byte[]]::new(8))
    $file = Get-Item -LiteralPath $path
    [pscustomobject]@{
        Index = $_; FullPath = $file.FullName; ContentType = 'LiveAction'
        Length = $file.Length; LastWriteTimeUtcTicks = $file.LastWriteTimeUtc.Ticks
        IdentityKey = '{0}|{1}|{2}' -f $file.FullName.ToLowerInvariant(),$file.Length,$file.LastWriteTimeUtc.Ticks
        Status = 'Included'; Reason = ''
    }
})
$fakeProfile = [pscustomobject]@{
    GrainScore = 3.1; SpatialScore = 4.0; TemporalScore = 2.0
    CompressionScore = $null; Confidence = 0.52
    SampleCount = 1; ValidSampleCount = 1; MeasurementStatus = 'Partial'
    ZoneScores = @([pscustomobject]@{
        ZoneIndex=0; StartFrame=10; FrameCount=5; Backend='CPU'
        SpatialScore=4.0; TemporalScore=2.0; GrainScore=3.1
    })
}
$records = @(Invoke-GrainCalibrationMeasurement -Inventory $inventory `
    -SourcePlugin lsmas -CampaignRoot $TestDrive `
    -MeasureProfile { param($row,$temp,$log) if ($row.FullPath -like '*bad*') { throw 'simulated' }; $fakeProfile } `
    -ResolveRecommendation { param($profile,$contentType) [pscustomobject]@{ RecommendedFilter='None' } })

$records.Count | Should -Be 3
@($records | Where-Object MeasurementStatus -eq 'Failed').Count | Should -Be 1
@($records | Where-Object MeasurementStatus -eq 'Partial').Count | Should -Be 2
Test-Path (Join-Path $TestDrive 'profiles.jsonl') | Should -BeTrue
```

Add one test that changes file length after inventory and expects `MeasurementStatus='Failed'`, `FailureKind='SourceChanged'`, with no measurement invocation. Add one test with an existing matching atomic record under `records` and expect `ResumeStatus='Reused'` and zero measurement invocation.

- [ ] **Step 2: Run focused tests and verify RED**

Expected: FAIL because persistence and resume do not exist.

- [ ] **Step 3: Implement one-source-at-a-time durable measurement**

For each `Included` row:

1. re-read `Length` and `LastWriteTimeUtc.Ticks` and compare to inventory;
2. reuse a prior atomic source record only when `IdentityKey` and `AlgorithmVersion` match;
3. create `temp\source-0001` and `logs\source-0001`-style directories beneath the campaign, using the stable sorted inventory index;
4. call `Measure-SourceGrainProfile` through the injected block;
5. call `Resolve-GrainRecommendation` with the known offline `ContentType`;
6. serialize one JSON object to `records\source-0001.json.tmp`, then atomically rename it to `records\source-0001.json` on the same volume;
7. catch per-source failures, write a failure record, continue.

Use an explicit algorithm version such as:

```powershell
$algorithmVersion = 'grain-profile-zone-median-v1'
```

Never infer successful completion from a partial final file; reuse by exact identity and algorithm version only.

Add the top-level `CampaignPath` parameter shown in Task 3. When it is empty, create a collision-free timestamped directory beneath `OutputRoot`. When it is supplied, require an existing directory beneath `OutputRoot`, require its existing `inventory.csv`, and reuse it without truncating `profiles.jsonl`.

After each atomic source record, rebuild `profiles.jsonl` in stable index order to `profiles.jsonl.tmp`, then use `Move-Item` on the same volume to replace the published JSONL. The `records` directory is the resume source of truth; an interrupted `.tmp` is ignored and retained for diagnosis.

Wire the production functions through default injected blocks so tests can replace them without changing behavior:

```powershell
$measureProfile = {
    param($row,$tempDir,$logDir)
    Measure-SourceGrainProfile -VideoPath $row.FullPath -SourcePlugin $SourcePlugin `
        -JobTempDir $tempDir -LogDir $logDir
}
$resolveRecommendation = {
    param($profile,$contentType)
    Resolve-GrainRecommendation -GrainScore $profile.GrainScore `
        -SpatialScore $profile.SpatialScore -TemporalScore $profile.TemporalScore `
        -CompressionScore $null -Confidence $profile.Confidence -ContentType $contentType
}
```

- [ ] **Step 4: Preserve actionable logs and progress**

Each record contains:

```text
Index, FullPath, ContentType, IdentityKey, AlgorithmVersion,
StartedAtUtc, CompletedAtUtc, ElapsedSeconds, ResumeStatus,
GrainScore, SpatialScore, TemporalScore, CompressionScore,
Confidence, Coverage, Quantity, MAD, Consistency,
SampleCount, ValidSampleCount, MeasurementStatus,
ZoneScores, Recommendation, FailureKind, FailureMessage
```

Implement `Get-GrainCalibrationProfileDiagnostics` from `ZoneScores[*].GrainScore` using the production formulas. Recompute `Coverage`, `Quantity`, `MAD`, `Consistency` and expected confidence, then require the expected confidence to match `Profile.Confidence` within `1e-9`. A mismatch produces `FailureKind='ProfileInvariant'` and no recommendation. Add a Pester case with zone grain values `2,4,6`, `SampleCount=3`, `ValidSampleCount=3`, and assert `MAD=2`, `Coverage=1`, `Quantity=0.6`, `Consistency=0.5` and `ExpectedConfidence=0.56`.

Write a progress line after each source and at least once per minute during a long source. Do not print Python stack traces as generic warnings; retain the exact per-source log path.

- [ ] **Step 5: Run tests and a two-file smoke measurement**

Choose one current film and one current anime from `inventory.csv`, run the actual measurement into a new smoke campaign, then rerun the same campaign to verify both rows are reused. Expected: no source mutation, two durable records, second run with `ResumeStatus='Reused'`.

- [ ] **Step 6: Record Task 4 SHA256 checkpoint and smoke evidence**

Append hashes and record smoke paths/statuses in `baseline.json`. Stop for review.

---

### Task 5: Statistics, deterministic review selection and report skeleton

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1`

**Interfaces:**
- Consumes: complete profile records.
- Produces: `summary.json`, `review-selection.csv`, blank structured `review-notes.csv`, initial `report.md`.

- [ ] **Step 1: Write failing tests for median, MAD and interpolated percentiles**

For values `1,2,3,4,5`, require `Min=1`, `P10=1.4`, `P25=2`, `Median=3`, `P75=4`, `P90=4.6`, `Max=5`, `MAD=1`. Define percentile interpolation as `rank=(n-1)*p`, linear interpolation between floor and ceiling ranks.

```powershell
It 'calcule les percentiles interpolés et le MAD' {
    $d = Get-GrainCalibrationDistribution -Values @(1.0,2.0,3.0,4.0,5.0)
    $d.Count | Should -Be 5
    $d.Min | Should -Be 1.0
    $d.P10 | Should -Be 1.4
    $d.P25 | Should -Be 2.0
    $d.Median | Should -Be 3.0
    $d.P75 | Should -Be 4.0
    $d.P90 | Should -Be 4.6
    $d.Max | Should -Be 5.0
    $d.MAD | Should -Be 1.0
}
```

- [ ] **Step 2: Write failing tests for Anime selection and LiveAction selection**

Create synthetic profiles around `2.5`, `4.5`, `7.0`, `11.0`, plus extremes and duplicates. Assert:

- all nine LiveAction rows are selected when nine exist;
- Anime selection has at most twelve unique identities;
- minimum and maximum are present;
- nearest below/above each populated threshold are present before low-consistency fillers;
- duplicate reasons are combined without duplicate rows;
- failed profiles are never selected.

Use this exact record factory so identity and tie behavior remain deterministic:

```powershell
function New-SelectionFixture {
    param([string]$Type,[double]$Score,[int]$Index,[double]$Consistency=0.9,[string]$Status='Success')
    [pscustomobject]@{
        IdentityKey = "$Type|$Index"; FullPath = "C:\fixture\$Type-$Index.mkv"
        ContentType = $Type; GrainScore = $Score; SpatialScore = $Score
        TemporalScore = $Score; Confidence = 0.9; Consistency = $Consistency
        MeasurementStatus = $Status
    }
}
$live = @(1..9 | ForEach-Object { New-SelectionFixture LiveAction ([double]$_) $_ })
$animeScores = @(1.0,2.49,2.51,4.49,4.51,6.99,7.01,10.99,11.01,12.0,5.5,8.5,9.0)
$anime = @(for ($i=0; $i -lt $animeScores.Count; $i++) {
    New-SelectionFixture Anime $animeScores[$i] ($i + 1) (0.9 - ($i * 0.01))
})
$failed = New-SelectionFixture Anime 20.0 99 0.1 Failed
$selected = @(Select-GrainCalibrationReviewCases -Profiles @($live + $anime + $failed))

@($selected | Where-Object ContentType -eq 'LiveAction').Count | Should -Be 9
$selectedAnime = @($selected | Where-Object ContentType -eq 'Anime')
$selectedAnime.Count | Should -BeLessOrEqual 12
@($selectedAnime.IdentityKey | Select-Object -Unique).Count | Should -Be $selectedAnime.Count
$selectedAnime.GrainScore | Should -Contain 1.0
$selectedAnime.GrainScore | Should -Contain 12.0
$selected.IdentityKey | Should -Not -Contain 'Anime|99'
```

- [ ] **Step 3: Run tests and verify RED**

Expected: FAIL on missing distribution/selection interfaces.

- [ ] **Step 4: Implement pure statistical functions**

Implement `Get-GrainCalibrationPercentile`, `Get-GrainCalibrationMedian`, `Get-GrainCalibrationDistribution`. Reject NaN, infinity and negative grain metrics. Return counts rather than throwing for an empty corpus, with numeric properties `$null`.

Percentiles describe the corpus and select review cases only. They never determine a production threshold without concordant visual evidence.

- [ ] **Step 5: Implement deterministic selection**

Use threshold order `2.5,4.5,7.0,11.0`; within ties sort by absolute distance, then full path ordinal-insensitive. Merge reasons in a semicolon-separated sorted list. After boundary cases, fill with lowest consistency and then nearest dominance boundary until twelve unique Anime rows.

The LiveAction review includes all nine current films. The Anime review contains at most twelve unique sources.

- [ ] **Step 6: Implement reports and coverage gate**

`summary.json` contains separate `LiveAction` and `Anime` objects. Calculate source coverage as non-failed included profiles divided by included inventory rows. Set:

```text
CalibrationEligible = source coverage >= 0.90
```

`report.md` must state `NoProductionChangeAllowed` for a corpus under 90 %. `review-notes.csv` contains one blank row per selected source with columns:

```text
FullPath,ContentType,GrainScore,SpatialScore,TemporalScore,Confidence,
VisibleGrain,TemporalPersistence,FlatAreas,FineDetail,CompressionArtifacts,
FilteringRisk,HumanRecommendation,ReviewerComment,ReviewedAt
```

- [ ] **Step 7: Run all harness tests and inspect generated fixtures**

Expected: exact numeric assertions pass, stable selection order, valid JSON and CSV, no placeholder tokens in generated Markdown.

- [ ] **Step 8: Record Task 5 SHA256 checkpoint**

Append hashes with `Task=5`. Stop for review.

---

### Task 6: Native-frame contact sheets and bounded lossless comparisons

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1`

**Interfaces:**
- Consumes: review selection, `ZoneScores.StartFrame`, `ZoneScores.FrameCount`, current/candidate filter variants.
- Produces: overview sheets, native PNG frames, optional FFV1 clips, `preview-manifest.csv`, raw command logs.

- [ ] **Step 1: Write failing tests for preview planning without executing FFmpeg**

Inject a process runner scriptblock and assert:

- output paths always remain below `PreviewRoot`;
- collisions throw before execution;
- a profile without valid `StartFrame` fails explicitly;
- a comparison request above six unique sources per corpus is rejected;
- variant `None` produces no denoise filter;
- hqdn3d preserves the exact parameter string;
- SMDegrain sets explicit `thSAD`, `tr` and `SmDegrainAutoTune='Off'` semantics;
- insufficient free space returns `SkippedInsufficientSpace` without starting a process.

- [ ] **Step 2: Run tests and verify RED**

Expected: FAIL on missing preview planner.

- [ ] **Step 3: Implement native still extraction and overview creation**

For every selected source, export one native PNG from each selected analysis zone using an FFmpeg `select=eq(n\,START_FRAME)` expression. Also generate an overview sheet reduced only for navigation. Keep native PNGs as the evidence used for grain judgment; never judge grain solely from the reduced sheet.

Invoke FFmpeg through a captured process helper whose executable is `rtk` and leading arguments are `proxy`, `ffmpeg`. Persist exact arguments, exit code, StdOut and StdErr. A nonzero exit code marks only that preview failed.

- [ ] **Step 4: Implement bounded FFV1 comparisons**

Before running, verify local `vspipe --help` contains `--start` and `--end`. Generate a `.vpy` using imported `New-VapourSynthScript`, then use:

```text
vspipe --container y4m --start START --end END script.vpy -
ffmpeg -f yuv4mpegpipe -i pipe:0 -an -c:v ffv1 -level 3 output.mkv
```

For hqdn3d, add the exact FFmpeg `-vf hqdn3d=...` to the ingest side. For SMDegrain, generate the `.vpy` with `VapourSynthFilter='SMDegrain'`, explicit `SmDegrainThSAD`, explicit `SmDegrainTr`, and no auto-tune call. Use five seconds when FPS metadata is valid, otherwise exactly 120 frames. Cap at six sources per corpus and three variants per source.

- [ ] **Step 5: Add disk estimation and collision checks**

Probe width, height, pixel format and FPS with `rtk proxy ffprobe`. Estimate an intentionally conservative 16 bytes per output pixel per frame across all variants, then require free space of at least `estimated bytes × 1.5 + 2GB`. Write estimate and observed free space to the manifest.

- [ ] **Step 6: Run tests and generate one-source preview smoke evidence**

Generate stills for one source. Generate only `None` and its current lightweight filter for a five-second clip. Verify FFprobe can read both clips and reports matching frame counts and dimensions. Remove only smoke artifacts created under the new smoke campaign after paths have been resolved and checked; retain logs and manifest.

- [ ] **Step 7: Record Task 6 SHA256 checkpoint**

Append hashes and smoke evidence with `Task=6`. Stop for review.

---

### Task 7: Run the complete read-only corpus campaign

**Files:**
- Execute: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1`
- Create runtime: `C:\ffmpeg\grain-calibration\<yyyyMMdd-HHmmss>\*`

**Interfaces:**
- Consumes: frozen inventory and tested harness.
- Produces: complete profiles, summary, review selection and initial report; no production policy changes.

- [ ] **Step 1: Recheck corpus identity and available space**

Run `-InventoryOnly`, compare included counts and total bytes with the design reference, and record drift. Do not proceed if `film` or `anim` is missing, a selected source is changing during the scan, or the result root collides.

- [ ] **Step 2: Start one new campaign with `SourcePlugin=lsmas`**

```powershell
& rtk pwsh -NoProfile -File 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1' `
    -CorpusRoot 'C:\Users\ben\Downloads\a encoder' `
    -OutputRoot 'C:\ffmpeg\grain-calibration' `
    -SourcePlugin lsmas
if ($LASTEXITCODE -ne 0) { throw 'La campagne a renvoyé un échec global.' }
```

Send a concise progress update at least every 60 seconds. Do not run measurements concurrently; deterministic single-source processing avoids contention VRAM, Python and source plugins.

- [ ] **Step 3: Resume rather than restart after interruption**

If interrupted, call the harness with the exact existing campaign directory parameter added in Task 4. Verify reused identities before continuing. Never truncate `profiles.jsonl`.

- [ ] **Step 4: Validate campaign completeness**

Require one final record per included identity, no duplicate identity, correct corpus split, `CompressionScore=$null` everywhere, `SampleCount` equal to planned zones, and valid zone metadata. Compute source and zone coverage. Below 90 % for a corpus, stop recalibration of that corpus and investigate failures without modifying policy.

- [ ] **Step 5: Generate review stills only**

Generate contact sheets/native frames for all nine LiveAction sources and the deterministic Anime selection of at most twelve. Do not generate comparison clips yet.

- [ ] **Step 6: Checkpoint the immutable campaign evidence**

Hash inventory, profiles, summary, selection, notes template, report and preview manifest into the campaign's own `checkpoint-sha256.csv`. Stop for human review.

---

### Task 8: Human review and calibration decision gate

**Files:**
- Modify data only: `C:\ffmpeg\grain-calibration\<campaign>\review-notes.csv`
- Modify data only: `C:\ffmpeg\grain-calibration\<campaign>\report.md`
- Create data only: `C:\ffmpeg\grain-calibration\<campaign>\calibration-decisions.json`
- Create conditionally: lossless previews under the same campaign.

**Interfaces:**
- Consumes: selected native frames and optional temporal comparisons.
- Produces: reviewed labels, evidence per proposed change, explicit `Change` or `Keep` decision for every policy parameter.

- [ ] **Step 1: Review every selected source on native frames**

Populate every `review-notes.csv` field. Allowed `HumanRecommendation` values are exactly `None`, `hqdn3d léger`, `SMDegrain modéré`, `Indeterminate`. An incomplete row does not count as reviewed.

- [ ] **Step 2: Select ambiguous cases for temporal comparison**

Select only disagreements, threshold-near cases under consideration, and sources where temporal persistence cannot be judged on stills. Enforce six-source maximum per corpus.

- [ ] **Step 3: Generate and review lossless variants**

Compare `None`, current recommendation and one candidate only when distinct. Record detail loss, waxiness, trailing, texture preservation and temporal stability. Do not use file size or VMAF as truth for denoise quality.

- [ ] **Step 4: Evaluate each policy parameter independently**

For each of `VeryLight`, `Light`, `Moderate`, `Heavy`, `14.0`, `LowConfidence`, `HighConfidence`, `ThresholdMargin`, `DominanceRatio`, `DominanceDelta`, Anime temporal `7.0` and `11.0`, write exactly one decision:

```text
Keep — insufficient or contradictory evidence
Change OLD -> NEW — supporting source identities and reviewed observations
```

Candidate scalar thresholds use an observed separation gap and round to 0.25. Require three concordant reviewed sources, except two without serious contradiction for the nine-film LiveAction corpus.

Serialize the same decisions to `calibration-decisions.json`. A changed decision contains exact regression expectations:

```json
{
  "ContentType": "LiveAction",
  "Parameter": "Moderate",
  "Status": "Change",
  "OldValue": 7.0,
  "NewValue": 7.25,
  "BoundaryCases": [
    { "Offset": -0.01, "ExpectedFilter": "hqdn3d" },
    { "Offset": 0.00, "ExpectedFilter": "SMDegrain" },
    { "Offset": 0.01, "ExpectedFilter": "SMDegrain" }
  ],
  "EvidenceIdentityKeys": ["exact identity key from reviewed profile"]
}
```

The numeric values above illustrate the schema, not a proposed calibration result. The actual file is created only from observed and user-approved values and must contain no invented change.

- [ ] **Step 5: Present the decision report to the user**

This is a hard approval checkpoint. Do not modify `Resolve-GrainRecommendation` until the user accepts each proposed change. If all decisions are `Keep`, skip Task 9 and continue to Task 10.

---

### Task 9: Conditional TDD policy correction

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1`
- Modify minimally: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:717-845`
- Modify: campaign `report.md`

**Interfaces:**
- Consumes: user-approved `Change OLD -> NEW` decisions only.
- Produces: calibrated policy with unchanged public `Resolve-GrainRecommendation` signature and unchanged conservative contracts.

- [ ] **Step 1: Revalidate and refresh the backup immediately before policy modification**

If the Task 1 backup is not from the current execution day or the production SHA256 differs from the Task 2 checkpoint, create another timestamped backup and verify its hash before editing.

- [ ] **Step 2: Add boundary tests for every approved change**

Load changed decisions and expand their exact cases:

```powershell
$decisionPath = Join-Path $campaignRoot 'calibration-decisions.json'
$changedDecisions = @(
    Get-Content -LiteralPath $decisionPath -Raw |
        ConvertFrom-Json |
        Where-Object Status -eq 'Change'
)

It 'respecte la frontiere calibree <ContentType> <Parameter> offset <Offset>' `
    -ForEach @($changedDecisions | ForEach-Object {
        $decision = $_
        foreach ($case in @($decision.BoundaryCases)) {
            @{
                ContentType = [string]$decision.ContentType
                Parameter = [string]$decision.Parameter
                Offset = [double]$case.Offset
                Score = [double]$decision.NewValue + [double]$case.Offset
                ExpectedFilter = [string]$case.ExpectedFilter
            }
        }
    }) {
    $result = Resolve-GrainRecommendation -GrainScore $Score `
        -SpatialScore $Score -TemporalScore $Score -CompressionScore $null `
        -Confidence 0.90 -ContentType $ContentType
    $result.RecommendedFilter | Should -Be $ExpectedFilter
}
```

For a separated policy, add a second data row with identical scores for the other content type and its explicitly approved expected outcome. Retain all existing tests for low confidence, Anime maximum strength, compression nullity, propagation and single root analysis.

- [ ] **Step 3: Run new tests and verify RED for the expected old policy**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1' -Output Detailed"
```

Expected: only the newly approved boundary assertions fail. Any unrelated failure blocks implementation.

- [ ] **Step 4: Implement the smallest policy data change**

Keep the function signature unchanged. If content-specific values are approved, structure only the policy data:

```powershell
$policies = @{
    LiveAction = [ordered]@{ VeryLight = 2.5; Light = 4.5; Moderate = 7.0; Heavy = 11.0 }
    Anime      = [ordered]@{ VeryLight = 2.5; Light = 4.5; Moderate = 7.0; Heavy = 11.0 }
}
$policy = $policies[$ContentType]
```

The map above is the exact current behavior. In the implementation patch, change only an entry named by an approved `Change OLD -> NEW` decision, using its exact accepted number. If no content-specific base threshold is approved, keep the existing single ordered policy instead of introducing this map. Keep common confidence/dominance values common unless their separation was explicitly approved. Do not touch measurement formulas or unrelated pipeline code.

- [ ] **Step 5: Run complete GrainAnalysis tests**

Expected: all existing and new tests pass.

- [ ] **Step 6: Replay saved profiles through old and new recommendation policies**

Use `profiles.jsonl` without redetecting grain. Produce `recommendation-diff.csv` with old/new classification, filter and parameters. Verify every change is explained by an approved boundary and no Anime recommendation exceeds the conservative limits.

- [ ] **Step 7: Record Task 9 SHA256 checkpoint**

Append production and test hashes with `Task=9`. Stop for review.

---

### Task 10: Final static, regression and evidence gate

**Files:**
- Verify: production script, both Pester files, harness and campaign artifacts.
- Modify: final campaign `report.md` only to record observed results.

**Interfaces:**
- Consumes: completed campaign and optional policy patch.
- Produces: final reproducible report and verified hashes.

- [ ] **Step 1: Parse every PowerShell file**

```powershell
$paths = @(
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1',
    'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1'
)
foreach ($path in $paths) {
    $tokens = $null; $errors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
    if (@($errors).Count -ne 0) { throw "Erreur parseur dans $path : $($errors[0].Message)" }
}
```

- [ ] **Step 2: Detect duplicate function definitions by AST**

For production and harness, group `FunctionDefinitionAst.Name` case-insensitively and require no count above one.

- [ ] **Step 3: Run PSScriptAnalyzer Error gate**

```powershell
$findings = @(Invoke-ScriptAnalyzer -Path $paths -Severity Error)
if ($findings.Count -ne 0) { $findings | Format-Table -AutoSize; throw 'PSScriptAnalyzer Error.' }
```

- [ ] **Step 4: Run both complete Pester suites**

```powershell
& rtk pwsh -NoProfile -Command "Invoke-Pester -Path @('C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainAnalysis.Tests.ps1','C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1') -Output Detailed"
if ($LASTEXITCODE -ne 0) { throw 'Pester final en échec.' }
```

- [ ] **Step 5: Verify campaign invariants**

Require:

- exact one-to-one mapping between included inventory identities and final profile records;
- no writes or timestamp changes detected on source files relative to inventory;
- `CompressionScore=$null` in all profiles;
- source coverage and zone coverage reported;
- reviewed evidence for every changed parameter;
- no full encoded outputs beneath the corpus;
- no deletion of pre-existing internal artifacts;
- preview count within six sources per corpus.

- [ ] **Step 6: Finalize report and hashes**

The report states actual counts, failures, fallback counts, distributions, reviewed sources, accepted/rejected changes, tests, parser, AST and analyzer results. Hash production, tests, harness and core campaign artifacts. If no policy changed, say explicitly that calibration validated retention of current values rather than claiming a code correction.

- [ ] **Step 7: Report completion with exact paths**

Provide clickable absolute paths to the script, backup, harness, tests, campaign report and recommendation diff when it exists. State that no complete encode was run and list any retained temporary artifacts.

---

## Execution checkpoints

The following user-visible gates are mandatory:

1. after Task 1: backup and baseline confirmed ;
2. after Task 2: neutral metadata extension passes regression ;
3. after Task 3: inventory-only harness validated ;
4. after Task 4: real two-source smoke and resume validated ;
5. after Task 6: preview smoke validated ;
6. after Task 7: corpus campaign complete and frozen ;
7. after Task 8: user accepts or rejects proposed threshold changes ;
8. after Task 10: final evidence report.

No gate authorizes deletion of the user's existing `__abav1_job_*` artifacts.
