# Contexte de suivi — waifu2x-qtgmc-nvidia.ps1

Dernière mise à jour : 4 octobre 2026

## Référence principale

- Script actif : `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1`
- Ancien emplacement : `C:\waifu2x-qtgmc-nvidia.ps1` — déplacé, ne plus utiliser.
- SHA-256 validé : `E4EB6EB3BEF050F657EABF5F4E425CCDBC2735D0477B1A4D2025855A94E8D841`
- Tests de régression : `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1`
- Sauvegardes : `C:\ffmpeg\backups`

Toute intervention future doit considérer le script sous `C:\ffmpeg` comme l’unique source active.

## Turbo par défaut — 4 octobre 2026

- Demande explicite après benchmark : utiliser Omni-TurboV1.5-W2xEX comme choix par défaut.
- Paramètre EsrganModel initialisé sur Turbo ; menu x2 et HQ x1 : Entrée sélectionne le choix 5, avec la mention recommandé.
- Small reste disponible au choix 2. Le profil 1x fast, le menu x3/x4 et la migration du modèle historique restent inchangés.
- Les 96 fonctions du pipeline sont identiques à la sauvegarde. La modification de production se limite au défaut du paramètre, au menu et à son aide.
- Deux tests existants actualisés : défaut du paramètre et choix vide du menu avec vérification du modèle transmis au moteur.
- Validation : 64 PASS, 0 FAIL, code retour 0 ; parseur PowerShell 7 sans erreur pour le script et les tests. Aucun nouvel upscale ni encodage complet lancé pour ce changement.
- Sauvegardes horodatées vérifiées : C:\TMP\Codex\Waifu2xQtgmc\backup\20261004-205847
- Logs de validation : C:\TMP\Codex\Waifu2xQtgmc\default-turbo-20261004-205847
- SHA-256 script : E4EB6EB3BEF050F657EABF5F4E425CCDBC2735D0477B1A4D2025855A94E8D841
- SHA-256 tests : F86C37C26BF557270C70C04B05CDD77CF4CFD15A111453537F71066A35150950
- Rapport du benchmark préalable : C:\TMP\Codex\Waifu2xQtgmc\benchmark-20261004-203750\rapport-benchmark.md

## Améliorations approuvées le 4 octobre 2026 — modèles et menu RealESRGAN

Demande : mettre en œuvre les points 1 et 2 de l'audit après la mise à jour Waifu2x-Extension-GUI v3.142.01.

### Correctif minimal

- Ajout de `Get-AiModelFilePairInfo` : contrôle de présence, type fichier et taille strictement positive pour le `.param` et le `.bin` correspondant ; erreur précise contenant le chemin en cas d'échec, y compris lors de la lecture.
- Contrôle commun aux trois moteurs dans le preflight. Les modèles RealESRGAN à suffixe `-xN`, les poids Waifu2x x1/x2 réutilisés en x4 et les combinaisons RealCUGAN existantes restent pris en charge. Les chemins sont traités littéralement dans la zone modifiée.
- Journalisation des SHA-256 des fichiers de modèle et de l'exécutable IA pour identifier les composants utilisés après une mise à jour.
- Menu RealESRGAN pour cible x2 ou profil HQ x1 : `[5] Omni-Turbo v1.5 x2` et `[6] AnimeVideo-Mini v1.8 x2`. Le choix par défaut reste `[2] Omni-Small v2`.
- Les 95 fonctions existantes sont identiques à la sauvegarde, fins de ligne comprises. L'extraction, QTGMC, VFR, CUDA, NVENC, la politique de purge, les formats et le parallélisme ne changent pas.

### Tests et preuves

- Baseline avant correction : 56 PASS, 1 FAIL. Le test de version attendait une ancienne version installée fixe (`v3.139.01`) ; il vérifie maintenant des fichiers de version fixture et reste indépendant des mises à jour.
- RED du contrôle modèle : le vrai bloc preflight acceptait un poids `.bin` absent et un `.param` vide. GREEN : paires complètes acceptées ; fichiers absents, vides ou remplacés par un dossier refusés, y compris sur des chemins contenant des crochets.
- RED du menu : les choix 5/6 n'étaient pas disponibles. GREEN : exécution du vrai menu, résolution des échelles puis capture des arguments produits par `Start-AIUpscale` avec seul le lancement NCNN remplacé dans la fixture ; modèles attendus et `-s 2` confirmés.
- Suite complète : 64 PASS, 0 FAIL, code retour 0. Parseur PowerShell 7 sans erreur pour le script et les tests.
- Contrôle en lecture seule des vraies paires installées : Omni-Small v2, Omni-Turbo v1.5, AnimeVideo-Mini v1.8, RealCUGAN models-se conservatif x2 et Waifu2x cunet noise1 x2 ; fichiers présents, non vides et SHA-256 calculés.
- Aucun traitement NCNN, benchmark GPU ou encodage complet lancé. La suite existante conserve son témoin FFmpeg CPU de 48 images vers le muxer null. Aucun gain de vitesse ni de qualité visuelle n'est annoncé comme mesuré.
- Preuves : `C:/TMP/Codex/Waifu2xQtgmc/update-models-20261004-200811/logs`.
- Sauvegardes du script, des tests et du contexte : `C:/TMP/Codex/Waifu2xQtgmc/backup/20261004-200811`, SHA-256 comparés aux sources avant modification.

SHA-256 final du script : `3C5C8E10E68E3BACD29BA07B5BD6D700BEC7B87A85300997ABB2718343BCF779`

SHA-256 final des tests : `0299A9DBB154A7B3F6B0BEB84CA03D8916090E12488C22528DF825D27A5DC054`

## Correctif appliqué le 8 septembre 2026 — faux refus TIMING sur Hamtaro progressif

### Cause confirmée

- Le journal Hamtaro du 8 septembre à 20:24:30 refuse S01E01 après extraction et upscale exacts de `30 882` images : `30 882 / 25 = 1 235,28 s`, contre une durée du conteneur de `1 236,530363 s`, soit un écart supérieur au seuil de `1 s`.
- FFprobe confirme `30 882` images/paquets vidéo, une durée vidéo de `1 235,92 s`, une cadence moyenne de `386025/15449` (`24,987054178 fps`) et une piste audio plus longue (`1 236,530363 s`, `26 520` paquets).
- Les PTS source s'écartent localement jusqu'à `640 ms` d'une grille CFR de 25 fps. Le contrôle comparait la durée CFR temporaire à celle du conteneur, alors que `Complete-Reassemble` restaure déjà les PTS source pour `CadenceAction=off`.

### Correction minimale

- Seul le bloc de contrôle avant réassemblage a changé : pour `off`, il exige un profil A/V valide et l'égalité exacte entre images IA, paquets vidéo source et PTS source. Le journal explique que la chronologie sera restaurée au remux puis vérifiée avant publication.
- Le contrôle de durée CFR et son seuil restent identiques pour `bob` et `ivtc`. Les réglages IA, extraction, cadence retenue, QTGMC, CUDA, NVENC, audio, remux et parallélisme sont inchangés.
- Les contrôles existants du remux et de la synchronisation finale image par image restent obligatoires. Un nombre d'images ou de PTS incohérent reste bloquant.

### Sauvegardes contrôlées

- Script : `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260908_202951_576_progressive_timing`.
- Tests : `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260908_202951_576_progressive_timing`.
- Contexte : `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260908_202951_576_progressive_timing`.
- Chaque SHA-256 de sauvegarde est identique à sa source avant modification ; valeurs dans `C:\ffmpeg\logs\waifu-timing-20260908_202951_576\backups.json`.

### Vérifications et limites

- RED confirmé : l'ancien bloc refuse Hamtaro complet et accepte une image manquante dans une séquence de 100 s. GREEN : `57/57` tests réussis, dont trois nouveaux tests comportementaux exécutant le bloc réel.
- PowerShell `7.6.5` : zéro erreur de parseur ; PSScriptAnalyzer `1.25.0` : zéro erreur sur script et tests.
- Témoins réels S01E01/S01E02/S01E04 : `30 882`, `27 034`, `27 033` paquets/PTS vidéo ; contrôle corrigé accepté sur les trois sources.
- Remux témoin S01E01 avec MKVToolNix `101.0`, sans réencodage : `30 882` paquets H.264 et `26 520` paquets AAC conservés ; validation A/V réussie ; écart vidéo local maximal `0 ms`.
- Aucun upscale, encodage NVENC complet, arrêt de processus ou nettoyage de cache réel n'a été effectué. Le témoin remuxé reste dans le dossier de preuves, sans publication dans les sorties utilisateur. Le processus RealESRGAN encore présent lors de l'audit et les travaux Encodeuse V5 ont été préservés.
- Le correctif est préparé à part puis installé sur disque ; un processus ayant déjà chargé l'ancien script conserve son ancien comportement jusqu'au prochain lancement.
- Preuves : `C:\ffmpeg\logs\waifu-timing-20260908_202951_576` (`red.txt`, `regression-green.log`, `hamtaro-profiles.json`, `remux-validation.json`, captures natives séparées).
- SHA-256 final du script : `D867FFC0C0BDA0D61520157A0D63634C555E9D58F73DCCAF10879D8A24CDC9C4`.
- SHA-256 final des tests : `C5C5F97D8E424A16E4CCA2D9E3F6DF174F99A267E222068167ACC5C3E52411BB`.

## Correctif appliqué le 18 août 2026 — chronologie VFR et décalage A/V de S02E09

### Cause confirmée

- La source `hack - S02E09 - Le Chevalier solitaire.mp4` et la sortie publiée contenaient toutes deux `34 365` paquets vidéo et `60 950` paquets audio. L'audio copié était cohérent ; le défaut provenait de la vidéo.
- La source progressive est VFR : `avg_frame_rate=21478125/884546` (environ `24,281524 fps`) alors que ses PTS ne suivent pas une grille constante. Le réassemblage lisait les images IA avec `-framerate 24.281524`, ce qui aplatissait cette chronologie en CFR.
- L'écart du PTS de la même image entre source et ancienne sortie variait de `-1 719,867 ms` à `+3 996,300 ms`, malgré des nombres de paquets, un début, une durée globale et une cadence moyenne compatibles.
- `Test-AvSyncOutput` vérifiait les comptes, la cadence moyenne et la chronologie audio, mais pas la chronologie vidéo locale image par image. Il pouvait donc publier cette dérive.

### Correction du pipeline

- `Get-AvSyncProfile` capture désormais séparément stdout/stderr pour les paquets vidéo, trie les PTS dans l'ordre de présentation, les normalise au premier PTS, conserve les doublons par incréments stricts de `1 ms` et expose `VideoTimelineSeconds`, `VideoCodec` et les codecs audio.
- Pour `CadenceAction=off` uniquement, `Complete-Reassemble` écrit un fichier Matroska timestamps v2 et remuxe le candidat FFmpeg avec `mkvmerge`. Les chemins `ivtc` et `bob`/QTGMC restent sur leur cadence CFR planifiée et ne reçoivent aucun timestamp source.
- MKVToolNix v100.0 choisit `default-duration=42000000 ns` après l'application des timestamps v2, même avec l'option `--default-duration`. `mkvpropedit` corrige donc ensuite cet en-tête à la durée issue de la cadence moyenne attendue (`41 183 576 ns` pour S02E09). Un témoin réel a confirmé que le SHA-256 des `34 365` PTS restait identique avant/après cette édition d'en-tête.
- `Test-AvSyncOutput` compare la chronologie vidéo source/sortie image par image pour `CadenceAction=off` et refuse la publication au-delà de `5 ms`. Le journal expose l'écart maximal et son index.
- Tout échec ou code non nul de `mkvmerge` ou `mkvpropedit`, candidat absent/vide, compte divergent ou chronologie invalide bloque la publication. Les candidats et timestamps d'échec sont conservés pour diagnostic.
- Le préflight exige maintenant `C:\Program Files\MKVToolNix\mkvmerge.exe` et `mkvpropedit.exe`, capture leurs versions et sépare stdout/stderr.
- Aucun réglage QTGMC, RealCUGAN, RealESRGAN, Waifu2x, CUDA, NVENC, codec, qualité, redimensionnement, frame, débruitage ou parallélisme n'a été modifié.

