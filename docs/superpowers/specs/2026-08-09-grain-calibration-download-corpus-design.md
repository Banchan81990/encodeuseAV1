# Calibration du détecteur de grain sur le corpus « a encoder »

Date : 2026-08-09  
Script cible : `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.ps1`  
Corpus : `C:\Users\ben\Downloads\a encoder`

## Objectif

Calibrer la politique de recommandation du détecteur de grain déjà intégré au script cible à partir des films et anime réellement destinés à être encodés. La calibration doit déterminer si les seuils et règles actuels produisent des recommandations suffisamment prudentes, puis proposer uniquement les corrections étayées par le corpus.

La calibration porte sur deux populations indépendantes :

- `C:\Users\ben\Downloads\a encoder\film` correspond à `LiveAction` ;
- `C:\Users\ben\Downloads\a encoder\anim` correspond à `Anime`.

Cette correspondance est une vérité fournie par l'opérateur pour le banc de calibration. Elle n'ajoute aucune détection automatique par chemin ou nom de fichier dans le script de production.

## État de référence

L'inventaire en lecture seule réalisé avant cette spécification a identifié 74 sources admissibles, pour environ 87,42 Gio :

- 9 films Live-action, environ 39,46 Gio ;
- 65 épisodes Anime, environ 47,96 Gio.

Quarante fichiers vidéo supplémentaires, situés dans des répertoires internes `__abav1_job_*`, ont été considérés comme des artefacts de travail et exclus. Ils ne doivent pas être supprimés par la calibration.

Ces nombres constituent une référence, pas une constante de code. Le banc reconstruira un inventaire horodaté au démarrage. Toute différence avec cette référence sera écrite dans le rapport et les dénominateurs utiliseront l'inventaire effectivement retenu.

La politique actuelle repose notamment sur les valeurs heuristiques suivantes :

| Paramètre | Valeur actuelle |
|---|---:|
| `VeryLight` | 2,5 |
| `Light` | 4,5 |
| `Moderate` | 7,0 |
| `Heavy` | 11,0 |
| `LowConfidence` | 0,60 |
| `HighConfidence` | 0,80 |
| `ThresholdMargin` | 0,35 |
| `DominanceRatio` | 1,35 |
| `DominanceDelta` | 1,50 |

Le niveau Live-action très fort possède aussi une garde à `GrainScore >= 14,0`. Ces valeurs ne seront pas modifiées par simple ajustement statistique.

## Périmètre

### Inclus

- mesurer toutes les sources admissibles du corpus avec l'algorithme de production ;
- conserver les résultats par zone et les agrégats par vidéo ;
- produire des distributions distinctes `LiveAction` et `Anime` ;
- sélectionner de manière déterministe les cas à examiner visuellement ;
- produire des planches d'images et, uniquement pour les cas ambigus, de courts extraits comparatifs ;
- consigner une appréciation humaine conservatrice ;
- proposer ou refuser explicitement chaque ajustement de seuil, de dominance ou de niveau de filtre ;
- si un ajustement est validé, le développer en TDD et vérifier le script complet.

### Exclus

- encodage complet d'un film ou d'un épisode ;
- modification, déplacement, renommage ou suppression d'une source ;
- suppression des artefacts `__abav1_job_*` existants ;
- apprentissage automatique ou optimisation opaque ;
- choix des seuils par percentile seul ;
- utilisation de VMAF comme vérité terrain du débruitage ;
- détection automatique Anime/Live-action dans le script de production ;
- mesure de `CompressionScore`, qui reste `$null` ;
- refonte du moteur d'analyse, du multipilote, des jobs, de l'audio, du HDR ou des encodeurs.

## Architecture du banc de calibration

Le banc sera distinct du script de production afin qu'une campagne de calibration ne puisse pas démarrer l'interface interactive, un pilote ou un encodage. Il chargera les fonctions nécessaires depuis le script cible en réutilisant le mécanisme d'extraction AST déjà employé par les tests, sans exécuter le corps principal du script.

Les nouveaux artefacts prévus sont :

