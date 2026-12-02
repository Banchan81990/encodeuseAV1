# Waifu2x VFR A/V Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Preserve the original progressive VFR video timeline during Waifu2x reassembly and repair `hack - S02E09 - Le Chevalier solitaire.mkv` without another upscale or video encode.

**Architecture:** Extend the existing A/V profile with a normalized, presentation-ordered video packet timeline. For `CadenceAction=off`, render that timeline as a Matroska timestamps-v2 file, remux the already encoded candidate with `mkvmerge`, compare source and output timelines image by image, and only then publish atomically. IVTC and bob/QTGMC retain their existing CFR path.

**Tech Stack:** Windows 11 25H2, PowerShell 7, FFprobe/FFmpeg, MKVToolNix `mkvmerge` v100.0, NVIDIA NVENC, existing PowerShell regression harness, PSScriptAnalyzer 1.25.0.

**Execution amendment:** Real validation showed that MKVToolNix v100.0 derives `default-duration=42000000 ns` from timestamps v2 and ignores the requested default duration during the remux. The implemented fail-closed sequence therefore runs `mkvpropedit.exe --edit track:v1 --set default-duration=<nanoseconds>` after `mkvmerge`; a packet-PTS digest proved this header edit leaves all 34,365 video PTS unchanged.

## Global Constraints

- Use only Windows-native PowerShell 7 syntax; no Bash, `cmd.exe`, batch, Unix aliases, or QSV.
- Canonical production script: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1`.
- Canonical tests: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`.
- Context file: `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md`.
- MKVToolNix executable: `C:\Program Files\MKVToolNix\mkvmerge.exe`.
- MKVToolNix header editor: `C:\Program Files\MKVToolNix\mkvpropedit.exe`.
- Do not start while a conflicting Waifu2x, NCNN, FFmpeg reassembly, or VapourSynth process is active.
- Preserve existing `_tmp_frames`, `.lwi`, partial outputs, logs, and the incomplete S02E12 cache.
- Before changing the canonical script, tests, or context, make timestamped copies under `C:\ffmpeg\backups` and prove source/backup SHA-256 equality.
- Follow strict TDD: add a behavior test, run it against the unmodified production code and observe the expected failure, then implement the smallest passing change.
- Do not change QTGMC, RealCUGAN, RealESRGAN, Waifu2x, CUDA, NVENC, codec, quality, frame format, resizing, denoise, audio, subtitles, parallelism, or cadence decisions.
- Apply source timestamps only when `CadenceAction=off`; IVTC and bob/QTGMC remain CFR.
- Reject publication if any native command fails, a required file is absent/empty, packet counts differ, or the local video timeline error exceeds `0.005` second.
- Do not run a full upscale or a full video encode. The real S02E09 operation is a stream-copy remux only.
- `C:\ffmpeg` is not a Git repository; replace commit checkpoints with fresh SHA-256 records in the execution log and context.

---

### Task 1: Freeze the state and create verified backups

**Files:**
- Read: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1`
- Read: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`
- Read: `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md`
- Create: three timestamped backups under `C:\ffmpeg\backups`
- Create: `C:\ffmpeg\logs\avsync-vfr-<timestamp>\execution.log`

**Interfaces:**
- Consumes: current filesystem and `Win32_Process` state.
- Produces: a frozen baseline containing exact hashes, backup paths, tool versions, free-space evidence, and the confirmed absence of conflicting processes.

- [ ] **Step 1: Recheck processes and refuse to edit if a related job is live**

Run in PowerShell 7:

```powershell
$related = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
    $_.Name -in @(
        'pwsh.exe','powershell.exe','ffmpeg.exe','ffprobe.exe','vspipe.exe',
        'realesrgan-ncnn-vulkan_waifu2xEX.exe',
        'realcugan-ncnn-vulkan_W2xEX.exe',
        'waifu2x-ncnn-vulkan_waifu2xEX.exe'
    ) -and (
        $_.CommandLine -match 'waifu2x-qtgmc-nvidia|_tmp_frames|S02E09|S02E12|realcugan-ncnn|realesrgan-ncnn|waifu2x-ncnn'
    )
})
$related | Select-Object ProcessId, ParentProcessId, Name, CreationDate, CommandLine | Format-List
if ($related.Count -gt 0) { throw 'Processus Waifu2x/NCNN/FFmpeg conflictuel encore actif.' }
```

Expected: no matching process. Do not stop a process automatically.

