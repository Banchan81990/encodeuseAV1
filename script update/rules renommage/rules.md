# Rules — Renommage Anime & Séries TV
> Kodi · Nova Video Player · Jellyfin · Antigravity 2.1.4 · **Always On**

## Hiérarchie des règles

`@methode_nommage.md` est prioritaire sur ce fichier en cas de contradiction.

---

## 1. Structure des dossiers

### Racine (Aplatissement obligatoire pour Nova)

```
[Nom Officiel] ([Année])
```

- **Règle d'aplatissement (Anti-Imbrication)** : Toutes les séries doivent figurer **directement à la racine** du dossier source (ex: `mangas/`). Nova Player ne lit qu'un seul niveau. Ne **jamais** utiliser de sous-dossiers de classement par "Franchise", "Univers" ou "Auteur" (Interdit : `Gundam/Mobile Suit Gundam Wing` ou `Leiji Matsumoto/Albator 78`).
- **Films individuels à la racine (Aucun sous-dossier)** : Les films doivent obligatoirement être placés **directement à la racine** du dossier source sous le format `[Nom Officiel] ([Année]).ext`. Ne **jamais** créer de sous-dossier individuel pour un film unique (Interdit : `Nom Film (2020)/Nom Film (2020).mkv`).
- **Isolement des Spin-offs et Suites directes** : Les séries dérivées ou les suites récentes (souvent considérées à tort comme de nouvelles saisons) doivent avoir leur propre dossier racine si elles possèdent un ID TheTVDB distinct. Ne jamais les fusionner. (ex: Séparer `Saint Seiya (1986)` et `Saint Seiya The Lost Canvas (2009)`, séparer `D.Gray-man (2006)` et `D.Gray-man Hallow (2016)`, séparer `Fairy Tail (2009)` et `Fairy Tail 100 Years Quest (2024)`).
- **Fusion des suites classées comme saisons (Règle TheTVDB)** : À l'inverse, si la base de données de référence (TheTVDB) regroupe une suite ou une série d'OVA sous la même fiche que la série d'origine en la classant comme une nouvelle saison, il faut obligatoirement l'intégrer dans le dossier de la série principale. Même si l'œuvre possède un nom distinct, elle doit être renommée et placée dans un dossier `Season XX`. (ex : *Bubblegum Crash* étant classé par TheTVDB comme la saison 2 de *Bubblegum Crisis*, ses épisodes doivent être renommés en `Bubblegum Crisis - S02EXX` et placés dans le dossier `Season 02` de *Bubblegum Crisis*).
- **Interdiction des tags "Fan-cut"** : Ne jamais inclure de mentions non officielles type "Kai" dans le nom du dossier racine (ex: Utiliser `Fairy Tail (2009)` à la place de `Fairy Tail Kai`).
- Nom identique à la fiche du scraper retenu (TheTVDB ou TMDB).
- L'année est obligatoire en bibliothèque finale.
- Dossier de travail temporaire : l'année peut être omise.

Exemples :
```
Dragon Ball Z (1989)
Neon Genesis Evangelion (1995)
The X-Files (1993)
```

### Forçage d'identification par tag dans le nom de dossier (Jellyfin / Kodi)

> [!IMPORTANT]
> **Méthode prioritaire pour Jellyfin** : Si le scraper ne reconnaît pas la série (nom ambigu, homonymes), ajouter un tag d'identification **entre crochets** dans le nom du dossier racine. Ceci est plus fiable que les fichiers `.nfo` pour Jellyfin.

```
[Nom Officiel] ([Année]) [tmdbid-XXXXX]
[Nom Officiel] ([Année]) [tvdbid-XXXXX]
[Nom Officiel] ([Année]) [imdbid-ttXXXXXXX]
```

Exemples :
```
Lazarus (2025) [tmdbid-245827]
La Petite Maison dans la prairie (1974) [tmdbid-1781]
X Clamp (2001) [tmdbid-3251]
```

