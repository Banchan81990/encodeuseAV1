# Encodeuse AV1 V4 — Tritium Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver `encodeuse.v4.vapoursynth.multipilot-tritium.ps1`, preserving V3 behavior while adding standalone SVT-AV1-Tritium fixed-CRF and VMAF encoding.

**Architecture:** V4 is copied once from the adaptive V3 script and gains a structured backend configuration. Mainline SVT and NVENC keep their ab-av1 path; Tritium uses a dedicated Y4M producer-to-encoder pipe, then the existing remux, validation, publication, dashboard and series infrastructure. Each new decision is represented by a `[pscustomobject]` and covered by AST-imported Pester tests before production code is added.

**Tech Stack:** PowerShell 7.6, Pester 6, .NET `System.Diagnostics.Process`, FFmpeg/FFprobe, ab-av1 0.11.5, SVT-AV1-Tritium 4.1, VapourSynth, MKV/FFmpeg remux.

## Global Constraints

- Windows 11 and PowerShell 7 only; use PowerShell cmdlets and explicit executable paths, never bash, `cmd.exe`, batch files or `Invoke-Expression` for media processing.
- V3 stays byte-for-byte unchanged. Capture and compare its SHA-256 before and after all work.
- `C:\ffmpeg` is not a Git repository. Before every V4 edit, create a timestamped V4 backup and record SHA-256 values instead of commits.
- Default Tritium path is `C:\ffmpeg\SvtAv1EncApp.exe`; explicit parameters override defaults.
- Use `ProcessStartInfo.ArgumentList` for all new native commands. Do not form a shell pipeline for Y4M.
- Tritium `--lp` accepts `0..6`; `0` is encoder automatic and `SvtLevelOfParallelism` remains mainline-only.
- No fallback from Tritium to mainline. Runtime/option failure stops before encoding and logs the real error.
- Do not stop or attach to existing `ffmpeg.exe`, `ab-av1.exe`, `vspipe.exe` or `SvtAv1EncApp.exe` processes.
- Existing audio, subtitle, attachment, chapter, HDR, staging, validation and atomic-publication behavior must be retained.

---

## File structure

- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1` — V3-derived production script and sole implementation target.
- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.Tritium.Tests.ps1` — backend, policy, arguments, version, cache and child-parameter tests.
- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.Pipeline.Tests.ps1` — native pipe, cancellation/failure and synthetic Y4M tests.
- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.NativeCommand.Tests.ps1` — copied V3 native-process regression suite, redirected only to V4.
- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.context.md` — V4 hash, backups, exact test results and known runtime contract.
- Preserve: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1` and all existing V3 tests.

## Task 1: Establish V4 and a reproducible baseline

**Files:**

- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1`
- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.context.md`
- Test: existing `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.*.Tests.ps1`

**Interfaces:**

- Consumes: audited V3 SHA-256 `62D84B6196F18C2FDA56C1FE2BA12323AC28071593D8B8B9EDCD54A1A41A24D1`.
- Produces: a V4 script that parses identically to V3 before Tritium work begins.

- [ ] **Step 1: Capture V3 and active-process evidence**

Run:

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1'
Get-Process -Name ffmpeg,vspipe,SvtAv1EncApp,ab-av1 -ErrorAction SilentlyContinue | Select-Object Name,Id,StartTime,CPU
```

Expected: V3 hash is recorded and no active process is stopped.

- [ ] **Step 2: Create V4 as an exact copy and prove the baseline**

```powershell
Copy-Item -LiteralPath 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1' -Destination 'C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1' -ErrorAction Stop
$tokens = $null; $errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile('C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1',[ref]$tokens,[ref]$errors)
if (@($errors).Count -ne 0) { throw $errors[0].Message }
```

Expected: V4 has zero parser errors and its initial SHA-256 equals V3.

- [ ] **Step 3: Redirect a copied test to V4 and prove the unchanged baseline**

Create a V4 test file by changing only its `$productionScriptPath` to the V4 path. Run:

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.NativeCommand.Tests.ps1' -Output Detailed
```

Expected: the copied test suite passes before backend code exists.

- [ ] **Step 4: Write V4 context evidence**

Record V3 and V4 hashes, the verified Tritium version and the baseline test count in V4 context. Do not edit the V3 context file.

## Task 2: Add backend selection and verified Tritium discovery

**Files:**