- [ ] **Step 2: Verify tools, paths, versions, and disk space**

```powershell
$required = @(
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1',
    'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1',
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md',
    'C:\ffmpeg\ffprobe.exe',
    'C:\Program Files\MKVToolNix\mkvmerge.exe'
)
foreach ($path in $required) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Fichier requis absent : $path" }
}
rtk pwsh --version
rtk C:\ffmpeg\ffprobe.exe -version
& 'C:\Program Files\MKVToolNix\mkvmerge.exe' --version
Get-Volume -DriveLetter C | Select-Object DriveLetter, SizeRemaining, Size
```

Expected: PowerShell 7, FFprobe available, `mkvmerge v100.0`, and enough free space for a second copy of the S02E09 MKV plus safety margin.

- [ ] **Step 3: Create backups and verify byte identity**

```powershell
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$backupDir = 'C:\ffmpeg\backups'
$sources = @(
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1',
    'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1',
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md'
)
foreach ($source in $sources) {
    $leaf = Split-Path -Leaf $source
    $backup = Join-Path $backupDir "$leaf.bak_${stamp}_vfr_avsync"
    Copy-Item -LiteralPath $source -Destination $backup -ErrorAction Stop
    $sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    $backupHash = (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash
    if ($sourceHash -ne $backupHash) { throw "Sauvegarde non identique : $backup" }
    [pscustomobject]@{ Source=$source; Backup=$backup; Sha256=$sourceHash }
}
```

Expected: three distinct backups whose hashes equal their source hashes.

- [ ] **Step 4: Record the checkpoint**

Create `C:\ffmpeg\logs\avsync-vfr-<timestamp>\execution.log` and record the process check, versions, free space, backup paths, and hashes. Use `Set-Content -LiteralPath` only for this new log.

---

### Task 2: Add RED tests for video timeline parsing and local drift rejection

**Files:**
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1` near the existing A/V tests at lines 626-789.
- Read: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:4074-4243`.

**Interfaces:**
- Consumes: existing `Import-TargetFunction`, `Get-AvSyncProfile`, and `Test-AvSyncOutput` contracts.
- Produces: failing tests for `VideoTimelineSeconds`, strict duplicate normalization, and the 5 ms local-timeline validation gate.

- [ ] **Step 1: Add a failing profile test with out-of-order and duplicate PTS**

Add a test that imports `Convert-ProbeRateToDouble` and `Get-AvSyncProfile`, replaces only the external capture boundary, and returns:

```powershell
# First capture: stream metadata.
'{"streams":[{"index":0,"codec_name":"hevc","codec_type":"video","start_time":"0.083000","avg_frame_rate":"25/1","r_frame_rate":"25/1","nb_read_packets":"4"},{"index":1,"codec_name":"aac","codec_type":"audio","start_time":"0.000000","avg_frame_rate":"0/0","r_frame_rate":"0/0","nb_read_packets":"2"}]}'

# Second capture: video packet PTS in decode order, including a duplicate.
"0.123000`r`n0.083000`r`n0.123000`r`n0.163000`r`n"

# Third capture: audio packets.
"0.000000,0.036000`r`n0.036000,0.036000`r`n"
```

Assert literal expected values:

```powershell
Assert-Equal -Actual @($result.VideoTimelineSeconds).Count -Expected 4 -Message 'Chronologie video incomplete.'
$expected = @(0.000, 0.040, 0.041, 0.080)
for ($i = 0; $i -lt $expected.Count; $i++) {
    Assert-True -Condition ([math]::Abs($result.VideoTimelineSeconds[$i] - $expected[$i]) -lt 0.0000001) `
        -Message "PTS video normalise incorrect a l'index $i."
}
```

This catches omission of packet probing, failure to sort presentation timestamps, dropped duplicates, and non-strict normalization.

- [ ] **Step 2: Add a failing validator test for same-duration local drift**

Import `Test-AvSyncOutput`, provide a valid source profile with literal timeline `@(0.000, 0.040, 0.080, 0.120)`, and stub `Get-AvSyncProfile` to return the same counts/audio/span/FPS but timeline `@(0.000, 0.090, 0.100, 0.120)`. Call:

```powershell
$result = Test-AvSyncOutput -SourceProfile $sourceProfile -OutputFile 'C:\fixture\drifted.mkv' `
    -ExpectedFrames 4 -ExpectedFps 25.0 -CadenceAction off
```