Règles :
- **Ajout systématique** : Ajouter le tag `[tvdbid-XXXXX]` (pour les anime) ou `[tmdbid-XXXXX]` pour tous les dossiers et sous-dossiers représentant une série ou un spin-off s'ils ne l'ont pas encore.
- **Fiabilité de l'ID (Ne pas inventer)** : Ne jamais deviner ou inventer un ID. Extraire en priorité l'ID du fichier `tvshow.nfo` local s'il existe. S'il n'existe pas ou est vide, effectuer une recherche rigoureuse en ligne sur la base de données de référence (TheTVDB pour les anime) pour obtenir l'ID officiel exact.
- **Vérification d'intégrité** : Après tout renommage de dossier, vérifier impérativement que l'intégralité du contenu (fichiers NFO, épisodes, images, sous-dossiers) reste parfaitement intacte dans le dossier renommé.
- Utiliser les **crochets carrés** `[]` (pas de parenthèses ni d'accolades).
- Le tag est ajouté **après** l'année.
- Un seul tag par dossier (privilégier `tmdbid` pour les séries occidentales, `tvdbid` pour les anime).
- Compatible Jellyfin, Kodi et Emby. Ignoré par Nova (pas d'impact négatif).

### Saisons

> [!WARNING]
> **Jellyfin exige `Season XX` (en anglais).** Les noms de dossier localisés comme `Saison XX` ne sont **pas officiellement supportés** par Jellyfin et provoquent des erreurs silencieuses de scan (épisodes non regroupés, métadonnées manquantes).

| Lecteur   | Dossier saison | Statut |
|-----------|----------------|--------|
| **Jellyfin** | `Season XX` | ✅ Obligatoire |
| **Kodi**     | `Season XX` | ✅ Supporté |
| **Nova**     | `Saison XX` ou `Season XX` | ✅ Les deux fonctionnent |

**Règle unifiée** : Utiliser `Season XX` (anglais, deux chiffres, zéro initial) pour garantir la compatibilité avec tous les lecteurs.

```
Season XX    ← deux chiffres, zéro initial obligatoire
```

- OAVs / spéciaux / hors-séries → `Season 00` **uniquement**.
- Interdire : `Season 1`, `Saison 1`, `Specials`, `Épisodes spéciaux`.

> [!TIP]
> Pour afficher un nom localisé dans Jellyfin tout en gardant `Season XX` sur le disque, créer un fichier `season.nfo` dans le dossier de saison :
> ```xml
> <season>
>     <title>Saison 01 - Le Commencement</title>
> </season>
> ```

---

## 2. Nommage des fichiers

### Format strict

```
[Nom de la Série] - SXXEXX - [Titre de l'Épisode].ext
```

- Nom de la série : identique au dossier racine **sans l'année** et **sans le tag d'identification** `[tmdbid-XXX]`.
- `SXXEXX` : deux chiffres avec zéro initial (ex : `S01E02`, `S00E01`).
- Titre : titre officiel français depuis la base retenue.
- Extension d'origine conservée (`.mkv`, `.mp4`, `.avi`).
- Aucun tag technique dans le nom final.

> [!CAUTION]
> **Garde-fou : Intégrité et non-troncature des titres (Apostrophes & Regex)** :
> Lors de l'extraction automatisée (scraping Wikipedia/wikitext, parsing regex), les apostrophes simples (`'`, `’`, `d'`, `l'`, `c'`, `s'`, `n'`, `qu'`, `j'`) risquent d'être interprétées comme des délimiteurs et de couper prématurément le titre (ex : `Coup d` au lieu de `Coup d'État`, `Parcours d` au lieu de `Parcours d'une longue journée`, `L` au lieu de `L'amour reprend le dessus`).
> - **Contrôle obligatoire** : Il est strictement interdit de générer un nom de fichier dont le titre se termine par un article élidé orphelin (` d`, ` l`, ` c`, ` s`, ` n`, ` qu`, ` j`) ou par un mot incomplet.
> - **Extraction fiable** : Toujours utiliser le rendu HTML propre (`prop=text`) ou l'API officielle plutôt que des regex naïves sur wikitext brut pour garantir la conservation intégrale des apostrophes.

Exemples :
```
Neon Genesis Evangelion - S01E01 - Ange, attaque.mkv
Harlock Saga - S01E02 - Acte II.mkv
Dragon Ball Z - S00E01 - Le réveil de Freezer.mkv
```

### Épisodes doubles

```
[Série] - SXXEXX-EXX - [Titre].ext
```

- Même titre → conserver le titre commun.
- Titres différents → joindre avec ` & `.

```
The X-Files - S09E19-E20 - La vérité est ici.mkv
Cowboy Bebop - S01E03-E04 - Honky Tonk Women & Gateway Shuffle.mkv
```

---

## 3. Sélection de la base de données

### Anime japonais (règle prioritaire)

**Toujours utiliser TheTVDB pour les anime.**

```
Scraper reconnaît automatiquement la série ?
├─ OUI → TheTVDB Aired Order, titre FR si disponible
└─ NON → Forcer TheTVDB :
         ├─ Numérotation TheTVDB exacte
         ├─ Titre EN (Crunchyroll / TheTVDB EN) si titre FR absent
         └─ ID TheTVDB si nom ambigu → tag [tvdbid-XXX] dans le dossier + tvshow.nfo (§7)
```

Cas de bascule obligatoire vers TheTVDB :
- Série traitée comme film sur TMDB.
- Titres alternatifs FR / EN / JP.
- OAV courts mal référencés sur TMDB.
- Séries concernées : `Harlock Saga`, `Lodoss`, `Gunbuster`, `Macross`, `Orguss`, etc.

### Hiérarchie de langue des titres d'épisodes

> [!IMPORTANT]
> **Ordre de priorité strict — à respecter systématiquement :**
> 1. 🇫🇷 **Titre français officiel** — TheTVDB (langue `fra`), TMDB (FR), Crunchyroll FR, Wikipédia FR.
> 2. 🇬🇧 **Titre anglais officiel** — TheTVDB (langue `eng`), Crunchyroll EN, Wikipédia EN (wikitext `| Title =`).
> 3. ❌ **Jamais de titre en japonais / kana / kanji / CJK** — même si c'est le seul disponible sur la page par défaut de TheTVDB (qui affiche le titre original JP en l'absence de traduction connectée). Les caractères kana (hiragana, katakana), kanji et CJK sont **interdits** dans les noms de fichiers finaux.

Si aucune traduction FR ni EN n'est disponible après vérification sur TheTVDB (page individuelle de l'épisode, onglet traductions), Crunchyroll et Wikipédia EN :
- Utiliser le **titre EN translittéré** (romaji) si fourni sur TheTVDB (`TranslitTitle` dans Wikipedia/wikitext).
- En dernier recours, laisser le fichier sans titre d'épisode (`Shangri-La Frontier - S01E01.mkv`) plutôt que d'utiliser des caractères CJK.