- Modify: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1` parameter block and validation section.
- Create: `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.Tritium.Tests.ps1`

**Interfaces:**

- Produces `Resolve-VideoBackend -VideoEncoder <string> -SvtBackend <string>` returning `Kind`, `UsesAbAv1`, `UsesTritium`, `IsSvtMainline`, `IsAv1Nvenc`.
- Produces `Resolve-TritiumEncoder`, `Get-TritiumVersion` and `Assert-TritiumRuntimeAvailable`.

- [ ] **Step 1: Write failing backend contract tests**

```powershell
It 'selects Tritium only for the libsvtav1 CPU route' {
    (Resolve-VideoBackend -VideoEncoder libsvtav1 -SvtBackend Tritium).Kind | Should -Be 'SvtTritium'
}
It 'rejects Tritium with NVENC' {
    { Resolve-VideoBackend -VideoEncoder av1_nvenc -SvtBackend Tritium } | Should -Throw '*incompatible*'
}
It 'does not resolve Tritium when Mainline is selected' {
    (Resolve-VideoBackend -VideoEncoder libsvtav1 -SvtBackend Mainline).UsesTritium | Should -BeFalse
}
```

- [ ] **Step 2: Run the tests and confirm they fail because the functions do not exist**

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.Tritium.Tests.ps1' -Output Detailed
```

Expected: failure names `Resolve-VideoBackend` as absent, not a Pester setup error.

- [ ] **Step 3: Implement the minimal resolver and runtime functions**

Use these signatures:

```powershell
function Resolve-VideoBackend {
    param([string]$VideoEncoder,[ValidateSet('Mainline','Tritium')][string]$SvtBackend)
}
function Resolve-TritiumEncoder {
    param([string]$RequestedPath)
}
function Get-TritiumVersion {
    param([Parameter(Mandatory)][string]$EncoderPath)
}
function Assert-TritiumRuntimeAvailable {
    param([Parameter(Mandatory)][string]$EncoderPath)
}
```

Add `SvtBackend`, `TritiumEncoderPath`, `TritiumTune`, `TritiumParams` and `TritiumLogicalProcessors` parameters. Validate `TritiumLogicalProcessors` with `[ValidateRange(0,6)]`.
Add optional `FfmpegPath` and `FfprobePath` parameters with defaults resolved from `C:\ffmpeg\ffmpeg.exe` and `C:\ffmpeg\ffprobe.exe` before PATH; require every V4-owned producer, probe, remux and VMAF process call to use the resolved paths.

- [ ] **Step 4: Extend tests for actual local runtime data**

```powershell
It 'records the installed Tritium version and critical options' {
    $runtime = Assert-TritiumRuntimeAvailable -EncoderPath 'C:\ffmpeg\SvtAv1EncApp.exe'
    $runtime.Version | Should -Match 'Tritium'
    $runtime.SupportedOptions | Should -Contain '--input-depth'
    $runtime.SupportedOptions | Should -Contain '--keyint'
}
```

- [ ] **Step 5: Run the tests and static parse**

Expected: resolver tests pass, V4 parses with zero errors, and a missing explicit Tritium path produces an explicit throw rather than changing backend.

## Task 3: Add pure Tritium argument, policy and parallelism functions

**Files:**

- Modify: V4 production script.
- Modify: V4 Tritium tests.

**Interfaces:**

- Produces `Resolve-TritiumEncodingRecommendation`, `Get-TritiumParallelismPlan`, `Get-TritiumArguments`.
- Consumes existing `Resolve-GrainRecommendation` output and `Get-AutoGopPlan` output.

- [ ] **Step 1: Write failing recommendation and argument tests**

```powershell
It 'uses FilmGrain tune and preset 2 for confident heavy grain' {
    $r = Resolve-TritiumEncodingRecommendation -Grain ([pscustomobject]@{ Classification='HeavyGrain'; Confidence=0.91; ContentType='LiveAction' }) -PresetWasExplicit:$false -TuneWasExplicit:$false
    $r.Tune | Should -Be 5
    $r.Preset | Should -Be 2
}
It 'preserves an explicit preset while selecting automatic FilmGrain tune' {
    $r = Resolve-TritiumEncodingRecommendation -Grain ([pscustomobject]@{ Classification='HeavyGrain'; Confidence=0.91; ContentType='LiveAction' }) -PresetWasExplicit:$true -ExplicitPreset 4 -TuneWasExplicit:$false
    $r.Preset | Should -Be 4
    $r.Tune | Should -Be 5
}
It 'builds a list rather than a command string' {
    $args = Get-TritiumArguments -Plan $plan -OutputIvf 'C:\temp\out.ivf'
    $args | Should -Contain '--crf'
    $args | Should -Contain 'stdin'
    $args -is [string[]] | Should -BeTrue
}
```