Assert `Success=$false`, an error containing `chronologie video`, maximum error `0.050`, and failing index `1`. This specifically catches the present bug: equal start/end/count/FPS but a 50 ms local drift.

- [ ] **Step 3: Add a passing-shape test for a retimed timeline and CFR bypass**

Use output timeline `@(0.000, 0.044, 0.083, 0.124)` against source `@(0.000, 0.040, 0.080, 0.120)` and assert success at exactly 4 ms maximum error for `CadenceAction=off`. Reuse a deliberately different output timeline with `CadenceAction=ivtc` and `CadenceAction=bob`; assert no source-timeline rejection while all existing count/FPS/audio checks still run.

- [ ] **Step 4: Run the suite and prove RED for the intended missing behavior**

```powershell
rtk pwsh -NoLogo -NoProfile -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' `
    -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'
```

Expected: only the new timeline tests fail, because `Get-AvSyncProfile` has no `VideoTimelineSeconds` and `Test-AvSyncOutput` has no `CadenceAction`/local timeline comparison. Record the exact failure text in the execution log before production edits.

---

### Task 3: Implement normalized video timelines and timestamps-v2 rendering

**Files:**
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:293-303` for `$MkvmergeExe`.
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:4074-4243` for profile and validation.
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1` near the A/V tests.

**Interfaces:**
- Consumes: `Invoke-NativeProcessCapture(FilePath, ArgumentList, WorkingDirectory)`.
- Produces: `ConvertTo-NormalizedVideoTimeline`, `Write-MkvTimestampV2File`, `VideoTimelineSeconds`, `VideoCodec`, audio `CodecName`, and extended `Test-AvSyncOutput` results.

- [ ] **Step 1: Implement strict timeline normalization**

Add immediately before `Get-AvSyncProfile`:

```powershell
function ConvertTo-NormalizedVideoTimeline {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][double[]]$PtsSeconds)

    if ($PtsSeconds.Count -lt 1) { throw 'chronologie video vide' }
    $ordered = @($PtsSeconds | Sort-Object)
    foreach ($value in $ordered) {
        if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) {
            throw 'chronologie video contenant un PTS non fini'
        }
    }

    $origin = [double]$ordered[0]
    $timeline = [System.Collections.Generic.List[double]]::new()
    for ($i = 0; $i -lt $ordered.Count; $i++) {
        $normalized = [double]$ordered[$i] - $origin
        if ($timeline.Count -gt 0 -and $normalized -le $timeline[$timeline.Count - 1]) {
            $normalized = $timeline[$timeline.Count - 1] + 0.001
        }
        $timeline.Add($normalized)
    }
    return [double[]]$timeline.ToArray()
}
```

- [ ] **Step 2: Extend `Get-AvSyncProfile` with real video packet capture**

Add `VideoCodec=''` and `VideoTimelineSeconds=@()` to the ordered result. Include `codec_name` in the stream JSON query and store audio `CodecName`. After stream validation, capture only stdout from:

```powershell
@(
    '-v', 'error',
    '-select_streams', 'v:0',
    '-show_packets',
    '-show_entries', 'packet=pts_time',
    '-of', 'csv=p=0',
    '--', $FilePath
)
```

Treat nonzero exit as fatal with stderr, add stderr lines to `Warnings` on exit 0, parse every nonblank CSV line using `Convert-ProbeRateToDouble`, reject any invalid value, call `ConvertTo-NormalizedVideoTimeline`, and require its count to equal `VideoPacketCount`.

- [ ] **Step 3: Implement exact timestamps-v2 writing**

Add:

```powershell
function Write-MkvTimestampV2File {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][double[]]$TimelineSeconds,
        [Parameter(Mandatory)][string]$Path
    )

    $normalized = ConvertTo-NormalizedVideoTimeline -PtsSeconds $TimelineSeconds
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# timestamp format v2')
    foreach ($seconds in $normalized) {
        $lines.Add(($seconds * 1000.0).ToString('0.000', [System.Globalization.CultureInfo]::InvariantCulture))
    }
    [System.IO.File]::WriteAllLines($Path, $lines, [System.Text.UTF8Encoding]::new($false))
    return Get-Item -LiteralPath $Path -ErrorAction Stop
}
```

Add a test using raw values `@(10.000, 10.040, 10.040, 10.080)` and assert the literal file content:

```text
# timestamp format v2
0.000
40.000
41.000
80.000
```

