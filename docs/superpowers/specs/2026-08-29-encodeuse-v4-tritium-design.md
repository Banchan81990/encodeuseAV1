# Encodeuse AV1 V4 — SVT-AV1-Tritium Design

**Status:** Architecture approved; written specification awaiting review

## Goal

Create `C:\ffmpeg\encodeuse.v4.vapoursynth.multipilot-tritium.ps1` from the current V3 adaptive multipilot script without changing V3. V4 must keep the existing mainline SVT-AV1 and AV1 NVENC paths unchanged while adding a standalone SVT-AV1-Tritium backend using `C:\ffmpeg\SvtAv1EncApp.exe`.

## Current-state constraints

- Target source: `encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1` (11,961 lines, SHA-256 `62D84B6196F18C2FDA56C1FE2BA12323AC28071593D8B8B9EDCD54A1A41A24D1` at audit time).
- This workspace is not a Git repository. V3 remains untouched; V4 is a separately created file, and every later V4 modification gets a timestamped backup.
- Tritium runtime was verified as `SVT-AV1-Tritium v4.1.0-54-g80214914c (release)`.
- The installed runtime supports `stdin`/`-`, Y4M, IVF, `--crf`, `--tune`, `--keyint`, `--input-depth`, color/HDR options and `--lp`. Its documented `--lp` range is **0 through 6**; V4 must validate against that real range.
- Active external encodes are not interrupted by development or verification.
- PowerShell 7 only. Native process arguments must be passed through `System.Diagnostics.ProcessStartInfo.ArgumentList`; no shell pipeline, `cmd.exe`, or `Invoke-Expression` for the Tritium media pipe.

## Backend model

V4 normalizes the encoder choice once at startup into a backend configuration object:

```powershell
[pscustomobject]@{
    Kind              = 'SvtMainline' # SvtMainline | SvtTritium | Av1Nvenc
    EncoderExecutable = 'ffmpeg'      # Tritium resolves to SvtAv1EncApp.exe
    EncoderVersion    = ''
    UsesAbAv1         = $true
    UsesTritium       = $false
    IsFixedQuality    = $false
}
```

The public switch is `-SvtBackend Mainline|Tritium`, defaulting to `Mainline`. `-VideoEncoder libsvtav1` plus `-SvtBackend Mainline` retains the existing ab-av1 path. `-VideoEncoder av1_nvenc` remains the existing NVENC path and rejects `-SvtBackend Tritium`. Tritium is selected only by the explicit CPU/SVT route; it never silently falls back to mainline.

V4 keeps the legacy booleans only as compatibility projections: `IsSvtMainline`, `IsSvtTritium`, and `IsAv1Nvenc`. New logic consumes the structured backend object, not encoder-name string hacks.

## Runtime discovery and tool paths

New parameters:

```powershell
[ValidateSet('Mainline','Tritium')][string]$SvtBackend = 'Mainline'
[string]$TritiumEncoderPath = 'C:\ffmpeg\SvtAv1EncApp.exe'
[ValidateSet('Auto','VQ','FilmGrain')][string]$TritiumTune = 'Auto'
[string[]]$TritiumParams = @()
[ValidateRange(0,6)][int]$TritiumLogicalProcessors = 0
```

`Resolve-TritiumEncoder` searches the explicitly supplied path, then `C:\ffmpeg\SvtAv1EncApp.exe`, then `SvtAv1EncApp.exe` from PATH. `Assert-TritiumRuntimeAvailable` runs `--version` and `--help`, rejects missing critical options, and writes an explicit diagnostic instead of selecting mainline. `Get-TritiumVersion` captures the verified version string for logs, cache identity and CSV results.

The existing FFmpeg/FFprobe resolution pattern is retained for legacy modes. V4 introduces a narrow resolver layer for its own producer/remux commands so explicitly configured executable paths can override the default paths without duplicating tool lookup logic.

## Tritium fixed-CRF data flow

The first executable Tritium path is fixed CRF:

```text
source -> existing probe/filter/HDR/deinterlace/VapourSynth preparation
       -> FFmpeg or vspipe producer (Y4M yuv420p10le)
       -> Tritium stdin -> temporary IVF
       -> existing audio/subtitle/attachment/chapter remux
       -> existing validation -> atomic publication
```

`Invoke-TritiumEncode` owns only the video producer-to-encoder pipe. It starts the producer and Tritium using independent `Process` objects, connects the producer's redirected standard output to Tritium's redirected standard input asynchronously, captures both stderr streams, records both exit codes, applies the existing inactivity policy, and terminates the peer process if either side fails. It leaves the IVF file in the job directory for diagnosis on failure and never writes directly to the destination MKV.

`Get-TritiumArguments` returns a string array. Its core arguments are `--preset`, `--crf`, `--tune`, `--input-depth 10`, `--keyint`, `--lp`, `-i stdin`, and `-b <temporary.ivf>`. It accepts only validated `-TritiumParams` entries and does not copy FFmpeg/libsvtav1 options such as `irefresh-type=2` into Tritium.

