# Spécification — sélection audio française VFF

## Objectif

Garantir que la sélection automatique d'une piste audio française n'utilise jamais une piste explicitement québécoise (`VFQ`), et privilégie une piste française de France (`VFF`) lorsqu'elle est identifiable.

## Cause racine

`Select-AudioStream` classe actuellement `vff` et `vfq` dans la même expression régulière française et leur attribue le même bonus. Le départage repose alors sur le drapeau par défaut, le codec, le nombre de canaux et l'index du stream. Une piste VFQ peut donc gagner face à une VFF.

## Contrat fonctionnel

1. Classer chaque piste dans une variante française :
   - `VFF` pour les marqueurs explicites `VFF`, France/France française ou une langue régionale `fr-FR` ;
   - `VFQ` pour les marqueurs explicites `VFQ`, `VQ`, Québec/québécois, Canadian French/French Canada, français canadien ou une langue régionale `fr-CA` ;
   - `GenericFrench` pour une langue ou un titre français sans marqueur régional ;
   - `Other` sinon.
2. La détection est insensible à la casse et aux accents.
3. Un marqueur VFQ explicite est prioritaire sur un marqueur français générique afin qu'une piste `fra` titrée `VFQ` ne soit jamais assimilée à une VFF.
4. En sélection automatique :
   - choisir d'abord une `VFF` non commentaire et non descriptive ;
   - sinon choisir une `GenericFrench` non exclue ;
   - ne jamais inclure `VFQ` dans les replis français ou globaux.
5. Avec `-AudioLang` français (`fr`, `fra`, `fre`, `french`, `français`, `fr-FR`, `fr-CA`) :
   - appliquer la même exclusion VFQ ;
   - accepter les variantes de code français sans imposer une égalité textuelle exacte ;
   - préférer `VFF`, puis `GenericFrench`.
6. Si au moins une piste VFQ est détectée mais qu'aucune piste française admissible n'existe, interrompre le job avant encodage avec un message expliquant qu'aucune VFF admissible n'a été trouvée.
7. Une piste commentaire ou audiodescription reste exclue selon les règles existantes. Le durcissement VFF/VFQ ne modifie ni la normalisation audio, ni la synchronisation, ni les sous-titres.
8. Pour une source sans piste française ni VFQ, conserver le repli historique vers la meilleure piste audio non exclue.

## Métadonnées inspectées

La classification utilise les champs déjà fournis par `ffprobe` : `stream.tags.language` et `stream.tags.title`. Aucun accès réseau et aucune analyse du signal audio ne sont ajoutés.

## Observabilité

Le résultat `selected-audio.json` expose `FrenchVariant` et `IsQuebecFrench`. La ligne opérateur affiche aussi la variante afin que le choix soit vérifiable avant la normalisation.

## Limites assumées

Une piste seulement étiquetée `fra` ne permet pas de prouver sa région. Elle reste `GenericFrench`, car la rejeter rendrait inutilisables de nombreuses sources correctement doublées mais pauvrement taguées. En revanche, tout indice explicite VFQ provoque une exclusion dure.

## Critères d'acceptation

- VFF gagne face à VFQ même si VFQ est par défaut, multicanal et placée avant.
- Une piste générique française gagne face à VFQ.
- Une piste `fr-CA` ou titrée Québec/VFQ n'est jamais renvoyée.
- Une source française uniquement VFQ échoue avant encodage.
- Les commentaires/audiodescriptions restent exclus.
- Le repli non français historique reste fonctionnel lorsqu'aucun VFQ n'est présent.
- Tests ciblés, analyse syntaxique, doublons AST et PSScriptAnalyzer de sévérité Error sont propres.