### Réparation de S02E09 sans réencodage

- Sortie réparée : `C:\Users\ben\Downloads\renomme\hack (2002) [tvdbid-79099]\Season 02\_waifu2x_realcugan_2x\hack - S02E09 - Le Chevalier solitaire.mkv`.
- Sauvegarde conservée de l'ancienne sortie : `C:\Users\ben\Downloads\renomme\hack (2002) [tvdbid-79099]\Season 02\_waifu2x_realcugan_2x\hack - S02E09 - Le Chevalier solitaire.avsync-original.20260818_224136_561.mkv`.
- Le remux validé a été publié sous le nom d'origine seulement après une première validation complète, puis sondé et comparé une seconde fois après publication.
- Résultat : `34 365` paquets vidéo HEVC, `60 950` paquets audio AAC, `avg_frame_rate=r_frame_rate=8280/341`, écart vidéo local maximal `0,500 ms` à l'image `13 710`.
- Contrôle FFprobe indépendant du code du script : `34 365/34 365` PTS vidéo, `60 950/60 950` paquets audio, écart PTS audio maximal `2,039 ms`. La validation intégrée des offsets et de l'étendue temporelle audio a également réussi.
- SHA-256 de la sortie réparée : `3B52C30A1B8738DA624B7CF86504F649CC0875357D177AD099B20E6B0DC2B9D4`.
- SHA-256 de la sauvegarde originale : `01B88BA5EF26BE55B69913B547466ED70ED2CB1E1FF89A1E5E8F71A74B27920C`, identique à l'ancienne sortie avant permutation.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260818_220810_285_vfr_avsync` — SHA-256 `81D2F2B2B47AEEAB243B7CB67C53DE456F1557660000933AD94A7D7A2A62B0C7`.
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260818_220810_285_vfr_avsync` — SHA-256 `68F30A716228B992F288C02A1543D288DAE3CE822349632297B72EDE74FE243E`.
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260818_220810_285_vfr_avsync` — SHA-256 `49D0EF771C51557D0D3980436F673A4359658E0A82217C739327533E50A0892F`.
- Chaque sauvegarde a été relue après copie et possédait le même SHA-256 que sa source avant modification.

### Vérifications et limites

- Baseline : `43/43` tests réussis avant modification.
- Cycles RED confirmés séparément pour la chronologie vidéo, le rendu timestamps v2, la frontière `mkvmerge`, le routage `CadenceAction`, la syntaxe locale sans séparateur `--` et l'édition fail-closed de `default-duration`.
- Suite finale : `54/54` tests de régression réussis. Parseur PowerShell 7 : zéro erreur sur le script, les tests et le runner de réparation. PSScriptAnalyzer `1.25.0` : zéro erreur.
- Aucun upscale IA ni encodage vidéo complet n'a été lancé. La réparation réelle est un remux des flux existants suivi d'une édition d'en-tête Matroska.
- Le cache RealCUGAN S02E12 incomplet et tous les autres caches/partiels hors de cette réparation ont été préservés.
- Conception : `C:\ffmpeg\docs\superpowers\specs\2026-08-18-waifu2x-vfr-av-sync-design.md`.
- Plan : `C:\ffmpeg\docs\superpowers\plans\2026-08-18-waifu2x-vfr-av-sync-implementation.md`.
- Journal et preuve JSON : `C:\ffmpeg\logs\avsync-vfr-20260818_220810_285`.

SHA-256 final du script :

`7A65FB59CBF51B671860D57525B52D6A6C1050D75B7FFF845487A11EF5C68B39`

SHA-256 final des tests :

`993B0AA7CC127FE75F08F3194FF968D0882DD8E27FF184B99575938CBBFEDFD4`

## Réparation appliquée le 19 août 2026 — autres sorties VFR de `.hack` saison 02

### Périmètre et diagnostic

- Le dossier source contient `12` épisodes et le dossier `_waifu2x_realcugan_2x` contenait `8` sorties principales terminées au moment de l'audit.
- Une comparaison FFprobe image par image a confirmé la chronologie VFR aplatie sur `7` sorties : S02E01, S02E04, S02E05, S02E06, S02E07, S02E08 et S02E11. Leur dérive locale maximale allait de `4 201,633 ms` à `5 105,333 ms` malgré des nombres de paquets vidéo et audio identiques aux sources.
- S02E09, déjà réparé le 18 août, est resté conforme à `0,500 ms` et n'a pas été remuxé une seconde fois.
- S02E02, S02E03, S02E10 et S02E12 ne possédaient pas de sortie principale dans ce dossier ; aucun fichier incomplet, cache ou traitement associé n'a été modifié.

### Réparation sans réencodage

- Les `7` sorties défectueuses ont été traitées séquentiellement avec les fonctions validées du script actif : timestamps v2 issus de la source, remux `mkvmerge`, correction de `default-duration` avec `mkvpropedit`, validation complète avant publication, permutation atomique, puis seconde validation après publication.
- Chaque ancienne sortie a été déplacée vers une sauvegarde voisine nommée `.avsync-original.<horodatage>.mkv`. Son SHA-256 a été comparé au SHA-256 relevé pendant l'audit avant que le lot continue.
- Aucun flux vidéo ou audio n'a été réencodé. Les codecs HEVC/AAC et les nombres de paquets ont été conservés.

| Épisode | Paquets vidéo | Paquets audio | Écart avant | Écart après | SHA-256 publié |
|---|---:|---:|---:|---:|---|
| S02E01 | 34 359 | 60 964 | 4 912,000 ms | 0,333 ms | `0E62BB710CF131B97DA7259371BD4C85C1D0214BC42BD07331C1D8F727DD71DF` |
| S02E04 | 34 302 | 60 964 | 4 393,333 ms | 0,333 ms | `3DF7C0FFF5F086C31E14D37B8DB9664F0CC00A6CD7A868E6B8AEFCF6F4128271` |
| S02E05 | 34 265 | 60 963 | 4 271,667 ms | 0,333 ms | `43D76A15FFE7323DC6891446B69E168462B5DB3123866BC18629A780191B97E6` |
| S02E06 | 34 206 | 60 942 | 4 351,000 ms | 0,333 ms | `0590245E7E92BEB282430503074C0685FFBD023C9C97B9D8DDC74B3C8A37449E` |
| S02E07 | 34 259 | 60 957 | 4 206,000 ms | 0,333 ms | `DF5D8499E4842A53BCF7C9876BF9513CE4CB73632396B7EDA6288A0C84166CC7` |
| S02E08 | 34 230 | 60 952 | 4 201,633 ms | 0,500 ms | `C285CF6CD5E3929BBB1601F5C2B9FDC7DA407297489D77E19336ECB674A14D39` |
| S02E11 | 34 292 | 60 946 | 5 105,333 ms | 0,333 ms | `37BD041F7B92A8696E5BD2A53F8D322F841A6B810D8D50F6A0DD9CA39A6B31FA` |

### Sauvegardes de maintenance

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260819_080155_598_batch_vfr` — SHA-256 `7A65FB59CBF51B671860D57525B52D6A6C1050D75B7FFF845487A11EF5C68B39`.
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260819_080155_598_batch_vfr` — SHA-256 `993B0AA7CC127FE75F08F3194FF968D0882DD8E27FF184B99575938CBBFEDFD4`.
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260819_080155_598_batch_vfr` — SHA-256 `23F6A06D4646EB5A4DAB93159718BE85E5DC18F4E4C315BD4AD50DA7B2BB93B6`.
- Les trois copies ont été relues après création et leur SHA-256 était identique à leur source avant le lot.

### Preuves et limites

- Audit RED avant réparation : `8` sorties sondées, `7` classées `FlattenedVfrTimeline`, S02E09 classé `TimelineValid`.
- Lot correctif : code retour `0`, statut `Completed`, `7/7` publications validées avant et après permutation.
- Audit GREEN indépendant après réparation : `8/8` sorties `TimelineValid`, `RepairCount=0`, écart maximal compris entre `0,333 ms` et `0,500 ms`.
- Le code du script actif et les tests de régression n'ont pas été modifiés pendant ce lot. Aucun upscale IA ni encodage vidéo complet n'a été lancé.
- Dossier de preuves : `C:\ffmpeg\logs\avsync-vfr-batch-20260819_080155_598` ; rapport du lot : `batch-repair-results.json` ; audits : `audit-results.json` et `audit-results.after-repair.json`.

## Correctif appliqué le 16 août 2026 — offset audio perdu au réassemblage

### Cause confirmée

- Les 26 sources `.hack Roots` passent les sondes FFprobe structurées. Sur S01E01, le flux vidéo commence à `0,083411 s` et le flux audio à `0,000000 s`, soit un offset audio/vidéo source de `-0,083411 s`.
- Les frames reconstruites commencent à `0`. La commande de réassemblage ajoutait directement la source avec `-i` puis copiait l'audio, sans transposer son référentiel temporel selon le début vidéo mesuré.
- La sortie partielle obtenait donc `videoStart=0` et `audioStart=0`, soit un offset relatif nul. Le validateur final rejetait correctement la publication avec `sortie=0,000s, source=-0,083s, ecart=0,083s`.
- Les sorties partielles et les frames IA des épisodes en échec ont été conservées. Aucun seuil de synchronisation n'a été élargi.

### Correction

- `Get-AvSyncSourceInputArgumentList` construit des arguments discrets `-itsoffset`, `-VideoStart`, `-i`, chemin source. `Start-Reassemble` les ajoute avant l'entrée audio/sous-titres.
- Tous les flux mappés de la source sont translatés uniformément : leurs offsets relatifs avec la vidéo reconstruite sont conservés, même si le muxeur rend globalement les timestamps non négatifs.
- L'audio reste en copie directe avec `-c:a copy`; aucun réencodage audio n'est ajouté.
- Le helper rejette une propriété `VideoStart` absente, nulle, vide, non numérique, `NaN` ou infinie. Les valeurs zéro et négatives sont normalisées avec la culture invariante.
- Aucun réglage QTGMC, cadence, RealESRGAN, RealCUGAN, CUDA, NVENC, qualité ou parallélisme n'a été modifié.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260816_215405_173_avsync_offset` — SHA-256 `B086000129F60957927D39452F5FACBB2CCC05491810C88C922625C73D4D968B`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260816_215405_173_avsync_offset` — SHA-256 `4761CEE1825E2B315B6713193D53B9FF10C22892215581A3D8CBE5B97433BCE9`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260816_215405_173_avsync_offset` — SHA-256 `9D4663F71429EF75E69FD80A5F97DE1F167D0F414F25055167A00DE5180FD72E`

Chaque sauvegarde a été relue après copie et possède le même SHA-256 que sa source avant modification.

### Vérifications

- Cycle RED confirmé : le test échouait d'abord car le helper de translation était absent, puis le cas `VideoStart` vide démontrait la validation insuffisante.
- Cycle GREEN confirmé sur toute la suite de régression. Le témoin vérifie explicitement `AudioStart=0` et `VideoStart=0,083411`, donc un offset reconstruit attendu de `-0,083411 s`; il couvre aussi zéro, négatif, propriété absente, valeur nulle, vide, non numérique, `NaN` et infinis.
- Smoke métadonnées réel : `26/26` épisodes acceptés, aucun rejet, `26/26` avertissements `wrong sample count` conservés.
- Profil A/V réel S01E01 : succès, `VideoStart=0,083411 s`, un flux audio, offset `-0,083411 s`, `45 801` paquets audio et deux avertissements conservés.
- Smoke FFmpeg court à partir des frames IA conservées : arguments `-itsoffset -0.083411`, vidéo sortie `0,083 s`, audio sortie `0,000 s`, offset `-0,083 s`, écart au témoin `0,411 ms`.
- Remux audio complet sans réencodage : `45 801` paquets source et `45 801` paquets sortie.
- Parseur PowerShell 7 : aucune erreur sur le script et les tests. PSScriptAnalyzer `1.25.0` : aucune erreur.
- Revue indépendante finale : aucun problème Critical, Important ou Minor bloquant.

