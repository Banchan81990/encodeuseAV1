# Acceptation automatique de l analyse du grain

## Contrat

Le choix interactif `Auto - analyser la source et recommander` constitue l autorisation d appliquer automatiquement la recommandation produite pour chaque film. Aucun prompt `Appliquer cette recommandation ?` ne doit etre affiche et aucune saisie supplementaire ne doit etre attendue.

L affichage du profil, la journalisation par film, la priorite des parametres explicitement fournis, le preflight VapourSynth et le fallback non fatal restent inchanges. Une recommandation `None` ne modifie aucun filtre. Une recommandation applicable est transmise au film correspondant par la table de parametres par source.

## Verification

Le test comportemental fournit un profil LiveAction leger, remplace `Read-ConsoleYesNo` par une fonction qui leve une exception si elle est appelee, execute l analyse reelle importee par AST et exige le filtre hqdn3d attendu. La regression complete et les portes statiques restent obligatoires.

