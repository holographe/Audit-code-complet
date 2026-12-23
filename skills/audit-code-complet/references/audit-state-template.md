# Modèle de journal d'état (AUDIT-STATE.md)

À créer au début de l'audit, à mettre à jour après chaque étape. Ne jamais y écrire la valeur d'un secret.

~~~
# Journal d'audit — <projet>
Créé : <date> · Dernière mise à jour : <date heure>
Mode : A | B | C · Portée : complète | incrémentale depuis <commit>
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

## Tours (mode C ; un bloc par tour, jamais réécrit)
Critères par dimension : <…> · Tours maximum : <n> · Passes d'idées : <faites/prévues> · Mandat : proposer | construire | compléter
### Tour <n> — <date heure>
- Juge : <sous-agent / session / passe finale, modèle> · Verdict : APPROUVÉ | REJETÉ (<défaut le plus grave>)
- Dimensions : sémantique … · qualité … · fiabilité … · robustesse … · performance … · durabilité …
- Carte (`SEMANTIQUE.tsv`) : voulues présentes <n/m> · indécises <n> · lectures en désaccord <n/m> · piège : écarté | vu | sans réponse | aucun · concept le plus éloigné : <…>
- Constructions : <prédiction écrite avant> → <constaté par une lecture vierge> · gardée par l'utilisateur : oui | non
- Constats du juge : <id → confirmé / réfuté, avec la preuve exécutée>
- Changements : <un par défaut, avec son test> · Protection : prévention | contrainte | détection
- Suite complète : <n passés / n échoués> · Régressions : <n>
- Décision : tour suivant | passe finale | TERMINÉ | NON JUGÉ | ATTENTE | RÉGRESSION | PLATEAU | BUDGET

## Idées
| Idée | Origine (vos mots / piste / parcours / analogie / suite de … / surprise) | Réponse (retenue / plus tard / refusée / transformée) | Raison de l'utilisateur | État |
|---|---|---|---|---|

## Commandes exécutées
- <commande exacte> → <résultat> (<date heure>)

## Décisions de l'utilisateur
- <date> : <accord / refus / choix entre deux approches>

## Reste à faire
1. …
~~~