## Automatic tune, grain and CPU policy

`Resolve-TritiumEncodingRecommendation` consumes the existing per-source grain object. It does not measure the source again. Its balanced automatic policy is:

| Classification | Tune | Preset |
| --- | ---: | ---: |
| Clean / clean Anime | 0 | 5 |
| VeryLightGrain / LightGrain / complex Anime | 0 | 4 |
| ModerateFilmGrain | 5 | 3 |
| HeavyGrain / confident TemporalGrain | 5 | 2 |
| SpatialNoise | 0 | 4 |

An explicitly bound `-Preset` or a non-`Auto` `-TritiumTune` takes precedence and is logged. For confident photographic heavy grain, automatically chosen destructive filters are reduced or disabled before the producer plan is built. Explicit `VideoFilter`, `VapourSynthFilter`, SMDegrain, hqdn3d or KNLMeansCL choices remain untouched.

`Get-TritiumParallelismPlan` uses logical CPU count and the active job count, but clamps any explicit per-job result to the runtime-supported `0..6` range. `0` means Tritium automatic. This is independent of `SvtLevelOfParallelism`, which stays mainline-only.

## VMAF phase

`Invoke-TritiumVmafSearch` replaces ab-av1 only when `IsSvtTritium` and VMAF mode are selected. It reuses `New-VmafSamplingPlan`, source filtering, `Get-FinalVmafArguments` and the existing VMAF retry/quarantine reporting vocabulary.

For each candidate CRF, it produces the same filtered sample time ranges, encodes them via the Tritium pipe, decodes the IVF for VMAF comparison, persists CRF/VMAF/FPS/size/duration data, and uses bounded binary-style search followed by threshold refinement. A Tritium CRF is never read from a mainline cache and vice versa.

## Integration points

- **Logs:** `tritium-version.txt`, producer command, Tritium command, stdout and stderr are written per job in the existing log directory.
- **Progress:** Tritium output is parsed into frame count, rolling FPS, percentage and ETA. Multi-job state files use the existing dashboard, with backend/tune/preset included in its quality text.
- **Results/CSV:** add backend, executable, version, preset, tune, CRF, average FPS, video seconds and Tritium grain-policy fields without dropping existing columns.
- **Cache:** increment the series cache schema and include backend, executable/version, Svt backend, Tritium tune/preset/params and parallelism. Cache matching rejects cross-backend reuse.
- **Children/pilots:** propagate every Tritium parameter and backend state through `Get-ParallelChildParameters`; pilot reuse supplies only a same-backend Tritium CRF.
- **Cleanup:** active-process detection recognizes `SvtAv1EncApp.exe`; Ctrl+C/failure cleanup terminates the coupled producer and encoder before existing temporary-directory rules run.
- **Dry run/menu:** the menu grows to six modes as specified. Tritium DryRun shows backend, exact resolved executable/version, grain recommendation, producer arguments, Tritium arguments, remux plan and CPU/job plan without encoding.

## Non-regression boundary

`Get-AbAv1Arguments` is not used for Tritium and its existing behavior is preserved for `libsvtav1` and `av1_nvenc`. Audio, subtitle, attachment, chapter, HDR, staging, validation, atomic publication and final-VMAF contracts remain shared infrastructure rather than copied pipelines.

## Test strategy and delivery order

1. Add AST-imported Pester tests for backend resolution, version/options validation, arguments, automatic recommendation, parallelism clamping, cache identity and child-parameter propagation. Each new helper follows RED/GREEN.
2. Create V4 by copying V3 once, then add backend abstraction and verify all historical tests still pass against V4.
3. Implement and test Tritium fixed CRF with a short synthetic Y4M witness, including quoted/unicode path command construction and producer/Tritium failure cleanup.
4. Integrate remux/validation/DryRun/progress/CSV and validate an SDR fixed-CRF witness.
5. Implement the native bounded VMAF search and validate its candidate records and deterministic sampling.
6. Integrate grain policy, cache/multipilote/children, then run static analysis plus the complete relevant Pester matrix.
7. Run approved real-media witnesses only after all static and synthetic tests pass; do not use or interrupt an active user treatment.

## Acceptance evidence

- V3 hash unchanged; V4 parses with zero PowerShell AST errors and zero PSScriptAnalyzer errors of severity Error.
- Existing V3-compatible Pester suites run against V4 without regression.
- Tritium fixed CRF produces a validated AV1 MKV from Y4M with audio/subtitles/chapters and atomic publication.
- Tritium VMAF candidate logs prove bounded candidate search and selected CRF from Tritium-only measurements.
- Backend-specific cache mismatch is tested and observed.
- A failed producer, failed Tritium process and intentional cancellation leave no new `ffmpeg`, `vspipe` or `SvtAv1EncApp` orphan process.
