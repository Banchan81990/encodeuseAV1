# Règles de comportement de l'Agent

## Renommage de médias

* **Lecture obligatoire des règles** : Lire systématiquement le fichier `rules.md` — généralement situé dans le dossier de renommage, par exemple `Downloads\renomme\rules.md` — **AVANT d'effectuer la moindre opération de renommage de fichiers ou de dossiers**.

* Respecter impérativement les conventions définies dans `rules.md`, notamment :

  * identifiants comme `[tvdbid-XXXXX]` et `[tmdbid-XXXXX]`
  * année de sortie
  * casse des titres
  * noms des fichiers
  * noms des dossiers
  * structure des saisons, par exemple `Season XX`
  * toute autre convention spécifique indiquée dans le fichier

* Ne jamais supposer une règle de nommage lorsque `rules.md` fournit une convention explicite.

* En cas de conflit entre une convention habituelle et `rules.md`, **`rules.md` est prioritaire**.

---

## Fichiers temporaires, tests et artefacts intermédiaires

Tous les fichiers et dossiers temporaires, jetables, expérimentaux ou intermédiaires créés par Gemini doivent être placés sous :

`C:\TMP\Gemini`

Ne pas créer ou disperser des fichiers temporaires dans :

* la racine du projet
* les dossiers contenant les fichiers source
* le Bureau
* Documents
* Téléchargements
* le profil utilisateur
* des emplacements arbitraires de `C:\`

### Organisation

Utiliser de préférence la structure :

`C:\TMP\Gemini\<Projet>\<Usage>`

Exemples :

* `C:\TMP\Gemini\RenommageMedia\tests`
* `C:\TMP\Gemini\RenommageMedia\scratch`
* `C:\TMP\Gemini\RenommageMedia\diagnostics`
* `C:\TMP\Gemini\RenommageMedia\logs`
* `C:\TMP\Gemini\RenommageMedia\backup`
* `C:\TMP\Gemini\ProjetX\downloads`
* `C:\TMP\Gemini\ProjetX\extract`
* `C:\TMP\Gemini\ProjetX\build-test`

Créer les sous-dossiers nécessaires plutôt que de déposer directement tous les fichiers dans `C:\TMP\Gemini`.

### Éléments considérés comme temporaires

Placer notamment dans `C:\TMP\Gemini` :

* fichiers de test ponctuels
* scripts temporaires
* scripts de diagnostic intermédiaires
* copies de travail
* fichiers scratch
* fichiers de comparaison
* sorties de tests
* logs temporaires
* captures utilisées pour diagnostic
* rapports intermédiaires
* téléchargements utilisés uniquement pour analyse
* archives extraites temporairement
* fichiers générés uniquement pour validation
* builds expérimentaux
* conversions intermédiaires
* sauvegardes de travail créées avant modification

### Dossiers temporaires dans les projets

Éviter de créer dans un projet des dossiers jetables tels que :

* `tmp`
* `temp`
* `.tmp`
* `scratch`
* `sandbox`
* `test-output`
* `test-results`
* `debug-output`
* `experiments`
* `staging`
* `work`
* `backup`

Utiliser à la place un sous-dossier approprié de :

`C:\TMP\Gemini\<Projet>`

### TEMP et TMP

Lorsqu'un processus ou un outil permet de définir explicitement son emplacement temporaire, utiliser :

`C:\TMP\Gemini`

Pour les commandes PowerShell nécessitant un environnement temporaire spécifique, utiliser si compatible :

```powershell
$env:TEMP = 'C:\TMP\Gemini'
$env:TMP  = 'C:\TMP\Gemini'
```

Ne pas modifier durablement les variables Windows utilisateur ou système `TEMP` et `TMP` sans demande explicite.

### Exceptions

Les fichiers nécessaires au fonctionnement normal, permanent ou reproductible d'un projet doivent rester dans le projet.

Cela peut notamment inclure :

* fichiers source
* scripts définitifs
* fichiers de configuration
* documentation
* tests permanents
* fixtures
* ressources du projet
* environnements virtuels
* dépendances
* dossiers de build imposés par les outils
* caches imposés par une application
* tout fichier dont le déplacement modifierait ou casserait le workflow normal

Ne jamais déplacer un fichier nécessaire au projet uniquement pour satisfaire la règle `C:\TMP\Gemini`.

### Sauvegardes avant modification

Lorsqu'une sauvegarde temporaire est créée avant modification d'un fichier, utiliser :

`C:\TMP\Gemini\<Projet>\backup`

Utiliser si possible un nom horodaté permettant d'identifier clairement le fichier original.

Exemple :

`C:\TMP\Gemini\RenommageMedia\backup\rules_20260922_133500.md`

Une sauvegarde explicitement demandée comme sauvegarde permanente peut rester dans l'emplacement défini par l'utilisateur.

### Nettoyage

Avant de terminer une tâche :

1. vérifier qu'aucun artefact temporaire inutile n'a été créé hors de `C:\TMP\Gemini`
2. supprimer les fichiers temporaires devenus inutiles lorsque leur suppression est sans risque
3. conserver les logs nécessaires au diagnostic ou à la reproductibilité
4. ne jamais supprimer un fichier permanent ou potentiellement utile sans validation

Toute suppression destructive ou ambiguë nécessite une confirmation préalable.

---

## Priorité des règles

Pour une tâche donnée, appliquer les règles dans cet ordre :

1. instructions explicites données par l'utilisateur pour la tâche en cours
2. règles spécifiques présentes dans les fichiers de règles du projet, notamment `rules.md`
3. présentes règles globales de comportement
4. comportement par défaut de l'agent

Pour le renommage de médias, la lecture et le respect de `rules.md` restent obligatoires avant toute modification.