- `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.ps1` : orchestrateur PowerShell 7 ;
- `C:\ffmpeg\encodeuse.v3.vapoursynth.multipilot-adaptatif-compteur.GrainCalibration.Tests.ps1` : tests Pester du banc ;
- `C:\ffmpeg\grain-calibration\<horodatage>\` : résultats d'une campagne.

Le répertoire d'une campagne contiendra :

- `inventory.csv` : chaque source retenue ou exclue avec la raison ;
- `profiles.jsonl` : profil neutre complet, y compris les scores de zones ;
- `summary.json` : statistiques séparées par type de contenu ;
- `review-selection.csv` : cas choisis et motif de sélection ;
- `review-notes.csv` : observations humaines structurées ;
- `report.md` : synthèse, limites et recommandations ;
- `logs\` : journaux par source et journal global ;
- `previews\` : planches et éventuels courts extraits de comparaison.

Les résultats ne seront jamais écrits sous `C:\Users\ben\Downloads\a encoder`.

## Inventaire des sources

Le banc utilisera les mêmes extensions vidéo admissibles et les mêmes règles d'exclusion interne que le script de production, notamment `Test-IsAbAv1InternalPath`. Il exclura aussi les sorties identifiables par la convention `_av1` déjà utilisée par le pipeline.

Chaque entrée d'inventaire comprendra au minimum :

- chemin complet ;
- type `LiveAction` ou `Anime` issu du sous-dossier racine ;
- taille ;
- `LastWriteTimeUtc.Ticks` ;
- statut `Included` ou `Excluded` ;
- raison d'exclusion éventuelle.

L'identité de mesure restera compatible avec la clé de cache de production : chemin complet, taille et date de dernière modification UTC. Une source modifiée entre l'inventaire et la mesure sera refusée pour la campagne, puis signalée comme telle.

## Mesure automatique

Chaque source incluse sera soumise une fois à `Measure-SourceGrainProfile`. Le banc ne réimplémentera pas les formules et n'établira pas un second détecteur divergent.

Les données conservées incluront :

- `GrainScore` ;
- `SpatialScore` ;
- `TemporalScore` ;
- `CompressionScore=$null` ;
- `Confidence` ;
- `SampleCount` réellement planifié ;
- `ValidSampleCount` ;
- `MeasurementStatus` ;
- `ZoneScores`, positions et backend utilisé ;
- recommandation actuelle pour le type de contenu connu.

Les invariants de la mesure restent ceux de la spécification de production :

```text
SpatialSigma = PlaneStatsDiff × 255 × sqrt(pi / 2)
TemporalSigma = estimation temporelle / sqrt(2)
ZoneGrainScore = SpatialScore × 0,55 + TemporalScore × 0,45
GrainScore = médiane des ZoneGrainScore
Coverage = ValidSampleCount / SampleCount
Quantity = min(1, ValidSampleCount / 5)
MAD et Consistency = calculés sur la distribution des ZoneGrainScore
```

La conversion spatiale reste une estimation sigma fondée sur l'hypothèse d'un résidu approximativement gaussien centré. La division temporelle par `sqrt(2)` reste un estimateur heuristique supposant des composantes successives approximativement indépendantes.

Le repli NVRTC vers CPU rejouera la zone complète. Si les deux backends échouent, la zone sera invalide et l'erreur exacte sera journalisée.

## Tolérance aux erreurs et couverture

Une erreur sur une source n'arrêtera pas le corpus. Le banc distinguera au minimum :

- chemin ou source devenu indisponible ;
- échec de lecture ou de sondage ;
- échec VapourSynth ou plugin source ;
- échec NVRTC suivi d'un succès CPU ;
- échec des deux backends ;
- profil absent, partiel ou non conforme.

Le rapport indiquera, pour chaque corpus :

- nombre inventorié ;
- nombre inclus ;
- mesures `Success`, `Partial` et `Failed` ;
- couverture par sources ;
- couverture par zones.

Une proposition de recalibrage est recevable seulement si toutes les sources sélectionnées pour revue possèdent des images exploitables et si la campagne couvre au moins 90 % des sources incluses dans le corpus concerné. Sous ce seuil, le rapport pourra décrire les observations, mais les valeurs de production resteront inchangées.

## Analyse statistique

Les deux corpus seront analysés séparément. Pour chaque métrique principale, le rapport contiendra le minimum, les quartiles, la médiane, le maximum, le MAD et les percentiles 10, 25, 50, 75 et 90.

Les percentiles servent à décrire la population et à sélectionner les cas de revue. Ils ne constituent pas une vérité terrain et ne déterminent jamais seuls une frontière de filtrage.

Le rapport inclura également :

- le nombre de sources dans chaque classe actuelle ;
- la distance de chaque source au seuil le plus proche ;
- les cas de dominance spatiale et temporelle ;
- les sources de faible confiance ;
- les recommandations actuelles par filtre et niveau.

## Sélection de la revue visuelle

Pour le corpus Live-action actuellement limité à neuf films, les neuf sources seront examinées.

Pour le corpus Anime, la sélection principale comportera au maximum douze sources uniques :

1. la source de `GrainScore` minimal ;
2. la source de `GrainScore` maximal ;
3. la source immédiatement sous et immédiatement au-dessus de chacun des seuils 2,5, 4,5, 7,0 et 11,0, lorsqu'elles existent ;
4. les places restantes seront attribuées aux plus faibles `Consistency`, puis aux cas les plus proches d'une frontière de dominance.

Une source ne sera comptée qu'une fois même si elle satisfait plusieurs critères. Si moins de douze sources distinctes couvrent ces critères, la sélection restera plus petite ; aucun remplissage aléatoire ne sera effectué.

Les planches utiliseront les zones réellement planifiées par le détecteur. Elles montreront des images en taille native ou des recadrages 1:1 explicitement repérés, afin de ne pas masquer le grain par une réduction d'échelle.

## Appréciation humaine

Chaque source examinée recevra des observations structurées sur :

- grain ou bruit visible ;
- persistance temporelle ;
- aplats et gradients ;
- contours et détails fins ;
- macroblocs ou ringing visibles, consignés sans alimenter `CompressionScore` ;
- risque de lissage, cire, traînée ou disparition de texture ;
- recommandation conservative acceptable.

La recommandation humaine utilisera l'une des catégories suivantes :

- `None` ;
- `hqdn3d léger` ;
- `SMDegrain modéré` ;
- `Indeterminate`.

`Indeterminate` n'est jamais interprété comme une autorisation d'augmenter la force du filtre. KNLMeansCL et les profils SMDegrain forts peuvent être conservés dans la politique existante, mais ils ne seront renforcés par cette campagne que si des preuves visuelles spécifiques et répétées le justifient.

## Courts extraits comparatifs

Les extraits ne seront générés que pour les cas ambigus, proches d'une frontière susceptible de changer, ou présentant un désaccord entre recommandation automatique et appréciation sur image fixe.

La limite est de six sources par corpus. Pour chaque source retenue, le banc préparera une courte séquence autour d'une zone représentative avec :

- référence sans filtre ;
- filtre recommandé actuellement ;
- filtre candidat uniquement s'il diffère.

La durée, le format sans perte et l'espace estimé seront consignés avant génération. Le banc vérifiera l'espace libre et la disponibilité des filtres requis. Aucun extrait ne sera généré si l'estimation ne laisse pas une marge de sécurité suffisante. Les extraits seront stockés hors du corpus source et ne remplaceront aucun fichier existant.

## Règles de décision pour une correction

Une valeur de production ne peut changer que si les quatre conditions suivantes sont réunies :

1. au moins trois sources examinées indiquent la même erreur systématique ou, pour le petit corpus Live-action, au moins deux sources sans cas contradictoire grave ;
2. les extraits temporels confirment le bénéfice quand le changement concerne SMDegrain, `tr` ou une dominance temporelle ;
3. le changement ne rend pas la politique Anime plus agressive que la politique Live-action à preuve comparable ;
4. l'opérateur valide la proposition documentée avant modification du script.

Un seuil candidat sera choisi dans une zone de séparation observée entre recommandations humaines, puis arrondi au quart de point. En cas de chevauchement des distributions ou d'exemples contradictoires, le seuil actuel sera conservé et l'incertitude documentée.

Les paramètres `VeryLight`, `Light`, `Moderate`, `Heavy`, les seuils de confiance, la marge et les règles de dominance seront évalués séparément. L'absence de preuve pour l'un d'eux signifie explicitement « valeur inchangée ».

La séparation des corpus autorise, si les observations l'exigent, deux ensembles de seuils internes `LiveAction` et `Anime`. Elle n'impose pas leur divergence : des valeurs communes seront conservées lorsqu'elles restent valides pour les deux corpus.

## Politique conservative inchangée par défaut

Avant preuve contraire :

- `CompressionScore` reste `$null` et sans influence ;
- une confiance faible interdit KNLMeansCL et SMDegrain automatiques ;
- un score proche d'un seuil utilise la branche prudente ;
- Anime ne reçoit jamais automatiquement `thSAD=400`, `thSAD=500` ou `tr=3` ;
- `SmDegrainAutoTune='Off'` reste imposé lorsque Auto fournit explicitement `thSAD` et `tr` ;
- l'analyse s'exécute une seule fois à la racine, avant pilotes et jobs ;
- aucun job enfant ne relance la mesure ;
- tout échec de calibration reste non fatal pour l'utilisation normale du script.

## Déroulement TDD en cas de modification

Après approbation du rapport et avant toute implémentation :

1. créer une nouvelle sauvegarde horodatée du script de production ;
2. écrire des tests Pester qui expriment les nouvelles frontières et les faire échouer pour la raison attendue ;
3. appliquer la correction minimale à `Resolve-GrainRecommendation` ou à ses données de politique ;
4. conserver toutes les branches non concernées ;
5. exécuter les tests ciblés puis la suite de régression complète ;
6. relancer le banc sur les profils enregistrés pour comparer les recommandations avant et après, sans redécoder les vidéos si les identités de source concordent ;
7. refaire les courts extraits concernés si le filtre candidat a changé.

La sauvegarde doit précéder la création ou la modification de tout fichier d'implémentation de ce jalon. La présente spécification n'est pas un fichier d'implémentation.

## Vérifications obligatoires

Le jalon ne pourra être déclaré terminé qu'après les contrôles suivants :

- PowerShell 7 et `Set-StrictMode -Version Latest` ;
- parseur PowerShell sans erreur ;
- Pester du banc de calibration au vert ;
- Pester de l'analyse de grain au vert ;
- absence de fonctions AST dupliquées ;
- PSScriptAnalyzer sans diagnostic de niveau `Error` ;
- contrôle des chemins et collisions de fichiers ;
- vérification de FFmpeg, FFprobe, VapourSynth et plugins réellement nécessaires ;
- vérification de l'espace libre avant les extraits ;
- journalisation des commandes externes, codes de sortie, StdOut et StdErr utiles ;
- campagne complète avec bilan de couverture ;
- comparaison documentée avant/après si une politique change ;
- absence d'encodage complet et de mutation du corpus source.

## Critères de réussite

La calibration est réussie si :

1. toutes les sources admissibles sont inventoriées et leur traitement est traçable ;
2. les distributions Live-action et Anime sont séparées ;
3. les cas proches des frontières et les extrêmes ont été examinés ;
4. toute proposition de changement possède des preuves statistiques et visuelles concordantes ;
5. chaque valeur non justifiée reste inchangée ;
6. les tests et contrôles statiques restent entièrement valides ;
7. aucun fichier source ni artefact interne préexistant n'a été modifié ou supprimé ;
8. le rapport permet à l'opérateur d'accepter ou de refuser chaque correction indépendamment.

## Livrable de décision

Le rapport final présentera, séparément pour `LiveAction` et `Anime` :

- inventaire et couverture ;
- distributions de scores ;
- sources examinées et observations ;
- résultats des extraits comparatifs ;
- comportement actuel ;
- paramètres proposés avec justification ;
- paramètres explicitement conservés ;
- limites de la campagne ;
- résultat des tests et contrôles ;
- diff synthétique si le script a été modifié.

Une campagne peut donc conclure valablement qu'aucune modification des seuils n'est justifiée.
