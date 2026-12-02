# Purge automatique des caches `_tmp_frames`

Date : 16 août 2026  
Script concerné : `C:\ffmpeg\waifu2x-qtgmc-nvidia.ps1`

## Objectif

Purger le cache de frames géré par le lot courant :

1. à chaque lancement ou relance, avant tout traitement multimédia ;
2. à la fin normale du lot, même si un ou plusieurs épisodes ont échoué ;
3. après `Ctrl+C`, exception fatale ou autre cleanup d'urgence, une fois les processus gérés arrêtés.

La purge ne doit jamais viser les sources, les journaux, les fichiers `.partial`, les sorties finales ou un autre répertoire arbitraire.

## État actuel

- Le script crée `$TempDir` sous la sortie (`_tmp_frames`) ou sous une racine personnalisée (`_waifu2x_tmp_frames`).
- Les workers parallèles utilisent des variantes suffixées `_wN`.
- Les frames d'un épisode validé sont déjà supprimées individuellement.
- Le répertoire global n'est supprimé en fin de lot que si `$failCount -eq 0`.
- Les interruptions et les échecs conservent actuellement les frames.
- Le cache réel audité contient 109 029 fichiers pour 98,58 Gio.

## Conception approuvée : option B

### Helper unique

Ajouter un helper testable chargé de purger un cache géré. Il reçoit le chemin du cache et sa racine autorisée.

Avant toute suppression, il doit :

- résoudre les deux chemins en chemins absolus ;
- vérifier que le cache est un enfant direct de la racine autorisée ;
- accepter uniquement les feuilles `_tmp_frames`, `_tmp_frames_wN`, `_waifu2x_tmp_frames` et `_waifu2x_tmp_frames_wN` ;
- refuser une racine, un chemin vide, un chemin identique à la racine, un lien ou reparse point, et toute feuille non reconnue ;
- traiter un cache absent comme un succès idempotent ;
- supprimer récursivement le cache autorisé ;
- vérifier ensuite que le chemin n'existe plus ;
- produire un résultat structuré contenant succès, chemin, nombre de fichiers, octets libérés et diagnostic.

Le helper ne recrée pas le dossier : le point d'appel de démarrage le recrée explicitement après une purge réussie.

### Purge au lancement

Après validation de `InputDir`, résolution de `OutputDir`, de la racine temporaire et du chemin final `$TempDir`, mais avant `New-Item $TempDir` et avant toute sonde/extraction/upscale :

1. appeler le helper ;
2. arrêter le lancement avec un diagnostic précis si la purge est refusée ou incomplète ;
3. recréer `$TempDir` vide ;
4. enregistrer le chemin et sa racine dans l'état global du cleanup ;
5. journaliser le nombre de fichiers et l'espace libéré dès que le journal global est disponible.

Le prochain lancement supprimera donc le cache existant de 98,58 Gio.

### Purge en fin normale

Après drainage des encodages différés et avant le résumé final :

- purger `$TempDir` sans condition sur `$failCount` ;
- conserver les `.partial`, journaux et sorties ;
- signaler toute purge incomplète comme une erreur de lot et forcer un code final non nul ;
- journaliser les compteurs de purge.

### Purge après interruption ou erreur fatale

Dans `Invoke-ScriptCleanup` :

1. empêcher la réentrance comme actuellement ;
2. arrêter et finaliser tous les processus gérés ;
3. traiter les artefacts d'encodage et libérer les sémaphores ;
4. seulement ensuite, purger le cache enregistré avec le même helper ;
5. journaliser l'échec éventuel sans masquer la cause initiale ;
6. libérer le verrou du pipeline.

Aucune suppression n'est tentée tant qu'un processus géré peut encore lire ou écrire des frames.

## Workers et `TempDir` personnalisé

- Le parent purge son cache propre.
- Chaque worker ne purge que sa feuille suffixée `_wN`.
- Une racine personnalisée est autorisée, mais seule la feuille interne créée par le script peut être supprimée.
- La racine personnalisée elle-même n'est jamais supprimée.

## Journalisation

Messages attendus :

- `TEMP PURGE START` au lancement ;
- `TEMP PURGE END` en fin normale ;
- `TEMP PURGE CLEANUP` après interruption ou erreur fatale ;
- chemin absolu, nombre de fichiers et Gio libérés ;
- diagnostic explicite en cas de refus de sécurité ou de suppression incomplète.

## Tests

Cycle RED-GREEN obligatoire pour :

1. cache autorisé supprimé avec ses descendants ;
2. cache absent accepté ;
3. feuilles worker acceptées ;
4. chemin égal à la racine refusé ;
5. feuille arbitraire refusée ;
6. chemin situé hors de la racine refusé ;
7. reparse point refusé ;
8. appel de démarrage placé avant la recréation de `$TempDir` ;
9. fin normale sans condition `$failCount -eq 0` ;
10. cleanup d'urgence placé après l'arrêt/finalisation des processus ;
11. sources, `.partial`, journaux et sorties témoins inchangés.

Validation finale : suite complète de régression, parseur PowerShell 7, PSScriptAnalyzer sans erreur et smoke test dans un répertoire temporaire contrôlé. Aucun upscale ni encodage complet ne sera lancé.

## Limites assumées

- La reprise à partir des frames est volontairement supprimée par cette politique.
- Les `.partial` restent récupérables par remux ou autre procédure dédiée.
- Un arrêt électrique ou une terminaison forcée du processus peut empêcher le cleanup immédiat ; le lancement suivant purgera alors le cache résiduel.
