# Conservation de la chronologie VFR dans Waifu2x/QTGMC

Date : 18 août 2026

## Objectif

Corriger le décalage audio/vidéo de `hack - S02E09 - Le Chevalier solitaire.mp4` sans refaire l'upscale ni réencoder la vidéo, puis empêcher `waifu2x-qtgmc-nvidia.ps1` de publier à nouveau une source progressive VFR avec une chronologie vidéo aplatie en CFR.

## Cause confirmée

La source et la sortie contiennent chacune `34 365` images et `60 950` paquets audio. L'audio de sortie est une copie fidèle : ses PTS diffèrent de la source de moins de `0,5 ms`.

Le réassemblage actuel lit les images IA avec `-framerate 24.281524`. Cette cadence moyenne conserve le début et la fin, mais remplace les PTS variables de la source par une grille constante. Pour S02E09, le PTS de la même image diffère alors de la source entre `-1 719,867 ms` et `+3 996,300 ms`. Le validateur actuel accepte cette sortie parce qu'il contrôle le nombre d'images, la cadence moyenne, l'offset initial et la durée audio, sans comparer la chronologie vidéo locale.

## Solution retenue

Utiliser MKVToolNix `mkvmerge`, installé sous `C:\Program Files\MKVToolNix\mkvmerge.exe`, pour appliquer à la piste vidéo encodée les PTS de présentation originaux. MKVToolNix v100.0 choisissant ensuite automatiquement une durée par défaut de piste qui ne reflète pas la cadence moyenne, `mkvpropedit.exe` rétablit uniquement l'en-tête `default-duration` calculé depuis la cadence attendue. Ces opérations ne réencodent ni le flux HEVC, ni l'audio AAC, ni les sous-titres.

La correction s'applique uniquement lorsque les images IA correspondent une pour une à la vidéo source, c'est-à-dire pour `CadenceAction=off`. Les chemins IVTC, bob et QTGMC restent en CFR et ne reçoivent pas les timestamps de la source.

## Composants

### Profil de chronologie vidéo

`Get-AvSyncProfile` collecte également les PTS des paquets vidéo, les trie dans l'ordre de présentation et les normalise par rapport au premier PTS. Le résultat expose la chronologie complète en secondes.

Une chronologie est valide si :

- son nombre d'éléments correspond au nombre de paquets vidéo ;
- chaque valeur est numérique et finie ;
- les valeurs sont monotones ;
- les éventuels PTS identiques sont rendus strictement croissants par un incrément minimal de `1 ms`, compatible avec la résolution Matroska, sans réordonner ni supprimer d'image.

### Fichier de timestamps MKVToolNix

Un helper écrit un fichier de timestamps v2 : en-tête `# timestamp format v2`, puis un timestamp en millisecondes par image, en culture invariante. Le fichier est créé dans le répertoire des journaux avec un nom unique et reste associé au contexte d'encodage jusqu'à la fin de la validation.

### Réassemblage et retiming

FFmpeg conserve son encodage NVENC actuel. Après la création réussie du fichier `.partial` et avant la validation/publication :

1. si `CadenceAction=off`, `mkvmerge` remuxe le candidat vers un second fichier partiel en appliquant `--timestamps 0:<fichier>` à la piste vidéo ;
2. `mkvpropedit` fixe `default-duration` sur la durée moyenne attendue, en nanosecondes, sans modifier les paquets ;
3. les codes de sortie, stdout et stderr des deux outils sont capturés et journalisés ;
4. le candidat FFmpeg n'est remplacé par le candidat retimé qu'après succès des deux outils et présence d'un fichier non vide ;
5. en cas d'échec, aucune sortie finale n'est publiée et les deux candidats diagnostiques sont conservés.

L'absence de `mkvmerge` ou de `mkvpropedit` est bloquante au préflight, car la publication correcte des sources progressives VFR en dépend.

### Validation avant publication

`Test-AvSyncOutput` conserve tous ses contrôles existants et ajoute, pour `CadenceAction=off`, une comparaison image par image entre la chronologie vidéo normalisée source et sortie.

La publication est refusée si :

- les longueurs diffèrent ;
- un PTS est absent, invalide ou non monotone ;
- l'écart local absolu dépasse `5 ms` pour une image ;
- les contrôles existants de paquets, cadence moyenne, audio ou offsets échouent.

Le journal rapporte l'écart local maximal et l'index de l'image concernée.

## Réparation de S02E09 déjà publié

La réparation utilise la même chronologie et le même helper de retiming :

1. générer les timestamps à partir de la source S02E09 ;
2. remuxer la sortie actuelle vers un candidat distinct ;
3. vérifier `34 365` images, `60 950` paquets audio, les codecs attendus, les offsets audio, la durée et un écart vidéo local maximal inférieur ou égal à `5 ms` ;
4. renommer la sortie actuelle en sauvegarde horodatée `.avsync-original.<timestamp>.mkv` ;
5. publier atomiquement le candidat corrigé sous le nom original.

La sauvegarde originale reste conservée pour retour arrière. Aucun upscale et aucun encodage vidéo ne sont relancés.

## Gestion des processus et erreurs

- Aucune modification du script ni réparation du fichier ne commence tant qu'un processus FFmpeg, NCNN ou Waifu2x conflictuel est actif.
- Le RealCUGAN S02E12 actuellement orphelin est laissé intact jusqu'à sa fin.
- Les arguments natifs sont transmis avec `ProcessStartInfo.ArgumentList` ; stdout, stderr et code de sortie sont capturés séparément.
- Les chemins contenant `[tvdbid-...]` restent traités littéralement.
- Les fichiers temporaires ne sont supprimés qu'après publication validée ; les preuves d'un échec restent disponibles.

## Tests et validation

Le cycle RED vers GREEN doit couvrir :

- une source et une sortie de même durée globale dont la chronologie locale diverge de plusieurs secondes : le validateur doit la rejeter ;
- une chronologie retimée à moins de `5 ms` : le validateur doit l'accepter ;
- le rendu exact d'un fichier timestamps v2, y compris un doublon de PTS normalisé sans perte d'image ;
- un échec `mkvmerge` non nul : aucune publication ;
- un échec `mkvpropedit` non nul : aucune publication et candidat diagnostique conservé ;
- IVTC et QTGMC : aucun retiming source appliqué ;
- le maintien du nombre de paquets audio et vidéo.

La validation finale comprend la suite de régression complète, le parseur PowerShell 7, PSScriptAnalyzer, un smoke remux court et la réparation réelle de S02E09. Le fichier réparé est sondé intégralement par FFprobe et comparé image par image à la source.

## Réglages inchangés

Le correctif ne modifie pas QTGMC, RealCUGAN, RealESRGAN, le modèle IA, CUDA, NVENC, le codec, la qualité, le format des images, le parallélisme, le redimensionnement, l'audio ni les sous-titres.