- [ ] **Step 2: Confirm RED**

Run the Tritium suite. Expected: missing function failures only.

- [ ] **Step 3: Implement the pure functions**

`Resolve-TritiumEncodingRecommendation` returns `Tune`, `Preset`, `PreserveGrain`, `Reason`, `AutomaticFilterAdjustment`. `Get-TritiumParallelismPlan` returns `LogicalProcessors`, `AutoApplied`, `Reason` and clamps explicit values to `0..6`. `Get-TritiumArguments` returns a `[string[]]` and owns `--preset`, `--crf`, `--tune`, `--input-depth 10`, `--keyint`, `--lp`, `-i stdin`, `-b <path>` plus sanitized user params.

- [ ] **Step 4: Verify GREEN and legacy isolation**

Add an assertion that `Get-AbAv1Arguments` output remains byte-for-byte unchanged for a fixed V3-compatible mainline input. Run all V4 Tritium tests and the copied legacy argument tests.

## Task 4: Build and test the coupled Y4M-to-Tritium process pipe

**Files:**

- Modify: V4 production script.
- Create: V4 pipeline tests.

**Interfaces:**

- Produces `Invoke-TritiumEncode -ProducerFilePath <string> -ProducerArgumentList <string[]> -TritiumPath <string> -TritiumArguments <string[]> -LogDir <string> -ExpectedFrames <int> -TimeoutSeconds <int>`.
- Returns `ProducerExitCode`, `EncoderExitCode`, `StdOut`, `ProducerStdErr`, `EncoderStdErr`, `AverageEncodeFps`, `Frames`, `TimedOut`.

- [ ] **Step 1: Write a failing pipe test with native PowerShell producer**

```powershell
It 'stops the encoder when the producer exits with an error' {
    $result = Invoke-TritiumEncode -ProducerFilePath $pwshPath -ProducerArgumentList @('-NoProfile','-Command','[Console]::OpenStandardOutput().WriteByte(0); exit 7') -TritiumPath $fakeEncoder -TritiumArguments @() -LogDir $TestDrive -ExpectedFrames 1 -TimeoutSeconds 10
    $result.ProducerExitCode | Should -Be 7
    $result.EncoderStoppedByPeerFailure | Should -BeTrue
}
```

- [ ] **Step 2: Confirm RED**

Expected: `Invoke-TritiumEncode` is absent.

- [ ] **Step 3: Implement direct process coupling**

Use two `ProcessStartInfo` instances with `UseShellExecute = $false`; set producer `RedirectStandardOutput`, both stderr redirects and encoder `RedirectStandardInput`; add every argument via `ArgumentList`. Copy bytes asynchronously from producer stdout to encoder stdin. Drain stderr concurrently, monitor exit codes and inactivity, call `Kill($true)` on the counterpart process when needed, then dispose both processes.

- [ ] **Step 4: Add a real synthetic Y4M witness test**

Use FFmpeg to create a 64-frame `yuv420p10le` Y4M stream and invoke the installed Tritium encoder. Assert an IVF file exists, is non-zero, both processes exit zero, and FFprobe reports codec `av1` after a temporary MKV remux.

- [ ] **Step 5: Verify cleanup**

Capture process IDs returned by the helper; after success, producer failure and timeout, assert those IDs no longer exist. Do not enumerate or kill unrelated media processes.

## Task 5: Integrate Tritium fixed CRF with V4 preparation and remux

**Files:**

- Modify: V4 production script.
- Modify: V4 pipeline tests.

**Interfaces:**

- Produces `Invoke-OneTritiumEncode -SourcePath <string> -TargetPath <string> -Index <int> -Total <int> -LogDir <string>`.
- Consumes existing probe, filter plan, GOP, VapourSynth prefilter, audio normalization, mux, validation and publication helpers.

- [ ] **Step 1: Write failing fixed-CRF DryRun tests**

```powershell
It 'prints the Tritium producer, encoder and remux plan in DryRun' {
    $text = & $v4Path -InputFile $source -OutputFile $target -VideoEncoder libsvtav1 -SvtBackend Tritium -FixedCrf 28 -DryRun 6>&1
    $text | Should -Match 'SVT-AV1-Tritium'
    $text | Should -Match 'Y4M'
    $text | Should -Match 'SvtAv1EncApp'
}
```

- [ ] **Step 2: Confirm RED**

