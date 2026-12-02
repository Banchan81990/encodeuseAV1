# Correction QTGMC interactif et publication CQ fixe

## Contexte constaté

L'exécution interactive du 15 août 2026 a traité 70 épisodes avec `av1_nvenc`, CQ fixe 23, `Jobs=2` et QTGMC Slow. Les paramètres enfants contenaient bien `DeinterlaceFilter=qtgmc`, mais pas `ForceDeinterlace`. Les sources annonçaient `field_order=progressive`; le script a donc ignoré QTGMC. Les encodages terminés ont ensuite été validés puis rejetés avec `SkippedNoSizeGain`, car leur taille dépassait celle des sources. L'arrêt final portait le code Windows `0xC000013A`, qui indique une interruption de console et non une erreur NVENC.

Les fichiers `vapoursynth-filter-plan.json` SMDegrain observés dans les mêmes dossiers de logs provenaient d'une exécution antérieure. La réutilisation du même dossier par cible mélange actuellement les artefacts de plusieurs lancements.

## Comportement retenu

### QTGMC interactif

- Le choix interactif explicite `4. qtgmc` force le désentrelacement.
- Les profils restent inchangés : Standard=`slow`, Ultra=`slow` avec l'option Ultra, Rapide=`fast`.
- La valeur forcée est propagée aux enfants lorsque `Jobs=2`.
- L'interface affiche clairement `force` au lieu de `auto-detection si non force` pour ce choix.
- La compatibilité CLI est préservée : `-DeinterlaceFilter qtgmc` sans `-ForceDeinterlace` conserve l'auto-détection historique; l'appelant CLI doit fournir `-ForceDeinterlace` pour forcer.
- Les choix interactifs `bwdif` et `yadif` conservent leur auto-détection actuelle.

### Publication en qualité fixe

- Une sortie temporaire valide produite en CQ NVENC fixe ou CRF fixe est publiée même si elle est égale ou supérieure à la taille source.
- Le contrôle final `SkippedNoSizeGain` reste actif pour les modes de recherche VMAF.
- Le cas VMAF anticipé `NoSizeGainAtTargetVmaf` reste inchangé.
- Les validations de conteneur, audio, synchronisation, HDR et attachements restent obligatoires avant publication.

### Isolation des journaux

- Chaque processus de lancement crée un identifiant de logs horodaté incluant le PID.
- `Get-DefaultLogDirectory` place les journaux dans `_abav1_logs\<cible>\<identifiant-lancement>`.
- Les journaux précédents sont conservés; aucun fichier de log existant n'est supprimé ou écrasé.
- Le chemin effectif continue d'être porté par le résultat d'encodage et le rapport CSV.

## Architecture minimale

Trois petits helpers testables isolent les décisions sans refondre le pipeline :

1. `Resolve-InteractiveDeinterlacePlan` transforme les choix du menu en plan `{ Filter, Force, QtgmcPreset, QtgmcUltra }`.
2. `Add-DeinterlaceSettingsToChildParameters` sérialise ce plan vers la table de paramètres enfant.
3. `Test-ShouldSkipFinalOutputWithoutSizeGain` limite le refus final aux modes non fixes.

`Get-DefaultLogDirectory` reçoit un identifiant de lancement optionnel afin d'être déterministe dans les tests. Le script initialise l'identifiant effectif une seule fois par processus.

## Gestion des erreurs et compatibilité

- Aucun changement n'est apporté aux prérequis VapourSynth, à la génération QTGMC, à FFmpeg, à ab-av1 ou aux paramètres NVENC.
- Une interruption `0xC000013A` reste une interruption opérateur; elle ne sera pas transformée artificiellement en succès.
- Les dossiers temporaires récents issus d'une interruption ne sont pas supprimés automatiquement par cette correction.
- Aucun traitement long des 70 épisodes ne sera relancé pendant la validation.

## Stratégie TDD

- Test RED : QTGMC interactif Standard/Ultra/Rapide produit toujours `Force=$true`.
- Test RED : bwdif/yadif interactifs restent non forcés.
- Test RED : le plan QTGMC forcé ajoute `ForceDeinterlace=$true` aux paramètres enfant.
- Test RED : un mode CQ/CRF fixe ne déclenche pas le refus final, même avec une sortie plus grande.
- Test RED : le mode VMAF conserve le refus quand la sortie est supérieure ou égale à la source.
- Test RED : deux identifiants de lancement produisent deux dossiers de logs différents sous la même cible.
- Validation GREEN : nouvelle suite ciblée, quatre suites existantes (97 tests), analyse AST, recherche de doublons de fonctions et PSScriptAnalyzer sans erreur de sévérité `Error`.

## Critères d'acceptation

1. Choisir QTGMC dans le menu garantit que QTGMC sera exécuté même si FFprobe déclare la source progressive.
2. `Jobs=2` reçoit explicitement `ForceDeinterlace` pour ce cas.
3. Un CQ fixe valide n'est plus transformé en `SkippedNoSizeGain`.
4. Les modes VMAF conservent leur politique de gain de taille.
5. Une nouvelle exécution ne mélange plus ses fichiers de logs avec ceux d'une exécution précédente.
6. Toutes les validations statiques et les 97 tests existants restent verts.
