# Gabarit de rapport d'audit

Remplir chaque rubrique. Une rubrique sans contenu est écrite « néant » (pas omise).
Ne jamais recopier la valeur d'un secret. Coller la fin de la sortie brute des commandes
importantes : c'est ce qui permet de vérifier que les tests ont réellement tourné.

~~~
# Rapport d'audit — <projet> — <date>

Mode : A (audit seul) | B (audit + corrections) | C (boucle d'amélioration)
Périmètre : <dossiers/fichiers> · Langage(s) : <…>
Environnement : <versions compilateur/OS> · Commit : <sha court> · Branche/point de retour : <…>
Portée : complète | incrémentale depuis <commit> (non revu : …)
Baseline avant intervention : <n tests passés / n échoués / n ignorés>

## En clair
Trois phrases au plus, sans jargon : ce qui peut arriver aujourd'hui, à qui, et ce
qu'il faut faire en premier.

## Résumé
| Sévérité | Confirmés | Corrigés | Manuels | Suspectés |
|----------|-----------|----------|---------|-----------|
| CRITIQUE |           |          |         |           |
| HAUT     |           |          |         |           |
| MOYEN    |           |          |         |           |
| FAIBLE   |           |          |         |           |
Faux positifs écartés : n · Défauts préexistants hors périmètre : n
Audit précédent, défauts jugés justes par l'utilisateur : n sur m (ou « aucun avis »)

## Détail des défauts (CRITIQUE → MOYEN)
### [SÉVÉRITÉ] D<n> — <titre court> — <STATUT>
STATUT : CONFIRMÉ | CONFIRMÉ PAR LECTURE | SUSPECTÉ | MANUEL
- Localisation : fichier:ligne
- Preuve : test qui échoue / sortie d'outil / raisonnement (chemin d'exécution, condition, conséquence)
- Risque concret : qui est touché, dans quel cas, avec quelle conséquence
- Correction : <diff résumé> | raison du « MANUEL » (et nombre d'itérations tentées)
- Non-régression : <test ajouté, fichier:ligne>
- Avis de l'utilisateur : juste | faux | à revoir (raison), rempli après le rapport

## Défauts FAIBLES (liste groupée, non corrigés)
- fichier:ligne — description

## Six dimensions (mode C ; sinon « néant »)
Arrêt : TERMINÉ | NON JUGÉ | ATTENTE | RÉGRESSION | PLATEAU | BUDGET, après <n> tours sur <max>
| Dimension | Critère fixé au cadrage | Au départ | À la fin | Preuve |
|---|---|---|---|---|
| Sémantique | | ATTEINT / NON ATTEINT / NON MESURÉ | | validation de l'utilisateur, relations voulues présentes : n sur m, indécises : n |
| Qualité | | | | |
| Fiabilité | | | | |
| Robustesse | | | | |
| Performance | | | | |
| Durabilité | | | | |
Leçon : pourquoi ces défauts sont apparus, et ce qui empêche maintenant leur retour.

## Vérifications exécutées
| Commande exacte | Résultat | Remarque |
|---|---|---|
| swift build | OK, 0 avertissement nouveau | |
| swift test (×3) | 42/42 passés | |
Contrôle du diff (modes B et C) : git diff --stat → <résumé>, aucun fichier imprévu.
Fin de la sortie brute des échecs ou des commandes clés :
<extrait>

## Confiance et limites
- Lu intégralement : <liste> · Non lu : <liste et raison>
- Vérifié, et comment : …
- Non vérifié : … (réseau réel, matériel, UI, charge, versions d'OS, etc.)
- Jugement indépendant : <verdict et modèle, à chaque passe> | non fait (raison)
- Niveau de confiance : haut | moyen | faible
  Critères remplis : … · Critères manquants : …
- Ce niveau est une estimation, pas une garantie d'absence de défauts.

## Recommandations (par priorité)
1. …

## Et ensuite ? (idées, pas des défauts ; toutes en une ligne, les recommandées en premier)
Ce que j'ai compris de votre projet : <deux ou trois phrases, avec les mots de l'utilisateur>
| Idée | Origine (vos mots / piste / parcours / analogie / suite de … / SURPRISE) | Ce que vous pourrez faire | Plus petite version | Coût et risque | Ce qui montrerait qu'elle est mauvaise |
|---|---|---|---|---|---|
Question à trancher en premier : <une seule>
~~~

# Grille du niveau de confiance

| Critère | Haut | Moyen | Faible |
|---|---|---|---|
| Lecture du périmètre | intégrale | partielle, priorités couvertes | partielle, priorités manquantes |
| Build | propre | passe avec avertissements | échoue ou non lancé |
| Tests | suite complète passe (×3 si concurrence) | passent, couverture partielle | non exécutés ou en échec |
| Outils d'analyse (linter, sanitizer) | au moins un exécuté | absents, raison dite | non exécutés sans raison |
| Défauts ouverts | aucun CRITIQUE, HAUT ni MOYEN | des MOYEN | un CRITIQUE ou HAUT (ou MANUEL) |

En mode C, sans passe finale par un autre modèle, le niveau ne dépasse pas « moyen ».
Le niveau global est le **plus bas** des critères pertinents. Sans exécution réelle des
tests, le niveau ne peut pas dépasser « faible ».
