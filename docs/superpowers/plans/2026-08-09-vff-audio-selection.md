# VFF Audio Selection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Empêcher toute sélection automatique d'une piste audio française explicitement VFQ et privilégier VFF sans casser les replis audio historiques.

**Architecture:** Ajouter une fonction pure `Get-FrenchAudioVariant` qui normalise les métadonnées de langue/titre et renvoie `VFF`, `VFQ`, `GenericFrench` ou `Other`. `Select-AudioStream` consomme cette classification, exclut VFQ de tous les candidats retournables et applique une priorité de variante indépendante des bonus codec/canaux.

**Tech Stack:** PowerShell 7, AST PowerShell, Pester 6, ffprobe via `rtk`, PSScriptAnalyzer.

## Global Constraints

- Windows 11 25H2 et PowerShell 7 uniquement.
- Modification minimale du script `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`.
- Sauvegarde horodatée avec SHA256 identique avant modification.
- Aucun encodage complet et aucune mutation des films sources.
- RED observé avant toute modification de production, puis GREEN et régressions.
- Le dossier `C:\ffmpeg` n'étant pas un dépôt Git, les étapes de commit ne s'appliquent pas.

---

### Task 1: Caractériser la sélection VFF/VFQ

**Files:**
- Create: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioSelection.Tests.ps1`
- Read: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:3924`
- Read: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:6866`

**Interfaces:**
- Consumes: `Get-ObjectPropertyValue`, `ConvertTo-LowerText`, `Test-AudioLooksCommentaryOrDescriptive`, `Select-AudioStream`.
- Produces: tests comportementaux sur l'objet stream retourné et les exceptions de sécurité.

- [x] **Step 1: Écrire les fixtures réelles de streams ffprobe**

Créer des objets avec `index`, `codec_name`, `channels`, `channel_layout`, `tags.language`, `tags.title` et `disposition` complets. Inclure VFF, VFQ, `fr-CA`, français générique, anglais, commentaire et audiodescription.

- [x] **Step 2: Écrire les tests qui doivent échouer**

Tester littéralement les index attendus : VFF contre VFQ suréquipée, français générique contre VFQ, exclusion `fr-CA`, erreur si VFQ seule, conservation du repli anglais sans VFQ et exclusion commentaire.

- [x] **Step 3: Exécuter le test RED**

```powershell
$result = Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioSelection.Tests.ps1' -PassThru
if ($result.FailedCount -eq 0) { throw 'Le test RED devait échouer.' }
```

Attendu : échecs démontrant que VFQ est choisie ou qu'elle reste disponible dans le repli.

### Task 2: Classifier les variantes françaises

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:6865`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioSelection.Tests.ps1`

**Interfaces:**
- Consumes: `Language` et `Title` éventuellement nuls.
- Produces: `Get-FrenchAudioVariant -Language <string> -Title <string>` retournant exactement `VFF`, `VFQ`, `GenericFrench` ou `Other`.

- [x] **Step 1: Ajouter la normalisation accentuée minimale**

Construire un texte Unicode décomposé, supprimer les caractères `NonSpacingMark`, puis comparer en minuscules invariantes.

- [x] **Step 2: Ajouter la classification minimale**

Évaluer VFQ avant VFF et le français générique. Reconnaître `vfq`, `vq`, `quebec`, `quebecois`, `canadian french`, `french canada`, `francais canadien`, `fr-ca`, puis `vff`, `fr-fr`, `france` dans un contexte audio français.

- [x] **Step 3: Exposer la variante sur chaque candidat**

Ajouter `FrenchVariant`, `IsFrench` dérivé de la variante et `IsQuebecFrench` dans l'objet candidat.

### Task 3: Appliquer la politique de sélection dure

**Files:**
- Modify: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1:6886`
- Test: `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioSelection.Tests.ps1`

**Interfaces:**
- Consumes: objets candidats enrichis par `FrenchVariant`.
- Produces: piste VFF/générique sûre, repli non français historique, ou exception explicite si seulement VFQ est disponible comme français.

- [x] **Step 1: Retirer VFQ des ensembles retournables**

Dans les branches forcée, française et globale, filtrer `IsQuebecFrench`. Ne jamais réintroduire VFQ dans le dernier repli.

- [x] **Step 2: Prioriser les variantes avant le score technique**

Trier par une priorité littérale VFF `2`, GenericFrench `1`, Other `0`, puis par score et index.

- [x] **Step 3: Ajouter l'échec de sécurité**

Si VFQ est présente et qu'aucune piste française admissible n'existe, lever une erreur contenant `VFQ` et `VFF` avant la sélection globale.

- [x] **Step 4: Exécuter le test GREEN**

```powershell
$result = Invoke-Pester -Path 'C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.AudioSelection.Tests.ps1' -PassThru
if ($result.FailedCount -ne 0) { throw "$($result.FailedCount) test(s) audio en échec." }
```

Attendu : tous les tests ciblés passent.

### Task 4: Vérifier sur le corpus et archiver les preuves

**Files:**
- Create: `C:\ffmpeg\audio-selection\<horodatage>\audio-stream-inventory.json`
- Create: `C:\ffmpeg\audio-selection\<horodatage>\verification.json`
- Create: `C:\ffmpeg\audio-selection\<horodatage>\checkpoint-sha256.csv`

**Interfaces:**
- Consumes: les 94 films trouvés sous `C:\Users\ben\Downloads\a encoder` et leurs métadonnées ffprobe.
- Produces: inventaire en lecture seule, résultats de tests/contrôles et empreintes SHA256.

- [x] **Step 1: Inventorier les pistes audio de chaque film**

Appeler `rtk ffprobe` par fichier avec `-show_entries stream=index,codec_name,codec_type,channels,channel_layout:stream_tags=language,title:stream_disposition=default,commentary,visual_impaired -of json`. Ne modifier aucun média.

- [x] **Step 2: Exécuter les régressions pertinentes**

Lancer le test audio ciblé et les suites GrainAnalysis/GrainCalibration, car elles importent le même script de production.

- [x] **Step 3: Exécuter les contrôles statiques**

Analyser le script et le test avec le parseur PowerShell, compter les noms de fonctions dupliqués dans l'AST et exécuter PSScriptAnalyzer en ne tolérant aucune erreur de sévérité `Error`.

- [x] **Step 4: Écrire les preuves et vérifier leurs empreintes**

Sérialiser les résultats dans `verification.json`, écrire `checkpoint-sha256.csv`, puis recalculer chaque SHA256 pour confirmer l'intégrité.
