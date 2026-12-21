# Modèle de journal d'état (AUDIT-STATE.md)

À créer au début de l'audit, à mettre à jour après chaque étape. Ne jamais y écrire la valeur d'un secret.

~~~
# Journal d'audit — <projet>
Créé : <date> · Dernière mise à jour : <date heure>
Mode : A | B · Portée : complète | incrémentale depuis <commit>
Commit de référence : <sha court> · Branche : <nom> · Point de retour : <…>
Environnement : <versions>

## Étape en cours
<étape 0..6> — <ce qui est fait / ce qui reste>

## Baseline
<commande> → <n passés / n échoués> (préexistants : …)

## Fichiers
| Fichier | Lu | Empreinte/commit | Remarque |
|---|---|---|---|
| Sources/…/X.swift | oui, intégral | <sha> | |
| Sources/…/Y.swift | non | | priorité basse |

## Défauts
| Id | Statut | Sévérité | Localisation | Preuve | Correctif | Accord | Avis (juste / faux / à revoir, raison) |
|---|---|---|---|---|---|---|---|
| D1 | CONFIRMÉ / CONFIRMÉ PAR LECTURE / SUSPECTÉ / RÉFUTÉ / MANUEL / CORRIGÉ | HAUT | fichier:ligne | <test / sortie> | <diff résumé> | oui/non/lot 1 | |

## Commandes exécutées
- <commande exacte> → <résultat> (<date heure>)

## Décisions de l'utilisateur
- <date> : <accord / refus / choix entre deux approches>

## Reste à faire
1. …
~~~
