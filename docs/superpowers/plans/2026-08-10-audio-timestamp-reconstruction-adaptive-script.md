# Audio Timestamp Reconstruction for the Adaptive Encoder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Eliminer la derive audio artificielle provoquee par des PTS source defectueux dans `encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`.

**Architecture:** Conserver la chaine audio actuelle, mais reconstruire sa base temporelle depuis le nombre d'echantillons avant loudnorm. Porter exclusivement le comportement deja valide de `Get-AudioSyncFilterParts` depuis la version multipilot de reference, puis proteger ce contrat par un test Pester executant les fonctions reelles extraites par AST.

**Tech Stack:** Windows 11 25H2, PowerShell 7, Pester 5, FFmpeg/FFprobe, Opus, loudnorm.

## Global Constraints

- Creer une sauvegarde horodatee avant toute modification d'un fichier existant.
- Ne modifier ni l'interface publique, ni les choix interactifs, ni la video, le grain, VapourSynth, ab-av1, le mux transactionnel ou la publication.
- Conserver l'echec bloquant de validation lorsque la derive introduite depasse 3 s.
- Utiliser `asetpts=N/SR/TB` avant loudnorm et ne pas placer `aresample=async=1:first_pts=0` apres loudnorm.
- Le repertoire `C:\ffmpeg` n'est pas un depot Git : les checkpoints sont assures par les sauvegardes horodatees et les hashes SHA256, sans commit.

---

### Task 1: Proteger le contrat de reconstruction temporelle

**Files:**
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioTimeline.Tests.ps1`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:4446`
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.context.md`

**Interfaces:**
- Consumes: `Get-ObjectPropertyValue`, `Format-SecondsInvariant` et `Get-AudioSyncFilterParts` extraits du script de production.
- Produces: un objet avec `PreLoudnormFilter` et `PostLoudnormFilter`, sans changement de signature.

- [x] **Step 1: Ecrire le test Pester RED**

Creer un test qui parse le script de production, importe les trois fonctions reelles et verifie les sorties litterales suivantes :

```powershell
$none = Get-AudioSyncFilterParts -SyncPlan ([pscustomobject]@{ Action = 'none' })
$none.PreLoudnormFilter | Should -Be 'asetpts=N/SR/TB,'
$none.PostLoudnormFilter | Should -Be ''

$trim = Get-AudioSyncFilterParts -SyncPlan ([pscustomobject]@{
    Action = 'trim-audio'
    TrimStartSeconds = 1.25
})
$trim.PreLoudnormFilter | Should -Be 'atrim=start=1.25,asetpts=N/SR/TB,'
$trim.PostLoudnormFilter | Should -Be ''

$delay = Get-AudioSyncFilterParts -SyncPlan ([pscustomobject]@{
    Action = 'delay-audio'
    DelayMs = 500
})
$delay.PreLoudnormFilter | Should -Be 'asetpts=N/SR/TB,'
$delay.PostLoudnormFilter | Should -Be 'adelay=500:all=1,'
```

- [x] **Step 2: Executer le RED et confirmer la cause**

Run:

```powershell
Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioTimeline.Tests.ps1' -Output Detailed
```

Expected: trois echecs portant sur l'absence de `asetpts=N/SR/TB` ou la presence de `aresample=async=1:first_pts=0`.

- [x] **Step 3: Creer les sauvegardes horodatees**

Copier le script, le contexte et tout test existant qui serait modifie vers des noms `.bak-yyyyMMdd-HHmmss`; verifier les tailles et les hashes SHA256 avant de continuer.

- [x] **Step 4: Appliquer l'implementation minimale**

Remplacer uniquement le corps decisionnel de `Get-AudioSyncFilterParts` par le comportement suivant :

```powershell
# La base temporelle est reconstruite depuis le nombre d'echantillons avant loudnorm.
# PTS-STARTPTS ne suffit pas lorsque la piste source contient des PTS dupliques ou
# legerement decroissants. Ne pas utiliser
# aresample=async/first_pts apres loudnorm : sur certaines pistes DTS,
# ce filtre reinjecte des timestamps depuis zero pendant le flush Opus.
$pre = 'asetpts=N/SR/TB,'
$post = ''

$action = [string](Get-ObjectPropertyValue $SyncPlan 'Action' 'none')
if ($action -eq 'trim-audio') {
    $trim = [double](Get-ObjectPropertyValue $SyncPlan 'TrimStartSeconds' 0.0)
    if ($trim -gt 0) {
        $pre = ('atrim=start={0},asetpts=N/SR/TB,' -f (Format-SecondsInvariant $trim))
    }
} elseif ($action -eq 'delay-audio') {
    $delayMs = [int](Get-ObjectPropertyValue $SyncPlan 'DelayMs' 0)
    if ($delayMs -gt 0) {
        $post = ('adelay={0}:all=1,' -f $delayMs)
    }
}
```

- [x] **Step 5: Executer le GREEN cible**

Run the same `Invoke-Pester` command. Expected: `3 passed`, `0 failed`.

- [x] **Step 6: Verifier la non-regression locale**

Executer les tests de selection audio, grain et calibration existants, puis parser le script et les tests avec `[System.Management.Automation.Language.Parser]`. Verifier qu'aucun nom de fonction de production n'est duplique et que `Invoke-ScriptAnalyzer` ne retourne aucune erreur de severite `Error`.

- [x] **Step 7: Verifier le film temoin reel**

Sur `C:\Users\ben\Downloads\a encoder\film\Le Grand Restaurant (1966).mkv`, reconstruire uniquement l'Opus avec le filtre fourni par la fonction corrigee, remuxer en copie avec la video AV1 temporaire conservee, puis verifier : code FFmpeg `0`, aucun `Non-monotonic DTS` en sortie, duree video `5225.000 s`, derive introduite inferieure ou egale a `3 s` et absence de publication sur le chemin final pendant le test.

- [x] **Step 8: Documenter et auditer la livraison**

Ajouter au contexte la sauvegarde, la cause, la fonction touchee, les tests, les hashes et les impacts explicites. Relire la specification et ce plan, puis verifier chaque exigence contre les fichiers et sorties actuels avant de declarer la correction terminee.
