# Correction des horodatages audio dans la variante adaptative

## Diagnostic prouve

`Le Grand Restaurant (1966).mkv` contient une video de 5225,000 s et une piste DTS selectionnee de 5225,003 s. La commande audio generee par la variante adaptative place `aresample=async=1:first_pts=0` apres loudnorm et ne reconstruit pas les PTS avant le traitement.

Sur ce fichier, FFmpeg signale `Failed to compensate for timestamp delta of 5224.992167`, puis 17 473 avertissements `Queue input is backward in time` ou `Non-monotonic DTS`. Le remux obtient alors une duree audio artificielle de 5565,006 s, soit une derive introduite de 340,003 s.

La version multipilot de reference contient deja la correction validee : reconstruction des PTS depuis le nombre d'echantillons avec `asetpts=N/SR/TB` avant loudnorm, et suppression de `aresample=async=1:first_pts=0` apres loudnorm.

## Approches evaluees

1. **Portage minimal du correctif de reference — retenu.** Corriger uniquement `Get-AudioSyncFilterParts`, sans toucher aux parametres Opus, loudnorm, a la selection audio, au mux, a la video ou a ab-av1.
2. Ajouter un second encodage audio automatique apres echec de validation. Cette approche gaspille un encodage complet et masque la cause racine ; elle n'est pas retenue.
3. Assouplir ou supprimer la validation de synchronisation. Cette approche publierait une sortie incorrecte ; elle est rejetee.

## Comportement retenu

- Action `none` : `PreLoudnormFilter='asetpts=N/SR/TB,'` et `PostLoudnormFilter=''`.
- Action `trim-audio` : appliquer `atrim=start=<valeur>,asetpts=N/SR/TB,` avant loudnorm.
- Action `delay-audio` : reconstruire d'abord les PTS ; appliquer uniquement `adelay=<ms>:all=1,` apres loudnorm.
- Conserver l'`atrim=end` existant et son `asetpts=PTS-STARTPTS` final : les PTS ont deja ete reconstruits en amont et cette etape ne recree pas les irregularites source.
- Conserver la validation transactionnelle actuelle : aucune sortie finale n'est publiee si la derive reste hors tolerance.

## Strategie TDD et verification

- Ajouter un test Pester qui importe les vraies fonctions du script par AST et verifie les trois actions `none`, `trim-audio` et `delay-audio`.
- Observer le RED sur le script actuel : absence de `asetpts=N/SR/TB` et presence de `aresample=async=1:first_pts=0`.
- Appliquer le changement minimal, puis observer le GREEN.
- Verifier le parsing PowerShell, les doublons de fonctions, PSScriptAnalyzer et les suites existantes pertinentes.
- Executer un temoin audio reel sur `Le Grand Restaurant (1966).mkv`, controler le code de sortie, les avertissements temporels, la monotonie des paquets et la duree remuxee.

## Compatibilite et impacts

- Interface publique : aucun nouveau parametre et aucun changement de menu.
- Video, grain, VapourSynth, CRF/VMAF, ab-av1, staging et publication : inchanges.
- Performance : pas de passe supplementaire ; le traitement audio reste en une passe apres la mesure loudnorm.
- Stabilite : la base temporelle depend du nombre reel d'echantillons decodes et non des PTS source defectueux.
