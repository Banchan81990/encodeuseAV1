# Encodeuse V5 — contexte de `encodeuse.v5_reviewed_v2.ps1`

Référence du [script PowerShell](./encodeuse.v5_reviewed_v2.ps1) au 2 décembre 2026. La section 1 décrit les réglages effectifs, la section 5 suit un fichier jusqu’à sa publication et la section 6 permet de retrouver chaque fonction dans la source.

## 1. État courant du script

| Repère | Valeur |
|---|---|
| Fichier | `C:\ffmpeg\encodeuse.v5_reviewed_v2.ps1` |
| Empreinte SHA256 | `6AD1084B917813AD492E15285A81C4B2E26B69909A05A059D663758F9D9B6EA4` |
| Source PowerShell | 13 978 lignes, 722 827 octets, UTF-8 sans BOM, fins de ligne CRLF et LF |
| Inventaire | 283 définitions de fonctions, y compris les fonctions imbriquées, 283 noms uniques |
| Prérequis | PowerShell 7 sur Windows, `ffmpeg`, `ffprobe` et `ab-av1` accessibles dans le PATH. Version minimale configurée d’ab-av1 : `0.7.7` |
| Entrées et sorties | Fichier unique, lot récursif ou sous-dossiers directs avec `-ProcessBySubfolder`. Sortie Matroska, suffixe par défaut `_av1`. Deux travaux au maximum, `-Jobs 2` par défaut |
| Contrôles sur cette révision | Analyse syntaxique réussie. PSScriptAnalyzer sans diagnostic de sévérité `Error`. Les deux suites Pester ont réussi leurs 17 tests ciblés |

### Choisir le mode de qualité

| Mode | Réglages effectifs |
|---|---|
| SVT-AV1 | `libsvtav1` et preset `5` par défaut. `-MinVmaf` fixe la cible de recherche, `-FixedCrf` choisit une qualité fixe. Le CRF de l’encodage final est au minimum de 24. |
| NVENC à CQ fixe | `-VideoEncoder av1_nvenc -NvencQualityMode FixedCq`. Le CQ par défaut est 30 et le preset implicite est `p6`. |
| NVENC avec recherche VMAF | `-VideoEncoder av1_nvenc -NvencQualityMode VmafSearch`. Le profil utilise `p7`, une cible de 94, des CQ de 20 à 38 par pas de 1 et la validation VMAF finale. Il applique `hq`, `fullres`, un lookahead de 32, l’AQ temporelle activée et l’AQ spatiale désactivée. Les arguments fournis explicitement priment sur ces valeurs. |

En recherche automatique, les extraits durent 12 s par défaut. Leur nombre dépend de la durée du programme (8, 12, 18, 24 ou 30). La décision NVENC confronte la qualité à une taille prédite au plus égale à 99 % de la référence. À proximité de cette limite, elle compare les octets des extraits. Un extrait situé au moins 10 points VMAF sous la médiane déclenche une contre-mesure avec vérification des horodatages. Le contrôle final de gain de taille utilise les tailles réelles du MKV multiplexé et de la source.

### Filtrage, cadence et séries

- **Grain.** L’option interactive « Auto » mesure jusqu’à dix zones de cinq images et établit une recommandation pour chaque source selon le type de contenu. Pour du grain très léger en prise de vues réelle, une confiance inférieure à 60 % donne `None`. Dès 60 %, le réglage est `hqdn3d=0.8:0.4:2.0:1.0`. L’analyse mesure les composantes spatiale et temporelle. La compression reste indiquée comme non mesurée.
- **Compensation VMAF.** Elle est désactivée par défaut. En mode non interactif, `-EnableGrainVmafCompensation -GrainVmafAnalysis Auto` demande une mesure pour ajuster la cible en recherche VMAF. Cette voie conserve le choix des filtres. Le calcul de compensation utilise le score et la classification du grain, indépendamment du seuil de confiance du débruitage.
- **Image.** Le format de pixels par défaut est `yuv420p10le`, l’enveloppe maximale est de 1920 × 1080 et la politique HDR est `Preserve`. `-FrameRatePolicy Preserve` conserve la cadence. `Limit30` plafonne les sources admissibles au-dessus de 30 i/s après contrôle de l’ordre des trames et de la cohérence des cadences annoncées. Le désentrelacement est désactivé par défaut.
- **Séries.** `-SeriesQualityReuse Auto` active la réutilisation de qualité après sélection de pilotes et consensus. Le mode par défaut est `Off`. Le cache JSON de saison utilise le schéma 4 et son identité tient compte des sources, des filtres et des cibles VMAF effectives. Le cache d’échantillons ab-av1 est distinct. En mode `Auto`, le lanceur évite de le partager entre encodages simultanés.

## 2. Maintenance et vérification