> [!TIP]
> **Sources à consulter dans l'ordre pour les titres EN :**
> 1. Page individuelle de l'épisode sur TheTVDB → section « Translations » → `English`.
> 2. Page Wikipedia EN `List of [Série] episodes` → wikitext brut (`?action=raw`) → champ `| Title =`.
> 3. Crunchyroll (titre affiché en interface FR ou EN).
> 4. Wikipédia FR `Liste des épisodes de [Série]` pour les titres FR localisés.

### Séries TV occidentales

- TMDB ou TheTVDB selon la fiche la plus fiable.
- Ordre **Aired Order** obligatoire.
- Privilégier la fiche avec les titres français les plus propres.

---

## 4. Cas particuliers

### Caractères Windows & Linux interdits / Points initiaux

- **Interdiction des caractères système** : `< > : " / \ | ? *`
- **Interdiction du point initial (`.`)** : Ne **jamais** commencer un nom de dossier ou de fichier par un point `.` (ex : Utiliser `hack SIGN` et `hack Roots` au lieu de `.hack SIGN` et `.hack Roots`). Les systèmes Linux, NAS (Synology, QNAP, TrueNAS, etc.) et partages SMB masquent automatiquement tout fichier ou dossier dont le nom débute par un point en le considérant comme un fichier système / cache caché (`dotfile`), empêchant sa détection par les scrapers (Kodi, Nova, Jellyfin).
- **Interdiction du point ou espace final** : Ne jamais laisser de point ou d'espace en fin de nom.