### Limites de validation

- Aucun upscale IA, aucun encodage NVENC complet et aucune publication d'épisode complet n'ont été lancés.
- Le smoke temporel encode uniquement une seconde de frames en copie MJPEG; le remux audio complet reste en copie de paquets.
- Les fichiers `.partial` et les caches `_tmp_frames` existants n'ont pas été supprimés ni publiés automatiquement.

SHA-256 final du script :

`2BDEBFCC179A65BCADB8521E6E5EEC1433712C90C0BA3095E90E8A88BA8E2B36`

SHA-256 final des tests :

`3D19EDBAE29E39A57F383A4D9BB69815FA71CCA08D866F62B5D686BFDD9EDE72`

## Correctif appliqué le 11 août 2026 — RealCUGAN ralenti par des traitements GPU concurrents

### Cause confirmée

- Le débit `0,1 fps` n'était pas produit par un binaire RealCUGAN obsolète ou par un modèle corrompu. Le binaire local `realcugan-ncnn-vulkan_W2xEX.exe` correspond à la dernière version officielle `20220728` et son SHA-256 est `AF5A36B124C993C77D0E69E42F640CDC108060874ED060D34CEEF66D52C77A9D`.
- Trois processus RealCUGAN issus de plusieurs lancements du script et un FFmpeg Topaz `tvai_up` partageaient la RTX 5060 Ti. La charge GPU atteignait `98 à 100 %` et environ `7,5/8,1 Go` de VRAM étaient utilisés.
- Les deux anciens workers `models-pro` avançaient d'abord à environ `2,3 fps` chacun, puis les traitements concurrents sont descendus vers `1,3 à 1,4 fps`; le nouveau lancement n'obtenait que `0,1 fps`. Les deux workers ont terminé avec un code non nul et des séquences incomplètes.
- Après arrêt des anciens processus RealCUGAN, le même traitement courant est remonté immédiatement à `4,39 fps`, malgré Topaz encore actif. Un benchmark propre après arrêt de Topaz atteint ensuite `7,13 à 7,26 fps`.
- Le script ne possédait aucune garde de démarrage contre un autre NCNN, une autre instance de `waifu2x-qtgmc-nvidia.ps1` ou Topaz. Il autorisait aussi deux workers `RealCUGAN models-pro` sur le même GPU 8 Go.
- `models-se` et `models-pro` utilisent tous deux une architecture de `55` couches avec des poids de `2 573 648` octets pour les modèles x2 testés. Le modèle `models-pro` n'était donc ni tronqué ni anormalement volumineux.

### Correction

- `Get-GpuWorkloadConflicts` inspecte `Win32_Process` avant le menu interactif et détecte les trois moteurs NCNN pris en charge, les FFmpeg Topaz identifiés par `tvai_` ou leur chemin officiel, ainsi qu'une autre instance réelle du script.
- Le PID courant est exclu afin d'éviter l'auto-détection. Les workers internes reçoivent `-WorkerMode` et contournent uniquement cette garde parent, ce qui préserve le fonctionnement normal d'un lot autorisé.
- En présence d'un conflit, le lancement est refusé avec le PID, le nom et la cause. Aucun processus n'est arrêté automatiquement.
- `Resolve-RealCuganParallelConfiguration` force `RealCUGAN models-pro` à une seule instance sur la RTX 5060 Ti 8 Go et journalise l'ajustement. `models-se`, RealESRGAN et Waifu2x ne sont pas modifiés par cette règle ciblée.
- `AiJobs` reste inchangé : le benchmark ne montre aucun gain significatif entre `1:2:1`, `1:2:2`, `1:2:3` et `1:3:3`. Aucun réglage QTGMC, cadence, CUDA, NVENC, qualité, modèle ou synchronisation n'a été modifié.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260811_222807_778_realcugan_guard` — SHA-256 `13E45365E447FE6CC05F2C72AE603521577E8EE3D11FF99EF9EA07039AA0201E`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260811_222807_778_realcugan_guard` — SHA-256 `A987934FA7023F655BD75A35D536BB2AF69A6ACAFC044E0DCAA0C0C216DCD8E1`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260811_222807_778_realcugan_guard` — SHA-256 `E393D5B75C910576645DEAAE0AD6327BAA8FF58CD79F2D8F88FDF77DBBA5EFB1`

Chaque sauvegarde a été relue après copie et possède le même SHA-256 que sa source avant modification.

### Vérifications

- Cycle RED confirmé : `Get-GpuWorkloadConflicts`, son appel avant le menu et `Resolve-RealCuganParallelConfiguration` étaient absents; les trois nouveaux tests échouaient pour ces causes précises.
- Cycle GREEN confirmé : `27/27` tests de régression réussis.
- Parseur PowerShell 7 : aucune erreur sur le script et les tests.
- PSScriptAnalyzer : aucune erreur sur le script.
- Benchmark isolé de 120 images JPG `1280x720`, RealCUGAN `models-pro`, x2, noise `-1`, syncgap `3`, tuile automatique : `1:2:1=7,130 fps`, `1:2:2=7,210 fps`, `1:2:3=7,159 fps`, `1:3:3=7,256 fps`; quatre codes retour `0` et quatre séquences `120/120`.
- Artefacts et résultats du benchmark : `C:\ffmpeg\benchmarks\realcugan_20260811_222607_961`.
- Smoke réel de garde : le processus RealCUGAN PID `24820` a été reconnu comme conflit NCNN pendant son exécution; code RealCUGAN `0` et séquence `120/120`.
- Smoke CLI : une demande `models-pro -ParallelInstances 2` a été ramenée à `1 instance`, avertissement affiché et journalisé, code retour `0`, sans source vidéo correspondante.

### Limites de validation

- Aucun épisode complet, aucun réassemblage NVENC et aucune publication vidéo n'ont été lancés.
- Le débit propre est mesuré sur 120 images du premier épisode `.hack Roots`; il prouve la disparition du `0,1 fps`, mais ne constitue pas une mesure de durée d'un épisode complet.
- Topaz E23 a été arrêté avec l'autorisation explicite de l'utilisateur. Son fichier partiel de `103 809 024` octets est conservé sans modification : `C:\Users\ben\Downloads\Les Schtroumpfs S01 E23 Le Schtroumpf Hanté_437419116.mkv`.

SHA-256 final du script :

`8EB6B0C28BBEDA03E5136D95ADAB05E7D0F0681C625C81453569787CF819B69D`

SHA-256 final des tests :

`E4CA26F8081915711E009B3949750E8648B89CA89FDCCE48D7F6E4C8C0BDFA8B`

## Correctif appliqué le 11 août 2026 — sorties FFprobe structurées contaminées

### Cause confirmée

- Le lancement réel du 11 août 2026 à `20:53:05` rejetait les 26 épisodes `.hack Roots` pendant le pré-scan avec `Conversion from JSON failed with error: Unexpected character encountered while parsing value: m.`.
- FFprobe retournait pourtant le code `0`, écrivait un JSON valide sur stdout et l'avertissement `wrong sample count` sur stderr.
- `Get-VideoCadenceMetadata` et les deux sondes structurées de `Get-AvSyncProfile` fusionnaient stderr dans stdout avec `2>&1`. L'avertissement précédait donc le JSON ou devenait une ligne du CSV de paquets audio.
- Les fichiers source ne sont pas la cause de ce rejet : les 26 MP4 sont lisibles par les sondes corrigées.

### Correction

- `Invoke-NativeProcessCapture` utilise `System.Diagnostics.ProcessStartInfo`, transmet chaque argument avec `ArgumentList` et lit stdout et stderr simultanément avec `ReadToEndAsync`.
- `Get-VideoCadenceMetadata`, la sonde JSON `-count_packets` et la sonde CSV des paquets audio analysent uniquement stdout.
- Avec un code de sortie `0`, les lignes stderr non vides sont exposées dans `Warnings` et journalisées au pré-scan ou au précontrôle A/V.
- Avec un code non nul, la sonde reste bloquante et son diagnostic inclut stderr. Un JSON ou CSV réellement inexploitable reste également bloquant.
- Les accès à `Warnings` sont protégés par `PSObject.Properties` afin de conserver la compatibilité avec les objets de test ou historiques qui ne possèdent pas cette propriété.
- Aucun `-v quiet` ni suppression arbitraire des lignes avant `{` n'a été ajouté.
- Aucun réglage QTGMC, cadence, RealCUGAN, CUDA, NVENC, qualité ou parallélisme n'a été modifié.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1.bak.20260811_210215.ffprobe_split_streams` — SHA-256 `FD31AC33CB1092B377CCFE97E39C6A713C4C9FFA8FFB7FBD88A7CFCCEA49E7CB`
- `C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak.20260811_210215.ffprobe_split_streams` — SHA-256 `1958AFE0CAF90D57CA51A9A4A4C52AC1F24787BA633CBDC1EFA48179019C4FD8`
- `C:\ffmpeg\waifu2x-qtgmc-nvidia.CONTEXT.md.bak.20260811_210215.ffprobe_split_streams` — SHA-256 `A4DFB4AAD47E0726C161D9F101C1DFF11A16C1A10C2E1556D30AEEBC492C958B`

Chaque sauvegarde a été relue après copie et possède le même SHA-256 que sa source avant modification.

### Vérifications

- Cycle RED confirmé sur quatre comportements : helper absent, contamination des métadonnées, contamination du profil A/V et avertissement absent du journal.
- Cycle GREEN confirmé : 24 tests de régression réussis.
- Parseur PowerShell 7 : aucune erreur sur le script et les tests.
- PSScriptAnalyzer `1.25.0` : aucune erreur sur le script et les tests.
- Audit statique : trois appels structurés utilisent `Invoke-NativeProcessCapture` et aucun ne conserve `2>&1`.
- Smoke métadonnées réel : 26/26 épisodes `.hack Roots` acceptés, 0 rejet, 26 avertissements `wrong sample count` conservés.
- Smoke profil A/V réel sur S01E01 : succès, 35 588 paquets vidéo, un flux audio, deux avertissements conservés.
- Journal smoke : `C:\Users\ben\Downloads\renomme\.hack Roots (2006) [tmdbid-283988]\_waifu2x_realcugan_2x\_logs\ffprobe-structured-smoke_20260811_210848.log` ; 28 lignes `FFPROBE WARN`.

### Limites de validation

- Seules les fonctions de sonde ont été importées pour les smoke tests ; le corps interactif du pipeline n'a pas été lancé.
- Aucun test IDet/QTGMC, aucune extraction de frames, aucun upscale IA, aucun encodage NVENC et aucune publication vidéo complète n'ont été exécutés.
- `wrong sample count` reste un avertissement réel du conteneur MP4 : il est conservé dans le journal et n'est non bloquant que lorsque FFprobe retourne `0` et que stdout reste structurellement valide.

SHA-256 final du script :

`13E45365E447FE6CC05F2C72AE603521577E8EE3D11FF99EF9EA07039AA0201E`

SHA-256 final des tests :

`A987934FA7023F655BD75A35D536BB2AF69A6ACAFC044E0DCAA0C0C216DCD8E1`

## Correctif appliqué le 10 août 2026 — crash après le pre-scan `[tvdbid]`

### Causes confirmées

