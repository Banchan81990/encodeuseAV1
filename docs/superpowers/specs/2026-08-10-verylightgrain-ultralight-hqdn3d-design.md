# Filtrage ultra-léger de `VeryLightGrain` — spécification

## Décision validée

Lorsqu'une analyse réussie classe une source `LiveAction` en
`VeryLightGrain`, `Resolve-GrainRecommendation` recommande automatiquement :

```text
RecommendedFilter = hqdn3d
RecommendedHqdn3d = hqdn3d=0.8:0.4:2.0:1.0
```

Ce profil est volontairement moins agressif que le profil Live-action léger
existant `hqdn3d=2:1.5:3:2.25`. Il réduit légèrement le grain et le coût de
compression sans employer SMDegrain ou KNLMeansCL.

## Règles conservées

- `Anime` classé `Clean` ou `VeryLightGrain` conserve `RecommendedFilter=None`.
- `LiveAction` classé `Clean` conserve `None`.
- La recommandation ultra-légère s'applique à toute classification
  `VeryLightGrain`, y compris près du seuil `4,5` ou avec une confiance faible ;
  un échec de mesure conserve le fallback non filtré existant.
- Un `-VideoFilter` explicitement fourni reste prioritaire et interdit le
  remplacement automatique.
- L'ordre reste `débruitage,couleur,netteté` : hqdn3d est inséré avant vibrance
  et CAS.
- Le filtre effectif est conservé par film et propagé aux jobs séquentiels et
  parallèles ; le mode d'analyse n'est jamais propagé aux enfants.
- Aucun cumul avec SMDegrain ou KNLMeansCL.
- Mesure, seuils de classification, agrégation par zones, `CompressionScore`,
  analyse unique de tous les films et acceptation automatique restent inchangés.

## Critères d'acceptation

1. Le profil réel de `L'Arbre de Noël` (`GrainScore=1,1177`) recommande le
   hqdn3d ultra-léger.
2. `Oscar` (`0,7852`) reste `Clean/None`.
3. `Banzaï` (`0,9247`) devient `VeryLightGrain/hqdn3d` avec la chaîne exacte.
4. Un Anime à `3,0` reste `VeryLightGrain/None`.
5. Une confiance Live-action faible ne supprime pas la recommandation
   ultra-légère lorsque la classification est `VeryLightGrain`.
6. Un filtre utilisateur explicite reste inchangé.
7. Les paramètres par film atteignent les jobs enfants et sont restaurés après
   un job séquentiel.

