# Sagas dans films_asie

Destination confirmée par l'utilisateur : Y:\Movies\films_asie. Les dossiers déjà présents sont directement sous cette racine : Election - Saga, Infernal Affairs - Saga, Le Syndicat du Crime - Saga, Les 3 Royaumes - Saga, Police Story - Saga.

Conception et périmètre : réutiliser ces dossiers, créer <Nom> - Saga à partir de MinSagaSize films distincts (défaut 2), compter séparément les sagas asiatiques. Réutiliser aussi les éventuels dossiers historiques 01_collections\sagas. Lorsqu'un nouveau volet arrive, regrouper le précédent encore à la racine si le cache TMDB complet et validé identifie sa saga. Aucune requête réseau pour parcourir les premiers volets déjà classés. Les dossiers réalisateur existants ne sont pas migrés. Les fichiers associés suivent les règles existantes du script. Une saga existante peut être réutilisée même sous le seuil, pour respecter l'organisation manuelle.

Exécution séquentielle :

- [x] Vérifier le chemin et les cinq dossiers réels en lecture seule.
- [x] Reproduire l'absence de gestion des sagas avec Test-ClassementAsianSagas.ps1.
- [x] Sauvegarder et modifier : Get-AsianSagaContext, Get-Classification, préparation des index et du plan, sélection de la racine source lors du regroupement.
- [x] Vérifier syntaxe, erreurs PSScriptAnalyzer et les 46 tests antérieurs ; vérifier deux films/seuil 2, deux films/seuil 3, deux copies d'un seul film.
- [x] Valider simulation, WhatIf, application locale et relance sans mouvement ; relire le diff final.

Sauvegarde : C:\ffmpeg\Classement_films.ps1.bak.20260922_114940.asian-sagas
SHA256 avant : F21BD70EB31358D3411990DA1AF01B6A9E1BF092108E2D50CDDEFD9B3906EEAA
SHA256 après : C8F8A1CD359D308F4014E2721E3E6ECD2A4C5F46A663784302708C77E9253B39

Validation réelle en lecture seule : les cinq sagas présentes sont reconnues sous leur nom exact, zéro requête TMDB. Aucun déplacement NAS exécuté pendant l'intervention.

Validation finale : simulation, WhatIf, Apply et relance réussis sur C:\ffmpeg\logs\asian-sagas-20260922_115233_410. 15 fichiers déplacés localement avec contenu contrôlé ; aucun mouvement à la relance, aucune requête TMDB. Le diff de fonctions se limite à Get-AsianSagaContext (ajout) et Get-Classification ; l'intégration principale prépare les destinations, sépare les comptages, ajoute le regroupement au plan et utilise la racine source asiatique pour ce regroupement. Aucune modification des primitives de déplacement ou de collision.