- Le journal réel `C:\Users\ben\Downloads\a encoder\.hack SIGN (2002) [tvdbid-79099]\_waifu2x_realcugan_2x\_logs\waifu2x-upscale_20260810_220608.log` montre un arrêt fatal au premier fichier, juste après `Extraction directe via FFmpeg/NVDEC`, avec `The specified wildcard character pattern is not valid`.
- La cause est `Start-Process -RedirectStandardOutput/-RedirectStandardError` : PowerShell interprète les crochets du chemin parent comme un motif wildcard. Le défaut concernait cinq lancements asynchrones : détection VidStab, extraction directe, upscale NCNN, encodage FFmpeg et workers parallèles.
- S01E07 présentait un défaut indépendant du chemin : le build FFmpeg `git-2026-08-02-e2ca75bcfa-VVCEasy` termine avec `-1073741819` (`0xC0000005`) à `142.28 s` lorsque `fieldmatch` et `idet` sont chaînés. Le décodage seul, `idet` seul et `fieldmatch` seul réussissent ; la combinaison `fieldmatch,idet` reproduit la violation d'accès.

### Correction

- `Start-LiteralRedirectProcess` lance les cinq processus avec `System.Diagnostics.ProcessStartInfo`, des listes d'arguments natives et des flux copiés de façon asynchrone vers des fichiers ouverts avec partage en lecture. Les chemins sont traités par les API .NET littérales et les journaux restent lisibles en direct pour les ETA et le suivi des workers.
- `Complete-LiteralRedirectProcess` attend la fin des copies, vide et ferme les flux avant lecture finale, suppression ou libération du processus ; le cleanup d'urgence finalise également ces journaux après arrêt des processus.
- `Get-IvtcAnalysis` conserve les cinq tentatives existantes. Si elles aboutissent toutes à la seule violation d'accès native `0xC0000005`, le probe IVTC optionnel retourne maintenant `ProbeDegraded=True`, `IsTelecine=False` et un avertissement explicite. La source est conservée sans appliquer d'IVTC non prouvé. Toute autre erreur FFmpeg reste bloquante.
- Aucun réglage QTGMC, débruitage, modèle IA, format de frame, CUDA, NVENC, qualité ou synchronisation audio/vidéo n'a été modifié.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260810_221813_221_literal_redirect_ivtc_fallback`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260810_221813_221_literal_redirect_ivtc_fallback`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260810_221813_221_literal_redirect_ivtc_fallback`

Chaque sauvegarde possède le même SHA-256 que sa source avant modification.

### Vérifications

- Cycle RED confirmé : helper absent, cinq redirections vulnérables détectées et exception IVTC `-1073741819` propagée.
- Cycle GREEN confirmé : 21 tests de régression réussis, dont une double redirection stdout/stderr réelle sous `[tvdbid-79099]`, l'audit des cinq appelants et la dégradation sélective de `0xC0000005`.
- Parseur PowerShell 7 : aucune erreur sur le script et les tests.
- PSScriptAnalyzer `1.25.0` : aucune erreur ; 272 avertissements de style/advisoires restent hors du périmètre de ce correctif.
- Smoke test réel S01E07 : offsets `142.28`, `711.399`, `1280.518` ; le premier offset reproduit le crash FFmpeg, puis la fonction corrigée retourne en `4,62 s` avec `IsTelecine=False`, `ProbeDegraded=True` et le diagnostic `0xC0000005`.
- Aucun épisode ni encodage vidéo complet n'a été lancé.

SHA-256 final du script :

`FD31AC33CB1092B377CCFE97E39C6A713C4C9FFA8FFB7FBD88A7CFCCEA49E7CB`

SHA-256 final des tests :

`1958AFE0CAF90D57CA51A9A4A4C52AC1F24787BA633CBDC1EFA48179019C4FD8`

## Rôle du script

Pipeline Windows natif de traitement vidéo par lots :

1. collecte récursive et validation des sources avec FFprobe ;
2. analyse de cadence et d’entrelacement ;
3. désentrelacement QTGMC via VapourSynth lorsque nécessaire ;
4. recadrage et extraction des images ;
5. upscale RealESRGAN, RealCUGAN ou Waifu2x ;
6. réassemblage avec FFmpeg et NVIDIA NVENC ;
7. contrôle de cadence, synchronisation audio/vidéo et résultat final.

## Environnement cible

- Windows 11 25H2.
- PowerShell 7 uniquement.
- CPU : AMD Ryzen 9 5950X ou équivalent.
- GPU : NVIDIA GeForce RTX 5060 Ti, 8 Go de VRAM.
- FFmpeg : `C:\ffmpeg\ffmpeg.exe`.
- FFprobe : `C:\ffmpeg\ffprobe.exe`.
- Encodeurs requis : `av1_nvenc`, `hevc_nvenc`, `h264_nvenc`.
- Accélération requise : CUDA et `scale_cuda`.
- VapourSynth, `vspipe`, `havsfunc` et `lsmas` requis pour QTGMC.
- `scale_npp` est optionnel et était absent du build lors de la dernière vérification.
- Waifu2x-Extension-GUI installé : `v3.139.01`.
- Réglage de stabilité : `MaxJobs=1` sur la RTX 5060 Ti 8 Go.

## Correctif appliqué le 10 août 2026

### Dossier source contenant `[tvdbid-...]`

- Défaut reproduit avec `C:\Users\ben\Downloads\a encoder\.hack SIGN (2002) [tvdbid-79099]` : le dossier existe, mais `Test-Path -Path` l'interprétait comme un motif wildcard et le script quittait avec le code `1`.
- `Test-Path -LiteralPath` reconnaît ce dossier et la collecte littérale trouve les 27 vidéos correspondant aux extensions actives.
- Les huit opérations qui consomment directement `$InputDir` utilisent maintenant `-LiteralPath` : deux contrôles interactifs, le contrôle commun, `Resolve-Path`, deux collectes de préanalyse et deux collectes de traitement.
- L'audit RED a ensuite montré que les chemins dérivés pouvaient encore échouer lors de la première écriture du journal. Les opérations de lecture, écriture, copie, test et suppression sur les journaux, fichiers QTGMC et dossiers temporaires dérivés utilisent donc également `-LiteralPath`.
- Aucun réglage QTGMC, cadence, débruitage, modèle IA, CUDA, NVENC, qualité, parallélisme ou publication n'a été modifié.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260810_215501_420_literal_input_path`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260810_215501_420_literal_input_path`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260810_215501_420_literal_input_path`

Chaque sauvegarde possède le même SHA-256 que sa source avant modification.

### Vérifications du correctif

- RED confirmé : le nouveau test du script complet échouait avec le code `1` sur un chemin `[tvdbid]` avant correction.
- GREEN confirmé : 18 tests de régression réussis, dont le lancement complet sur un dossier temporaire `[tvdbid-79099]`.
- Parseur PowerShell 7 : aucune erreur sur le script et les tests.
- PSScriptAnalyzer : aucune erreur sur le script et les tests.
- Smoke test réel sur `.hack SIGN (2002) [tvdbid-79099]` : code `0`, 27 vidéos trouvées par la collecte littérale et sortie normale `Tous les fichiers sont deja traites !` avec une extension volontairement absente.
- Aucun épisode ni encodage vidéo complet n'a été lancé. Les seuls artefacts du smoke test, 3 313 octets de journal et leurs dossiers, ont été envoyés dans la Corbeille Windows.
- `scale_npp` reste absent et non bloquant ; `scale_cuda`, les trois encodeurs NVENC et le pilote NVIDIA `610.62` ont été détectés.

SHA-256 final du script :

`B9802BF9FDF9A79E3B66FFFA37D8255C8DE9DE8A67AA7642161708C9767E4DEA`

SHA-256 final des tests :

`4F8DEA7696E76964792DA7E658A3A4C77C305BBFC7122006304268B0EBE1C758`

## Correctif appliqué le 17 juillet 2026

### Modèle RealESRGAN par défaut

- Le modèle x2 par défaut est `Omni-Smallv2-W2xEX`.
- L'option interactive correspondante est « Omni-Small v2 x2 — qualité vidéo, détail et deblur » et reste le choix recommandé par défaut.
- L'ancien nom explicite `2x_AnimeJaNai_V2` est accepté comme alias : il est converti vers Omni-Small v2 avec un avertissement console et journal.
- Les modèles AnimeVideoV3 et les deux modèles x4 existants restent disponibles et inchangés.
- Le facteur x2 d'Omni-Small est détecté par le motif `W2x` existant.
- Le preflight lit `C:\waifu2x-extension-gui\current_version.txt` et journalise la version sans rendre son absence bloquante.
- Le pipeline batch bêta du GUI n'est pas utilisé : le script continue d'appeler directement NCNN avec `MaxJobs=1` et `-j 1:2:3`.

## Correctif appliqué le 19 juillet 2026

### Cadences non canoniques cohérentes

- Cause constatée sur Bubblegum Crisis Tokyo 2040 S01E01 à S01E04 : les sources AVI sont cohérentes à `20 fps`, mais l'ancienne liste de normalisation commençait à `24000/1001` et les rejetait avant l'upscale.
- Les cadences canoniques restent normalisées en priorité avec la tolérance relative existante de `0,5 %`.
- Lorsqu'aucune cadence canonique ne correspond, la cadence planifiée est acceptée si elle est comprise entre `1` et `240 fps` et concorde avec le nombre d'images et la durée à `0,5 %` près.
- Le cas source particulier d'un graphe QTGMC bob reste soumis aux compteurs et au ratio QTGMC existants.
- Une cadence incohérente avec la planification, ou une cadence non canonique hors de la plage `1..240 fps`, reste rejetée.
- Les quatre cas réels `28860/1443`, `28647/1432,35`, `28598/1429,9` et `28600/1430` sont maintenant validés à `20 fps`.
- Aucun réglage QTGMC, RealESRGAN, CUDA, NVENC ou d'encodage n'a été modifié.

## Correctif appliqué le 18 juillet 2026

### Chemins contenant des crochets

- Le test d'existence des sorties utilise désormais `Test-Path -LiteralPath $outFile`.
- Les noms Plex/Jellyfin tels que `Blue Seed (1994) [tvdbid-76695]` ne sont plus interprétés comme des motifs wildcard pendant la collecte.
- Le plantage se produisait avant FFprobe, QTGMC et NCNN ; aucune frame utilisateur n'avait été créée ou supprimée.

## Correctifs appliqués le 16 juillet 2026

### Collecte récursive et métadonnées FFprobe

- Exclusion des dossiers `Video2X_Output` et `.video2x-work-*`.
- Exclusion de `qtgmc.ffv1.mkv` et `video2x-upscaled.partial.mkv`.
- Les vidéos ordinaires contenant simplement le mot `partial` restent acceptées.
- Validation explicite de `streams`, `format` et `format.duration`.
- Une source réellement invalide est rejetée sans interrompre les sources valides.
- Un rejet réel produit un code final `1` et apparaît dans le résumé.

### Géométrie QTGMC

- Cause corrigée : `SeparateFields` échouait sur les sources YUV420P de hauteur 478.
- Le module requis est calculé avec `2 << clip.format.subsampling_h`.
- La hauteur est normalisée avant QTGMC avec un rognage inférieur minimal.
- Pour Queen Emeraldas E01/E02 : `712x478` devient temporairement `712x476` avant QTGMC.
- Le recadrage final `704x464:4:8` et les réglages QTGMC restent inchangés.

### Cadence bob QTGMC

- Ajout des cadences canoniques `48000/1001` et `48.0` fps.
- Queen Emeraldas E01 : `47,949387` fps observés, normalisés vers `47,952048` fps.
- Queen Emeraldas E02 : `47,952036` fps observés, normalisés vers `47,952048` fps.
- Ratio QTGMC vérifié pour les deux épisodes : `2,0000`.

