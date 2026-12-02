# Tritium HDR Metadata Compatibility Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `subagent-driven-development` (recommended) or `executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Allow the current SVT-AV1-Tritium build to preserve HDR when its documented color and mastering metadata options are available, without requiring the obsolete `--enable-hdr` switch.

**Architecture:** The existing `Get-TritiumColorMetadataPlan` remains the sole owner of HDR command-line construction. It retains mandatory color-primaries and transfer validation, conditionally uses `--enable-hdr` only for legacy binaries that advertise it, and otherwise relies on the documented metadata options. A preflight call in `Invoke-OneAbAv1Encode` validates the plan before loudnorm.

**Tech Stack:** PowerShell 7, SVT-AV1-Tritium, FFmpeg, standalone PowerShell regression tests.

## Global Constraints

- Preserve HDR metadata; never silently convert to SDR or switch encoder backend.
- Keep compatibility with legacy Tritium binaries that expose `--enable-hdr`.
- Fail before audio processing if mandatory HDR colour signalling is unavailable.
- Use literal Windows paths and retain failed-job diagnostics.

---

### Task 1: Cover current Tritium HDR metadata semantics

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v4.1.vapoursynth.multipilot-tritium.TritiumVmaf.Tests.ps1`
- Test: `C:\ffmpeg\encodeuse.v4.1.vapoursynth.multipilot-tritium.TritiumVmaf.Tests.ps1`

- [ ] Add a test importing `Get-TritiumColorMetadataPlan` and its helpers from production.
- [ ] Model a PQ/BT.2020 source and a runtime whose help exposes colour and mastering options but not `--enable-hdr`.
- [ ] Assert that the plan succeeds, contains transfer code 16 and does not emit `--enable-hdr`.
- [ ] Run the test and verify the unpatched script fails for the obsolete-switch guard.

### Task 2: Apply the compatibility correction and early preflight

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v4.1.vapoursynth.multipilot-tritium.ps1:602-676`
- Modify: `C:\ffmpeg\encodeuse.v4.1.vapoursynth.multipilot-tritium.ps1:9461-9790`

- [ ] Create a timestamped backup of the production script.
- [ ] Retain `--enable-hdr 1` only when the runtime advertises it; otherwise continue with documented colour/mastering metadata options.
- [ ] Construct the Tritium plan after HDR/source/GOP discovery and before `Invoke-LoudnormMeasure` so metadata incompatibilities fail before the expensive audio pass.

### Task 3: Verify static and real HDR behavior

**Files:**
- Test: `C:\ffmpeg\encodeuse.v4.1.vapoursynth.multipilot-tritium.TritiumVmaf.Tests.ps1`

- [ ] Re-run the standalone regression test and PowerShell parser validation.
- [ ] Run a DryRun against a short HDR fixture derived from the user-provided film; confirm no `--enable-hdr` argument is emitted and the plan preserves BT.2020/PQ.
- [ ] Run a short fixed-CRF HDR encode in an isolated test directory, then verify output AV1 codec, 10-bit pixel format, BT.2020/PQ signalling, and full FFmpeg decode.