### OAVs, spéciaux, films liés à une série

```
[Série] - S00EXX - [Titre].ext   →   dans Season 00
```

- Film mieux référencé comme film indépendant → traiter comme film standard.
- Film référencé comme spécial de série → intégrer en `S00EXX`.

### Collections de films traitées comme série TV

Certaines collections de films (tétralogies, compilations DVD, intégrales) ne correspondent à aucune série TV dans les bases de données publiques (TMDB/TVDB) mais doivent être structurées comme une série TV pour être lues correctement par Jellyfin et Nova.

**Cas d'usage** : Rebuild of Evangelion, Walt Disney Treasures (Donald - De A à Z, Mickey Mouse - Les Années Couleur, Pluto - L'Intégrale), etc.

#### Structure

```
[Nom de la Collection] ([Année début]-[Année fin])
├── tvshow.nfo                     ← ID custom, lockdata=true
└── Season 01
    ├── [Nom Collection] - S01E01 - [Titre Film 1] ([Année]).ext
    ├── [Nom Collection] - S01E01 - [Titre Film 1] ([Année]).nfo
    ├── [Nom Collection] - S01E02 - [Titre Film 2] ([Année]).ext
    ├── [Nom Collection] - S01E02 - [Titre Film 2] ([Année]).nfo
    └── ...
```

#### tvshow.nfo (racine)

```xml
<?xml version="1.0" encoding="utf-8" standalone="yes"?>
<tvshow>
  <title>Rebuild of Evangelion</title>
  <originaltitle>ヱヴァンゲリヲン新劇場版</originaltitle>
  <plot>Description de la collection.</plot>
  <lockdata>true</lockdata>
  <genre>Animation</genre>
  <studio>Studio Khara</studio>
  <uniqueid type="custom" default="true">RebuildEvangelion</uniqueid>
</tvshow>
```

#### NFO d'épisode (par film, dans Season 01)

```xml
<?xml version="1.0" encoding="utf-8" standalone="yes"?>
<episodedetails>
  <title>Evangelion: 1.11 You Are (Not) Alone</title>
  <originaltitle>ヱヴァンゲリヲン新劇場版：序</originaltitle>
  <plot>Description du film.</plot>
  <season>1</season>
  <episode>1</episode>
  <lockdata>true</lockdata>
</episodedetails>
```

#### Règles importantes

- **`<lockdata>true</lockdata>`** : Obligatoire sur `tvshow.nfo` et chaque épisode NFO pour empêcher Jellyfin d'écraser les métadonnées locales avec des données erronées provenant d'un scraper en ligne.
- **`<uniqueid type="custom">`** : Utiliser un identifiant court sans espaces (ex: `RebuildEvangelion`, `DonaldDeAZ`). Ne **jamais** utiliser un ID numérique réel qui pourrait correspondre à une autre série dans TMDB/TVDB (c'est ce qui a provoqué l'affichage de la série syrienne *Al Mirath* à la place de Donald).
- **Thumbnails** : Les images miniatures doivent porter le même nom que le fichier vidéo avec le suffixe `-thumb.jpg` (ex: `Rebuild of Evangelion - S01E01 - 1.11 You Are (Not) Alone (2007)-thumb.jpg`).
- **Pas de `<tmdbid>` ni `<tvdbid>`** dans le `tvshow.nfo` de la collection : ces champs provoqueraient un scraping en ligne vers la mauvaise fiche.