## Sauvegardes de référence

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260716_150731_292_video2x_artifact_filter`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260716_152312_553_qtgmc_height_mod`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260716_162231_548_bob_48fps`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260717_225646_345_omni_small_v2`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260717_225646_345_omni_small_v2`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260717_225646_345_omni_small_v2`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260717_230421_596_atomic_replace`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260718_160835_297_smoke_ncnn_omni_small`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260718_224911_441_literal_tvdb_path`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260718_224911_441_literal_tvdb_path`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260718_224911_441_literal_tvdb_path`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260718_225023_470_literal_tvdb_atomic`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260719_164832_438_flexible_cadence`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260719_164832_438_flexible_cadence`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260719_164832_438_flexible_cadence`

Les trois sauvegardes `omni_small_v2` correspondent à l'état immédiatement antérieur au correctif du 17 juillet 2026 et leurs SHA-256 ont été contrôlés. La sauvegarde `atomic_replace`, créée lors de la substitution atomique du fichier actif, possède le même SHA-256 que le script original.

## Vérifications de référence

Dernier état validé :

- parseur PowerShell : aucune erreur ;
- douze tests de régression réussis ;
- cadences cohérentes `12,5`, `15` et `20 fps` acceptées, avec rejet maintenu d'une extraction incohérente et d'une cadence non canonique supérieure à `240 fps` ;
- Bubblegum Crisis Tokyo 2040 S01E01 à S01E04 : quatre cadences réelles validées à `20 fps` sans encodage ;
- Waifu2x-Extension-GUI `v3.139.01` détecté sans contrainte de version minimale ;
- fichiers `Omni-Smallv2-W2xEX.param` et `.bin` présents ;
- smoke test RealESRGAN NCNN avec `Omni-Smallv2-W2xEX`, `-s 2 -j 1:2:3` : code retour `0`, image `64x64` convertie en `128x128` ;
- artefacts du smoke test conservés sous `C:\Users\ben\Documents\new script\omni-small-smoke-20260718-160807-fbbda675` ;
- collecte Queen Emeraldas : uniquement S01E01 à S01E04 ;
- graphes QTGMC E01/E02 valides ;
- `av1_nvenc`, `hevc_nvenc`, `h264_nvenc` et CUDA testés avec un code retour `0` ;
- aucun fichier Video2X ou `.lwi` utilisateur supprimé.

Commande de validation syntaxique :

```powershell
$tokens = $null
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile(
    'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1',
    [ref]$tokens,
    [ref]$errors
) | Out-Null
$errors
```

Commande des tests de régression :

```powershell
rtk pwsh -NoLogo -NoProfile `
    -File 'C:\Users\ben\Documents\new script\waifu2x-qtgmc-nvidia.Regression.Tests.ps1' `
    -ScriptPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1'
```

Commande de contrôle d’intégrité :

```powershell
Get-FileHash -LiteralPath 'C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1' -Algorithm SHA256
```

## Procédure obligatoire avant une modification

1. Vérifier qu’aucun traitement du script n’est en cours.
2. Calculer le SHA-256 du script actif.
3. Créer une sauvegarde horodatée dans `C:\ffmpeg\backups`.
4. Vérifier que le SHA-256 de la sauvegarde correspond à l’original.
5. Ajouter d’abord un test reproduisant le défaut et constater son échec.
6. Appliquer une correction minimale sans modifier les réglages non concernés.
7. Valider le parseur PowerShell 7 et tous les tests de régression.
8. Effectuer un test fonctionnel court avant tout traitement complet.
9. Mettre à jour ce fichier et son SHA-256 de référence.

## Données à préserver

- Ne jamais supprimer automatiquement les sources.
- Ne jamais supprimer silencieusement `Video2X_Output`.
- Ne jamais supprimer les fichiers `.lwi` existants de l’utilisateur.
- Purger uniquement le cache de frames géré au prochain lancement, en fin normale et après cleanup d’urgence ; conserver les sources, journaux, sorties `.partial` et sorties finales.
- Ne pas supprimer une sortie existante sans confirmation explicite.

Les données temporaires Queen Emeraldas se trouvent sous :

`C:\Users\ben\Downloads\Queen Emeraldas\_waifu2x_realesrgan_2x\_tmp_frames`

## Points connus non bloquants

- Plusieurs plugins VapourSynth utilisent encore l’API3 et produisent des avertissements de dépréciation.
- `scale_npp` peut être absent ; `scale_cuda` est le chemin NVIDIA prioritaire.
- Microsoft Defender était arrêté lors du dernier preflight, donc aucune exclusion temporaire n’a été ajoutée.
- Un script PowerShell déjà lancé conserve en mémoire la version chargée au démarrage ; une modification sur disque ne s’applique qu’au lancement suivant.

## Limites du dernier correctif

Les réglages suivants n’ont pas été modifiés :

- preset, parité, netteté et traitement du bruit QTGMC ;
- moteur RealESRGAN et facteur d'upscale IA, hors remplacement documenté du modèle par défaut ;
- paramètres CUDA et NVENC ;
- logique d’autocrop ;
- seuils de détection d'entrelacement, IVTC et QTGMC ;
- synchronisation audio/vidéo.

## Intégration initiale du profil WebP lossless — 19 juillet 2026 (historique)

Cette section décrit l'intégration initiale ensuite retirée par le correctif de performance documenté ci-dessous. Elle ne représente plus la configuration active.

Le format de travail par défaut avait été placé sur `webp`. Les frames étaient encodées par FFmpeg avec `libwebp`, `-lossless 1`, `-compression_level 4` et `-pix_fmt bgra`, puis le moteur NCNN recevait `-f webp`.

### Comportement

- `-FrameFormat` accepte `webp`, `jpg` et `png` ; la valeur par défaut est `webp`.
- Le menu interactif propose WebP lossless comme choix recommandé et JPG comme profil rapide avec pertes.
- PNG reste disponible explicitement avec `-FrameFormat png`, mais n'est plus affiché dans le menu.
- Le profil JPG historique conserve `-qscale:v 3`.
- Le preflight WebP exige l'encodeur FFmpeg `libwebp`, le décodeur `webp` et l'annonce du format `webp` par le moteur NCNN sélectionné. Seuls les codes de sortie d'aide NCNN `0` et `-1` sont acceptés ; une aide vide, un autre code ou un délai supérieur à cinq secondes produit un diagnostic explicite.
- Les sorties WebP sont validées par les signatures `RIFF` et `WEBP`, ainsi que par la cohérence entre la taille RIFF déclarée et la taille réelle.
- Les nouveaux caches WebP utilisent des chemins `*_webp_in` et `*_webp_out`. Les chemins historiques JPG/PNG et leurs données sont conservés sans suppression.
- Le manifeste de reprise continue d'inclure `FrameFormat`, ce qui empêche la réutilisation d'une sortie IA créée dans un autre format.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260719_223923_885_webp_lossless`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260719_223923_885_webp_lossless`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260719_223923_885_webp_lossless`

Chaque sauvegarde possède le même SHA-256 que sa source avant modification.

### Vérifications WebP

- aucun processus FFmpeg, NCNN, VapourSynth, `vspipe`, `ab-av1` ou instance du script n'était actif avant modification et avant le smoke test ;
- parseur PowerShell 7 : aucune erreur ;
- dix-sept tests de régression réussis, dont cinq nouveaux tests WebP validés en cycle RED puis GREEN ; le contrôle NCNN couvre aussi stdout, stderr, codes `0`, `-1` et invalide, aide vide et timeout ;
- PSScriptAnalyzer `1.25.0` : aucune erreur sur le script et les tests ;
- revue finale indépendante : aucun problème Critical ou Important restant ;
- FFmpeg `git-2026-06-27-897129595f-VVCEasy` : `libwebp`, décodeur `webp`, `av1_nvenc`, `hevc_nvenc` et `h264_nvenc` présents ;
- NVIDIA GeForce RTX 5060 Ti détectée avec le driver `610.62` ;
- RealESRGAN, RealCUGAN et Waifu2x NCNN annoncent tous `jpg/png/webp` dans leur aide locale ;
- smoke test conservé sous `C:\Users\ben\Documents\new script\webp-lossless-smoke-20260719_224427_327` ;
- aller-retour FFmpeg PNG vers WebP lossless : code retour `0` et SHA-256 BGRA identique `9146EAD5C6531BF9F7FBE42D87F8028F7376CABCA967CCEE1B7D099704BF855A` ;
- Omni-Small v2 x2 avec `-j 1:2:3` : sorties PNG et WebP `128x128`, codes retour `0` et SHA-256 RGBA identique `17726AE248F4FC9F9FEA6430AD88A92812E7559EBBA3A800B4EEB8EB52BEE912` ;
- aucun épisode ni encodage vidéo complet lancé ; aucun cache existant, fichier `.lwi`, artefact Video2X ou sortie utilisateur supprimé.

SHA-256 du script installé après intégration WebP :

`633E190919E93C657A4332FB8462FFC3873C62E6116DBF9F660EF99A84A58673`

SHA-256 des tests de régression après intégration WebP :

`78597214BFB8CB5843EF4575C91726A115DC20076DEF4D435E238136FCE18965`

## Retrait de WebP et restauration de PNG — 19 juillet 2026

### Cause

Sur `Bubblegum Crisis Tokyo 2040 - S01E01`, l'extraction WebP lossless niveau 4 a été mesurée à environ `6,4 fps` : `28 859` frames auraient nécessité approximativement `01:15:09` pour la seule extraction. Le traitement n'était pas bloqué ; `libwebp` constituait le goulot CPU.

Le benchmark conservé sous `C:\Users\ben\Documents\new script\frame-format-benchmark_20260719_230911_177` a produit les résultats suivants sur 300 frames :

- WebP lossless niveau 0 : `33,9 fps`, `57,9 MiB`, code retour `0` ;
- JPG `qscale 1` : `1 572,4 fps`, `11,9 MiB`, code retour `0` ;
- comparaison JPG contre référence lossless : PSNR moyen `44,61 dB`, SSIM `0,987`.

### Configuration active

- `-FrameFormat` accepte uniquement `jpg` et `png` ;
- valeur par défaut : `jpg` avec `-qscale:v 1` ;
- menu interactif : choix 1 JPG haute qualité rapide, choix 2 PNG sans perte ;
- WebP, son preflight FFmpeg/NCNN, son validateur RIFF et ses chemins dédiés ont été retirés du script actif ;
- PNG et JPG utilisent les chemins historiques `*_in` et `*_out` ;
- les paramètres QTGMC, modèle IA, cadence, CUDA, NVENC et parallélisme n'ont pas été modifiés.

Le cache interrompu `C:\Users\ben\Downloads\upscaler\_waifu2x_realcugan_2x\_tmp_frames\BubblegumCrisi_82e05d79_webp_in` contenait encore `1 818` frames lors du dernier contrôle. Il a été conservé, comme les anciens smoke tests et benchmarks ; aucune frame, aucun `.lwi` et aucune sortie utilisateur n'a été supprimé.

