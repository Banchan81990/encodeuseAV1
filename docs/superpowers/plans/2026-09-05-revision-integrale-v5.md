# Révision intégrale V5 — plan d'audit et de correction

**Objectif :** examiner toutes les logiques de `C:\ffmpeg\encodeuse.v5.ps1`, signaler les incohérences, corriger les défauts confirmés et vérifier les comportements concernés.

**Architecture :** conserver le script autonome et ses modes actuels. Revue de l'ensemble des fonctions et du code de démarrage ; correctifs localisés et séquentiels après reproduction. Les relecteurs travaillent en lecture seule.

**Environnement :** Windows natif, PowerShell 7, FFmpeg, ab-av1, NVIDIA NVENC et VapourSynth lorsqu'il est sélectionné.

## Contraintes et preuves

- Sauvegarde horodatée et empreintes avant modification ; sources et traitements utilisateur préservés.
- Une phase active : audit, puis correction minimale d'un défaut, puis vérification avant le défaut suivant.
- Pas de réécriture globale, pas de modifications parallèles, pas de changement silencieux d'encodeur ou de politique qualité.
- Les tests doivent exercer des contrats et comportements réels ; une analyse statique ne prouve pas une intégration multimédia.
- Fichiers de travail et preuves : `C:\ffmpeg\audit-v5-integral-20260905`.
- La matrice `function-coverage.json` contient les 256 fonctions de départ. Ajouter séparément le contrôle du bloc param, de l'initialisation et du code principal.

## 1. Revue de toutes les zones

- [x] Paramètres, initialisation, menu, choix de chemins, validation CLI et code principal.
- [x] Chemins, réseau, copies, staging, nettoyage, publication et prérequis.
- [x] Probes, géométrie, HDR, cadence, échantillonnage et synchronisation.
- [x] Processus externes, erreurs, progression, délais, retry, mise en quarantaine et rapports.
- [x] Grain, cache de grain, transmission parent/enfant, VapourSynth et préfiltrage.
- [x] Sélection audio/sous-titres, normalisation, assemblage et validation AV1/VMAF.
- [x] Encodage d'un fichier, changement de source après staging/préfiltrage et cycle de publication.
- [x] Parcours récursif, collisions, séries, pilotes, consensus, cache qualité et réutilisation.
- [x] Construction des paramètres enfants, lancement, parallélisme, résultats et fin de traitement.

Pour chaque zone : lire toutes les fonctions, suivre leurs entrées/sorties aux points d'appel et noter les invariants. Les hypothèses sont distinguées des défauts prouvés. Le registre des défauts contient le déclencheur, l'effet observable, la cause, les lignes concernées et le témoin de validation.

## 2. Cycle pour chaque défaut confirmé

1. Construire un témoin reproductible sous PowerShell 7 dans le dossier d'audit, sans lancer le script interactif par simple dot-sourcing.
2. Extraire les fonctions depuis l'AST ou exécuter un traitement court et isolé ; conserver le résultat de référence en échec.
3. Vérifier la sauvegarde et le hash courant ; appliquer uniquement le correctif nécessaire au défaut.
4. Relancer le même témoin. Contrôler également les contrats voisins susceptibles d'être affectés.
5. Mettre à jour le registre et la couverture avec les chemins de preuves.

Commande de référence pour les régressions déjà disponibles :

```powershell
rtk proxy pwsh -NoProfile -File 'C:\ffmpeg\audit-v5-police-20260905\Regression.Tests.ps1' -ProductionScriptPath 'C:\ffmpeg\encodeuse.v5.ps1'
```

Les suites historiques ne sont utilisées qu'après vérification de leur contrat avec la V5. Les échecs de compatibilité d'un ancien harnais sont séparés des défauts de production.

## 3. Validation transversale

- [x] Parseur PowerShell, PSScriptAnalyzer comparé au point de départ, erreurs natives et commandes générées.
- [x] Régressions Police fédérale, cadence saine et timestamps inchangés lors du remux.
- [x] Scénarios qualité fixe et VMAF avec SVT et NVENC ; valeurs transmises aux enfants.
- [x] Scénarios d'échec contrôlé : sortie existante, collision, source invalide, native exit non nul, VMAF insuffisant, échec de publication.
- [x] Scénarios de staging/nettoyage avec données de test isolées ; aucune suppression de données utilisateur.
- [x] Audio/sous-titres, cadence, HDR et VapourSynth : tests fonctionnels, fixtures courtes et limites explicites selon les capacités réelles disponibles.
- [x] Progression, séries et parallélisme : contrats de planification et d'agrégation, plus exécution courte des branches modifiées.
- [x] Relecture finale des changements et résolution des défauts importants avant clôture.

## 4. Livraison

- [x] Script complet corrigé à son emplacement, sauvegardes, diff final et empreintes.
- [x] Rapport couvrant toutes les zones, incohérences corrigées et observations conservées.
- [x] Couverture de revue exhaustive, preuves pour chaque correctif, limites de validation clairement identifiées.
- [x] Ne déclarer la révision terminée qu'après inspection de tous ces éléments ; garder l'objectif actif sinon.