Expected: V4 currently emits only the ab-av1 DryRun path for this selection.

- [ ] **Step 3: Route only Tritium fixed CRF into the dedicated flow**

Keep `Invoke-OneAbAv1Encode` for mainline/NVENC. Add a minimal dispatcher that invokes `Invoke-OneTritiumEncode` only for `Kind='SvtTritium'`. Reuse the existing video-only/VapourSynth preparation; create a Y4M producer from that prepared video instead of calling ab-av1. Feed the temporary IVF to the existing audio/subtitle/attachment/chapter mux flow.
Keep NVDEC exclusively on the FFmpeg producer side. Reuse the current compatibility check for plain FFmpeg decode and explicitly disable NVDEC with a log message when VapourSynth or QTGMC needs the CPU-compatible path; never add a CUDA option to Tritium arguments.

- [ ] **Step 4: Implement HDR and producer correctness checks**

Build producer arguments with `-pix_fmt yuv420p10le -f yuv4mpegpipe pipe:1`; carry source color tags to Tritium arguments where supported; preserve existing HDR expected-output validation. For `ConvertToSdr`, reuse the existing BT.709 filter plan and assert no HDR tags remain.

- [ ] **Step 5: Verify GREEN with a short SDR media witness**

Run a fixed-CRF 1080p-or-lower synthetic MKV through V4. Assert output is AV1 MKV, contains normalized audio, preserves a selected subtitle/metadata fixture, passes `Assert-EncodedOutputValid`, and is atomically published only after validation.

## Task 6: Add logs, progress, CSV, cleanup and interactive menu

**Files:**

- Modify: V4 production script.
- Modify: V4 Tritium and pipeline tests.

**Interfaces:**

- Extends result rows with `EncoderBackend`, `EncoderExecutable`, `EncoderVersion`, `EncoderPreset`, `EncoderTune`, `EncoderCrf`, `AverageEncodeFps`, `VideoEncodeSeconds`, `GrainClassification`, `GrainScore`, `GrainConfidence`, `TritiumAutoReason`.

- [ ] **Step 1: Write failing observability tests**

```powershell
It 'creates the five required Tritium logs' {
    @('tritium-version.txt','command-ffmpeg-tritium-input.txt','command-tritium.txt','tritium-stdout.txt','tritium-stderr.txt') |
        ForEach-Object { Test-Path -LiteralPath (Join-Path $logDir $_) | Should -BeTrue }
}
It 'exports backend and rolling-FPS fields in CSV' {
    $row.EncoderBackend | Should -Be 'SVT-Tritium'
    $row.AverageEncodeFps | Should -BeGreaterThan 0
}
```

- [ ] **Step 2: Confirm RED and implement progress parsing**

Parse Tritium progress output into a rolling frame/FPS sample window. Update existing progress state with backend, CRF, preset and tune without writing directly to the parallel dashboard.

- [ ] **Step 3: Implement process-aware cleanup**

Extend active-media process detection to include `SvtAv1EncApp.exe`. Integrate the pipe’s process handles with Ctrl+C/failure cleanup; retain job directories on non-disk failure and remove only successful artifacts according to existing policy.

- [ ] **Step 4: Implement menu and DryRun output**

Offer the six requested modes and the three Tritium tune choices. The displayed automatic plan must include executable, input depth, decode/filter mode, GOP, jobs and CPU/job.

- [ ] **Step 5: Verify GREEN**

Run synthetic fixed-CRF tests in single and two-child-job modes. Assert no dashboard corruption, logs are separate per job and process IDs owned by the test are gone at completion.

## Task 7: Implement native bounded Tritium VMAF search

**Files:**

- Modify: V4 production script.
- Modify: V4 Tritium and pipeline tests.

**Interfaces:**

- Produces `Invoke-TritiumVmafSearch -SourcePath <string> -PreparedVideoPath <string> -SamplingPlan <object> -EncodingPlan <object> -LogDir <string>`.
- Returns `SelectedCrf`, `Candidates`, `TargetVmaf`, `SamplingIdentity`, `AverageEncodeFps`.

- [ ] **Step 1: Write failing bounded-search tests**

```powershell
It 'converges using fewer candidates than the full CRF interval' {
    $search.Candidates.Count | Should -BeLessThan 26
    $search.SelectedCrf | Should -BeGreaterThanOrEqual 20
    $search.SelectedCrf | Should -BeLessThanOrEqual 45
}
It 'does not reuse a mainline CRF as a Tritium result' {
    $search.QualitySource | Should -Be 'TritiumVmafSearch'
}
```

