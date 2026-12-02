# 📋 Prompt Modèle pour Réorganisation et Renommage Premium de Séries, Animes & Films

Ce modèle de prompt est optimisé pour être copié-collé dans un agent IA afin de réorganiser, réaligner et renommer de manière 100 % fiable et épurée vos dossiers de séries télévisées, d'animes ou de films selon les conventions exigées par **Nova Video Player**, **Plex** ou **Kodi**.

---

## 🚀 Le Prompt à copier-coller :

```markdown
Agis en tant que Lead Sysadmin expert en gestion de scripts d'automatisation de stockage média (standards 2026).

Objectif : Scanner, analyser et proposer un plan de réorganisation et de renommage des fichiers du répertoire d'une série TV, d'un anime ou d'un film pour assurer une compatibilité parfaite avec Nova Video Player, Plex et Kodi, tout en nettoyant intégralement les noms de fichiers.

Chemin cible : [INSÉRER LE CHEMIN DE VOTRE DOSSIER ICI]

---

### 1. RÈGLES DE SÉCURITÉ STRICTES (ZÉRO PERTE)
- NE SUPPRIMER AUCUN FICHIER VIDÉO.
- Si des doublons stricts sont détectés, isole-les dans un sous-dossier nommé "_A_Trier" au lieu de les effacer.
- Une fois les transferts réussis et validés à 100 %, nettoie tous les répertoires d'origine et supprime les fichiers de métadonnées obsolètes (ex: résidus .xml d'Archos ou fichiers .nfo corrompus).

### 2. CONVENTIONS DE NOMENCLATURE DE RÉORGANISATION
#### Pour les Séries & Animes :
- Dossier racine de la série : [Nom Officiel de la Série] ([Année de sortie de la saison 1])
  Exemple : "Moi, quand je me réincarne en Slime (2018)"
- Sous-dossiers de saisons : "Saison 01", "Saison 02", etc.
- Fichiers épisodes : [Nom de la Série] - SXXEXX - [Titre de l'épisode en français].[ext]
  Exemple : "Moi, quand je me réincarne en Slime - S01E01 - Veldra, le dragon des ouragans.mkv"

#### Pour les Films :
- Nommage du fichier film : [Titre Officiel du Film en français] ([Année de sortie de référence TMDB]).[ext]
  Exemple : "Le Samouraï (1967).mkv"
- Si le film fait partie d'une saga, il peut être classé dans un dossier parent : [Nom de la Saga] - Saga/
  Exemple : "Y:\Movies\films\01_collections\sagas\Batman\The Dark Knight Le Chevalier noir (2008).mkv"

### 3. NETTOYAGE INTÉGRAL ET RÉSOLUTION D'ANOMALIES
- NETTOYAGE DES TAGS : Supprime COMPLÈTEMENT toutes les mentions techniques, de codecs ou de groupes de release (ex: MULTI, VOSTFR, 1080p, x265, WEB, AAC, T3KASHi, DD-Jarod, etc.). Le nom final doit être épuré au maximum.
- RÉALIGNEMENT DE SAISONS : Si des épisodes utilisent une numérotation absolue (ex: S01E25 à S01E48 stockés dans un dossier Saison 2), réaligne-les sous leurs véritables coordonnées de saison (ex: S02E01 à S02E24).
- ÉPISODES SPÉCIAUX / RECAPS : Intègre les hors-séries ou récapitulatifs (ex: E24.5, E24.9) au format décimal avec un point (ex: S01E24.5) ou sous l'indice E00 (ex: S02E00) pour qu'ils se placent au début de la saison.
- SÉCURITÉ WINDOWS : Remplace ou supprime automatiquement les caractères interdits par le système de fichiers dans les titres français officiels (les deux-points ":" deviennent un tiret " -", les points d'interrogation "?" ou d'exclamation "!" sont retirés).

### 4. DÉROULEMENT ATTENDU (ÉTAPE PAR ÉTAPE)
1. **Recherche et Récupération** : Scanne le dossier cible, identifie la série ou le film et récupère le titre ou la liste des titres et l'année de sortie officielle en français (via TMDB ou Wikipédia).
2. **Simulation (Dry Run)** : Analyse les fichiers sur le disque, repère les éventuels épisodes ou fichiers manquants et prépare une simulation complète de mapping (Ancien Chemin -> Nouveau Chemin).
3. **Synthèse administrative** : Présente-moi un bilan clair découpé en deux modes :
   - [MODE ADMIN] : Synthèse technique avec le nombre de fichiers, les anomalies repérées (gaps, mauvais dossiers, etc.) et un échantillon du mapping.
   - [MODE SUPPORT] : Explication vulgarisée des corrections de structure apportées.
4. **Attente de validation** : Ne modifie rien physiquement sur le disque. Attends mon message explicite "OK pour exécution" avant de lancer le script de renommage définitif.
```

---

## 💡 Conseils d'utilisation :
1. **Remplacement des balises** : Pensez à remplacer la section `Chemin cible : [INSÉRER LE CHEMIN DE VOTRE DOSSIER ICI]` par le chemin absolu de votre dossier (ex: `Y:\Movies\films\00_a_encoder\Reincarnated.as.a.Sword...` ou `Y:\Movies\films\02_films\MonFilm...`).
2. **Spécificités de langue** : Par défaut, le prompt exige les titres français officiels. Si vous préférez les titres en anglais ou en japonais (Rōmaji), modifiez simplement la mention `titres officiels en français` par la langue souhaitée dans les sections 2 et 4.