### Films individuels ou Sagas de films (Collections classiques)

- **Aplatissement systématique des films individuels** : Tout film individuel doit obligatoirement être placé **directement à la racine**, sous le format strict `[Nom Officiel] ([Année]).ext`. Ne **jamais** créer de sous-dossier pour isoler un film individuel.
- Pour les films isolés ou les **Sagas de films classiques** (ex: *James Bond*, *Studio Ghibli*, *Harry Potter*), le NFO doit obligatoirement utiliser la balise `<movie>` (et non `<episodedetails>`) :

```xml
<?xml version="1.0" encoding="utf-8" standalone="yes"?>
<movie>
  <title>Le Voyage de Chihiro</title>
  <originaltitle>千と千尋の神隠し</originaltitle>
  <year>2001</year>
  <tmdbid>129</tmdbid>
  <uniqueid type="tmdb" default="true">129</uniqueid>
  <genre>Animation</genre>
  <studio>Studio Ghibli</studio>
</movie>
```

> [!CAUTION]
> Ne **jamais** utiliser `<episodedetails>` pour un film dans une bibliothèque Films (même si c'est une saga). Jellyfin le traiterait comme un épisode de série TV orphelin, créant des fausses saisons fantômes (ex: "Saison 2007") et une identification impossible. Ceci est différent des "Collections traitées comme série TV" (ex: *Evangelion Rebuild*) qui ont été pensées pour le format série.

> [!WARNING]
> Ne **jamais** placer de fichier `tvshow.nfo` dans un dossier de saga de films classiques (ex: `Studio Ghibli`). Cela forcerait Jellyfin à traiter tous les films du dossier comme des épisodes d'une même série TV.

### Décalages de numérotation

Ne jamais renommer depuis l'ordre alphabétique si un doute existe.

En cas de décalage entre l'ordre de diffusion historique/DVD français et l'ordre de référence américain (TMDB/TVDB par défaut dans Nova Player) :
1. Comparer les fichiers locaux avec la liste officielle TheTVDB / TMDB pour identifier le contenu réel de chaque fichier.
2. Établir une table de correspondance complète pour réaligner les `SXXEXX` sur l'ordre officiel (ex : le fichier d'origine nommé S02E06 "La Ruée vers l'or" doit devenir S02E10 sur TMDB).
3. **Passe temporaire anti-collision** : Si les nouveaux numéros d'épisode écrasent des fichiers existants (ex : renommer E06 en E10 alors que E10 existe déjà), renommer d'abord tous les fichiers concernés avec une extension temporaire (ex : `.tmp`).
4. Renommer définitivement vers le format harmonisé en y intégrant le titre français officiel TMDB/TVDB (ex : `La Petite Maison dans la prairie - S02E10 - La Ruée vers l'or.mkv`).


---

## 5. Nettoyage des noms

### Tags à supprimer systématiquement

```
1080p 720p 2160p 4K UHD BluRay BDRip WEB-DL WebRip HDTV DVDRip
HDR DV SDR x264 x265 HEVC H264 H265 AV1
AC3 DTS AAC FLAC MP3 TrueHD Atmos EAC3
MULTI MULTi FRENCH VF VFF VOSTA VOSTFR TRUEFRENCH VO
REMUX PROPER REPACK BDREMUX COMPLETE
-NOTAG -Dam -YIFY -YGG -EZTV -NTb -SWARSEL
```

### Annexes à préserver (ne jamais supprimer sans validation)

```
.jpg .jpeg .png .webp    ← pochettes
.srt .ass .sub .idx      ← sous-titres
.pdf                     ← livrets
.nfo                     ← associations scraper
```

### Fichiers résiduels supprimables (après validation uniquement)

```
.archos.resume.xml   desktop.ini   Thumbs.db   .DS_Store
```

---

## 6. Protocole de renommage sécurisé

### Pré-contrôles (obligatoires avant tout renommage)

