# Détection du grain fin Live-action — spécification

## Problème observé

`L'Arbre de Noël (1969).mkv` contient un grain argentique fin et régulier, mais
le profil réel (`GrainScore=1,1177`, `SpatialScore=1,1598`,
`TemporalScore=1,0859`, `Confidence=0,9562`) est classé `Clean`.

Les dix zones sont valides et donnent des scores cohérents. La cause n'est donc
ni l'échantillonnage ni l'agrégation : le seuil partagé `Clean < 2,5` est trop
haut pour l'échelle réellement mesurée sur les films Live-action.

Le corpus visuellement relu établit la séparation suivante :

- grain absent à très léger jusqu'à `0,7852` (`Oscar`) ;
- grain argentique fin visible à partir de `0,9247` (`Banzaï`) ;
- `L'Arbre de Noël` se situe à `1,1177` et doit être détecté comme grainé.

## Décision

Séparer la détection de grain visible de la décision de filtrage :

- seuil de visibilité Live-action : `0,85`, milieu arrondi de l'intervalle
  empirique `[0,7852 ; 0,9247]` ;
- seuil de visibilité Anime : `2,5`, inchangé par prudence ;
- seuil d'entrée du filtrage léger : `4,5`, inchangé ;
- seuils `7,0`, `11,0` et `14,0`, règles de dominance et de confiance :
  inchangés.

La classification Live-action devient :

| GrainScore | Classification | Filtre automatique |
| --- | --- | --- |
| `< 0,85` | `Clean` | `None` |
| `>= 0,85` et `< 4,5` | `VeryLightGrain` | `None` |
| `>= 4,5` | politique existante | politique existante |

Le seuil de visibilité n'entre pas dans la marge de prudence des seuils de
filtrage. `ThresholdMargin=0,35` continue de s'appliquer uniquement aux seuils
qui peuvent changer le traitement (`4,5`, `7,0`, `11,0`).

Les étiquettes de dominance `TemporalGrain` et `SpatialNoise` ne peuvent
écraser la classification de base que si `GrainScore >= 4,5`. Cette garde est
nécessaire car les médianes globales des composantes peuvent ne pas recomposer
exactement la médiane des `ZoneGrainScore`.

## Invariants conservés

- `PlaneStatsDiff × 255 × sqrt(pi/2)` reste l'estimation sigma fondée sur un
  résidu approximativement gaussien centré.
- La division temporelle par `sqrt(2)` reste l'estimateur heuristique fondé sur
  des composantes successives approximativement indépendantes.
- `ZoneGrainScore = SpatialScore × 0,55 + TemporalScore × 0,45`.
- `GrainScore`, MAD et `Consistency` restent calculés sur la même distribution
  des scores par zone.
- `SampleCount` reste le nombre de zones réellement planifiées ;
  `Coverage = ValidSampleCount / SampleCount` et
  `Quantity = min(1, ValidSampleCount / 5)`.
- `CompressionScore = $null`.
- Une seule analyse est réalisée par film avant pilotes/jobs, sans confirmation
  interactive lorsque le mode Auto est choisi.
- La politique Anime et tous les réglages de filtre restent conservateurs.
- Le fallback d'analyse reste non fatal.

## Critères d'acceptation

1. Le profil exact de `L'Arbre de Noël` retourne `VeryLightGrain` et `None`.
2. Un Live-action à `0,8499` reste `Clean` ; à `0,85`, il devient
   `VeryLightGrain`.
3. `Oscar` (`0,7852`) reste `Clean`.
4. `Banzaï` (`0,9247`) devient `VeryLightGrain` sans filtre.
5. Un Anime à `1,5` reste `Clean` sans filtre.
6. Les recommandations existantes à partir de `4,5` sont inchangées.
7. Tous les films sources du dossier `film` (suffixe `_av1` exclu) sont mesurés
   et leurs recommandations sont consignées dans une campagne distincte.
8. Une composante dominante isolée ne transforme jamais un score global sous
   `4,5` en `TemporalGrain` ou `SpatialNoise`.