- [ ] **Step 4: Extend `Test-AvSyncOutput` only for progressive pass-through**

Add mandatory `[ValidateSet('off','ivtc','bob')][string]$CadenceAction`. For `off`, require both timeline lengths to equal `ExpectedFrames`, compare each pair, track the largest absolute difference and index, and add an error when the maximum exceeds `0.005`. Return:

```powershell
MaxVideoTimelineErrorSeconds = [double]$maxVideoError
MaxVideoTimelineErrorIndex   = [int]$maxVideoErrorIndex
```

Do not change the existing FPS, video count, audio count, offset, or span tolerances.

- [ ] **Step 5: Run the focused/full harness and prove GREEN for Task 2**

```powershell
rtk pwsh -NoLogo -NoProfile -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' `
    -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'
```

Expected: the timeline profile, drift rejection, 4 ms acceptance, CFR bypass, and timestamp rendering tests pass; existing tests remain green. Record the new SHA-256 checkpoint.

---

### Task 4: Add RED-to-GREEN remux orchestration and publication guards

**Files:**
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1:293-303`, `:2371-2397`, `:4280-4473`, `:4512-4620`, and the call near `:5630-5644`.
- Modify: `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1` near the A/V tests.

**Interfaces:**
- Consumes: `$MkvmergeExe`, `Write-MkvTimestampV2File`, `Invoke-NativeProcessCapture`, `AvSyncPlan.VideoTimelineSeconds`.
- Produces: `Invoke-MkvTimelineRemux`, `CadenceAction` in the reassembly context, a retimed partial candidate, and fail-closed publication.

- [ ] **Step 1: Add RED tests for the native remux boundary**

Add tests for a wished-for function:

```powershell
Invoke-MkvTimelineRemux -InputFile $input -OutputFile $output `
    -TimestampFile $timestamps -MkvmergePath 'C:\Program Files\MKVToolNix\mkvmerge.exe'