1. Aucun lecteur vidéo n'a le fichier ouvert.
2. Aucun client torrent / indexeur n'écrit dans le dossier.
3. Droits d'écriture vérifiés.
4. Plan de renommage généré avant toute modification physique.

### Dry-run (obligatoire)

Avant modification physique, générer un mapping `source → cible` :

```json
{
  "source": "Harlock Saga - 01 - Ancien nom.mkv",
  "target": "Harlock Saga - S01E01 - Acte I.mkv"
}
```

Contrôles à effectuer :
- Collisions de noms.
- Chemins > 260 caractères (limite Windows).
- Deux sources ne pointent pas vers la même cible.
- **Audit de troncature de titre (Linter anti-coupure)** : Vérifier systématiquement qu'aucun nom cible ne se termine par un caractère orphelin ou coupé (` d`, ` l`, ` c`, ` s`, ` n`, ` qu`, ` j`, ` d'`, ` l'`), ni par des balises résiduelles (`{{...}}`, `''...''`). En cas de détection, bloquer le renommage et corriger la source d'extraction.

### Renommage double-passe (obligatoire)

```
Fichier.mkv
  → Fichier.mkv.rename_tmp_GUID
  → Nouveau Nom.mkv
```

Ne jamais supprimer la source tant que le fichier final n'est pas vérifié.

### Vérifications post-renommage

1. Chaque fichier final existe.
2. Taille identique à la source d'origine.
3. Nombre de fichiers vidéo identique.
4. Sous-titres et annexes présents.
5. Scan bibliothèque Nova / Kodi / Jellyfin déclenché.
6. Cas non reconnus → correction manuelle uniquement.

---

## 7. NFO et métadonnées locales

### Stratégie par lecteur

| Lecteur | Stratégie NFO | Notes |
|---------|---------------|-------|
| **Jellyfin** | Tag `[tmdbid-XXX]` dans le nom de dossier (prioritaire). NFO supporté nativement si le lecteur Nfo est activé dans les paramètres de bibliothèque. | Vérifier que "Nfo" est listé dans les "Metadata readers" de la bibliothèque. |
| **Kodi** | NFO locaux lus automatiquement. `tvshow.nfo` à la racine, `<episode>.nfo` par épisode. | Support natif complet. |
| **Nova** | Ne supporte pas les NFO de manière fiable. Privilégier un renommage parfait du dossier racine. | Purger les `.nfo` en cas de non-reconnaissance persistante. |

> [!WARNING]
> **Purge NFO sur Android/Nova** : Contrairement à Kodi et Jellyfin, Nova Video Player (en lecture sur réseau SMB) gère souvent très mal les fichiers `.nfo` locaux. Ces fichiers provoquent des échecs silencieux du scraper. **Privilégier la suppression totale** de tous les fichiers `.nfo` (`tvshow.nfo` compris) au profit d'un renommage parfait du dossier racine pour forcer Nova à utiliser son scraper interne (TMDB).

### Activation du lecteur NFO dans Jellyfin

> [!IMPORTANT]
> Par défaut, Jellyfin peut ne pas lire les fichiers `.nfo`. Pour l'activer :
> 1. Aller dans **Tableau de bord > Bibliothèques > [Votre Bibliothèque] > Modifier**.
> 2. Sous **"Metadata readers"**, s'assurer que **Nfo** est présent et listé **en premier** (au-dessus des fournisseurs en ligne).
> 3. Sauvegarder et relancer un scan de la bibliothèque.

### Forcer l'association scraper — Méthode 1 : Tag dossier (recommandé Jellyfin)

Ajouter le tag directement dans le nom du dossier racine :

```
Lazarus (2025) [tmdbid-245827]
La Petite Maison dans la prairie (1974) [tmdbid-1781]
X Clamp (2001) [tvdbid-79498]
```

### Forcer l'association scraper — Méthode 2 : tvshow.nfo (Kodi / Jellyfin)

`tvshow.nfo` à la racine de la série :

