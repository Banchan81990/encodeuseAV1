# Correction des chemins source littéraux Waifu2x

Date : 10 août 2026

## Objectif

Permettre à `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1` d'accepter et de parcourir un dossier source dont le nom contient des caractères PowerShell wildcard, notamment `C:\Users\ben\Downloads\a encoder\.hack SIGN (2002) [tvdbid-79099]`.

## Cause confirmée

Le dossier existe et contient 27 vidéos prises en charge. `Test-Path -LiteralPath` le reconnaît, alors que `Test-Path -Path` renvoie `False` parce que `[tvdbid-79099]` est interprété comme une classe de caractères wildcard. Le script reproduit ainsi l'erreur avec le code retour `1`.

Le même chemin est ensuite transmis à `Resolve-Path -Path` et à quatre appels `Get-ChildItem -Path`, ce qui déplacerait la panne vers la préanalyse ou la collecte si seul le premier contrôle était corrigé. Le test RED du script complet a aussi démontré que les chemins dérivés de `$InputDir` atteignent le journal, les fichiers QTGMC et les dossiers temporaires : leurs cmdlets doivent également être littérales sous peine de déplacer encore la panne.

## Correction retenue

Appliquer les variantes littérales aux huit opérations qui consomment directement `$InputDir` :

- deux contrôles du sélecteur interactif avec `Test-Path -LiteralPath` ;
- le contrôle commun avec `Test-Path -LiteralPath` ;
- la résolution canonique avec `Resolve-Path -LiteralPath` ;
- les collectes récursive et non récursive de la préanalyse avec `Get-ChildItem -LiteralPath` ;
- les collectes récursive et non récursive du traitement avec `Get-ChildItem -LiteralPath`.

Appliquer le même contrat, sans changer leur logique, aux opérations de lecture, écriture, copie, test et suppression portant sur les chemins qui en dérivent (`$GlobalLogFile`, `$detectLog`, `$InputFile`, `$vpyFile`, journaux workers, `$framesInDir` et `$TempDir`). Les chemins fixes des exécutables et modèles ne sont pas concernés.

Les paramètres `-Include`, `-File` et `-Recurse` restent inchangés. Leur résultat avec `-LiteralPath` a été comparé sur le dossier réel : 27 vidéos, ensemble identique à une collecte littérale filtrée par extension.

## Invariants

- Aucun réglage QTGMC, cadence, débruitage, modèle IA, CUDA, NVENC, qualité, parallélisme ou publication n'est modifié.
- Aucun encodage vidéo complet n'est lancé pendant la validation.
- Les sources, sorties, frames temporaires, caches et fichiers `.lwi` sont préservés.
- Une sauvegarde horodatée du script, des tests et du contexte est créée et contrôlée par SHA-256 avant modification.

## Vérification

1. Ajouter un test de régression qui lance réellement le script enfant sur un dossier temporaire contenant `[tvdbid-79099]`, sans vidéo correspondante, avec l'auto-élévation désactivée.
2. Constater que ce test échoue avant correction avec le diagnostic « dossier n'existe pas ».
3. Appliquer les huit substitutions de `$InputDir` et les substitutions littérales des chemins dérivés identifiés par l'audit.
4. Vérifier que le test atteint la sortie normale « Tous les fichiers sont déjà traités » avec le code `0`.
5. Exécuter le parseur PowerShell 7, la suite de régression complète et PSScriptAnalyzer.
6. Relancer le script sur le dossier réel avec une extension volontairement absente afin de valider le chemin et la collecte sans encoder de vidéo.
7. Mettre à jour le contexte et ses empreintes finales.

## Limite de dépôt

`C:\ffmpeg` n'est pas un dépôt Git. La spécification et le plan sont donc enregistrés localement mais ne peuvent pas être commités dans ce répertoire.
