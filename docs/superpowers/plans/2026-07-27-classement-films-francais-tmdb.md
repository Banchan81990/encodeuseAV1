# Classement films français et TMDB Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans
> to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for
> tracking.

**Goal:** Consolider la décision française et TMDB dans
`C:\ffmpeg\Classement_films.ps1` en conservant la version installée actuelle
comme base.

**Architecture:** Le script reste monolithique, mais les décisions pures sont
isolées dans des fonctions testables. Le préchargement et le traitement normal
partagent le même résolveur TMDB et le même format de cache. Les tests chargent
les fonctions via l'AST PowerShell et utilisent uniquement des chemins locaux
temporaires.

**Tech Stack:** Windows 11 25H2, PowerShell 7.6.3, cmdlets PowerShell natives,
.NET, PSScriptAnalyzer 1.25.0, banc de tests PowerShell autonome.

**Execution status:** Completed locally on 2026-07-27. The final verification
must be rerun before reporting completion; no NAS `-Apply` is authorized by
this plan.

## Global Constraints

- Utiliser uniquement PowerShell 7 sous Windows 11 25H2.
- Ne lancer aucun `-Apply` sur `Y:` ou sur un partage réseau.
- Créer et vérifier une sauvegarde horodatée avant de modifier le script.
- Sauvegarder aussi `tmdb_cache.json` avant d'introduire le schéma version 2.
- Ne jamais afficher la clé TMDB.
- Ne supprimer ni cache, ni média, ni ancienne copie.
- Utiliser `apply_patch` pour les modifications de contenu.
- Conserver les motifs existants non concernés.

---

### Task 1: Sauvegarder la base et créer les tests rouges

**Files:**
- Back up: `C:\ffmpeg\Classement_films.ps1`
- Back up: `C:\ffmpeg\tmdb_cache.json`
- Create: `C:\ffmpeg\Classement_films.Tests.ps1`

**Interfaces:**
- Produces: `Import-TargetFunction`, `Assert-True`, `Assert-Equal`,
  `Invoke-TestCase`.

- [ ] Vérifier le SHA-256 et l'absence d'erreur AST de la base.
- [ ] Copier le script et le cache vers des noms
  `.bak_yyyyMMdd_HHmmss`, puis comparer leurs SHA-256.
- [ ] Créer un banc autonome qui extrait les fonctions du script avec
  `System.Management.Automation.Language.Parser`.
- [ ] Ajouter les cas français, priorité, cache, source statique et nettoyage
  décrits dans la spécification.
- [ ] Exécuter :

```powershell
& (Get-Command pwsh.exe -CommandType Application -ErrorAction Stop).Source `
    -NoProfile `
    -File 'C:\ffmpeg\Classement_films.Tests.ps1'
```

Expected: au moins un test échoue avant le correctif.

### Task 2: Centraliser la décision française et sa destination

**Files:**
- Modify: `C:\ffmpeg\Classement_films.ps1`
- Test: `C:\ffmpeg\Classement_films.Tests.ps1`

**Interfaces:**
- Produces:
  - `Test-IsExplicitFrenchPathMarker -SourceFullName <string> -> bool`
  - `Get-FrenchMovieDecision -TmdbMetadata <object> -TmdbStatus <string>
    -Title <string> -SourceFullName <string> -> pscustomobject`
  - `Resolve-FrenchMoviesRoot -LibraryRoot <string> -> string`

- [ ] Remplacer le critère casting par les seules preuves langue/pays.
- [ ] Normaliser une seule fois le titre testé contre la liste statique.
- [ ] Implémenter les marqueurs explicites sans convertir `[fr]` en sous-chaîne
  libre `fr`.
- [ ] Déplacer la décision française juste après la décision série.
- [ ] Retourner une destination absolue frère et conserver
  `RelativeClass = films_france`.
- [ ] Ajouter `TmdbStatus` et `ClassificationEvidence` au plan CSV.
- [ ] Exécuter les tests et confirmer que les tests français et de priorité
  passent.

### Task 3: Unifier les recherches et le cache TMDB

**Files:**
- Modify: `C:\ffmpeg\Classement_films.ps1`
- Test: `C:\ffmpeg\Classement_films.Tests.ps1`

**Interfaces:**
- Produces:
  - `New-TmdbCacheEntry -State <Found|NotFound> -Metadata <object>`
  - `Invoke-TmdbRequest -RelativePath <string> -Query <hashtable>`
  - `Select-TmdbBestResult -Results <object[]> -Year <int?>
    -DateProperty <string>`
  - `ConvertTo-TmdbMovieMetadata -Details <object> -> pscustomobject`
  - `ConvertTo-TmdbTvMetadata -Details <object> -> pscustomobject`
  - `Get-TmdbMovieLookupResult -Title <string> -Year <int?> -> pscustomobject`
  - `Get-TmdbTvLookupResult -Title <string> -Year <int?> -> pscustomobject`
  - `Initialize-TmdbPreFetch -Files <object[]> -> void`

- [ ] Faire retourner à l'accès HTTP un état explicite et trois tentatives
  maximum pour les erreurs temporaires.
- [ ] Ajouter les helpers communs de sélection et de conversion.
- [ ] Conserver les wrappers de métadonnées historiques.
- [ ] Remplacer le corps parallèle par un préchargement séquentiel qui appelle
  les résolveurs communs.
- [ ] Charger les anciens objets comme `Found`, ignorer les anciens `null` et
  écrire `SchemaVersion = 2`.
- [ ] Écrire le cache via un fichier temporaire remplacé atomiquement.
- [ ] Exécuter les tests cache et les contrôles statiques.

### Task 4: Appliquer les garde-fous PowerShell et de nettoyage

**Files:**
- Modify: `C:\ffmpeg\Classement_films.ps1`
- Test: `C:\ffmpeg\Classement_films.Tests.ps1`

**Interfaces:**
- Produces:
  - `Test-PathWithinRoot -Path <string> -Root <string> [-AllowRoot] -> bool`
  - `Invoke-EmptyDirectoryCleanup` avec `SupportsShouldProcess`.

- [ ] Ajouter `#Requires -Version 7.0`.
- [ ] Mettre la valeur par défaut de `TmdbApiKey` à chaîne vide.
- [ ] Charger `TMDB_API_KEY` seulement si le paramètre explicite est vide.
- [ ] Passer `$ErrorActionPreference` à `Stop`.
- [ ] Ajouter une garde de dot-sourcing et un `try/catch/finally` autour du flux
  principal.
- [ ] Refuser dans le nettoyage la racine, les chemins extérieurs et les points
  d'analyse.
- [ ] Exécuter tous les tests locaux.

### Task 5: Consolider les sources et valider

**Files:**
- Verify: `C:\ffmpeg\Classement_films.ps1`
- Verify: `C:\ffmpeg\Classement_films.Tests.ps1`
- Archive recoverably: `C:\ffmpeg\Classement_films_libs.ps1`

- [ ] Vérifier que le script installé n'a pas dérivé depuis la sauvegarde.
- [ ] Parser le script et le banc de tests : zéro erreur.
- [ ] Exécuter le banc complet : zéro échec.
- [ ] Exécuter PSScriptAnalyzer et refuser toute erreur.
- [ ] Rechercher les références actives à `Classement_films_libs.ps1`.
- [ ] Si aucune référence n'existe, renommer la copie obsolète en
  `Classement_films_libs.ps1.obsolete_yyyyMMdd_HHmmss.bak`.
- [ ] Comparer le SHA-256 final aux sauvegardes et rapporter les chemins exacts.
- [ ] Confirmer explicitement qu'aucun `-Apply` NAS n'a été lancé.
