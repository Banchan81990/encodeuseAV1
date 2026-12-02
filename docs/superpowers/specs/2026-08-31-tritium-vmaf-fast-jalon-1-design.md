# Tritium VMAF Fast - Jalon 1 Design

## Scope

Le jalon 1 derive `encodeuse.v4.2.tritium-vmaf-fast.ps1` de la reference validee `encodeuse.v4.2.mainline-vmaf-fast.ps1`. La reference reste intacte. Seul le mode `SvtBackend=Tritium` avec recherche VMAF est modifie. Les modes Mainline, NVENC, CRF/CQ fixes, audio, mux, publication et watchdogs globaux restent hors perimetre.

## CRF policy

Une politique Tritium dediee fixe `MinAllowedCrf=24.0` et calcule `EffectiveMinCrf=max(RequestedMinCrf,24.0)`. Toute valeur candidate doit etre comprise entre 24 et `MaxCrf` et appartenir a la grille 0.25. Le chemin Tritium ne construit qu'une tentative de recherche, a partir de `EffectiveMinCrf`; `VmafRetryMinCrf` ne peut donc plus declencher 20 puis 16. La selection issue de la recherche est utilisee directement, sans recherche sous 24 suivie d'un clamp.

## Input seek

`Get-TritiumY4mProducerArguments` place `-ss` avant `-i` quand `StartSeconds>0`. L'encodage final, qui ne transmet pas de debut de fenetre, conserve sa commande actuelle. Les commandes FFmpeg a deux entrees de la mesure VMAF ne sont pas modifiees.

## Floor check

Avant la recherche Tritium existante, CRF24 est mesure avec un plan `TritiumFloorFast` deterministe de trois fenetres reparties, huit secondes chacune, `n_subsample=3`. Seul un score strictement superieur a `TargetVmaf+0.10` autorise le passage direct a la recherche.

Tout autre score lance `Floor Full` a CRF24 avec le plan utilisateur complet et `n_subsample=1`. Si ce score est inferieur a la cible, le fichier echoue avec `TARGET_VMAF_UNREACHABLE_WITH_CRF_FLOOR`. Un score egal ou superieur continue vers la recherche existante. Aucune cache IVF ou VMAF n'est introduite au jalon 1.

## Interfaces

- `Get-TritiumVmafCrfPolicyPlan(RequestedMinCrf,MaxCrf)` produit la borne effective.
- `Assert-TritiumVmafCrf(Crf,MaxCrf)` rejette les CRF inferieurs a 24, superieurs au maximum ou hors grille 0.25.
- `Get-TritiumVmafFloorSamplingPlan(FullSamplingPlan)` produit le plan 3x8 s.
- `Get-TritiumVmafFloorDecision(FastVmaf,TargetVmaf,FullVmaf)` decrit `Continue`, `RequireFull` ou `TargetUnreachable`.
- `Get-FinalVmafArguments(...,VmafSubsample=1)` ajoute `n_subsample` sans modifier ses appelants existants.
- `Invoke-TritiumVmafCandidate(...,Crf,VmafSubsample=1)` mesure Floor Fast et Floor Full avec le meme pipeline natif Tritium.

## Tests and gates

Le fichier dedie `encodeuse.v4.2.tritium-vmaf-fast.Tests.ps1` importe les fonctions par AST. Il couvre le seek input, la politique et la grille CRF, l'absence de retry sous 24, les trois decisions Floor, `n_subsample`, et une verification statique des appels Tritium.

Le gate exige : parseur PowerShell sans erreur, PSScriptAnalyzer sans erreur, tests dedies et regressions compatibles au vert, DryRun Tritium coherent, comparaison reelle des seeks a 10/60/100 minutes, et DryRun Mainline fonctionnellement identique a la reference.