### Sauvegardes contrôlées

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260719_231231_330_remove_webp`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260719_231231_330_remove_webp`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260719_231231_330_remove_webp`

Les trois sauvegardes ont un SHA-256 identique à leur source avant le retrait de WebP.

### Vérifications

- cycle RED puis GREEN confirmé ;
- dix-sept tests de régression réussis ;
- parseur PowerShell 7 et PSScriptAnalyzer : aucune erreur ;
- aucune référence WebP dans le script actif ;
- encodeur et décodeur PNG présents dans FFmpeg ;
- RealESRGAN, RealCUGAN et Waifu2x NCNN annoncent tous PNG ;
- aucun encodage vidéo complet lancé.

SHA-256 final du script installé :

`8D2AC5E8E9939FCC562F16718354427B27B48ABD8B82E0A811165E3C22616C45`

SHA-256 final des tests :

`BCB709744F06863C328C7B28D6543C9AAAC73D9158274F2BBA1F589B129B156B`

## Purge systématique du cache `_tmp_frames` — 16 août 2026

### Décision et cause

L’option B a été approuvée : le cache de frames du lot courant est volontairement supprimé à chaque lancement ou relance, à la fin normale même si certains épisodes échouent, et pendant le cleanup d’urgence après arrêt confirmé des processus gérés. La reprise inter-lancement par frames est donc abandonnée au profit d’un état propre et déterministe.

Le défaut était dû à l’ancienne condition de fin `$failCount -eq 0` et à l’absence de purge de lancement et de purge globale dans `Invoke-ScriptCleanup`. Après un échec ou une interruption, `_tmp_frames` pouvait rester volumineux et être réutilisé au lancement suivant.

### Correctif

- `Remove-ManagedFrameCache` valide un enfant direct de la racine autorisée dont le nom est `_tmp_frames`, `_tmp_frames_wN`, `_waifu2x_tmp_frames` ou `_waifu2x_tmp_frames_wN` ; tout fichier, chemin extérieur ou reparse point est refusé.
- La phase `START` purge avant de recréer le cache et enregistre son chemin et sa racine dans l’état global. En mode parent parallèle, elle recense et purge aussi `_tmp_frames_w0/w1` ou `_waifu2x_tmp_frames_w0/w1`, y compris avec un `TempDir` personnalisé.
- La phase `END` est indépendante du nombre d’échecs ; un échec de purge force le code retour final à `1`.
- La phase `CLEANUP` intervient après l’arrêt des processus gérés et avant la libération du mutex. L’arrêt est contrôlé sur tous les PID de l’arbre parent et descendants ; si l’un d’eux reste actif, tous les caches parent/worker restent intacts afin d’éviter une suppression pendant lecture.
- Les sources, journaux, sorties finales et sorties `.partial` restent hors du cache géré et ne sont jamais ciblés par ce helper.
- Les messages qui annonçaient une conservation durable des frames après échec indiquent maintenant leur purge au nettoyage final.
- Le harnais du test de chemin TVDB lance directement un enfant PowerShell 7 capturé avec délai et terminaison garantie ; le mode worker isolé évite toute concurrence avec un traitement GPU utilisateur.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260816_222444_216_tmp_frames_purge` — SHA-256 `2BDEBFCC179A65BCADB8521E6E5EEC1433712C90C0BA3095E90E8A88BA8E2B36`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260816_222444_216_tmp_frames_purge` — SHA-256 `3D19EDBAE29E39A57F383A4D9BB69815FA71CCA08D866F62B5D686BFDD9EDE72`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260816_222444_216_tmp_frames_purge` — SHA-256 `CFAB2AC39569D0E210237AD9A6787FA9BDF6DFC23CE25F7F13A13649EE14CEF2`

Chaque SHA-256 de sauvegarde a été comparé à sa source avant modification.

### Validation

- RED confirmé pour le helper absent, puis pour les intégrations START, END et CLEANUP absentes.
- Une première revue indépendante a détecté deux lacunes importantes, reproduites en RED : caches workers non suivis par le parent et arrêt des descendants non confirmé. Une seconde revue a relevé le masquage possible d’une erreur CIM. Les trois corrections ont été appliquées, testées, puis la revue finale a conclu `Ready` sans problème Critical ou Important.
- GREEN : 39 tests de régression réussis, y compris les caches parent/worker par défaut et personnalisés, les chemins hors racine, fichiers et reparse points, le code retour de purge, un cleanup Ctrl+C simulé, une vraie arborescence parent/enfant et une panne CIM simulée.
- Le smoke cleanup a supprimé les trois caches fixture parent/w0/w1 et préservé leurs quatre témoins frères : source, journal, `.partial` et sortie finale.
- Un smoke de processus réel a créé un parent PowerShell et son descendant, puis confirmé la disparition de tous les PID de l’arbre avant d’autoriser la purge.
- Une panne CIM simulée produit `EnumerationReliable=false` et `Stopped=false` ; un smoke cleanup séparé confirme alors que le cache n’est pas purgé.
- Parseur PowerShell 7 : zéro erreur sur le script et les tests.
- PSScriptAnalyzer `1.25.0` : zéro erreur sur le script et les tests.
- Aucun upscale ni encodage vidéo complet n’a été lancé.
- Topaz Video a été arrêté à la demande de l’utilisateur. Aucun processus du pipeline de test n’est resté actif après la suite.

Le cache réel audité avant modification sous `C:\Users\ben\Downloads\renomme\.hack Roots (2006) [tvdbid-79373]\_waifu2x_realesrgan_2x\_tmp_frames` contenait alors 109 029 fichiers, soit environ 98,58 Gio. Il n’a été ciblé par aucun test ni supprimé pendant cette maintenance ; il sera purgé uniquement lors du prochain vrai lancement du script avec cette source et cette sortie.

### Limites et réglages inchangés

La validation fonctionnelle utilise exclusivement des fixtures temporaires et un Ctrl+C simulé. Aucun test de fin d’encodage réel n’a été effectué. Les réglages QTGMC, cadence, RealCUGAN, RealESRGAN, CUDA, NVENC, qualité, format de frames et parallélisme n’ont pas été modifiés.

SHA-256 final du script installé :

`C15AF034C162906787DB4536FDA1D09B0155B318329F066D2CF609B664176DB0`

SHA-256 final des tests :

`17C20AF52D3F9B699AF9D44711AC77B264D7A8DAFCF6DE268C2AF91D6F327006`

## Plantages après démarrage de l'upscale — 16 août 2026

### Causes établies

- Lancement de `22:13:59` : l'extraction de `35 590` frames de `.hack Roots - S01E01` s'est terminée, puis RealESRGAN a été lancé avec le PID `18384`. Après sa sortie, `Test-AiOutputSequence` a tenté d'énumérer le dossier d'entrée IA qui avait disparu et a levé l'exception non gérée `Cannot find path ... because it does not exist`. Le journal probant est `C:\Users\ben\Downloads\renomme\.hack Roots (2006) [tvdbid-79373]\_waifu2x_realesrgan_2x\_logs\waifu2x-upscale_20260816_221359.log`.
- Lancement de `22:25:05` : le parent PowerShell PID `22020` a été arrêté de force par erreur pendant le diagnostic précédent ; ce lancement ne constitue donc pas un second plantage autonome du script. RealESRGAN PID `27420`, devenu orphelin, a ensuite subi à `22:38:19` une violation d'accès `0xc0000005` dans `nvoglv64.dll`. Le journal principal se termine après une progression réelle jusqu'à `1 312` frames, sans erreur applicative préalable.

### Correctif minimal

- `Test-AiOutputSequence` retourne désormais un échec structuré lorsque le dossier d'entrée IA est absent ou devient illisible : `Success=false`, `Complete=false`, compteurs et listes exploitables, plus un diagnostic explicite dans `Error`.
- Le contrôle post-upscale ajoute ce diagnostic au message qui contient déjà le code de sortie du moteur IA. Le fichier est compté en échec et le lot peut poursuivre son traitement au lieu de tomber dans le trap global.
- La politique B reste inchangée : aucune reprise inter-lancement des frames du cache réel n'est tentée ; `_tmp_frames` sera purgé au prochain vrai lancement. Les sources, journaux, sorties `.partial` et sorties finales restent préservés.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260816_230141_074_upscale_workspace_crash` — SHA-256 `C15AF034C162906787DB4536FDA1D09B0155B318329F066D2CF609B664176DB0`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260816_230141_074_upscale_workspace_crash` — SHA-256 `17C20AF52D3F9B699AF9D44711AC77B264D7A8DAFCF6DE268C2AF91D6F327006`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260816_230141_074_upscale_workspace_crash` — SHA-256 `17FBF43D1ACC9E7855792C148EA4B8E5740E35C48047C56C55CFE3619D9A3972`

Chaque sauvegarde a été relue et son SHA-256 comparé à sa source avant modification.

### Validation et limites

- RED reproduit : la disparition de `frames_in` levait exactement `Cannot find path`.
- GREEN : `40` tests de régression réussis, dont le nouveau test de disparition du dossier d'entrée IA.
- PowerShell `7.6.3` : zéro erreur de parseur sur le script et les tests.
- PSScriptAnalyzer `1.25.0` : zéro erreur sur le script et les tests.
- Aucun upscale ni encodage vidéo complet n'a été lancé. Aucun cache réel n'a été supprimé pendant cette correction.
- Les réglages QTGMC, cadence, RealCUGAN, RealESRGAN, CUDA, NVENC, qualité, format de frames et parallélisme n'ont pas été modifiés.

SHA-256 du script installé après correction :

`F5CFD8CED12E8912E98682E3565F41BC1F9D5195D03804A726728A15055F5AC6`

SHA-256 des tests après correction :

`86DD956B9A1B1ACE9CF5B822D3FA9872BD993E7204C29E4BFFB9659AED5AC174`

## Extraction VFR dupliquée vers 30 fps — 18 août 2026

### Cause établie

Le lot `hack (2002) [tvdbid-79099]\Season 02` rejetait S02E01 et S02E02 avec `ERREUR CADENCE EXTRAITE : cadence extraite incompatible`. Les sources sont progressives et à cadence variable :

- S02E01 : `34 359` images source, `avg_frame_rate=1030770/42467` (`24,272258` fps), mais `r_frame_rate=30/1` ; l'extraction a produit `42 468` JPG avec `8 109` duplications ;
- S02E02 : `34 343` images source, `avg_frame_rate=1030290/42467` (`24,260956` fps), mais `r_frame_rate=30/1` ; l'extraction a produit `42 467` JPG avec `8 124` duplications.

`Invoke-ExtractFrames` imposait `-fps_mode cfr` à toutes les sources. FFmpeg utilisait donc le `30 tbr` de ces MP4 pour la séquence image et inventait des frames avant que `Resolve-ExtractedCadence` compare le résultat à la cadence moyenne réellement planifiée.

Un témoin de 60 secondes a confirmé la causalité : `cfr` produit `1 800` frames dont `287` duplications, alors que FFprobe compte `1 514` frames source et que `passthrough` en produit exactement `1 514`.

### Correctif minimal

- ajout de `Get-FrameExtractionFpsMode` ;
- les sources progressives avec `CadenceAction=off` utilisent désormais `-fps_mode passthrough`, ce qui préserve chaque frame VFR sans duplication ni suppression ;
- IVTC et QTGMC/bob restent en `-fps_mode cfr` afin de conserver leur cadence de sortie planifiée ;
- aucune tolérance de cadence n'a été élargie et aucun rejet de sécurité n'a été désactivé.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260818_133834_206_vfr_extraction_passthrough` — SHA-256 `F5CFD8CED12E8912E98682E3565F41BC1F9D5195D03804A726728A15055F5AC6`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260818_133834_206_vfr_extraction_passthrough` — SHA-256 `86DD956B9A1B1ACE9CF5B822D3FA9872BD993E7204C29E4BFFB9659AED5AC174`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260818_133834_206_vfr_extraction_passthrough` — SHA-256 `01796B2CBE5659ED87A5FBE83D467EF07C13A5E8856AEF1A28C9FC9C2838FEC6`

Chaque sauvegarde a été relue et son SHA-256 comparé à sa source avant modification.

### Validation et limites

- RED : deux tests échouaient car la sélection de mode d'extraction n'existait pas ;
- GREEN : `42` tests de régression réussis, dont `passthrough` pour progressif/VFR et maintien de `cfr` pour IVTC/QTGMC ;
- smoke réel sans production de fichier : sur les 60 premières secondes de S02E01, FFprobe=`1 514`, FFmpeg avec le mode choisi par le script=`1 514`, code retour `0` ;
- aucun upscale IA ni encodage vidéo complet n'a été lancé ; les caches réels issus du lancement interrompu n'ont pas été supprimés pendant la maintenance ;
- les réglages QTGMC, RealCUGAN, RealESRGAN, CUDA, NVENC, qualité, format de frames et parallélisme n'ont pas été modifiés.

SHA-256 du script installé après correction :

`D402E684461D5803DB522A6FB62B109D8A93759880EB708DD08D3437A4533EA9`

SHA-256 des tests après correction :

`27DC1B90C0E519FBE4872E189100348A3D054D7A39CCC7C2F7BEE22F115C52B8`

## PTS dupliqués pendant l'extraction VFR — 18 août 2026

### Cause établie

Le lancement réel de `hack (2002) [tvdbid-79099]\Season 02` confirme que le mode `passthrough` corrige la duplication CFR sur les autres épisodes, mais S02E03 a échoué séparément pendant l'extraction JPG. Le journal `hack - S02E03 - L'Aile du phénix_extract.log` contient de nombreux `Application provided invalid, non monotonically increasing dts`, puis l'erreur bloquante `Invalid pts (33585) <= last (33585)`, `Error encoding a frame: Invalid argument` et `Conversion failed!`. FFmpeg a donc retourné un code non nul après `33 917` images ; le script a correctement refusé de lancer l'upscale de cette séquence incomplète.

