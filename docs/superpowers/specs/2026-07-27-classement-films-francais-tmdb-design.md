# Conception — consolidation films français et TMDB

Date : 2026-07-27
Statut : approuvée par l'utilisateur
Script cible : `C:\ffmpeg\Classement_films.ps1`

## Objectif

Consolider la détection des films français et l'accès TMDB sans refonte globale
du classement. Tous les films français doivent rejoindre le dossier frère
`films_france`; les séries restent prioritaires dans `06_series`.

## Périmètre

- une seule décision française structurée et testable ;
- langue originale `fr` ou pays TMDB `FR` comme preuves principales ;
- marqueurs locaux explicites `[FR]`, `(FR)` ou dossier exactement nommé
  `french`, `francais` ou `français` ;
- liste statique utilisée uniquement sans métadonnée TMDB exploitable ;
- suppression du casting comme critère de nationalité ;
- priorité `série -> français -> autres catégories` ;
- résolution canonique de `films_france` comme frère de `LibraryRoot` ;
- un seul chemin de recherche TMDB pour le préchargement et le traitement ;
- cache TMDB versionné avec états `Found` et `NotFound` ;
- absence de cache persistant pour les erreurs réseau, 401, 403 ou 429 ;
- clé TMDB absente de la valeur par défaut du script ;
- préférence d'erreur bloquante et contrôle effectif de `StopRoot`.

## Hors périmètre

- aucun `-Apply` sur `Y:` ou sur le NAS ;
- aucune modification du lanceur batch historique dans ce jalon ;
- aucune reprise intégrale de l'ancien chantier de déplacement transactionnel ;
- aucun découpage du script principal en module PowerShell ;
- aucune modification des règles de saga, réalisateur, univers ou genre au-delà
  de leur passage après la décision française.

## Décision française

`Get-FrenchMovieDecision` retourne toujours :

- `IsFrench` : booléen ;
- `Reason` : motif stable pour le CSV ;
- `Evidence` : preuve lisible ;
- `TmdbStatus` : état de résolution reçu.

Ordre des preuves :

1. marqueur local explicite ;
2. langue originale TMDB `fr` ;
3. pays de production ou d'origine TMDB `FR` ;
4. liste statique uniquement si TMDB n'a pas retourné de fiche ;
5. aucune preuve : film non français.

Une fiche TMDB trouvée mais non française interdit le rattrapage par la liste
statique. La présence d'un acteur français n'a aucun effet.

## TMDB et cache

`Invoke-TmdbRequest` construit toutes les requêtes, applique un maximum de trois
tentatives avec temporisation progressive et retourne un état explicite.

`Get-TmdbMovieLookupResult` et `Get-TmdbTvLookupResult` utilisent les mêmes
helpers de sélection et de conversion. Les wrappers historiques
`Get-TmdbMovieMetadata` et `Get-TmdbTvMetadata` restent disponibles pour ne pas
casser les autres fonctions.

Le préchargement devient séquentiel et appelle le même résolveur. Ce choix
privilégie la stabilité et supprime le second moteur réseau dupliqué.

Le cache version 2 enregistre :

- `Found` avec les métadonnées ;
- `NotFound` uniquement après une réponse TMDB valide sans résultat ;
- la date UTC de récupération.

Les anciens objets sont enveloppés en `Found`. Les anciennes valeurs `null`,
impossibles à qualifier, sont ignorées afin d'être recherchées de nouveau. La
sauvegarde utilise un fichier temporaire puis un remplacement atomique.

## Destination

`Resolve-FrenchMoviesRoot` calcule :

`<parent canonique de LibraryRoot>\films_france`

La fonction valide le nom final et le parent. Le plan conserve
`RelativeClass = films_france` et utilise une destination absolue séparée, sans
segment `..`.

## Sécurité d'exécution

- `#Requires -Version 7.0` ;
- `Set-StrictMode -Version Latest` ;
- `$ErrorActionPreference = 'Stop'` ;
- garde de chargement par point pour tester les fonctions sans lancer le flux ;
- `try/catch/finally` autour du flux principal ;
- sauvegarde du cache dans `finally` ;
- `Invoke-EmptyDirectoryCleanup` refuse la racine, tout chemin extérieur et
  tout point d'analyse avant de proposer une suppression.

## Validation

Les tests locaux doivent prouver :

- `Friday` et `Frost Nixon` ne correspondent pas à `[FR]` ;
- un vrai marqueur `[FR]` correspond ;
- langue `fr` et pays `FR` correspondent ;
- un casting français seul ne correspond pas ;
- une fiche TMDB non française n'est pas remplacée par la liste statique ;
- un film français avec une saga reste prioritaire vers `films_france` ;
- une série française reste dans `06_series` ;
- la destination frère est exacte ;
- les états du cache sont explicites ;
- le préchargement parallèle dupliqué a disparu ;
- `StopRoot` et les chemins extérieurs résistent au nettoyage ;
- le parseur PowerShell retourne zéro erreur ;
- aucun test ne touche `Y:` et aucun `-Apply` réel n'est exécuté.
