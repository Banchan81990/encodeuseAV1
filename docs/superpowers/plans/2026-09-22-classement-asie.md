# Classement des films asiatiques

Objectif confirmé : destination sœur `Y:\Movies\films_asie`, toute l'Asie, Inde et Moyen-Orient inclus.

Conception : utiliser les pays d'origine TMDB ; uniquement s'ils sont absents ou vides, utiliser les pays de production. Aucune déduction à partir du titre, de la langue du doublage ou du casting. Périmètre : Asie ONU M49 et code TW utilisé par TMDB ; RU et EG exclus. Les séries, les correspondances ambiguës et les règles françaises restent prioritaires. Les films asiatiques précèdent les sagas, réalisateurs et genres. Exclure ces films de l'index de consolidation dynamique et changer la version de cet index.

Contraintes : PowerShell 7 Windows, modification ciblée de Classement_films.ps1, sauvegarde horodatée avec SHA256. Conserver les protections de déplacement, collisions et fichiers associés. Aucun déplacement sur la médiathèque pendant cette intervention ; les tests d'application utilisent un répertoire local isolé. Aucun changement au lanceur ni aux paramètres publics.

Exécution séquentielle (skills writing-plans, test-driven-development et verification-before-completion) :

- [x] Reproduire l'absence de destination asiatique avec Test-ClassementAsianOrigin.ps1 : Japon, Inde, Moyen-Orient, repli production, origine étrangère, absence de fiche, priorité séries/français/sagas.
- [x] Sauvegarder puis ajouter Get-AsianMovieDecision et Resolve-AsianMoviesRoot ; brancher la décision dans Get-Classification et Build-DynamicLibraryTmdbIndex ; intégrer création/contrôle de la destination et racine de déplacement.
- [x] Vérifier les tests asiatiques et les 16 tests de correction française, la syntaxe et PSScriptAnalyzer. Vérifier le script complet en simulation puis application sur une fixture avec cache TMDB isolé et fichiers associés ; contrôler les rapports et l'absence de requêtes réseau.
- [x] Relire le diff, consigner les résultats et fournir le comportement final, avec distinction entre tests locaux et médiathèque.

Auto-revue : destination et périmètre confirmés par l'utilisateur. La demande autorise la modification ; exécution dans cette session sans délégation. Le dossier films_asie a été trouvé sur disque. Les films déjà gérés dans 02_films ne font pas l'objet d'une migration globale.

Résultats : 30 tests de classement asiatique et 16 tests de correction française réussis. SyntaxErrors=0 ; aucune erreur PSScriptAnalyzer. Intégration complète simulation, WhatIf, Apply : 4 vidéos et 4 NFO, destinations/contenus contrôlés, requêtes TMDB=0. Exclusion de l'index dynamique vérifiée avec témoins japonais, français et américain. Aucun déplacement sur Y:.

Sauvegarde : C:\ffmpeg\Classement_films.ps1.bak.20260922_113122.asian-origin
SHA256 avant : 38E5EA41FC7905746AC87C1CC516EC1AFDB6CC66C6BA1C5F2C8EF48BDEF068B4
SHA256 après : F21BD70EB31358D3411990DA1AF01B6A9E1BF092108E2D50CDDEFD9B3906EEAA
Rapports : C:\ffmpeg\logs\asian-fixture-20260922_113325_930

Revue : deux nouvelles fonctions ; fonctions existantes modifiées uniquement Get-Classification et Build-DynamicLibraryTmdbIndex. Intégration principale limitée à la version d'index, la racine asiatique, son précontrôle et la sélection de la racine pour Invoke-PlannedBundleMove. Aucune modification des protections de déplacement ni des paramètres publics.