```

The success fixture replaces `Invoke-NativeProcessCapture`, creates a nonempty `$output`, returns exit 0/stdout/stderr separately, and asserts `Success=$true`. The failure fixture returns exit 2 with `StdErr='timestamps rejected'`, asserts `Success=$false`, asserts the diagnostic contains both exit code and stderr, and confirms no final publication path was created.

- [ ] **Step 2: Run the harness and prove RED**

Run the full regression command from Task 3. Expected: the new tests fail because `Invoke-MkvTimelineRemux` does not exist.

- [ ] **Step 3: Implement the minimal remux helper**

Add:

```powershell
function Invoke-MkvTimelineRemux {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InputFile,
        [Parameter(Mandatory)][string]$OutputFile,
        [Parameter(Mandatory)][string]$TimestampFile,
        [Parameter(Mandatory)][string]$MkvmergePath
    )

    $capture = Invoke-NativeProcessCapture -FilePath $MkvmergePath -ArgumentList @(
        '--output', $OutputFile,
        '--timestamps', "0:$TimestampFile",
        '--', $InputFile
    )
    $diagnostic = @($capture.StdOut.Trim(), $capture.StdErr.Trim()) |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $item = if (Test-Path -LiteralPath $OutputFile -PathType Leaf) {
        Get-Item -LiteralPath $OutputFile -ErrorAction Stop
    } else { $null }
    return [pscustomobject]@{
        Success  = $capture.ExitCode -eq 0 -and $item -and $item.Length -gt 1KB
        ExitCode = [int]$capture.ExitCode
        StdOut   = [string]$capture.StdOut
        StdErr   = [string]$capture.StdErr
        Error    = if ($capture.ExitCode -eq 0 -and $item -and $item.Length -gt 1KB) { '' } `
                   else { "mkvmerge exit=$($capture.ExitCode) : $($diagnostic -join ' | ')" }
        OutputFile = $OutputFile
    }
}
```

The caller logs stdout/stderr and never deletes a failed candidate.

- [ ] **Step 4: Gate `mkvmerge` in preflight**

Define:

```powershell
$MkvmergeExe = 'C:\Program Files\MKVToolNix\mkvmerge.exe'
```

Use `Test-Path -LiteralPath -PathType Leaf` beside the FFmpeg/FFprobe checks. Missing `mkvmerge` exits with an explicit blocking error. Log its `--version` through `Invoke-NativeProcessCapture` without merging stdout/stderr.

- [ ] **Step 5: Thread `CadenceAction` through reassembly**

Add mandatory `CadenceAction` to `Start-Reassemble`, pass `$currentAnalysis.CadenceAction` at the call near line 5630, and store it in the returned context. Do not alter FFmpeg arguments, `-framerate`, NVENC, audio copy, filters, or maps.

- [ ] **Step 6: Retime the candidate before validation only when action is `off`**

In `Complete-Reassemble`, after FFmpeg candidate size validation and before `Test-AvSyncOutput`:

1. Build unique timestamp and retimed-partial paths in the encode log directory/output directory.
2. Write `Context.AvSyncPlan.VideoTimelineSeconds` with `Write-MkvTimestampV2File`.
3. Run `Invoke-MkvTimelineRemux` against the FFmpeg partial.
4. On success, select the retimed partial as the validation/publication candidate.
5. On failure, log the exact native diagnostic, retain both partials and timestamps, and skip publication.
6. For `ivtc` and `bob`, validate/publish the original FFmpeg partial without creating timestamps or invoking `mkvmerge`.

Call the validator with `-CadenceAction $Context.CadenceAction`. After validated publication, remove only the superseded FFmpeg partial and the successful timestamps file; never remove failure evidence.

- [ ] **Step 7: Add behavior tests for cadence routing and publication**

Exercise `Complete-Reassemble` with lightweight fake process/context objects and a stub only at the native remux boundary. Assert:

- `off` selects the retimed candidate and refuses publication on remux failure;
- `ivtc` and `bob` never call the remux helper;
- the final path remains absent on any failure;
- the original FFmpeg partial remains present on failure;
- video/audio packet-count mismatches still reject publication.

- [ ] **Step 8: Run full GREEN verification for the orchestration**

Run the full regression command. Expected: all tests pass with zero failures. Record script/test SHA-256 values.

---

### Task 5: Repair the already-published S02E09 by validated stream-copy remux

**Files:**
- Read: `C:\Users\ben\Downloads\renomme\hack (2002) [tvdbid-79099]\Season 02\hack - S02E09 - Le Chevalier solitaire.mp4`
- Rename after validation: `C:\Users\ben\Downloads\renomme\hack (2002) [tvdbid-79099]\Season 02\_waifu2x_realcugan_2x\hack - S02E09 - Le Chevalier solitaire.mkv`
- Create: sibling candidate `.avsync-candidate.<timestamp>.mkv`
- Create: sibling backup `.avsync-original.<timestamp>.mkv`
- Create: timestamp/log files under `C:\ffmpeg\logs\avsync-vfr-<timestamp>`.

**Interfaces:**
- Consumes: the new profile, timestamps-v2, remux, and validation functions imported from the canonical script AST; source and existing encoded output.
- Produces: a fully validated repaired MKV under the original output name plus a retained byte-identical original backup.

- [ ] **Step 1: Recheck the process gate and source/output identity**

Repeat Task 1 Step 1 immediately before repair. Then record source/output `Get-Item`, SHA-256, size, and `LastWriteTime`. Reject if either literal path is missing or if the output changed since the baseline.

- [ ] **Step 2: Generate source timestamps and remux to a distinct candidate**

In a fresh `pwsh -NoProfile` process, parse the canonical script AST and import these functions in order:

```text
Convert-ProbeRateToDouble
Invoke-NativeProcessCapture
ConvertTo-NormalizedVideoTimeline
Get-AvSyncProfile
Write-MkvTimestampV2File
Invoke-MkvTimelineRemux
Test-AvSyncOutput
```

Set `$FfprobeExe='C:\ffmpeg\ffprobe.exe'`, `$MkvmergeExe='C:\Program Files\MKVToolNix\mkvmerge.exe'`, obtain the source profile, write timestamps, and remux the existing output to the unique candidate. Do not point `mkvmerge` at the final output path.

- [ ] **Step 3: Validate the full candidate before any rename**

Require all of the following from full-file probes:

```text
Source video packets:     34365
Candidate video packets:  34365
Source audio packets:     60950
Candidate audio packets:  60950
Candidate video codec:    hevc
Candidate audio codec:    aac
Maximum local video PTS error: <= 0.005 second
Audio offset error:       within existing Test-AvSyncOutput tolerance
Audio timeline-span error: within existing Test-AvSyncOutput tolerance
```

Also require a nonempty candidate, successful Matroska container probe, finite/monotone timelines, and no validator errors. Record maximum error and its image index.

- [ ] **Step 4: Publish with rollback and retain the original**

Only after Step 3 succeeds:

```powershell
[System.IO.File]::Move($publishedOutput, $originalBackup)
try {
    [System.IO.File]::Move($validatedCandidate, $publishedOutput)
} catch {
    if (-not (Test-Path -LiteralPath $publishedOutput) -and (Test-Path -LiteralPath $originalBackup)) {
        [System.IO.File]::Move($originalBackup, $publishedOutput)
    }
    throw
}
```

Reject name collisions before the first move. Keep `$originalBackup` after success; do not delete it.

- [ ] **Step 5: Re-probe the published path independently**

Recreate both profiles from disk after publication and rerun `Test-AvSyncOutput -CadenceAction off`. Verify again 34,365 video packets, 60,950 audio packets, HEVC/AAC, and maximum local video error at or below 5 ms. Confirm the backup hash equals the pre-repair output hash.

---

### Task 6: Full regression, static analysis, smoke remux, documentation, and idle-state check

**Files:**
- Modify: `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md`.
- Read/verify: script, tests, repaired S02E09, original backup, logs, and design/implementation documents.

**Interfaces:**
- Consumes: all completed implementation and repair evidence.
- Produces: final parser/test/analyzer evidence, smoke evidence, hashes, context update, and a confirmed idle pipeline.

- [ ] **Step 1: Run the full regression suite fresh**

```powershell
rtk pwsh -NoLogo -NoProfile -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' `
    -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'
```

Expected: exit 0 and `Tous les tests de regression ont reussi.` Count all `PASS` lines and record the total.

- [ ] **Step 2: Run the PowerShell parser on script and tests**

```powershell
$targets = @(
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1',
    'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1'
)
foreach ($target in $targets) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($target,[ref]$tokens,[ref]$errors)
    if ($errors.Count -ne 0) { $errors | Format-List; throw "Erreurs parseur : $target" }
}
```

Expected: zero parser errors on both files.

- [ ] **Step 3: Run PSScriptAnalyzer with zero errors**

```powershell
$analysis = @(Invoke-ScriptAnalyzer -Path 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1' -Severity Error)
if ($analysis.Count -ne 0) { $analysis | Format-Table -AutoSize; throw 'PSScriptAnalyzer a trouve des erreurs.' }
```

Expected: zero Error-severity findings. Record the module version.

- [ ] **Step 4: Run a short non-encoding remux smoke test**

Create a small Matroska candidate by stream-copying a bounded source fragment only if this does not encode video, apply a hand-checked timestamps-v2 file through `mkvmerge`, and verify packet counts/timestamps. Do not invoke NCNN, VapourSynth, QTGMC, CUDA, or NVENC.

- [ ] **Step 5: Update the context with exact evidence**

Prepend a dated section containing:

- confirmed VFR-flattening cause and measured `-1719.867 ms` to `+3996.300 ms` pre-fix local drift;
- new functions and `CadenceAction=off` boundary;
- verified backup paths/hashes;
- RED failure text and GREEN test count;
- parser/PSScriptAnalyzer results;
- S02E09 source/repaired packet counts, codecs, maximum local PTS error/index, audio checks, final hash, and retained original-backup path/hash;
- explicit statement that no upscale or full video encode ran;
- validation limits and the preserved incomplete S02E12 cache.

- [ ] **Step 6: Compute final hashes and recheck no pipeline process remains**

```powershell
Get-FileHash -LiteralPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1' -Algorithm SHA256
Get-FileHash -LiteralPath 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' -Algorithm SHA256
Get-FileHash -LiteralPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md' -Algorithm SHA256
```

Repeat the Task 1 process query. Expected: no active Waifu2x, NCNN, VapourSynth, or related FFmpeg process. Do not treat unrelated encoding jobs as owned by this repair.

## Self-review

- Spec coverage: every design requirement maps to Tasks 2-6; S02E09 repair and rollback are isolated in Task 5.
- Placeholder scan: no unresolved marker, deferred implementation, or unspecified error-handling step remains.
- Interface consistency: `VideoTimelineSeconds`, `ConvertTo-NormalizedVideoTimeline`, `Write-MkvTimestampV2File`, `Invoke-MkvTimelineRemux`, `CadenceAction`, `MaxVideoTimelineErrorSeconds`, and `MaxVideoTimelineErrorIndex` use the same names throughout.
- Safety consistency: all source/output paths are literal; no deletion or overwrite occurs before complete validation; the original output remains recoverable.