FFprobe compte `34 270` paquets et `34 270` images déclarées pour cette piste, avec `time_base=1/90000`, `r_frame_rate=24000/1001`, `avg_frame_rate=1028100000/42451873` (`24,218013` fps) et une durée vidéo de `1415,062433` secondes. La source contient des PTS vidéo dupliqués : en mode `passthrough`, ils atteignaient tels quels l'encodeur MJPEG, qui exige des PTS strictement croissants.

### Correctif minimal

- ajout de `Get-FrameExtractionTimingPlan` pour les seules sources progressives avec `CadenceAction=off` ;
- maintien de `-fps_mode passthrough` afin de ne dupliquer ni supprimer aucune image ;
- ajout en fin de chaîne de filtres de `setpts=N/(fps_planifie*TB)` et de `-enc_time_base:v filter`, uniquement pour donner à la séquence image temporaire des PTS strictement croissants ;
- IVTC, bob et QTGMC conservent leur chemin `cfr` sans ce filtre ;
- la cadence finale reste calculée après extraction à partir du nombre réel d'images et de la durée source. Les seuils de validation ne sont pas élargis.

### Sauvegardes contrôlées avant modification

- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.ps1.bak_20260818_184243_604_vfr_duplicate_pts` — SHA-256 `D402E684461D5803DB522A6FB62B109D8A93759880EB708DD08D3437A4533EA9`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.Regression.Tests.ps1.bak_20260818_184243_604_vfr_duplicate_pts` — SHA-256 `27DC1B90C0E519FBE4872E189100348A3D054D7A39CCC7C2F7BEE22F115C52B8`
- `C:\ffmpeg\backups\waifu2x-qtgmc-nvidia.CONTEXT.md.bak_20260818_184243_604_vfr_duplicate_pts` — SHA-256 `73F4C490F46F30F5FA633BC320907F55119EFD472D3907CA00CA7939701D0997`

Chaque sauvegarde a été relue et son SHA-256 comparé à sa source avant modification.

### Validation et limites

- RED : le nouveau test échouait avec `Fonction cible introuvable : Get-FrameExtractionTimingPlan` ;
- GREEN : toute la suite de régression réussit, y compris un témoin FFmpeg de `48` images avec PTS dupliqués qui conserve les `48` images sans avertissement de monotonie ;
- smoke réel limité à deux minutes de S02E03 : sans correction, `2 958` images sont produites avec de nombreux DTS non monotones ; avec la normalisation et la base de temps du filtre, les mêmes `2 958` images sont conservées, sans avertissement ni erreur, code retour `0` ;
- aucun upscale supplémentaire ni encodage vidéo complet n'a été lancé pour cette correction ;
- le lot Waifu2x déjà lancé à `13:54:49` est volontairement resté actif et continue S02E09. Il utilise la version chargée avant ce correctif ; S02E03 devra être finalisé lors d'un lancement ultérieur avec le script corrigé ;
- les réglages QTGMC, RealCUGAN, RealESRGAN, CUDA, NVENC, qualité, format de frames et parallélisme ne sont pas modifiés.

SHA-256 du script installé après correction :

`81D2F2B2B47AEEAB243B7CB67C53DE456F1557660000933AD94A7D7A2A62B0C7`

SHA-256 des tests après correction :

`68F30A716228B992F288C02A1543D288DAE3CE822349632297B72EDE74FE243E`

## Purge des frames apres chaque encodage reussi - 19 octobre 2026

Cause : Complete-Reassemble supprimait uniquement le dossier IA _out apres succes ; les frames extraites _in restaient dans le cache jusqu a la purge END du lot.

Correctif minimal : Start-Reassemble recoit InputFrameDir, le conserve dans son contexte et le transmet depuis la boucle principale. Apres sortie encodeur reussie, validation A/V et publication atomique, Complete-Reassemble supprime les deux dossiers _out et _in du seul fichier termine. Les frames pre-extraites du suivant, les autres encodages et les caches workers restent intacts. Les purges START, END et CLEANUP et la politique existante apres echec restent inchangees. Un refus de suppression est journalise avec sa cause, sans invalider le fichier publie ; la purge finale peut retenter.

Validation : RED sur la version initiale (frames entree restantes et erreur de purge non journalisee), puis 67 PASS / 0 FAIL sur la version corrigee, code retour 0. Les nouveaux tests utilisent Complete-Reassemble et de vrais fichiers temporaires, avec encodeur/validateur simules ; ils couvrent succes, mode differe, quatre noms de caches standard/personnalises/workers, preservation des fichiers voisins, echec encodeur, echec synchronisation, collision publication et fichier verrouille. Parseur PowerShell 7 : zero erreur sur script et tests. Aucun encodage ou upscale de production lance et aucun cache reel purge pendant la maintenance.

Un traitement deja charge reste actif (PowerShell PID 28748, RealCUGAN PID 35336 observes avant installation). La modification sur disque prend effet au prochain lancement ; aucun processus utilisateur arrete.

Sauvegardes horodatees avec SHA-256 controles : 
C:\TMP\Codex\Waifu2xQtgmc\backup\20261019_232011
Logs et copies de validation : 
C:\TMP\Codex\Waifu2xQtgmc\purge-par-encodage-20261019_232011
SHA-256 script corrige : 
3DD794CC0A130AB78E75B6F2D4ED35DD06D41D1CE57E2875EAA2276205B828FD
SHA-256 tests : 
93DC2F12CB493A7740209233E94D3708111173085BE8884226388EA67EB70FDE

## Rejet SYNC PRECHECK des AVI MPEG-4 avec PTS absents - 29 octobre 2026

Cause etablie sur RAY THE ANIMATION S01E01 : Get-AvSyncProfile exigeait un PTS par paquet video, alors que 24 195 des 34 524 paquets MPEG-4 de cet AVI ont pts_time=N/A avec des DTS presents. L extraction avait conserve les 34 524 images ; le rejet etait dans la sonde de synchronisation avant IA. Une sonde des images decodees sans genpts laisse aussi le dernier timestamp absent et ne constitue pas un remplacement suffisant.

Correctif minimal : ajout de -fflags +genpts uniquement a la commande FFprobe des paquets video dans Get-AvSyncProfile. FFmpeg reconstitue les PTS absents a partir des DTS ; les PTS presents et les controles existants restent en place. Aucun remplacement manuel PTS=DTS, aucune suppression de paquet, aucun assouplissement des comptes ou tolerances. Documentation officielle : https://ffmpeg.org/ffmpeg-formats.html#Format-Options (fflags/genpts).

Validation : nouveau test d integration sur un AVI MPEG-4 de 12 images avec B-frames, cree par FFmpeg, echec RED avec PTS invalide N/A avant correction puis GREEN avec les 12 timestamps attendus. Un second test verifie le maintien du refus des PTS toujours absents, d un compte incomplet et d une erreur FFprobe non nulle. Suite complete : 69 PASS / 0 FAIL, code retour 0. Parseur PowerShell 7.6.9 : zero erreur sur le script, les tests et le diagnostic.

Verification reelle en lecture seule : les 13 AVI de RAY THE ANIMATION passent Get-AvSyncProfile, avec autant de timestamps que de paquets video et un flux audio mesurable par episode. S01E01 : 34 524 timestamps, 34 524 paquets video, 55 123 paquets MP3. Aucun traitement IA ni encodage complet de production lance. Cette validation prouve la levee du blocage PRECHECK ; elle ne constitue pas une validation d un upscale final complet. Les reglages QTGMC, cadence, CUDA, NVENC, modeles, qualite et parallelisme sont inchanges. Aucun processus utilisateur arrete et aucun cache reel purge pendant cette intervention.

Sauvegardes du script, des tests et du contexte, verifiees par SHA-256 avant modification :
C:\TMP\Codex\Waifu2xQtgmc\backup\20261029_2321_pts_avi

Diagnostic reproductible, captures stdout/stderr, commandes, codes retour, profils reels et journaux RED/GREEN :
C:\TMP\Codex\Waifu2xQtgmc\pts-avi-20261029
Les artefacts temporaires de cette intervention et des tests restent sous C:\TMP\Codex (TEMP et TMP definis uniquement pour les processus de verification).

SHA-256 script corrige : 0B6DC7F63B6B8E61DD7DBE90F2263B717B2496596B11B50A19E5C783184178B0
SHA-256 tests : FB3E30D6CF24EE626F81FAE701E33C0E0F70B4BE84796876E033753C6CA38937

## Ray 03 : faux rejet de cadence et Ray 08 : MPEG-4 packed - 30 octobre 2026

Causes prouvees a partir du journal du lancement 09:28:50 et de FFprobe :
- Ray 03 porte une extension .avi mais son conteneur reel est Matroska. La duree annoncee est 1449.816 s ; sa chronologie video normalisee mesure environ 1430.054 s, avec exactement 34287 paquets et images decodees. Diviser les images par la duree annoncee donnait 23.649208 fps et declenchait cadence observee non normalisable ; la mesure video donne 23.976023 fps.
- Ray 08 est un AVI MPEG-4 packed : 34531 paquets, mais 34530 images decodees, comme les 34530 images effectivement extraites. Assimiler tous les paquets a des images aurait bloque le reassemblage apres l IA.

Correctif limite aux mesures et gardes temporelles :
- Get-AvSyncProfile expose VideoDuration (dernier PTS normalise + une periode a la cadence annoncee) et VideoFrameCount, en conservant VideoPacketCount comme compte brut distinct.
- Pour MPEG-4, la chronologie provient des images decodees, via FFprobe -fflags +genpts -show_frames et best_effort_timestamp_time ; les autres codecs conservent leur sonde par paquets et le controle exact de leur nombre de PTS. Ce decodage ajoute un cout d analyse aux sources MPEG-4 ; aucun changement du moteur d extraction ou de l IA.
- Le profil A/V est obtenu avant la resolution de cadence. Pour off uniquement, la garde verifie le nombre exact d images et de PTS avant IA et utilise la duree video mesuree. Les chemins bob/IVTC conservent leur duree et les tolerances precedentes.
- La garde progressive avant reassemblage et Test-AvSyncOutput utilisent le nombre d images mesure, avec compatibilite des anciens profils exposes sans VideoFrameCount. Le remux restaure toujours les timestamps source et la validation finale reste obligatoire.

Validation : RED puis GREEN sur le rejet Ray 03, la confusion paquets/images packed et la garde de reassemblage ; une extraction avec une seule image manquante est refusee avant IA. Le test MPEG-4 reel de 12 images continue de passer, ainsi que les rejets de PTS illisibles, comptes incomplets et erreurs FFprobe.

