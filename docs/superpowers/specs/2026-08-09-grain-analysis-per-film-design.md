# Analyse automatique du grain par film

## Contexte et défaut confirmé

En mode dossier, le script actuel collecte toutes les sources, choisit un seul fichier de taille médiane avec `Select-GrainAnalysisRepresentativeSource`, puis applique globalement sa recommandation à tous les pilotes et jobs. Ce comportement ne respecte pas la règle opérateur : chaque film à encoder doit être analysé indépendamment.

## Résultat attendu

- Chaque fichier vidéo inclus par les règles normales du lot est mesuré exactement une fois dans le processus racine.
- L'analyse de chaque film est terminée avant le lancement de tout pilote VMAF ou job d'encodage.
- Les paramètres effectifs sont indexés par le chemin complet du film. Le profil reste dans le cache d'identité existant et le profil avec sa recommandation est journalisé dans le dossier de log propre au film.
- Le pilote, le job séquentiel et l'enfant parallèle d'un film utilisent uniquement les paramètres calculés pour ce film.
- Un enfant parallèle ne relance jamais l'analyse du grain.
- Un échec de mesure ou de préflight est non fatal et restaure seulement les filtres de base pour le film concerné.
- Les filtres fournis explicitement par l'opérateur restent prioritaires.
- Le cache par identité de fichier empêche une seconde mesure de la même source pendant l'exécution.

## Architecture retenue

Le processus racine construit une table `$script:GrainAnalysisSettingsBySource`, insensible à la casse, avant la construction et l'exécution des plans de pilotes. Pour chaque source, il restaure d'abord l'état de filtre de base, exécute la mesure et la recommandation existantes, capture l'état effectif obtenu, puis restaure l'état de base avant de passer au film suivant.

Les consommateurs appellent une fonction unique de résolution des paramètres effectifs par chemin source. En séquentiel, ces paramètres sont activés dans un bloc `try/finally` autour de l'encodage. En parallèle, ils sont sérialisés dans les paramètres normaux du processus enfant. Le précontrôle d'espace disque examine les paramètres effectifs de chaque job.

## Interaction et journalisation

Le comportement de confirmation existant est conservé par film : chaque recommandation est affichée avec le nom et la position du film, puis peut être acceptée ou refusée. Les logs sont calculés à partir de la cible réelle du film afin d'éviter qu'un fichier `grain-analysis.txt` commun soit écrasé par les analyses suivantes.

## Gestion des erreurs

La boucle continue après une mesure échouée, une recommandation refusée ou un préflight VapourSynth échoué. L'entrée de ce film contient alors les paramètres de base. Une exception inattendue est journalisée, l'état global est restauré, puis les autres films restent analysables. Le verrou `$script:GrainAnalysisCompleted` n'est positionné qu'après la fin de la boucle racine.

## Vérification

Un test comportemental avec trois fichiers et trois profils distincts doit échouer sur l'ancienne implémentation, puis prouver : trois mesures distinctes, trois entrées de paramètres, aucune contamination entre films et aucune réanalyse. Des tests complémentaires couvrent la sélection des paramètres par source, leur propagation aux enfants et leur restauration en séquentiel. La porte finale comprend Pester complet, parseur PowerShell, détection AST des fonctions dupliquées et PSScriptAnalyzer niveau Error.