#### TMDB

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<tvshow>
  <title>Lazarus</title>
  <uniqueid type="tmdb" default="true">245827</uniqueid>
  <uniqueid type="tvdb">446585</uniqueid>
</tvshow>
```

#### TheTVDB (anime)

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<tvshow>
  <title>Harlock Saga</title>
  <uniqueid type="tvdb" default="true">74852</uniqueid>
</tvshow>
```

### Série personnalisée / absente des bases publiques

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<tvshow>
  <title>Compilation Personnalisée</title>
  <uniqueid type="custom" default="true">99991</uniqueid>
</tvshow>
```

NFO d'épisode associé (même nom de fichier que la vidéo) :

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<episodedetails>
  <title>Titre de l'épisode</title>
  <season>1</season>
  <episode>1</episode>
  <plot>Description de l'épisode.</plot>
</episodedetails>
```

### Résolution de conflit : Jellyfin affiche la mauvaise série

Si Jellyfin affiche des métadonnées incorrectes malgré un renommage correct :

1. **Ajouter le tag `[tmdbid-XXXXX]`** dans le nom du dossier racine.
2. **Supprimer les métadonnées en cache** : dans Jellyfin, cliquer sur les `⋮` de la série → **Identifier** → saisir le bon ID TMDB ou TVDB → **Rechercher** → sélectionner le bon résultat → cocher "Remplacer les images existantes" → valider.
3. **Alternative radicale** : supprimer la série de la bibliothèque Jellyfin, renommer le dossier avec le tag ID, et relancer un scan complet.

---

## 8. Arbre de décision rapide

```
Nouvelle série à renommer ?
│
├─ Collection de films (tétralogie, DVD Treasures, intégrale) ?
│   ├─ Dossier racine : [Nom Collection] ([Début]-[Fin])
│   ├─ Season 01/ avec S01E01, S01E02...
│   ├─ tvshow.nfo avec <uniqueid type="custom"> + lockdata=true
│   └─ NFO par épisode avec <episodedetails> + lockdata=true
│
├─ Film individuel dans bibliothèque Films ?
│   ├─ Emplacement : Directement à la racine (JAMAIS de sous-dossier par film)
│   ├─ Format : Nom (Année).ext
│   ├─ NFO avec <movie> (JAMAIS <episodedetails>)
│   └─ Pas de tvshow.nfo dans le dossier
│
├─ Anime japonais / OAV ?
│   ├─ TheTVDB reconnaît la série ?
│   │   ├─ OUI → SXXEXX + titre FR TheTVDB (Aired Order)
│   │   │         └─ Pas de titre FR ? → titre EN Crunchyroll/TheTVDB
│   │   │             └─ Pas de titre EN ? → romaji (TranslitTitle)
│   │   └─ NON → ID TheTVDB + tag [tvdbid-XXX] + tvshow.nfo
│   │             └─ Titre : FR > EN > romaji (jamais kana/kanji)
│   └─ OAV / spécial ?
│       └─ Season 00 → S00EXX
│
├─ Série TV occidentale ?
│   ├─ Scraper reconnaît automatiquement ?
│   │   ├─ OUI → SXXEXX + titre FR TMDB/TVDB (Aired Order)
│   │   └─ NON → Ajouter tag [tmdbid-XXX] au dossier + tvshow.nfo si nécessaire
│   └─ TMDB ou TheTVDB (fiche la plus propre en FR, Aired Order)
│
├─ Titre contient "/" ?
│   └─ Remplacer par (Partie N)
│
├─ Nom contient des tags techniques ?
│   └─ Supprimer tous les tags (§5)
│
├─ Dossiers de saison ?
│   └─ Utiliser "Season XX" (anglais, pas "Saison XX")
│
├─ Titres avec apostrophes / caractères spéciaux ?
│   └─ Vérifier l'absence de coupure (ex: "Coup d", "L") → extraction HTML/API complète obligatoire
│
└─ Renommage massif ?
    └─ Pré-contrôles → audit troncature & linter → dry-run → double-passe → vérifications post
```