- [ ] **Step 2: Confirm RED**

Expected: no Tritium search function exists.

- [ ] **Step 3: Implement deterministic sample extraction and candidate evaluation**

Reuse `New-VmafSamplingPlan`. For each candidate, create identical sample boundaries and filtering, encode with the same Tritium plan, remux/decode the sample and invoke existing VMAF comparison arguments. Persist a candidate object containing CRF, VMAF, sample duration, bytes, FPS, seconds and acceptance.

- [ ] **Step 4: Implement the bounded search**

Evaluate interval midpoint first. Use VMAF direction to reduce the CRF interval, then evaluate neighboring integer CRFs at the acceptance boundary. Select the highest CRF meeting target; on failure emit the existing quarantine/report semantics with `TritiumVmafSearch` provenance.

- [ ] **Step 5: Verify GREEN**

Run a deterministic short synthetic source twice. Assert identical sampling identity and candidate input settings, and verify no `ab-av1` process or argument is used by Tritium VMAF mode.

## Task 8: Integrate grain policy, series pilots, cache and child propagation

**Files:**

- Modify: V4 production script.
- Modify: V4 Tritium tests.

**Interfaces:**

- Extends `Get-SeriesQualityCacheIdentity`, `Get-SeriesQualityKind`, `Get-SeriesQualityValueFromResult` and `Get-ParallelChildParameters`.

- [ ] **Step 1: Write failing cache and child tests**

```powershell
It 'rejects a mainline cache for a Tritium job' {
    Test-SeriesQualityCacheMatches -Cache $mainlineCache -Identity $tritiumIdentity | Should -BeFalse
}
It 'serializes every Tritium setting for a child job' {
    $child.SvtBackend | Should -Be 'Tritium'
    $child.TritiumEncoderPath | Should -Be 'C:\ffmpeg\SvtAv1EncApp.exe'
    $child.TritiumTune | Should -Be 'FilmGrain'
    $child.TritiumLogicalProcessors | Should -Be 3
}
```

- [ ] **Step 2: Confirm RED and increment cache schema**

Set the V4 cache schema to `3`; make old schema `2` caches non-matching. Include backend kind, executable, encoder version, `SvtBackend`, tune, preset, params and Tritium parallelism in the identity.

- [ ] **Step 3: Implement pilot and child behavior**

Make Tritium pilots write `QualityKind='TritiumCrf'` and reuse only that same kind. Pass all Tritium fields to children and maintain V3 mainline `SvtParams` propagation unchanged.

- [ ] **Step 4: Implement automatic grain filter protection**

Apply only `AutomaticFilterAdjustment` from the Tritium recommendation when no user filter-related parameter was bound. Log the retained user override or the automatic protection decision.

- [ ] **Step 5: Verify GREEN**

Run cache mismatch, V4 child serialization and Auto HeavyGrain/explicit-filter tests. Confirm that Mainline and NVENC cache identity results remain unchanged except the schema version expected for V4.

## Task 9: Complete static, regression and controlled-runtime verification

**Files:**

- Modify: V4 context document with final evidence.
- Test: V4 tests and copied legacy tests.

- [ ] **Step 1: Run parser and analyzer**

```powershell
$tokens = $null; $errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile('C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1',[ref]$tokens,[ref]$errors)
@($errors).Count
Invoke-ScriptAnalyzer -Path 'C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1' -Severity Error
```

Expected: parser error count `0` and no analyzer `Error` result.

- [ ] **Step 2: Run the full V4 Pester matrix**

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.*.Tests.ps1' -Output Detailed
```

Expected: all tests pass; failures are fixed before proceeding.

- [ ] **Step 3: Run DryRun non-regression matrix**

Exercise Mainline VMAF, Mainline fixed CRF, NVENC VMAF, NVENC fixed CQ, Tritium fixed CRF and Tritium VMAF with `-DryRun`. Assert command output proves the first four still route to ab-av1 and only Tritium routes to `SvtAv1EncApp.exe`.

- [ ] **Step 4: Run controlled media witnesses**

Run Tests A through L from the approved specification using disposable synthetic or user-approved media. For the cancellation test, record only PIDs created by the test and prove they have exited afterward.

- [ ] **Step 5: Final integrity record**

Recompute V3 and V4 SHA-256, confirm V3 equals its baseline hash, record every V4 backup, test count and witness outcome in V4 context, and report unresolved environment-only limits separately from code status.