Vérifier la syntaxe PowerShell après une modification du script. Choisir ensuite les essais correspondant au comportement modifié. Les tests de cette révision se trouvent dans [la suite NVENC/VMAF](https://github.com/Banchan81990/encodeuseAV1/blob/ea22be362a31694409304054cc0d3241e0de59d0/Encodeuse.NvencVmaf.Tests.ps1) et [la suite rapports et purges](https://github.com/Banchan81990/encodeuseAV1/blob/ea22be362a31694409304054cc0d3241e0de59d0/Encodeuse.ReportPurge.Tests.ps1).

| Suite | Ce qu’elle vérifie |
|---|---|
| NVENC/VMAF · 5 tests | Choix du CQ, mesures contradictoires, limite de taille en octets, scène atypique et association des extraits aux résultats |
| Rapports et purges · 12 tests | Refus des collisions dans les trois modes d’entrée, liens physiques et jonctions Windows, publication interrompue, inventaire CIM incomplet et conservation des dossiers actifs ou récupérables |

Pour actualiser la cartographie, utiliser les positions et les paramètres des définitions de fonctions de `Parser::ParseFile`. L’empreinte en section 1 identifie la révision à laquelle correspondent les numéros de ligne.

---

## 3. Archives de septembre 2026

Les noms, chemins et résultats de cette section et des entrées de septembre sont ceux consignés à l’époque.

| Date | Référence de sauvegarde / Dossier d'audit | Périmètre & Description |
|---|---|---|
| **2026-09-09** | `audit-hamtaro-sync-20260909/encodeuse.v5.before-audio-timeline.20260909-090432164.ps1` | Avant correction des trous temporels audio Hamtaro dans Get-AudioSyncFilterParts. SHA256 original : `81B7AA2315507B578B0443EBA9C9394C2A193C11F00A294B1FEFBBD6F3D0FCA0`. Tests, diagnostic et témoin complet conservés dans ce dossier d'audit. |
| **2026-09-08** | `encodeuse.v5.ps1.bak.20260908-203940347` | Avant les quatre optimisations ciblées : retrait de --thorough, samples de 12s, partage des threads VMAF selon Jobs et lp=0 pour un job SVT automatique. SHA256 original : `413ABF85B0412D4C57DA8409595ACCA1F8558DCF8221E110CA4FBA5E929A3973`. |
| **2026-09-07** | `audit-nvenc-prediction-20260907/encodeuse.v5.20260907-182629.before.ps1` | Précision de la prédiction VMAF sous NVENC : `Samples=0` par défaut pour `VmafSearch`, passage des options de mesure natives (résolution, cadence, modèle `vmaf_v0.6.1`). |
| **2026-09-07** | `audit-vmaf-timeout-20260907/encodeuse.v5.20260907-172228.bak.ps1` | Délai d'expiration configurable pour `Invoke-JsonCommand` : 120 s par défaut pour probes usuels, 3600 s pour le décodage complet de trames de la validation VMAF. |
| **2026-09-07** | `audit-femme-sync-20260907/encodeuse.v5.before-sync-20260907-152842.ps1` | Décalage sonore sur *Une femme disparaît (1938)* : passage de la politique par défaut à `PreserveSourceOffset`, lecture des premiers PTS réels via ffprobe. |
| **2026-09-06** | `audit-v5-integral-20260905/` (30+ sauvegardes unitaires d'étapes) | Révision intégrale V5 : 20 suites de tests RED/GREEN, publication transactionnelle sécurisée, staging UNC, verrous exclusifs par cible. |
| **2026-09-05** | `audit-police-20260905/` & `audit-v5-police-20260905/` | Correctif *Police fédérale Los Angeles* : détection et remuxage sans réencodage de la cadence anormale `1000/1` vers la cadence réelle `24000/1001`. |
| **2026-09-05** | `audit-v5-integral-20260905/encodeuse.v5.before.20260905-155835.ps1` | Sauvegarde initiale de départ de la branche V5 (`6A9BC272...`, 256 fonctions). |

---

## 4. Journal chronologique des modifications de la V5

### 2026-12-02 — Débruitage, rapports et purge

Le filtre automatique tient compte de la confiance pour le grain très léger en prise de vues réelle. Les rapports CSV utilisent l’inventaire du lot et un fichier temporaire avant publication. Les deux purges de dossiers de travail suspendent leur intervention lorsque CIM fournit un inventaire incomplet. Les sections 1 et 5 décrivent les réglages et le déroulement actuels.

### 2026-09-17 - Nettoyage des anciens tests, audits et benchmarks

À la demande de l'utilisateur, le périmètre a été étendu aux anciens essais des autres interventions. **17 dossiers et 3 fichiers** ont été retirés de la racine de `C:\ffmpeg` et regroupés dans **`C:\ffmpeg\backups\tests-et-audits-20260917`**.

- **Contenu conservé** : 12 264 fichiers, 49 894 760 710 octets (46,47 Gio), comprenant scripts de test, journaux, mesures, sauvegardes et médias témoins. Il s'agit d'un déplacement d'archivage sans compression, pas d'une suppression définitive ni d'une libération de cet espace disque.
- **Contrôles** : tous les fichiers attendus sont présents avec leurs tailles d'origine ; SHA256 inchangés pour les 10 scripts de production contrôlés ; binaires FFmpeg, ffprobe et ab-av1 inchangés. Aucun arrêt de processus ni changement du code de production.
- **Localisation des références historiques** : les chemins d'audit, de tests et de benchmarks des entrées ci-dessous désignent leurs emplacements au moment des essais. Pour accéder à leur contenu actuel, insérer `backups\tests-et-audits-20260917\` après `C:\ffmpeg\`, ou préfixer les chemins relatifs de la même façon. Exemple : `audit-hamtaro-sync-20260909/...` se trouve désormais sous `backups/tests-et-audits-20260917/audit-hamtaro-sync-20260909/...`.
- **Traçabilité** : l'archive contient `deplacements.json` (inventaire détaillé et cibles des jonctions), `deplacements-effectues.json`, `verification.json` et `README.md`. Les trois jonctions de tests sont conservées avec leurs cibles absolues d'origine ; elles sont documentées dans le manifeste et aucun de leurs dossiers cibles n'a été suivi lors du déplacement.
- **Épisode Hamtaro corrigé** : `C:\ffmpeg\backups\tests-et-audits-20260917\audit-hamtaro-sync-20260909\witness-20260909-090628831\Hamtaro S01E01 vf_av1.mkv`.

### 2026-09-09 - Correction des trous temporels audio sur Hamtaro S01E01

- **Erreur reproduite** : après encodage SVT réussi, `Assert-EncodedOutputValid` rejette le mux avec une dérive introduite de **4,937 s**, supérieure à la tolérance de **1,23592 s**. Audio source : 1 236,530 s ; audio produit : 1 231,593 s ; vidéo : 1 235,920 s. Le delta source attendu est +0,610 s, contre -4,327 s dans la sortie en échec.
- **Cause démontrée** : la source AAC présente des trous d'horodatage, ainsi que des avertissements de décodage `env_facs_q ... is invalid`. Le relevé des 26 520 trames décodées totalise 54 312 941 échantillons à 44 100 Hz, soit 1 231,585964 s de son, mais la dernière trame se termine à 1 236,530009 s. `asetpts=N/SR/TB` seul supprime cette différence de 4,944045 s en recollant les échantillons. Les tags de durée décrivent ici correctement la chronologie ; assouplir le validateur ou remplacer la durée source par le nombre d'échantillons masquerait la dérive.
- **Correction minimale** : seule `Get-AudioSyncFilterParts` change (lignes 4764-4794 ; instructions lignes 4772 et 4779). Le préfiltre devient `asetpts=PTS-STARTPTS,aresample=async=1,asetpts=N/SR/TB,`. Il conserve les intervalles temporels avant la reconstruction des PTS ; la branche `trim-audio` ajoute ensuite sa coupe à ce préfiltre commun. Aucun `async` ni `first_pts` ajouté après loudnorm, pour préserver la protection existante contre les retours PTS lors du flush Opus.
- **Sens de la correction** : `async=1` comble/coupe selon les horodatages sans étirement du signal ; les seuils FFmpeg restent leurs valeurs par défaut. L'origine est remise à zéro avant ce traitement ; le plan existant continue à gérer l'offset source et le délai manuel. Les données audio manquantes ne sont pas restaurées : les intervalles absents sont représentés par du silence. Référence : [documentation officielle FFmpeg du resampler](https://ffmpeg.org/ffmpeg-resampler.html#Resampler-Options).
- **Périmètre préservé** : 262 autres fonctions identiques par comparaison AST ; cible et sécurités VMAF, samples 12s, partage CPU, lp SVT, encodage vidéo, grain/VapourSynth, paramètres loudnorm/Opus, plan de synchronisation, tolérances, mux/staging/publication, cache série et dashboard inchangés. Diff : 7 lignes remplacées, dont 5 commentaires et 2 instructions ; 12 708 lignes et 263 fonctions conservées.

**Vérifications :**

- `audit-hamtaro-sync-20260909/AudioTimeline.Tests.ps1` : avant correction, 4 scénarios échouent sur 6 (trou simple, coupe, délai, origine non nulle) ; après correction, **6/6 réussissent**. Le test vérifie la durée réelle PCM, le silence à l'emplacement du trou et la présence du son après celui-ci. Les deux témoins sans trou et à léger retour PTS restent identiques octet pour octet avant/après.
- `audit-v5-integral-20260905/MediaHelpers.Tests.ps1` : **5/5 réussissent**, dont la coupe d'une seconde avec PTS initial non nul.
- Témoin complet `audit-hamtaro-sync-20260909/Validate-HamtaroAudio.ps1` : deux passes loudnorm/Opus exécutées sur la source réelle via les fonctions de production ; vidéo AV1 déjà encodée copiée sans réencodage. Seul l'affichage de progression est neutralisé dans le harnais. Mux terminé avec code 0 et validateur de production inchangé : **Status=ok**, audio 1 236,445 s, vidéo 1 235,920 s, dérive introduite **0,085 s < 1,23592 s**.
- Contrôle des 61 823 paquets Opus : aucun PTS égal ou décroissant ; pas maximal 21 ms, compatible avec des paquets de 20 ms et la précision Matroska de 1 ms. SHA256 du flux vidéo compressé identique avant/après mux : `986fa7804d8dda95368cf5d6f01abbe58296ad0c958ee8f26a1921a53b268a35`.
- PowerShell 7.6.5 : 0 erreur de syntaxe, 263 fonctions sans doublon ; PSScriptAnalyzer 1.25.0 : 0 erreur, 456 avertissements et 460 informations. UTF-8 BOM et CRLF du script conservés.

**Traces et résultat conservés :**

- Diagnostic : `audit-hamtaro-sync-20260909/source-timeline-summary.json`, `source-audio-frames.json` et `source-discontinuities.csv`.
- Test en échec : `audit-hamtaro-sync-20260909/regression-20260909-090349609/results.json` ; test corrigé : `audit-hamtaro-sync-20260909/regression-20260909-090433165/results.json`.
- Mesures, commandes, stdout/stderr, validation et contrôle de paquets : `audit-hamtaro-sync-20260909/witness-20260909-090628831/result.json`, `sync-validation.json`, `verified-result.json` et journaux associés.
- Épisode témoin corrigé : `C:\ffmpeg\audit-hamtaro-sync-20260909\witness-20260909-090628831\Hamtaro S01E01 vf_av1.mkv` (58 055 005 octets). Conservé dans l'audit ; aucun remplacement de média source ou de sortie existante.
- Les processus d'encodage Shurato observés actifs n'ont pas été interrompus. Les processus PowerShell déjà chargés gardent leurs anciennes fonctions ; une nouvelle invocation du script charge le correctif.

### 2026-09-08 - Optimisations ciblées de la recherche VMAF et du parallélisme SVT

- **Objectif** : réduire le travail de recherche CRF et la surallocation CPU entre jobs, sans changer les paramètres de qualité ni les autres étapes du pipeline.
- **Périmètre exact** : bloc `param`, `Set-NvencVmafProfileDefaults`, `Get-AbAv1Arguments` et `Get-SvtLevelOfParallelismPlan`. Diff du script : **7 lignes ajoutées, 5 supprimées**, sans nouvelle fonction, nouveau paramètre public ni modification du modèle de données.
- **Sauvegarde du script avant modification** : `C:\ffmpeg\encodeuse.v5.ps1.bak.20260908-203940347` (empreinte dans le tableau des sauvegardes).

| Point | Emplacement dans le script actuel | Changement appliqué |
|---|---|---|
| Recherche VMAF | `Get-AbAv1Arguments`, lignes 8058-8072 | Suppression de l'ajout systématique de `--thorough`. Le script conserve `auto-encode`, qui enchaîne la recherche CRF normale d'ab-av1 et l'encodage final. Cible VMAF, bornes CRF/CQ, retries, limite de taille et protection du cache conservés. |
| Durée des échantillons | Bloc `param`, ligne 73 ; `Set-NvencVmafProfileDefaults`, ligne 1024 | `SampleDuration='20s'` devient `SampleDuration='12s'` dans les deux valeurs par défaut. Les durées explicites restent prioritaires. `Samples`, `SampleEvery`, `MinSamples`, les seuils du plan automatique et sa logique de répartition temporelle sont inchangés. |
| Threads VMAF | `Get-AbAv1Arguments`, lignes 8070-8072 | Ajout de `--vmaf n_threads=<valeur>` uniquement dans la branche de recherche VMAF, pour SVT et NVENC. Reprise à l'identique de la formule du VMAF final ; `Get-FinalVmafArguments` reste inchangée. |
| Parallélisme SVT | `Get-SvtLevelOfParallelismPlan`, lignes 11727-11731 ; `Get-AbAv1Arguments`, lignes 8116-8121 | Le plan automatique pour un job effectif (`MaxParallel=1`) passe de `lp=6` à `lp=0`, transmis explicitement à ab-av1 pour laisser SVT décider. Pour deux jobs effectifs, `lp=4` reste inchangé. Mode manuel, niveau explicite, `SvtParams` contenant `lp` et exceptions VapourSynth KNLMeansCL/SMDegrain conservés. |

Le nombre de threads VMAF suit les **jobs configurés** (`$script:Jobs`), y compris dans les enfants, comme dans le calcul final :

```powershell
$vmafThreads = [Math]::Max(1, [int][Math]::Floor([Environment]::ProcessorCount / [Math]::Max(1, [int]$script:Jobs)))
```

Sur la machine vérifiée (32 processeurs logiques), cela donne **32 threads avec Jobs=1** et **16 threads par processus avec Jobs=2**. Aucun argument VMAF n'est ajouté aux modes à CRF/CQ fixe.

- **Périmètre préservé** : preset, CRF/CQ fixe, cible et plancher de qualité, tune, grain, GOP, format 10-bit, grain/VapourSynth, audio, staging/publication, modèle de cache série et dashboard/orchestration des jobs. Seule la sélection automatique de `lp` change dans la gestion du parallélisme ; aucune refonte des fonctions associées.
- **Validation statique** : PowerShell 7.6.5, `Parser::ParseFile` = 0 erreur ; 263 fonctions uniques, aucun doublon ; UTF-8 BOM et CRLF conservés. PSScriptAnalyzer 1.25.0 relancé après modification : 0 erreur, 456 avertissements et 460 informations.
- **Vérification des arguments** : comparaison isolée avant/après sur **16 scénarios**, tous valides : SVT/NVENC, recherche VMAF/qualité fixe, Jobs=1/2, mode manuel, niveau ou `lp` explicite, exceptions KNLMeansCL/SMDegrain, Samples/SampleEvery/durée explicites et différents paliers de durée. Exécution des fonctions extraites par AST avec sondes/journaux externes neutralisés ; aucun lancement du pipeline complet. Les seules différences d'arguments sont celles attendues ; les plans d'échantillonnage ne diffèrent que par la durée par défaut ; les arguments du VMAF final sont identiques.
- **Vérification du runtime local** : aide ab-av1 0.11.7 confirmant `--vmaf n_threads=...` ; présence réelle de `libsvtav1`, `yuv420p10le` et `libvmaf` dans FFmpeg. Deux essais synthétiques d'une image, l'un avec SVT `lp=0`, l'autre avec `libvmaf=n_threads=16`, terminés avec le code 0.
- **Traces des essais courts** : commandes JSON et flux stdout/stderr dans `C:\Users\ben\AppData\Local\Temp\encodeuse-v5-validation-20260908-204241813` (dossier temporaire, non archive pérenne). La comparaison des 16 scénarios a été exécutée en mémoire, sans ajout de fichier de tests au projet.
- **Limites de validation** : aucun encodage complet comparatif ni benchmark de débit. La cible et les paramètres de qualité sont préservés, mais une recherche moins exhaustive sur des extraits plus courts peut retenir un CRF/CQ différent ; aucune identité du score VMAF final ou du flux encodé n'est affirmée. Les résultats historiques du 2026-09-07 restent ceux de leur configuration d'alors.

### 2026-09-07 - Précision de la prédiction VMAF NVENC
- **Symptôme** : Écart constaté entre la prédiction VMAF lors de la recherche rapide sur extraits sous NVENC et la mesure finale sur le film entier.
- **Causes identifiées** : Le profil NVENC imposait `Samples=8` (court-circuitant le plan automatique d'échantillonnage de 18 extraits pour 96 min). ab-av1 0.11.7 imposait par défaut un redimensionnement et une cadence fixe de 25 fps, avec modèle 4K potentiel, alors que le contrôle final s'exécute en résolution native, cadence native et modèle `vmaf_v0.6.1`.
- **Correction** : `Samples=0` par défaut pour `NvencQualityMode=VmafSearch`, respect du plan d'échantillonnage automatique et harmonisation stricte des arguments de mesure ab-av1 avec ceux du contrôle final.

### 2026-09-07 - Délai d'expiration paramétrable pour `Invoke-JsonCommand`
- **Symptôme** : Expiration en timeout sur les vidéos très longues (> 2 heures) lors de l'étape de vérification VMAF finale sur le décompte complet des trames décodées.
- **Correction** : Ajout du paramètre `-TimeoutSeconds` (valeur par défaut conservée à 120 s pour les probes ffprobe ordinaires) et élévation à 3 600 s (1 heure) lors du comptage exhaustif de trames dans `Invoke-FinalVmafValidation`.

### 2026-09-07 - Synchronisation audio : détection des PTS initiaux et politique `PreserveSourceOffset`
- **Symptôme** : Sur *Une femme disparaît (1938)*, la piste audio française débutait à 36,009 s mais avait des métadonnées `start_time=0`. L'ancienne politique `NormalizeToZero` avançait artificiellement la bande son de 36 secondes, créant un décalage massif.
- **Correction** : `Get-SourceStreamPresentationStart` inspecte désormais les vrais paquets sources pour identifier le premier PTS réellement présenté. La politique par défaut devient **`PreserveSourceOffset`** (conservation du retard d'origine + application d'`adelay` si nécessaire).

### 2026-09-05 / 2026-09-06 - Révision intégrale V5 (Audit 20 suites)
- **Consolidation générale** :
  - **Source et staging** : Rejet immédiat si la source et la cible désignent le même fichier physique (liens symboliques, jonctions ou alias UNC).
  - **Publication transactionnelle** : Maintien des verrous exclusifs jusqu'à la fin de la transaction, conservation des backups orphelins, déplacement atomique sans écrasement implicite.
  - **Support UNC / SMB** : Remplacement des PSDrives par l'API Win32 pour la détection fiable d'espace disque sur les partages réseau.
  - **Désentrelacement BWDIF/YADIF/QTGMC** : Forçage `deint=all` en mode `ForceDeinterlace`, correction de l'inversion parité TFF/BFF, recalcul du GOP après doublement de cadence.
  - **VapourSynth CFR/HDR** : Refus explicite des cadences variables VFR avant transport Y4M, restitution intégrale des métadonnées de couleur BT.2020/PQ et du SAR lors de la conversion Y4M.
  - **Cache de série v3** : Inclusion de l'identité du groupe, empreinte des fichiers sources (taille/date), profils de grain et seuil VMAF effectif.

### 2026-09-05 - Correction cadence aberrante (*Police fédérale Los Angeles*)
- **Symptôme** : Source MKV indiquant `avg_frame_rate=1000/1` au lieu de `24000/1001`. ab-av1 tentait d'extraire 20 000 images pour 20 secondes d'extrait.
- **Correction** : Remuxage sans réencodage de la vidéo avec forçage de la cadence exacte FFmpeg avant tout échantillonnage.

---

## 5. Cycle d’un encodage

1. **Préparer le lot.** Le script détermine les rapports explicites ou par défaut, inventorie les entrées et calcule les sorties. Avant l’encodage, il refuse un rapport avec une extension vidéo, une collision entre rapports ou un rapport désignant un média du lot. La comparaison tient compte de l’identité des fichiers Windows.
2. **Choisir le traitement.** L’analyse du grain, si demandée, précède l’encodage. En mode série, les épisodes pilotes peuvent déterminer la qualité des suivants. Les travaux s’exécutent en séquence ou dans deux processus enfants selon `-Jobs`. Un fichier de sortie déjà présent et validé peut aboutir à `SkippedValidated`.
3. **Préparer les flux.** Le staging utilise par défaut `C:\TMP\job-*` pour les copies locales nécessaires, avec un marqueur `.encodeuse-local-stage`. FFprobe fournit les flux, durées et horodatages. Le script sélectionne la vidéo principale, l’audio et les sous-titres, puis prépare les plans de synchronisation, de géométrie, de cadence, de HDR et de GOP.
4. **Filtrer et encoder.** Selon les options, le traitement utilise les filtres FFmpeg ou un préfiltrage VapourSynth (QTGMC, KNLMeansCL ou SMDegrain) avec intermédiaire FFV1. La première passe loudnorm mesure l’audio. Une reconfiguration de format peut nécessiter un intermédiaire PCM à 48 kHz avant de reprendre la mesure. L’encodage AV1 utilise ensuite la qualité fixe ou la recherche VMAF. La seconde passe audio produit de l’Opus stéréo, par défaut à 96 kbit/s et avec une cible de −23 LUFS.
5. **Multiplexer et valider.** FFmpeg assemble le MKV temporaire avec les flux retenus et les pièces jointes prises en charge. Le script contrôle le conteneur, les codecs, les dimensions, les durées et la synchronisation, ainsi que la cadence et le HDR selon les plans applicables. Il vérifie le gain de taille lorsque celui-ci est exigé, puis mesure le VMAF final si cette validation est activée.
6. **Publier le média.** Un verrou exclusif protège la cible. La transaction prépare un fichier `.part` sur le volume de destination, contrôle sa taille et déplace l’ancien fichier en sauvegarde si un remplacement est nécessaire. Elle renomme le fichier temporaire, valide la sortie et tente de restaurer la sauvegarde en cas d’échec. La purge des artefacts anciens conserve les sauvegardes de publication.
7. **Publier les rapports et gérer les temporaires.** Le rapport principal et celui de quarantaine passent par un CSV temporaire dans leur dossier de destination. Une nouvelle vérification des chemins précède le renommage. Pour purger les anciens travaux ab-av1 et les dossiers de staging, le script recense d’abord les candidats. Une erreur CIM ou une ligne de commande inaccessible suspend la purge concernée et laisse l’encodage se poursuivre.

En sortie réseau, le rapport principal implicite est `%ProgramData%\EncodeUse\reports\batch-report.csv` si `-OutputReport` n’a pas été fourni. Le rapport de quarantaine est écrit lorsqu’il contient des entrées. Son emplacement dépend de `-VmafQuarantineReport`, du rapport principal, du dossier du lot ou, pour un fichier seul, du dossier de logs du travail.

---

## 6. Cartographie des 283 fonctions

Chaque entrée indique la première et la dernière ligne de la définition dans le script référencé en section 1. Les paramètres sont présentés dans leur ordre de déclaration.

### 1. Console, Interface Utilisateur & PathPicker

> Gestion des interactions utilisateur, affichage de l'assistant interactif, dialogues graphiques (WinForms) et saisie console sécurisée.

**27 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `189..210` | **`Write-Host`** | `$Object, $ForegroundColor, $BackgroundColor, $NoNewline, $Separator` | Surcharge locale de Write-Host pour harmoniser la sortie console, supporter les préfixes des processus enfants et assurer la compatibilité d'affichage. |
| `211..219` | **`Write-Warning`** | `$Message` | Surcharge locale de Write-Warning pour tracer et formater les avertissements avec horodatage et contexte. |
| `220..226` | **`Write-Progress`** | `$Activity, $Status, $Id, $PercentComplete, $ParentId, $Completed, $SourceId, $CurrentOperation, $SecondsRemaining` | Surcharge de Write-Progress désactivant les barres natives PowerShell au profit du Dashboard console dédié. |
| `241..252` | **`ConvertTo-EvenDimension`** | `$Value, $Name` | Garantit qu'une dimension vidéo (largeur ou hauteur) est un entier strictement pair, indispensable pour les formats YUV 4:2:0. |
| `293..382` | **`Show-FinalReport`** | `$Results, $Failures, $StartTime, $ExitCode, $OutputReport, $FatalErrorRecord` | Affiche le récapitulatif détaillé en fin de session : nombre d'encodages réussis, ignorés, en échec, ratios de compression, durées et codes d'erreur. |
| `384..392` | **`Wait-BeforeScriptExit`** | — | Suspend la fermeture de la console lorsque le script est lancé dans une invite autonome, permettant la lecture du rapport final. |
| `394..397` | **`Test-InitialParameterBound`** | `$Name` | Détermine si un paramètre donné a été explicitement fourni par l'utilisateur lors de l'appel en ligne de commande. |
| `399..412` | **`Read-ConsoleRequiredText`** | `$Prompt, $Default` | Invite interactive en console demandant une chaîne de texte non vide, avec proposition d'une valeur par défaut. |
| `414..425` | **`ConvertFrom-PathPickerRawPath`** | `$Path` | Nettoie les chemins saisis en console en retirant les guillemets englobants et les espaces superflus. |
| `427..449` | **`Get-PathPickerInitialDirectory`** | `$Path` | Calcule le dossier racine initial pour l'ouverture des boîtes de dialogue graphiques de sélection de fichiers. |
| `451..462` | **`Get-PathPickerVideoFilter`** | — | Fournit la chaîne de filtrage par extensions multimédias pour la boîte de dialogue OpenFileDialog. |
| `464..476` | **`Initialize-PathPickerGui`** | — | Charge en mémoire les bibliothèques .NET WinForms et active les styles visuels pour les sélecteurs graphiques. |
| `478..497` | **`Invoke-PathPickerModalDialog`** | `$Dialog` | Affiche une boîte de dialogue modale Windows en lui assignant le focus et la position de premier plan. |
| `499..557` | **`Show-PathPickerChoiceDialog`** | `$Title, $Message, $FirstLabel, $FirstValue, $SecondLabel, $SecondValue` | Affiche une boîte de dialogue interactive permettant de choisir entre le traitement d'un fichier unique ou d'un dossier complet. |
| `559..575` | **`Show-PathPickerOpenFileDialog`** | `$InitialPath` | Ouvre l'explorateur graphique Windows pour sélectionner un fichier vidéo source. |
| `577..596` | **`Show-PathPickerFolderDialog`** | `$Description, $InitialPath, $AllowNewFolder` | Ouvre l'explorateur graphique Windows pour sélectionner un dossier source ou de destination. |
| `598..621` | **`Show-PathPickerSaveFileDialog`** | `$SourcePath, $InitialPath` | Ouvre l'explorateur graphique Windows pour sélectionner l'emplacement et le nom du fichier de destination. |
| `623..673` | **`Invoke-GuiInteractivePathPicker`** | `$InitialInput, $InitialOutput` | Coordonne l'ensemble de la sélection graphique des chemins (source et destination) lors du lancement interactif. |
| `675..688` | **`Read-ConsoleChoice`** | `$Prompt, $AllowedValues, $Default` | Invite console demandant à l'utilisateur de choisir parmi un ensemble de valeurs prédéfinies. |
| `690..718` | **`Resolve-InteractiveDeinterlacePlan`** | `$DeinterlaceChoice, $QtgmcChoice` | Résout le choix interactif de désentrelacement (bwdif, yadif, qtgmc) et configure le forçage explicite (ForceDeinterlace). |
| `720..736` | **`Read-ConsoleYesNo`** | `$Prompt, $Default` | Invite console interactive pour les questions binaires Oui/Non, avec gestion de la valeur par défaut. |
| `738..759` | **`Read-ConsoleVmafTarget`** | `$Prompt, $Default` | Invite de saisie pour la cible de score VMAF, validant les bornes numériques acceptables. |
| `761..779` | **`Read-ConsoleBoundedInteger`** | `$Prompt, $Default, $Min, $Max` | Invite console pour la saisie d'un entier contraint entre une borne minimale et maximale. |
| `781..947` | **`Resolve-GrainRecommendation`** | `$GrainScore, $SpatialScore, $TemporalScore, $CompressionScore, $Confidence, $ContentType` | Recommande un filtre selon le type de contenu, les scores spatial et temporel, le score global et la confiance. Le score de compression est réservé. |
| `949..1026` | **`Get-GrainCompensatedTargetVmaf`** | `$TargetVmaf, $GrainScore, $Classification` | Calcule la cible VMAF effective en appliquant une minoration adaptative proportionnelle à l'intensité du grain argentique. |
| `1028..1047` | **`Set-NvencVmafProfileDefaults`** | — | Applique les valeurs par défaut du profil NVENC VmafSearch, dont Samples=0, MinSamples=8 et SampleDuration=12s, en préservant les paramètres explicites. |
| `1049..1535` | **`Invoke-InteractiveConsoleStartup`** | — | Menu interactif complet de démarrage : sélection des fichiers, choix de l'encodeur, qualité vidéo, filtres et options avancées. |

### 2. Validation & Normalisation des Paramètres

> Contrôle de validité des formats de durée, contraintes d'arguments et parsing des expressions temporelles.

**2 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `1602..1607` | **`Test-AbAv1DurationText`** | `$Value` | Valide la conformité syntaxique d'une chaîne représentant une durée ab-av1 (ex: '20s', '1m'). |
| `1609..1624` | **`ConvertFrom-AbAv1DurationText`** | `$Value` | Convertit une durée textuelle ab-av1 en nombre de secondes à virgule flottante. |

### 3. Système de Fichiers, Staging Local, Verrous & Nettoyage

> Gestion des chemins UNC/SMB et locaux, staging automatique sous C:\TMP avec marqueur de propriété, verrous de publication atomique et purge sécurisée des artefacts orphelins.

**64 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `1798..1804` | **`Normalize-UserPath`** | `$Path` | Normalise un chemin de fichier utilisateur en résolvant les chemins relatifs, les tildes et les séparateurs Windows. |
| `1806..1808` | **`Get-FullPathSafe`** | `$Path` | Renvoie le chemin absolu calculé par System.IO.Path.GetFullPath. |
| `1810..1861` | **`Test-SamePath`** | `$A, $B, $CompareParents` | Compare deux chemins de fichiers pour vérifier s'ils référencent exactement le même emplacement physique sur le disque. |
| `1863..1868` | **`Test-IsSubPath`** | `$Path, $Root` | Fonction utilitaire de Test-IsSubPath intervenant dans le pipeline d'encodage. |
| `1870..1882` | **`Test-IsAbAv1InternalPath`** | `$Path` | Détecte si un chemin appartient aux répertoires de travail ou de diagnostic temporaires internes d'ab-av1. |
| `1884..1888` | **`Get-ParentDirectorySafe`** | `$Path` | Retourne le dossier parent d'un chemin de manière fiable, même pour les dossiers racines. |
| `1890..1894` | **`Get-EncodeUseProgramDataRoot`** | — | Définit le dossier racine de travail global de l'application dans C:\ProgramData\EncodeUse. |
| `1896..1898` | **`Get-DefaultProgramDataLogRoot`** | — | Retourne l'emplacement par défaut des journaux sous C:\ProgramData\EncodeUse\logs. |
| `1900..1902` | **`Get-DefaultProgramDataReportPath`** | — | Retourne le chemin par défaut du rapport d'encodage CSV sous ProgramData. |
| `1904..1909` | **`Get-EffectiveLocalWorkRoot`** | — | Résout le dossier de staging local effectif, privilégiant C:\TMP sécurisé avec marqueur propriétaire. |
| `1911..1914` | **`Get-LocalStageMarkerPath`** | `$StageDir` | Retourne le chemin complet du fichier marqueur .encodeuse-local-stage dans un dossier de staging. |
| `1916..1930` | **`Get-SafeFileNamePart`** | `$Name` | Remplace les caractères interdits par Windows pour produire un nom de fichier ou sous-dossier valide. |
| `1932..1948` | **`Get-MatroskaAttachmentMimeType`** | `$FileName, $SourceMimeType` | Détermine le type MIME approprié pour les pièces jointes incorporées dans un fichier MKV (notamment polices de caractères). |
| `1950..2034` | **`Export-MatroskaAttachmentsForMux`** | `$SourcePath, $AttachmentStreams, $JobTempDir, $LogDir` | Extrait temporairement les pièces jointes (fonts ttf/otf) d'une source MKV afin de pouvoir les réinjecter lors du remux final. |
| `2036..2057` | **`Get-DefaultLogDirectory`** | `$TargetPath, $RunId` | Génère un sous-dossier de logs horodaté et isolé par cible, incorporant un identifiant de session unique et un hash de chemin. |
| `2059..2069` | **`Write-JobTextLog`** | `$LogDir, $FileName, $Content` | Écrit un message ou contenu textuel dans le journal d'encodage du fichier en cours. |
| `2071..2082` | **`Write-JobJsonLog`** | `$LogDir, $FileName, $Object, $Depth` | Sauvegarde un objet structuré au format JSON indenté dans le répertoire de log du job. |
| `2084..2093` | **`Write-CommandLog`** | `$LogDir, $FileName, $Command, $ArgumentList` | Enregistre la commande système exacte et la liste complète de ses arguments dans un fichier de log dédié. |
| `2095..2105` | **`Test-ProgressDashboardSupported`** | — | Vérifie si l'environnement de console actuel prend en charge l'affichage dynamique multi-lignes du Dashboard. |
| `2107..2118` | **`Format-ProgressText`** | `$Value, $MaxLength` | Tronque et ajuste la longueur d'un texte pour respecter la largeur des colonnes du tableau de bord. |
| `2120..2134` | **`Format-ProgressDuration`** | `$Value` | Formate un intervalle de temps en millisecondes ou secondes en une chaîne lisible au format HH:MM:SS. |
| `2136..2150` | **`Get-ProgressStateElapsedText`** | `$State, $Key` | Calcule le temps écoulé depuis le début d'une phase ou d'un job pour l'affichage de progression. |
| `2152..2161` | **`Format-ProgressMetric`** | `$Value, $Fallback` | Met en forme une métrique d'encodage (fps, VMAF, bitrate) avec valeur de repli si la métrique est absente. |
| `2163..2180` | **`Write-ProgressStateFile`** | `$Path, $State` | Écrit l'état d'avancement courant dans un fichier JSON pour permettre la communication IPC entre processus enfants et parent. |
| `2182..2300` | **`Update-ProgressState`** | `$Phase, $Percent, $Fps, $Eta, $Quality, $Vmaf, $Sample, $Status, $Message` | Met à jour l'état de progression interne d'un job (phase, pourcentage, vitesse d'encodage, score VMAF courant). |
| `2302..2326` | **`Set-ProgressSourceName`** | `$SourcePath` | Définit le libellé de la vidéo source courante affiché dans le bandeau de progression. |
| `2328..2337` | **`Read-ProgressStateFile`** | `$Path` | Lit et désérialise le fichier d'état JSON d'un processus enfant pour actualiser le dashboard global. |
| `2339..2360` | **`New-ProgressDashboard`** | `$TotalJobs, $MaxSlots` | Initialise les structures de données nécessaires au rendu du tableau de bord multi-jobs dynamique. |
| `2362..2370` | **`Get-DashboardConsoleWidth`** | — | Interroge la largeur courante de la fenêtre de commande en nombre de colonnes. |
| `2372..2406` | **`Set-ProgressDashboardAnchor`** | `$Dashboard, $Reserve` | Réserve une zone fixe en bas de console et mémorise la position du curseur pour le rafraîchissement dynamique. |
| `2408..2419` | **`Move-ConsoleAfterDashboard`** | `$Dashboard` | Positionne le curseur console immédiatement sous la zone du tableau de bord pour éviter les écrasements. |
| `2421..2459` | **`Try-WriteDashboardLine`** | `$Dashboard, $LineOffset, $Text, $Color` | Tente d'écrire une ligne stylisée dans la zone réservée du dashboard sans provoquer d'erreur console. |
| `2461..2481` | **`Write-DashboardLine`** | `$LineOffset, $Text, $Color` | Écrit une ligne formatée avec couleurs spécifiques à l'offset vertical indiqué dans la zone du dashboard. |
| `2483..2564` | **`Format-ProgressRate`** | `$Value, $Phase` | Formate les vitesses de traitement (images par seconde, coefficient temps réel) selon la phase d'encodage. |
| `2566..2624` | **`Get-ProgressStateCalculation`** | `$State, $JobElapsedSeconds` | Calcule les estimations de temps restant (ETA) et les cadences moyennes d'un travail en cours. |
| `2627..2723` | **`Render-ProgressDashboard`** | `$Dashboard, $ActiveSlots, $CompletedCount, $FailureCount, $StartTime, $Force` | Rendu complet du tableau de bord dynamique affichant l'état des deux slots de travail simultanés, barres ETA et métriques. |
| `2725..2730` | **`Complete-ProgressDashboard`** | `$Dashboard` | Finalise l'affichage du dashboard et libère la zone d'ancrage console. |
| `2732..2772` | **`Render-LocalProgressState`** | `$State` | Rendu de la barre d'état dynamique pour une exécution séquentielle mono-processus. |
| `2774..2777` | **`Complete-LocalProgressDashboard`** | — | Finalise et fige l'affichage de l'état de progression mono-processus. |
| `2779..2799` | **`Get-QualifiedPathDriveName`** | `$Path` | Extrait la lettre de lecteur ou le préfixe UNC qualifié d'un chemin de fichier. |
| `2801..2814` | **`Assert-QualifiedDriveVisible`** | `$Path, $Role` | Valide qu'un volume de stockage ou partage réseau est accessible avant de démarrer un travail. |
| `2816..2830` | **`Get-MappedDriveDisplayRoot`** | `$Path` | Résout le chemin UNC distant correspondant à une lettre de lecteur réseau mappée sous Windows. |
| `2832..2868` | **`Test-IsNetworkPath`** | `$Path` | Détecte si un chemin d'accès réside sur un stockage réseau (partage SMB/UNC ou lecteur mappé). |
| `2870..2953` | **`Invoke-RobocopyFile`** | `$SourcePath, $DestinationPath, $LogDir, $Label` | Exécute une copie robuste de fichier volumineux via robocopy.exe avec reprise sur incident et journalisation. |
| `2956..2979` | **`Test-SameLocalVolume`** | `$PathA, $PathB` | Vérifie si la source et la cible résident sur le même volume physique local pour autoriser un déplacement instantané. |
| `2982..2997` | **`Get-PublishBackupTargetPath`** | `$BackupFile` | Retrouve le nom de la cible d’origine à partir du nom de la sauvegarde de publication. |
| `2999..3064` | **`Remove-OrphanedPublishArtifacts`** | `$Directory, $MaxAgeHours` | Nettoie les fichiers .part périmés en tenant compte du verrou de transaction et conserve les fichiers .bak. |
| `3066..3083` | **`Test-IsSafeAbAv1JobDirectory`** | `$JobDir, $Root` | Vérifie qu'un répertoire de travail ab-av1 correspond bien au motif sécurisé attendu avant toute action de purge. |
| `3085..3093` | **`Get-ActiveAbAv1ProcessCommandLines`** | — | Interroge CIM sur les processus concernés et signale tout inventaire incomplet, y compris une ligne de commande inaccessible. |
| `3095..3109` | **`Test-DirectoryReferencedByActiveMediaProcess`** | `$JobDir, $CommandLines` | Vérifie si un dossier temporaire est activement référencé par un processus ffmpeg, ffprobe ou ab-av1 en cours. |
| `3111..3121` | **`Get-DirectorySizeBestEffort`** | `$Path` | Calcule la taille totale occupée par un dossier sans planter en cas de fichiers verrouillés ou inaccessibles. |
| `3123..3192` | **`Remove-StaleAbAv1JobDirectories`** | `$Directory, $MaxAgeHours` | Purge les anciens travaux ab-av1 après vérification de leur activité et des sorties récupérables. Une erreur CIM suspend la purge. |
| `3194..3209` | **`New-LocalStageDirectory`** | — | Crée un dossier de staging temporaire dédié dans C:\TMP avec fichier marqueur identifiant le PID propriétaire. |
| `3211..3227` | **`Get-LocalStagingRequiredFreeBytes`** | `$SourcePath, $MustStageSource, $MustStageTarget` | Calcule le volume d'espace disque local nécessaire pour le staging de la source et la production de la sortie. |
| `3229..3241` | **`Test-IsSafeLocalStageDirectory`** | `$StageDir, $Root` | Valide l'authenticité d'un dossier de staging local en vérifiant la présence et le format de son fichier marqueur. |
| `3243..3251` | **`Get-DirectoryLatestWriteTime`** | `$Path` | Trouve l'horodatage de la dernière modification parmi tous les éléments d'un répertoire. |
| `3253..3268` | **`Test-LocalStageOwnerProcessActive`** | `$StageDir` | Contrôle si le processus PowerShell créateur d'un dossier de staging est toujours en cours d'exécution. |
| `3270..3287` | **`Remove-EmptyLocalWorkRoot`** | `$Root` | Supprime les dossiers de travail temporaires devenus vides, tout en préservant systématiquement C:\TMP. |
| `3289..3313` | **`Remove-LocalStageDirectory`** | `$StageDir, $Root, $Reason` | Supprime de manière sécurisée un dossier de staging local complet après la fin du traitement. |
| `3315..3373` | **`Remove-StaleLocalWorkDirectories`** | `$Root, $MaxAgeHours` | Purge les anciens dossiers de staging après contrôle du marqueur, du propriétaire, des processus et de la sortie récupérable. Une erreur CIM suspend la purge. |
| `3375..3401` | **`Copy-SourceToLocalStage`** | `$SourcePath, $StageDir, $LogDir` | Copie la vidéo source distante vers le dossier de staging local rapide avant le début des traitements. |
| `3403..3424` | **`Assert-SourceReadableBeforeLocalStaging`** | `$SourcePath, $LogDir` | Contrôle la lisibilité effective et l'intégrité de la vidéo source avant de procéder au staging. |
| `3426..3442` | **`Assert-LocalStagedSourceReadable`** | `$SourcePath, $LocalSourcePath, $LogDir` | Vérifie que la copie locale de la vidéo source est parfaitement lisible avant de lancer l'encodage. |
| `3444..3636` | **`Publish-LocalFileToTarget`** | `$LocalPath, $TargetPath, $ValidateFinal, $AllowReplaceExisting, $LogDir, $AudioSyncPlan, $ExpectedHdr, $FrameRatePlan` | Publie la sortie sous verrou de cible, avec fichier intermédiaire, sauvegarde de remplacement, contrôle final et tentative de restauration en cas d’échec. |

### 4. Détection Matérielle, Outils Systèmes & Décodeurs/Encodeurs

> Vérification des exécutables natifs (ffmpeg, ffprobe, ab-av1), détection du GPU NVIDIA NVENC/NVDEC et test des filtres multimédias.

**12 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `3638..3640` | **`Assert-NativeCommand`** | `$Name` | Vérifie qu'un binaire indispensable est présent et exécutable dans les chemins du système. |
| `3642..3682` | **`Assert-AbAv1MinimumVersion`** | `$Minimum` | Vérifie que la version installée d'ab-av1 est supérieure ou égale à la version minimale requise. |
| `3684..3694` | **`Get-FFmpegEncoderLines`** | — | Récupère et parse la liste des encodeurs supportés par la version installée de FFmpeg. |
| `3696..3714` | **`Test-FFmpegEncoderAvailable`** | `$EncoderName` | Teste si un encodeur vidéo spécifique (ex: libsvtav1, av1_nvenc) est disponible dans FFmpeg. |
| `3716..3726` | **`Get-FFmpegHwaccelLines`** | — | Interroge les méthodes d'accélération matérielle gérées par le binaire FFmpeg. |
| `3728..3748` | **`Test-FFmpegHwaccelAvailable`** | `$HwaccelName` | Vérifie si une accélération matérielle donnée (notamment cuda) est supportée. |
| `3750..3760` | **`Get-FFmpegDecoderLines`** | — | Interroge la liste des décodeurs pris en charge par FFmpeg. |
| `3762..3783` | **`Test-FFmpegDecoderAvailable`** | `$DecoderName` | Vérifie la disponibilité d'un décodeur vidéo particulier dans FFmpeg. |
| `3785..3862` | **`Assert-NvencRuntimeAvailable`** | — | Valide l'opérabilité complète de l'environnement matériel et logiciel NVIDIA NVENC via un test d'encodage réel. |
| `3864..3874` | **`Get-FFmpegFilterLines`** | — | Récupère la liste de tous les filtres multimédias compilés dans FFmpeg. |
| `3876..3896` | **`Test-FFmpegFilterAvailable`** | `$FilterName` | Vérifie si un filtre FFmpeg donné (ex: loudnorm, libvmaf) est présent. |
| `3898..3929` | **`Test-FFmpegVideoFilterRuntime`** | `$FilterGraph` | Exécute un précontrôle d'exécution FFmpeg pour valider qu'un graphe de filtres vidéo est valide. |

### 5. Géométrie Vidéo, Ratios & Downscale Dynamique

> Calcul précis de la géométrie d'affichage réelle (SAR/DAR), downscale automatique > 1080p et ajustement sur dimensions strictement paires.

**9 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `3931..3939` | **`Get-EvenFloor`** | `$Value` | Arrondit une dimension numérique à l'entier pair inférieur le plus proche. |
| `3942..3960` | **`ConvertFrom-AspectRatioText`** | `$Value` | Parse une chaîne de ratio d'aspect (ex: '16:9', '2.40:1') et la convertit en valeur flottante. |
| `3962..3966` | **`Format-NumberInvariant`** | `$Value` | Formate une valeur numérique en utilisant la notation culturelle invariante avec point décimal. |
| `3969..4019` | **`Get-VideoDisplayGeometry`** | `$Width, $Height, $SampleAspectRatio, $DisplayAspectRatio` | Calcule la résolution d'affichage réelle d'une vidéo en combinant dimensions de stockage et ratios SAR/DAR. |
| `4021..4080` | **`Get-DownscaleTargetDimensions`** | `$Width, $Height, $SampleAspectRatio, $DisplayAspectRatio` | Détermine les dimensions de sortie optimales pour un redimensionnement vers 1080p maximum tout en préservant le format d'image. |
| `4307..4324` | **`Get-MenuVideoFilterLayout`** | `$VideoFilter, $InteractiveFilters` | Répartit les filtres choisis dans le menu entre débruitage, couleur et netteté pour composer le graphe dans le bon ordre. |
| `4326..4351` | **`Get-FilteredVideoGeometry`** | `$Path, $StreamMap, $FilterGraph, $LogDir` | Sonde la géométrie obtenue après application du graphe vidéo personnalisé. |
| `4353..4408` | **`Get-JobVideoFilterPlan`** | `$VideoStream, $HdrInfo, $FrameRatePlan, $InputMatrixFilter, $CustomFilterInputPath, $StreamMap, $LogDir` | Construit le plan de filtres du fichier en tenant compte de la géométrie, du HDR et des filtres sélectionnés. |
| `4410..4443` | **`Join-VideoFilterGraph`** | `$VideoFilter, $FrameRatePlan, $FilterPlan, $InteractiveFilters` | Assemble les étapes du graphe FFmpeg en conservant leur ordre. |

### 6. Gestion HDR/SDR & Métadonnées de Couleur

> Inspection des métadonnées de couleur (BT.2020, PQ, HLG), injection du filtre setparams pour préservation HDR ou conversion SDR via libplacebo.

**6 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `4082..4113` | **`Get-VideoDynamicRangeInfo`** | `$VideoStream` | Extrait et classe les métadonnées de plage dynamique d'un flux vidéo (SDR, HDR10, HLG, Dolby Vision). |
| `4115..4122` | **`Get-KnownFFmpegColorTag`** | `$Value` | Associe une valeur de métadonnée couleur à une étiquette normalisée comprise par FFmpeg. |
| `4124..4128` | **`Test-KnownFFmpegColorTag`** | `$Value` | Vérifie si un paramètre de couleur correspond à une valeur standard documentée dans FFmpeg. |
| `4130..4146` | **`New-HdrSetParamsFilter`** | `$HdrInfo` | Génère les paramètres du filtre FFmpeg setparams pour propager fidèlement les métadonnées HDR à l'encodeur. |
| `4148..4162` | **`New-ExpectedHdrValidation`** | `$HdrInfo` | Construit le modèle d'attente de métadonnées de couleur pour la validation post-encodage. |
| `4164..4305` | **`Get-VideoFilterPlan`** | `$Width, $Height, $SampleAspectRatio, $DisplayAspectRatio, $HdrInfo` | Établit le plan complet de filtrage vidéo : désentrelacement, redimensionnement 1080p, tonemapping SDR ou tags HDR. |

### 7. Probing Multimédia, Durées & GOP Automatique

> Extraction ffprobe des métadonnées vidéo et audio, détection de cadence, plan d'échantillonnage VMAF et calcul du GOP dynamique adapté.

**15 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `4445..4479` | **`Get-ObjectPropertyValue`** | `$Object, $Name, $Default` | Lit la propriété d'un objet de manière sécurisée en fournissant une valeur par défaut si elle est inexistante. |
| `4481..4484` | **`ConvertTo-LowerText`** | `$Value` | Convertit une chaîne en minuscules de manière robuste sans lever d'erreur sur les valeurs nulles. |
| `4486..4499` | **`ConvertTo-NullableDoubleInvariant`** | `$Value` | Tente la conversion d'une chaîne en nombre décimal invariant et retourne null en cas d'impossibilité. |
| `4501..4520` | **`ConvertFrom-FFprobeDurationText`** | `$Value` | Convertit une durée issue de ffprobe en secondes flottantes. |
| `4522..4526` | **`Format-SecondsInvariant`** | `$Seconds` | Formate un nombre de secondes sous forme décimale invariante pour les commandes externes. |
| `4528..4538` | **`Get-StreamStartTimeSeconds`** | `$Stream` | Extrait le timestamp PTS de départ d'un flux pour détecter les décalages initiaux. |
| `4540..4606` | **`Get-StreamDurationInfo`** | `$Stream, $Format` | Analyse la durée d'un flux en hiérarchisant tags de piste, durée du flux et conteneur. |
| `4608..4616` | **`Get-StreamDurationSeconds`** | `$Stream, $Format` | Résout la durée effective d'un flux multimédia avec option de priorité au tag de durée propre de la piste. |
| `4618..4625` | **`Get-VideoDurationInfo`** | `$Stream, $Format` | Extrait la durée précise de la piste vidéo principale en éliminant les biais liés au conteneur. |
| `4627..4634` | **`Get-AudioDurationInfo`** | `$Stream, $Format` | Détermine la durée exacte de la piste audio (tags > stream.duration > paquets sources réels). |
| `4722..4791` | **`New-VmafSamplingPlan`** | `$VideoStream, $Format` | Détermine le nombre ou l’intervalle des extraits selon les paramètres explicites ou la durée du programme, puis transmet la durée d’extrait configurée. |
| `4793..4809` | **`ConvertFrom-FrameRateText`** | `$Value` | Convertit une fraction de cadence FFmpeg (ex: '24000/1001') en cadence décimale précise. |
| `4811..4840` | **`Get-VideoFrameRateInfo`** | `$VideoStream` | Extrait et vérifie la cadence d'images (FPS nominal, cadences moyennes et réelles). |
| `4842..4907` | **`Get-OutputFrameRatePlan`** | `$VideoStream, $Policy` | Détermine si la cadence doit être conservée ou plafonnée, puis calcule le filtre et la cadence de sortie. |
| `4909..4998` | **`Get-AutoGopPlan`** | `$VideoStream, $Format, $EffectiveFps` | Calcule la taille optimale de GOP (Group of Pictures) en fonction de la cadence et de la durée pour maximiser la compression. |

### 8. Analyse Temporelle, Paquets & Synchronisation Audio/Vidéo

> Contrôle strict des premiers timestamps PTS présentés, politique PreserveSourceOffset, calcul des décalages relatifs et reconstruction temporelle.

**5 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `4636..4720` | **`Get-SourceStreamSpanInfo`** | `$Stream, $Format, $StartTimeSeconds, $SourcePath, $LogDir` | Détermine la durée de présentation d’un flux source en tenant compte de son origine temporelle. |
| `5001..5070` | **`Get-SourceStreamPresentationStart`** | `$SourcePath, $Stream, $LogDir` | Lit le tout premier timestamp réellement présenté dans un flux (vidéo ou audio) via ffprobe. |
| `5072..5154` | **`Get-AudioSyncPlan`** | `$VideoStream, $AudioStream, $Format, $SourcePath, $LogDir` | Établit le contrat complet de synchronisation audio/vidéo (offset de départ, politique de resynchro, validation de durée). |
| `5156..5223` | **`Update-AudioSyncPlanSourceVideoDurationFromVideoOnly`** | `$SyncPlan, $VideoOnlyPath, $LogDir` | Ajuste la durée vidéo de référence dans le plan audio après génération de la vidéo temporaire pure. |
| `5225..5255` | **`Get-AudioSyncFilterParts`** | `$SyncPlan` | Normalise l'origine audio, comble/coupe les discontinuités avec aresample=async=1 avant de reconstruire les PTS depuis les échantillons. Conserve les coupes avant loudnorm et les délais après loudnorm, sans double application de l'offset source. |

### 9. Exécution de Commandes Natives & Parsing des Sorties

> Enveloppe robuste d'exécution des processus externes avec timeouts configurables (120s / 3600s), capture asynchrone des flux et heartbeat.

**15 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `5257..5312` | **`Invoke-JsonCommand`** | `$FilePath, $ArgumentList, $TimeoutSeconds` | Exécute une commande native avec capture de la sortie standard et désérialisation JSON, sous timeout paramétrable (120s/3600s). |
| `5314..5325` | **`Get-FFprobeCacheKey`** | `$Path` | Calcule une clé d'identification unique (chemin + taille + date) pour la mise en cache des analyses ffprobe. |
| `5327..5338` | **`Initialize-FFprobeJsonCache`** | — | Initialise le dictionnaire en mémoire utilisé pour mémoriser les résultats des inspections ffprobe. |
| `5340..5350` | **`Set-FFprobeJsonCache`** | `$Path, $Probe` | Enregistre un résultat de probe en mémoire pour éviter des accès disques répétitifs sur le même média. |
| `5352..5375` | **`Test-Interlaced`** | `$FilePath` | Lit field_order dans le probe vidéo et en déduit l’entrelacement et l’ordre d’affichage des trames. |
| `5377..5389` | **`Get-FFprobeJsonCached`** | `$Path` | Récupère le probe d'un média depuis le cache ou l'exécute s'il n'est pas encore présent. |
| `5391..5399` | **`Get-PrimaryVideoCodecName`** | `$Path` | Identifie le nom normalisé du codec vidéo de la piste principale. |
| `5401..5429` | **`Test-SvtNvdecRuntimeForSource`** | `$Path` | Teste si une source vidéo donnée peut être décodée matériellement via NVDEC pour alimenter SVT-AV1. |
| `5431..5471` | **`Get-SvtNvdecInputPlan`** | `$SourcePath, $Mode` | Définit la stratégie d'utilisation de NVDEC en entrée de l'encodeur SVT-AV1 (Auto, On, Off). |
| `5473..5492` | **`Write-SvtNvdecInputPlanLog`** | `$Plan, $SourcePath` | Consigne le choix de décodage matériel ou logiciel dans les journaux d'encodage. |
| `5494..5507` | **`Get-ToolVersionSnapshotText`** | — | Capture et agrège les versions de tous les composants natifs utilisés pour la traçabilité. |
| `5509..5655` | **`Invoke-NativeCommandCaptured`** | `$FilePath, $ArgumentList, $RawArguments, $LogDir, $StdOutFileName, $StdErrFileName, $WorkingDirectory, $OnOutputLine, $OnHeartbeat, $InactivityTimeoutSeconds` | Moteur d'exécution natif principal : redirection asynchrone stdout/stderr, gestion des timeouts, callbacks et signaux de vie. |
| `5561..5585` | **`Receive-NativeCommandOutputEvents`** | `$SourceIdentifier, $Builder, $StreamName, $LineCallback` | Traite les événements de sortie texte asynchrones des processus externes sans blocage de flux. |
| `5657..5667` | **`Get-LastNonEmptyTextLines`** | `$Text, $LineCount` | Récupère les dernières lignes significatives d'une trace d'exécution pour diagnostiquer les plantages. |
| `5669..5684` | **`Get-NativeFailureTail`** | `$StdErr, $StdOut, $LineCount, $Label` | Extrait et formate la fin des messages d'erreur stderr/stdout lors de l'échec d'une commande native. |

### 10. Recherche VMAF, Parsing CRF/CQ, Retries & Quarantaine

> Interprétation des retours d'ab-av1 en temps réel, calcul des retries avec seuils progressifs, détection d'absence de gain de taille et mise en quarantaine.

**27 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `5686..5736` | **`Get-AbAv1SelectedCrf`** | `$UseFixedCrf, $FixedCrf, $StdOut, $StdErr` | Extrait la valeur de CRF sélectionnée par ab-av1 dans les flux de sortie lors d'une recherche VMAF. |
| `5738..5766` | **`Get-CrfFromAbAv1MetadataText`** | `$Text, $Source` | Parse la valeur de CRF insérée dans les métadonnées de sortie par ab-av1. |
| `5768..5806` | **`Get-AbAv1EncodedVideoCrf`** | `$Path` | Lit le CRF effectif inscrit dans le flux vidéo du fichier produit. |
| `5808..5815` | **`Test-AbAv1FinalEncodeStarted`** | `$Line` | Détecte le passage d'ab-av1 de la phase d'échantillonnage à la phase d'encodage complet du fichier. |
| `5817..5835` | **`Get-AbAv1FinalEncodeProgressInfo`** | `$Line` | Extrait le pourcentage d'avancement et la vitesse d'encodage de la phase finale. |
| `5837..5851` | **`Get-AbAv1VmafSampleStartInfo`** | `$Line` | Détecte et parse le démarrage d'un échantillon VMAF individuel sous ab-av1. |
| `5853..5868` | **`Get-AbAv1VmafSampleResultInfo`** | `$Line` | Extrait le score VMAF mesuré à la fin d'un échantillon d'encodage. |
| `5870..5893` | **`Get-AbAv1VmafCrfSummaryInfo`** | `$Line` | Parse les prédictions et récapitulatifs de qualité VMAF pour un palier CRF donné. |
| `5895..5908` | **`Get-AbAv1VmafCrfSearchInfo`** | `$Line` | Suit l'avancée de l'algorithme d'exploration dichotomique du CRF optimal. |
| `5910..5928` | **`Get-AbAv1VmafProgressInfo`** | `$Line` | Interprète globalement les lignes de progression textuelles d'ab-av1. |
| `5930..5960` | **`Get-VmafRetryQualityValues`** | `$InitialMinQuality, $RetryFloor, $RetryAttempts` | Calcule la grille des paliers de qualité pour les tentatives de réessai si la cible VMAF initiale n'est pas atteinte. |
| `5962..6074` | **`Get-AbAv1VmafSearchSummary`** | `$StdErr, $StdOut, $QualityName, $Attempt, $MinQuality, $ErrorText` | Génère la synthèse complète des résultats de la recherche VMAF menée par ab-av1. |
| `6076..6131` | **`Get-NoSizeGainVmafCandidate`** | `$AttemptSummaries, $TargetVmaf, $QualityName` | Identifie si le CRF/CQ sélectionné produirait un fichier plus gros que la source originale. |
| `6133..6158` | **`Format-NoSizeGainVmafSkipMessage`** | `$Candidate, $TargetVmaf` | Formate le message d'avertissement lorsque l'encodage est ignoré par absence de gain de compression. |
| `6160..6170` | **`Test-ShouldSkipFinalOutputWithoutSizeGain`** | `$SourceSizeBytes, $OutputSizeBytes, $UseFixedQuality` | Détermine si une sortie sans gain de taille doit être écartée (désactivé en mode qualité fixe explicite). |
| `6172..6188` | **`Format-AbAv1VmafFailureDiagnostic`** | `$Summary, $QualityName, $RetryFloor` | Produit un message de diagnostic circonstancié lors de l'échec de la recherche de qualité VMAF. |
| `6190..6228` | **`Add-VmafQuarantineRecord`** | `$SourcePath, $TargetPath, $LogDir, $ErrorText` | Ajoute une entrée dans la liste de quarantaine lorsqu'une vidéo ne parvient pas à respecter le seuil VMAF. |
| `6230..6253` | **`Assert-ReportDestinations`** | — | Détecte les extensions vidéo interdites et les collisions entre rapports, sources et sorties prévues. |
| `6255..6269` | **`Export-EncodeCsvReport`** | `$Path, $Rows` | Écrit le CSV dans un temporaire du même dossier, revérifie les chemins puis publie le rapport par renommage. |
| `6271..6282` | **`Export-VmafQuarantineReport`** | — | Exporte le rapport CSV consolidé listant tous les fichiers en quarantaine VMAF et leurs causes. |
| `8921..8984` | **`Read-NvencVmafMeasurements`** | `$Result, $Directory` | Associe les bilans JSON d’ab-av1 aux scores et aux chemins des extraits de chaque CQ. |
| `8986..8993` | **`Get-NvencSamplePath`** | `$Directory, $Name, $Source` | Retrouve le fichier de référence ou l’extrait encodé nécessaire au contrôle d’une mesure. |
| `8995..9025` | **`Measure-NvencWeakSample`** | `$Reference, $Distorted, $Filter, $LogDir, $Label` | Recalcule le VMAF d’un extrait atypique et vérifie la couverture et l’alignement temporel de ses images. |
| `9027..9058` | **`Test-NvencVmafMeasurement`** | `$Measurement, $Source, $Filter, $LogDir, $Label` | Contrôle la complétude, le rapport de taille près de la limite et les scores anormalement bas. |
| `9060..9091` | **`Get-NvencCqDecision`** | `$Measured, $Grid, $Target` | Choisit un CQ à mesurer ou décide de l’encodage, d’une limite de taille ou d’un échec de qualité. |
| `9093..9109` | **`Invoke-NvencCqProbe`** | `$Cq, $ArgumentPlan, $LogDir, $Label` | Lance une mesure hors cache pour un CQ donné et en lit le bilan. |
| `9111..9166` | **`Resolve-NvencVmafSearch`** | `$Result, $ArgumentPlan, $Measured, $LogDir, $Attempt` | Pilote les contre-mesures, rapproche les extraits entre CQ et journalise la décision de recherche. |

### 11. Modèle de Résultat d'Encodage & Espace Disque

> Instanciation standardisée des résultats d'encodage, formatage des métriques et vérification rigoureuse de l'espace disque disponible (disque local ou partage SMB).

**5 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `6284..6289` | **`Format-FileSize`** | `$Bytes` | Formate un nombre d'octets en unité lisible adaptée (B, Ko, Mo, Go). |
| `6294..6350` | **`New-EncodeResult`** | `$Source, $Target, $Status, $ErrorText, $Duration, $SizeSrc, $SizeDst, $Ratio, $QualityMode, $FixedCrf, $NvencCq, $SelectedNvencCq, $SelectedCrf, $MinVmaf, $FinalVmafEnabled, $FinalVmafMean, $FinalVmafThreshold, $FinalVmafPassed, $GopFrames, $GopFps, $GopTargetSeconds, $AudioSyncPlan, $FrameRatePlan, $ExpectedHdr, $LogDir` | Fabrique centrale produisant l'objet résultat normalisé décrivant chaque encodage. |
| `6355..6374` | **`Register-EncodeFailure`** | `$SourcePath, $TargetPath, $ErrorText, $DisplayLabel` | Enregistre un échec de traitement, émet les alertes console et alimente les listes d'erreurs globales. |
| `6379..6418` | **`Assert-DiskSpaceAvailable`** | `$Path, $MinimumBytes` | Valide la disponibilité d'un quota d'espace disque suffisant sur le lecteur cible (compatible disques locaux et partages UNC). |
| `6420..6425` | **`Test-IsDiskSpaceFailureText`** | `$Text` | Détecte si un message d'exception système est dû à une saturation d'espace disque. |

### 12. Analyse du Grain Argentique, Auto-Calibrage & Profils

> Mesure du grain multi-zones via VapourSynth, classification spatio-temporelle, compensation adaptative de la cible VMAF et auto-calibrage de débruitage.

**14 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `6427..6448` | **`Assert-SourceGrainPrerequisites`** | `$SourcePlugin` | Vérifie les dépendances nécessaires pour mesurer le grain avec le lecteur VapourSynth choisi. |
| `6450..6697` | **`Measure-SourceGrainProfile`** | `$VideoPath, $SourcePlugin, $JobTempDir, $LogDir, $RequestedSampleCount, $FramesPerZone` | Échantillonne la vidéo sur plusieurs fenêtres temporelles pour mesurer le grain argentique (scores spatial et temporel) via VapourSynth. |
| `6699..6731` | **`Measure-SourceNoiseLevel`** | `$VideoPath, $SourcePlugin, $JobTempDir, $LogDir` | Mesure l'écart-type de bruit gaussien (sigma 8 bits) sur la luminance pour le calage automatique de SMDegrain. |
| `6734..6763` | **`Get-CachedSourceGrainProfile`** | `$VideoFile, $SourcePlugin, $JobTempDir, $LogDir` | Récupère le profil de grain mesuré depuis le cache mémoire pour éviter des passes VapourSynth répétées. |
| `6765..6789` | **`Get-CurrentGrainFilterSettings`** | `$SourcePath` | Capture les réglages courants du filtrage du grain pour leur transmission ou leur restauration. |
| `6791..6812` | **`Set-CurrentGrainFilterSettings`** | `$Settings` | Met à jour les réglages courants de filtrage de grain. |
| `6814..6824` | **`Get-GrainFilterSettingsForSource`** | `$SourcePath` | Obtient la configuration de filtrage de grain associée à une source spécifique. |
| `6826..6880` | **`Get-EffectiveMinVmafForSource`** | `$SourcePath, $TargetVmaf` | Détermine la cible VMAF du fichier, avec minoration lorsque la compensation a été activée et qu’une mesure de grain est disponible. |
| `6882..6912` | **`Add-GrainFilterSettingsToChildParameters`** | `$Parameters, $SourcePath` | Transmet les paramètres de filtrage de grain résolus aux arguments d'appel des processus enfants. |
| `6914..7006` | **`Invoke-PendingGrainAnalysisForSources`** | `$Sources, $SourcePlugin, $JobTempDir, $LogDirectoryResolver` | Exécute l'analyse préalable du grain sur une liste de sources sélectionnées avant encodage. |
| `7008..7094` | **`Apply-GrainRecommendation`** | `$Recommendation` | Applique le filtre vidéo recommandé à l'issue de l'analyse du grain, avec protection stricte anti-cumul. |
| `7146..7178` | **`Show-GrainAnalysisRecommendation`** | `$GrainProfile, $Recommendation, $ContentType` | Affiche en console le rapport de mesure du grain et la préconisation de traitement. |
| `7180..7212` | **`Write-GrainAnalysisLog`** | `$LogDir, $Source, $ContentType, $GrainProfile, $Recommendation` | Consigne le détail des mesures de grain par zone dans un fichier de journalisation JSON/texte. |
| `7214..7348` | **`Invoke-PendingInteractiveGrainAnalysis`** | `$RepresentativeSource, $SourcePlugin, $JobTempDir, $LogDir` | Analyse la source fournie, consigne le profil et applique la recommandation selon le mode sélectionné. |

### 13. Pipeline VapourSynth (KNLMeansCL, SMDegrain, QTGMC)

> Génération dynamique de scripts Python .vpy, préfiltrage GPU/CPU, désentrelacement avancé par QTGMC, transport Y4M avec contrôle de timing et préservation HDR.

**8 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `7350..7362` | **`Get-VapourSynthPrefilterRequiredFreeBytes`** | `$SourceSizeBytes, $VapourSynthFilter` | Calcule l'espace disque intermédiaire requis pour stocker la vidéo préfiltrée non compressée ou FFV1. |
| `7364..7377` | **`Assert-PostPrefilterWorkDiskSpace`** | `$Path, $MinimumBytes, $Context` | Contrôle la réserve d'espace disque disponible après l'étape de préfiltrage vidéo. |
| `7379..7394` | **`Assert-VapourSynthPrefilterDiskSpace`** | `$Path, $SourceSizeBytes, $VapourSynthFilter, $Context` | Vérifie la suffisance de l'espace disque avant de démarrer un traitement VapourSynth. |
| `7396..7424` | **`Assert-VapourSynthBatchDiskSpace`** | `$JobList, $OutputRoot` | Contrôle l'espace disque cumulé nécessaire pour un lot complet de fichiers sous VapourSynth. |
| `7430..7566` | **`Assert-VapourSynthPrerequisites`** | `$SourcePlugin, $DeinterlaceFilter, $VapourSynthFilter, $KnlMeansH, $KnlMeansD, $KnlMeansA, $KnlMeansDeviceType, $KnlMeansDeviceId, $SmDegrainTr, $SmDegrainThSAD, $SmDegrainRefineMotion` | Valide l'environnement VapourSynth : présence de vspipe, Python, KNLMeansCL, havsfunc et test de compilation NVRTC. |
| `7568..7671` | **`New-VapourSynthScript`** | `$VideoOnlyPath, $OutputVpyPath, $SourcePlugin, $DeinterlaceFilter, $QtgmcPreset, $QtgmcUltra, $Tff, $NormalizeTo25Fps, $ExpectedDurationSeconds, $VapourSynthFilter, $H, $D, $A, $DeviceType, $DeviceId, $SmDegrainTr, $SmDegrainThSAD, $SmDegrainRefineMotion` | Génère dynamiquement le script Python .vpy intégrant QTGMC, KNLMeansCL ou SMDegrain avec gestion des paramètres. |
| `7673..7728` | **`Assert-VapourSynthSourceTiming`** | `$Path, $LogDir, $DeinterlaceFilter, $VideoStream` | Vérifie l'homogénéité temporelle de la source (cadence fixe CFR) avant ingestion dans VapourSynth via Y4M. |
| `7732..8011` | **`New-VapourSynthPrefilter`** | `$VideoOnlyPath, $JobTempDir, $LogDir, $SourcePlugin, $DeinterlaceFilter, $QtgmcPreset, $QtgmcUltra, $Tff, $VapourSynthFilter, $H, $D, $A, $DeviceType, $DeviceId, $SmDegrainTr, $SmDegrainThSAD, $SmDegrainRefineMotion, $SmDegrainAutoTune` | Transfère les images de vspipe vers FFmpeg en Y4M et produit un intermédiaire FFV1 pour ab-av1. |

### 14. Préparation Vidéo, Sélection Audio & Normalisation Loudnorm

> Extraction de la source vidéo brute, sélection intelligente des pistes audio (anti-commentaire, priorité français), downmix dialogues et normalisation EBU R128 2-pass.

**7 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `8018..8124` | **`New-VideoOnlySource`** | `$SourcePath, $MainVideoStreamIndex, $TempDir, $LogDir, $ExpectedFps, $RequireTemporaryCopy` | Prépare une référence vidéo seule par remuxage, ou réutilise directement une source compatible selon les contrôles du script. |
| `8127..8147` | **`Get-DownmixPanFilter`** | `$Layout, $Channels` | Génère la formule du filtre pan FFmpeg pour réaliser un mixage stéréo mettant en valeur les dialogues. |
| `8150..8195` | **`Get-FrenchAudioVariant`** | `$Language, $Title` | Détecte la variante linguistique francophone d'une piste audio (VFF, VFQ, VFB) à partir des métadonnées. |
| `8156..8168` | **`ConvertTo-FrenchAudioMetadataKey`** | `$Value` | Normalise les chaînes de texte pour faciliter la recherche de correspondances de langues francophones. |
| `8197..8214` | **`Test-AudioLooksCommentaryOrDescriptive`** | `$Title, $Disposition` | Identifie les pistes audio de commentaires ou d'audiodescription afin de les exclure du traitement principal. |
| `8217..8318` | **`Select-AudioStream`** | `$AudioStreams, $ForcedLang` | Sélectionne la piste audio optimale à conserver en fonction des préférences de langue et du nombre de canaux. |
| `8631..8657` | **`New-StableAudioTemp`** | `$SourcePath, $AudioStreamIndex, $TempDir, $LogDir, $ProgressDurationSeconds` | Stabilise la piste audio en PCM flottant à 48 kHz dans un conteneur NUT avant une nouvelle mesure loudnorm. |

### 15. Sélection des Sous-Titres & Traitement FFmpeg Progress Audio

> Filtrage et sélection des sous-titres, conversion mov_text vers subrip pour Matroska, et suivi de progression audio en temps réel pour le dashboard.

**10 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `8321..8325` | **`Test-SubtitleLooksCommentary`** | `$Title` | Identifie et écarte les sous-titres de commentaires de réalisateur. |
| `8328..8381` | **`Select-SubtitleStreams`** | `$SubtitleStreams` | Sélectionne les pistes de sous-titres pertinentes selon la politique choisie (Français et Forcés, Forcés seuls, Tous). |
| `8384..8404` | **`ConvertFrom-FFmpegProgressTime`** | `$Key, $Value` | Parse les marqueurs de temps renvoyés par l'interface de progression de FFmpeg. |
| `8406..8414` | **`ConvertFrom-FFmpegSpeedText`** | `$Value` | Convertit le texte de vitesse de FFmpeg (ex: '2.1x') en valeur décimale exploitable. |
| `8416..8421` | **`Add-FFmpegProgressArguments`** | `$ArgumentList` | Ajoute les options de suivi d'avancement à la ligne de commande FFmpeg. |
| `8423..8464` | **`Update-FFmpegAudioProgressState`** | `$Snapshot, $Phase, $Message, $DurationSeconds, $Completed` | Met à jour l'état de progression de l'étape de traitement audio dans le dashboard global. |
| `8466..8592` | **`Invoke-FFmpegCapturedWithAudioProgress`** | `$ArgumentList, $LogDir, $CommandLogFileName, $StdOutFileName, $StdErrFileName, $Phase, $Message, $ProgressDurationSeconds` | Lance l'exécution de FFmpeg pour l'audio en interceptant et affichant l'avancement en temps réel. |
| `8595..8629` | **`Invoke-LoudnormMeasure`** | `$Path, $AudioStreamIndex, $BaseFilter, $AllowFormatRecovery, $LogDir, $ProgressDurationSeconds` | Exécute la passe 1 d'analyse du volume sonore selon la norme EBU R128 via le filtre loudnorm. |
| `8659..8706` | **`New-NormalizedAudioTemp`** | `$SourcePath, $SelectedAudio, $AudioStreamIndex, $AudioFilter, $TempDir, $LogDir, $ProgressDurationSeconds` | Exécute la passe 2 de normalisation audio et encode le flux en Opus haute fidélité. |
| `8708..8736` | **`Test-AbAv1SampleCacheEnabled`** | — | Vérifie si le cache d'échantillons exclusif d'ab-av1 peut être activé sans conflit d'accès concurrent. |

### 16. Construction des Arguments ab-av1 & Validation Encodage

> Génération centralisée de la ligne de commande ab-av1, injection des paramètres SVT/NVENC/GOP et validation technique exhaustive de la vidéo encodée.

**10 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `8741..8919` | **`Get-AbAv1Arguments`** | `$SourcePath, $TargetPath, $VideoFilter, $AbAv1TempDir, $GopPlan, $VmafSamplingPlan, $SvtAutoMaxParallel, $EffectiveMinQuality, $EffectiveMinVmaf, $FinalQuality, $SampleCq` | Construit la commande ab-av1 correspondant au mode retenu, avec les paramètres d’encodeur, de cadence, de filtres, de cache et d’échantillonnage. |
| `9168..9173` | **`Format-CommandLineForDisplay`** | `$Command, $ArgumentList` | Met en forme une ligne de commande complète pour affichage lisible dans les journaux. |
| `9175..9181` | **`Assert-OutputContainerMkv`** | `$Path` | Contrôle que le conteneur final spécifié possède bien l'extension .mkv. |
| `9183..9201` | **`Assert-FrameRatePlanMatchesOutput`** | `$FrameRatePlan, $Probe` | Vérifie que la cadence mesurée correspond au plan de limitation demandé. |
| `9203..9215` | **`Assert-FrameRateAudioSyncDelta`** | `$FrameRatePlan, $IntroducedDeltaSeconds` | Contrôle la dérive audio/vidéo introduite lorsque la limitation de cadence est active. |
| `9217..9560` | **`Assert-EncodedOutputValid`** | `$Path, $AudioExpected, $ExpectedMaxWidth, $ExpectedMaxHeight, $LogDir, $AudioSyncPlan, $ExpectedHdr, $FrameRatePlan` | Vérification post-encodage complète : validité du conteneur, intégrité des flux, respect des dimensions et synchronisation audio/vidéo. |
| `9565..9571` | **`ConvertTo-FFmpegFilterEscapedPath`** | `$Path` | Échappe les caractères sensibles dans un chemin pour son insertion sans ambiguïté dans un filtergraph FFmpeg. |
| `9573..9613` | **`Get-FinalVmafArguments`** | `$SourcePath, $DistortedPath, $SourceFilterGraph, $LogPath` | Construit le graphe FFmpeg/libvmaf de validation finale, avec alignement temporel au plus proche pour SVT et NVENC. |
| `9615..9705` | **`Get-FinalVmafSummaryFromJson`** | `$LogPath, $Threshold` | Lit les scores, le nombre d’images et la moyenne VMAF dans le journal JSON de libvmaf. |
| `9707..9765` | **`Invoke-FinalVmafValidation`** | `$SourcePath, $DistortedPath, $SourceFilterGraph, $LogDir, $Threshold` | Orchestre le calcul VMAF final complet et valide que la vidéo encodée dépasse le seuil de qualité requis. |

### 17. Pipeline d'Encodage Fichier Unique & Staging

> Exécution d'un encodage de bout en bout avec gestion du staging local, publication atomique et gestion des collisions d'arborescence.

**6 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `7096..7144` | **`Get-EncodingSourceFiles`** | `$InputItem, $NormalizedExtensions, $OutputPath, $OutputSuffix, $ProcessSubfolders, $RequestedSubfolderName, $SourcesByFolder` | Inventorie les sources admissibles et conserve leur répartition par dossier pour la protection des rapports, l’analyse du grain et les travaux d’encodage. |
| `9768..10995` | **`Invoke-OneAbAv1Encode`** | `$SourcePath, $TargetPath, $Index, $Total, $LogDir` | Moteur principal d'encodage d'un fichier individuel : préfiltrage, normalisation audio, encodage vidéo, multiplexage et contrôles. |
| `10998..11144` | **`Invoke-OneAbAv1EncodeWithLocalStaging`** | `$SourcePath, $TargetPath, $Index, $Total` | Enveloppe de traitement gérant le cycle complet de staging local (copie locale, encodage sous C:\TMP et publication distante). |
| `11147..11159` | **`Get-OutputForSource`** | `$Source, $InputRoot, $OutputRoot, $Suffix` | Calcule le chemin de fichier de destination pour une source donnée en respectant l'arborescence des dossiers. |
| `11161..11166` | **`Get-WindowsPathComparisonKey`** | `$Path` | Produit une clé canonique normalisée de chemin pour les comparaisons insensibles à la casse sous Windows. |
| `11168..11208` | **`Assert-NoRecursiveOutputCollisions`** | `$Sources, $InputRoot, $OutputRoot, $Suffix` | Vérifie avant traitement qu'aucun conflit de nom de fichier de sortie n'existe dans le lot sélectionné. |

### 18. Réutilisation de la Qualité pour Séries & Mode Multipilote

> Module multipilote adaptatif pour saisons : sélection d'épisodes représentatifs selon la complexité, calcul de consensus, cache JSON v3 et propagation de la qualité.

**31 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `11212..11220` | **`Set-ObjectNoteProperty`** | `$InputObject, $Name, $Value` | Définit ou met à jour une propriété de type NoteProperty sur un objet PowerShell de manière sécurisée. |
| `11222..11230` | **`Get-MedianDouble`** | `$Values` | Calcule la médiane mathématique d'une collection de nombres flottants. |
| `11232..11316` | **`Get-GrainProfileAggregate`** | `$ZoneScores, $SampleCount` | Calcule la moyenne ou médiane agrégée des mesures de grain sur les épisodes d'une même saison. |
| `11318..11328` | **`ConvertTo-SeriesCacheComparableText`** | `$Value` | Nettoie une chaîne de texte pour permettre sa comparaison stricte dans les structures de cache de série. |
| `11330..11405` | **`Get-SeriesVideoBitrateEstimate`** | `$Probe, $VideoStream, $DurationSeconds, $SizeBytes` | Estime le débit vidéo d'un épisode pour détecter d'éventuelles anomalies de complexité. |
| `11407..11430` | **`ConvertTo-SeriesFrameRate`** | `$Value` | Normalise l'expression d'une cadence d'images pour son enregistrement dans le cache de série. |
| `11432..11446` | **`ConvertTo-SeriesCacheCanonicalValue`** | `$Value` | Formate une valeur en représentation canonique pour garantir la cohérence du cache JSON de série. |
| `11448..11451` | **`Get-SeriesQualityKind`** | — | Identifie le type de contrôle de qualité appliqué à la série ('CRF' pour SVT-AV1, 'CQ' pour NVENC). |
| `11453..11570` | **`Get-SeriesQualityCacheIdentity`** | `$SvtAutoMaxParallel, $GroupPath, $GroupJobs` | Construit l’identité du cache de schéma 4 à partir du groupe, des sources, des cibles VMAF et des réglages de traitement. |
| `11572..11589` | **`Test-SeriesQualityCacheMatches`** | `$Cache, $Identity` | Vérifie la validité d'un cache de qualité existant face aux paramètres et fichiers du lot courant. |
| `11591..11597` | **`Get-SeriesQualityCachePath`** | `$TargetPath` | Détermine l'emplacement du fichier de cache JSON pour une série donnée. |
| `11599..11629` | **`Read-SeriesQualityCache`** | `$CachePath, $Identity` | Charge et analyse les données de qualité précédemment enregistrées pour une saison. |
| `11631..11652` | **`Get-SeriesQualityValueFromResult`** | `$Result` | Extrait la valeur de qualité finale retenue (CRF ou CQ) d'un résultat d'encodage. |
| `11654..11704` | **`Save-SeriesQualityCache`** | `$CachePath, $Identity, $GroupPath, $PilotJobs, $PilotResults, $QualityValue, $Consensus` | Sauvegarde dans le cache JSON la décision de qualité stabilisée à partir des épisodes pilotes. |
| `11706..11724` | **`Set-SeriesQualityOverrideOnJob`** | `$Job, $Role, $QualityKind, $QualityValue, $CachePath, $GroupPath, $PilotSource` | Assigne une valeur de qualité fixe prédéterminée sur un travail d'épisode de série. |
| `11726..11744` | **`Add-SeriesMetadataToResult`** | `$Result, $Job` | Injecte toutes les métadonnées relatives aux séries (rôle pilote, consensus, identité cache) dans l'objet résultat. |
| `11746..11758` | **`Test-SeriesVideoBitrateReliable`** | `$EpisodeInfo` | Vérifie si le débit estimé d'un épisode est suffisamment fiable pour orienter la sélection des pilotes. |
| `11760..11779` | **`Update-SeriesPilotResultsMetadata`** | `$PilotJobs, $PilotResults` | Actualise les informations d'un épisode pilote après achèvement de son encodage. |
| `11781..11807` | **`Add-SeriesSyntheticPilotFailure`** | `$Failures, $Source, $Reason, $PilotRole` | Génère un signalement d'échec synthétique lorsque le mécanisme de consensus des pilotes n'aboutit pas. |
| `11809..11894` | **`Get-SeriesEpisodeInfo`** | `$Job` | Collecte l'ensemble des caractéristiques physiques d'un épisode (taille, durée, complexité visuelle). |
| `11896..11960` | **`Test-SeriesPilotExecutionEligible`** | `$Job, $OverwriteEnabled, $ValidateExistingEnabled` | Détermine si un épisode remplit les conditions pour être sélectionné comme pilote de qualité d'une saison. |
| `11962..12138` | **`Select-SeriesQualityPilots`** | `$EligibleInfos, $Strategy, $Count, $MaxCount, $HardPercentile, $ArbitrationPercentile` | Sélectionne intelligemment les épisodes pilotes (le plus complexe, le médian et l'arbitre) pour calibrer la saison. |
| `12016..12019` | **`Get-IndexForPercentile`** | `$P` | Calcule l'index d'un épisode correspondant à un rang de percentile dans la distribution des complexités. |
| `12021..12034` | **`Find-ClosestUnusedIndex`** | `$TargetIndex, $UsedSet` | Recherche l'épisode disponible le plus proche non encore retenu dans le groupe de pilotes. |
| `12140..12371` | **`Resolve-SeriesQualityPilotConsensus`** | `$PilotResults, $ExpectedPilotJobs, $ExpectedCount, $Strategy, $ConsensusTolerance, $AbortSpread, $HasArbitrationAvailable` | Analyse les qualités issues des différents pilotes et détermine si un consensus est établi ou si un arbitrage est requis. |
| `12373..12555` | **`Initialize-SeriesQualityReusePlan`** | `$JobList` | Initialise le plan complet de réutilisation de qualité pour une série télévisée ou saison. |
| `12557..12578` | **`Set-SeriesPendingJobsFromPilot`** | `$JobList, $GroupPath, $QualityValue, $CachePath, $QualityKind, $PilotSource, $Status, $Consensus` | Applique la qualité déterminée par les pilotes à l'ensemble des épisodes restants de la saison. |
| `12580..12600` | **`Clear-SeriesPendingJobsForPilot`** | `$JobList, $GroupPath, $Reason, $Status, $Consensus` | Réinitialise les travaux en attente en cas de désaccord irrésolu entre les pilotes de série. |
| `12602..12619` | **`Register-SeriesQualityPilotResult`** | `$JobList, $PilotJob, $PilotResult, $Results, $Failures, $Identity` | Enregistre le résultat obtenu par un épisode pilote et déclenche l'évaluation du consensus de série. |
| `12621..12889` | **`Invoke-SeriesQualityPilotJobs`** | `$JobList, $PilotJobs, $PilotReusePlan, $Results, $Failures, $Total, $MaxParallel, $ScriptPath` | Orchestre l'encodage prioritaire des seuls épisodes pilotes d'une saison avant de traiter le reste du lot. |
| `12892..12944` | **`Invoke-EncodingJobWithSeriesOverride`** | `$Job, $Index, $Total` | Exécute le traitement d'un épisode individuel en appliquant la qualité dérivée du mécanisme de série. |

### 19. Orchestration Parallèle (Multi-Jobs 2 Slots) & Main

> Boucle d'exécution parallèle multi-processus (Jobs=2), gestion des slots d'affichage dynamiques, allocation des threads SVT et point d'entrée principal du script.

**10 fonctions**

| Lignes | Fonction | Paramètres | Rôle |
|---|---|---|---|
| `12948..12975` | **`Get-SvtLevelOfParallelismPlan`** | `$MaxParallel` | Détermine lp pour SVT-AV1 : en mode Auto, MaxParallel=1 donne lp=0 (automatisme SVT), MaxParallel=2 conserve lp=4. Les réglages manuels/explicites et les exceptions KNLMeansCL/SMDegrain restent prioritaires. |
| `12977..12991` | **`Write-SvtLevelOfParallelismPlan`** | `$Plan` | Affiche et trace le plan de parallélisme SVT retenu pour la session. |
| `12993..12997` | **`Get-ParallelChildSvtLevelOfParallelism`** | `$MaxParallel` | Calcule la valeur de lp à transmettre spécifiquement aux processus enfants. |
| `12999..13003` | **`Write-ParallelChildSvtLevelPlan`** | `$Plan` | Journalise la stratégie de parallélisme configurée pour les sous-processus d'encodage. |
| `13005..13025` | **`Add-DeinterlaceSettingsToChildParameters`** | `$Parameters, $Filter, $Force, $QtgmcPreset, $QtgmcUltra` | Injecte les configurations de désentrelacement (filtre, forçage, preset QTGMC) dans le dictionnaire d'arguments enfants. |
| `13027..13190` | **`Get-ParallelChildParameters`** | `$SourcePath, $TargetPath, $JobTag, $ResultFile, $MaxParallel, $Job, $SampleCacheMaxParallel` | Assemble la collection complète des paramètres nécessaires pour démarrer un travail d'encodage dans un processus enfant indépendant. |
| `13192..13219` | **`New-ParallelChildLauncher`** | `$Parameters, $LauncherPath, $ParamsFilePath` | Crée l'instance de processus PowerShell enfant via ProcessStartInfo avec isolation stricte des arguments. |
| `13221..13245` | **`Save-ParallelConsoleLog`** | `$ConsoleLogPath, $Results` | Sauvegarde la trace d'exécution console consolidée générée par les travaux exécutés en parallèle. |
| `13247..13292` | **`Save-ParallelFailureLog`** | `$Result, $ExitCode, $JobTag, $ConsoleLogPath, $ResultFilePath` | Conserve les traces du processus enfant en échec avant la libération de son emplacement de travail. |
| `13294..13557` | **`Invoke-ParallelBatchEncoding`** | `$JobList, $ScriptPath, $MaxParallel, $ExistingFailureCount` | Orchestrateur multi-processus principal : gestion de deux slots simultanés, suivi des états de progression, capture des résultats et arrêt d'urgence. |