Verification sur les deux sources reelles : Get-AvSyncProfile valide ; garde de cadence et garde avant reassemblage acceptees ; simulation d une image extraite manquante refusee. Ray 03 : 34287 images/PTS ; Ray 08 : 34530 images/PTS et 34531 paquets ; cadence retenue 24000/1001, un flux audio mesurable chacun. Les deux extractions de production deja realisees sont documentees dans leurs journaux ; aucune nouvelle extraction ni IA ni encodage de production n a ete lance. Ces controles ne constituent pas une validation d un upscale final complet.

Suite complete : 72 PASS / 0 FAIL, code retour 0. Parseurs PowerShell 7.6.9 : zero erreur sur script, tests et outils de diagnostic. Aucun processus utilisateur arrete, aucun cache reel modifie ou purge. QTGMC, CUDA, NVENC, qualite, modeles, concurrence et restauration finale de la chronologie inchanges.

Sauvegardes du script, des tests et du contexte verifiees par SHA-256 avant modification :
C:\TMP\Codex\Waifu2xQtgmc\backup\20261030_093305_cadence

Preuves, captures FFprobe stdout/stderr et codes retour, profils et journaux RED/GREEN :
C:\TMP\Codex\Waifu2xQtgmc\cadence-avi-20261030_093119
Diagnostics reproductibles : C:\TMP\Codex\Waifu2xQtgmc\Test-CurrentRayTiming.ps1 et Run-FocusedCadenceTests.ps1. TEMP et TMP des tests sont limites a C:\TMP\Codex. Aucun nouvel artefact temporaire cree hors de cette racine.

SHA-256 script corrige : 281A5E9715F222F8B527B8B4DA6807694AF8133A9D45A6FA746A169D4B0212A2
SHA-256 tests : B04D501EA26E810EE02B61AED429845A3127C0B05B9FD8CFF5B05C872F66E28E

## QTGMC introuvable après passage à Python 3.13 et VapourSynth R82 — 6 novembre 2026

Les lancements de Gintama à 15:59:56 et 16:01:12 échouaient au contrôle QTGMC avec ModuleNotFoundError pour havsfunc. Le vspipe du PATH utilisait Python 3.13 et VapourSynth R82. Le module QTGMC était encore installé dans Python 3.12. Un test isolé a aussi confirmé que l'ancienne DLL MVTools utilisait l'API 3, refusée par R82.

Correction dans Python 3.13. Réinstallation de la même révision de havsfunc (5baf9c2), de vsutil 0.8.0 et des plugins QTGMC compatibles de l'installation précédente (ZNEDI3 et ses poids, EEDI3m, RemoveGrainVS et MiscFilters). Installation de MVTools 29 compatible avec l'API 4 depuis le wheel PyPI vérifié par SHA-256. L-SMASH restait disponible dans R82.

Vérification. Échec initial reproduit avec la sonde du script. Après installation, les profils Standard, Ultra et Rapide rendent chacun 8 images à 50 i/s. Le script complet a traité un témoin entrelacé de 1,6 s avec QTGMC, RealCUGAN et HEVC NVENC. Il a publié 80 images à 50 i/s avec une piste audio et contrôle A/V réussi. Le lot Gintama est à relancer. Parseur PowerShell 7 sans erreur, 72 tests de régression réussis et pip check réussi.

Sauvegardes vérifiées : C:\TMP\Codex\Waifu2xQtgmc\backup\20261106_160740_336_python313
Diagnostics et empreintes des composants : C:\TMP\Codex\Waifu2xQtgmc\qtgmc-python313-20261106
Journal du témoin : C:\TMP\Codex\Waifu2xQtgmc\qtgmc-python313-20261106\smoke-160925351\output\_logs\waifu2x-upscale_20261106_160926.log
SHA-256 du script : 281A5E9715F222F8B527B8B4DA6807694AF8133A9D45A6FA746A169D4B0212A2

## Reprise MP3 et réserve disque du lot — 7 novembre 2026

Le lot Gintama a accumulé 323,15 Gio de frames PNG après sept échecs de remux signalant des octets MP3 invalides. L'écriture des PNG s'est bloquée sur C:, puis la redirection des journaux a propagé l'erreur de disque plein.

Le précontrôle audio avant l'upscale combine un décodage strict FFmpeg et un scan MKVToolNix des MP3 copiables. Seules les pistes MP3 signalées passent en FLAC avec compensation temporelle. Le contrôle final exige le décodage intégral de ces pistes et compare leurs bornes à la source. Les pistes copiées conservent l'exigence du nombre exact de paquets. La validation vidéo et la publication atomique s'appliquent toujours.

Une réserve de 8 Gio est vérifiée avant le fichier et pendant extraction, upscale et NVENC. Le remux réserve aussi la taille du candidat sur son volume de sortie. Un manque de réserve ou une redirection défaillante pendant l'activité déclenche l'arrêt du processus géré. Les caches concernés sont purgés après arrêt confirmé. Un échec de remux conserve le candidat NVENC et libère les frames de cet épisode si FFprobe confirme le nombre de paquets vidéo attendu. Une erreur du journal principal reste visible dans la console.

Validation séquentielle sur Windows. Les deux sondes détectent les huit sources Gintama concernées, avec S01E03 sain comme témoin. Un extrait de 9 s a passé extraction, RealCUGAN, HEVC NVENC, remux et contrôle A/V avec audio FLAC. En simulation de réserve basse, arrêt effectif du premier upscale, purge de ses frames et publication du fichier suivant. Le lot complet n'a pas été relancé. Les sept épisodes déjà récupérés et la source préparée pour S01E11–E12 sont dans le dossier de reprise.

Sauvegardes vérifiées : C:\TMP\Codex\Waifu2xQtgmc\backup\20261107_085635_803_resilience
Régression PowerShell 7 : 80 PASS / 0 FAIL
Journal de la simulation : C:\TMP\Codex\Waifu2xQtgmc\20261107_085635_803_resilience\disk-smoke-final\output\_logs\waifu2x-upscale_20261107_091519.log
SHA-256 du script : 7CBB3DC11CD02C6A92236F6D7B9C795FC1F33DD96DB2A48BE8B7317CA87C7201

## Extension de la réparation audio à AAC, FLAC et Opus — 7 novembre 2026

La sonde FFmpeg sélectionne maintenant les pistes MP3, AAC, FLAC et Opus. Elle lit les diagnostics du décodeur de la piste, en plus du code retour, et vérifie le CRC. En pratique, un en-tête AAC invalide a retourné un code spécifique, un CRC FLAC invalide n'a été détecté qu'en mode strict, et une trame Opus invalide a produit un diagnostic malgré un code 0. Une erreur de lecture ou de ressources ne déclenche pas la conversion. Le scan MKVToolNix complémentaire reste propre au MP3.

Seules les pistes signalées sont reconstruites en FLAC. Le script vérifie le décodage du FLAC et les bornes audio à 32 ms près. La comparaison exclut le pré-roll de la source lorsqu'il précède le départ audio déclaré, et conserve le début réel du FLAC publié. Les pistes copiées conservent le contrôle du nombre de paquets. Les portions source irrécupérables ne sont pas reconstituées.

Quatre témoins MKV valident la réparation, dont AAC à 8 kHz et un fichier multipiste Opus. Les pistes saines de la fixture multipiste gardent leurs codecs et leurs nombres de paquets. Les sondes de détection vérifient également des témoins sains par codec et les anciens cas MP3 Gintama. Le lot séquentiel Gintama continue sur le script déjà chargé. Le nouveau fichier installé est lu au prochain lancement.

Sauvegarde SHA-256 vérifiée : C:\TMP\Codex\Waifu2xQtgmc\backup\20261107_161254_181_audio-multicodec
Régression PowerShell 7 : 83 PASS / 0 FAIL
Validation audio-vidéo : C:\TMP\Codex\Waifu2xQtgmc\20261107_161254_181_audio-multicodec\av-tests\final-validation.json
SHA-256 du script installé : 865B211113945EC01DEBD8394B233359B24A961E98FA08BF0E07D028554F228F

## Reprise du remux après perte silencieuse de paquets audio — 8 novembre 2026

Sur S01E29, l'AVI source et le candidat NVENC contiennent les mêmes 61 656 paquets MP3. Le dernier paquet, à 1479,720 s, contient 218 octets alors que son en-tête annonce une trame de 576 octets. FFmpeg le décode sans erreur. mkvmerge a terminé avec le code 0 après avoir écarté ce dernier paquet. La validation a donc bloqué le MKV retimé.

Pour les fichiers progressifs, si la validation ne signale que des paquets manquants sur des pistes MP3, AAC, FLAC ou Opus, le script effectue une seule reprise audio. Il vérifie le nombre de paquets vidéo du candidat NVENC, copie le HEVC aux timestamps restaurés, récupère l'audio dans le candidat antérieur au remux et convertit seulement les pistes concernées en FLAC. Une nouvelle validation A/V et un décodage strict du FLAC précèdent la publication atomique. Les candidats intermédiaires sont supprimés après publication. Si la reprise échoue, le candidat vidéo complet reste disponible et ses frames temporaires sont libérées.

S01E29 a été reproduit sur les vrais artefacts. Le résultat de reprise contient 35 479 images, le même SHA-256 vidéo que le candidat retimé, une piste FLAC décodable et un écart vidéo maximal de 0,5 ms par rapport à la source. Cette vérification utilise la vidéo déjà encodée.

Sauvegardes vérifiées : C:\TMP\Codex\Waifu2xQtgmc\backup\20261108_203920_310_reprise-paquets-audio
Suite PowerShell 7 : 85 PASS / 0 FAIL
Preuve S01E29 : C:\TMP\Codex\Waifu2xQtgmc\20261108_203920_310_reprise-paquets-audio\production-proof\result.json
SHA-256 du script installé : 0A8202AF70113B871BDA9E66CD37537AE189118FD73B38172A69A34E145BC97B


## Reprise automatique après échec du remux — 8 novembre 2026

Pour S02E05, le remux a été refusé car C: disposait de 8,16 Gio pour un seuil de 8,47 Gio. Les frames de cet épisode ont été libérées après l'échec. Le script vérifie désormais le nombre de paquets du candidat NVENC, purge uniquement les frames de l'épisode et vérifie une nouvelle fois la réserve avant de lancer le remux. La même purge ciblée libère la place avant la reprise audio lorsqu'un candidat vidéo complet est disponible.

Le dossier _waifu2x_work reçoit les MKV de travail sur le volume de sortie. Seul le MKV validé prend le nom final. En progressif, le script enregistre le candidat NVENC terminé avant le remux. Au prochain lancement, une source et un profil identiques permettent de le reprendre avant l'extraction si FFprobe confirme le nombre attendu de paquets vidéo sans erreur. La clé de reprise tient compte du script, des réglages effectifs et des empreintes du moteur et des modèles. Le remux, le contrôle A/V et la publication atomique suivent le chemin normal. Les fichiers historiques sont conservés sur place.

Les deux nouveaux tests ont échoué avec le script précédent et réussissent avec le correctif. Les 87 tests de régression réussissent. Un témoin MP3 a parcouru RealCUGAN et HEVC NVENC. Après un échec injecté au premier remux, le second lancement a publié 216 images HEVC et 376 paquets FLAC sans nouvelle extraction ni nouvel encodage. FFprobe et le décodage strict du FLAC n'ont signalé aucune erreur.

Sauvegardes vérifiées. C:\TMP\Codex\Waifu2xQtgmc\backup\20261108_210657_026_reprise-publication
Journaux du témoin. C:\TMP\Codex\Waifu2xQtgmc\20261108_210657_026_reprise-publication\smoke-verifie

SHA-256 du script installé. 03A3ECA3C70DDD40DB283FD77630D090830359654F26E6E9792BAABCC2251F3D
