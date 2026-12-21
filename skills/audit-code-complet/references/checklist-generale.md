# Checklist générale (correction, robustesse, qualité)

## 1. Logique et données
- Cas limites systématiques : vide, un seul élément, très grand, négatif, zéro,
  `null`/`nil`, doublons, déjà trié, Unicode, retours à la ligne `\r\n`, très longs textes.
- Erreurs d'un cran (off-by-one) : bornes inclusives/exclusives, découpages, pagination.
- Nombres : dépassement d'entier, flottants (pas d'égalité exacte), arrondis,
  **argent en décimal ou en entiers de centimes**, conversions de types avec perte.
- Temps : fuseaux, heure d'été, secondes intercalaires, horloge monotone pour mesurer
  une durée, `now()` appelé deux fois dans la même logique.
- Texte : encodage explicite, normalisation, comparaison insensible à la casse selon la
  locale, séparateurs décimaux.
- Égalité, hachage et tri cohérents entre eux ; tri stable si nécessaire.
- États : transitions impossibles, états incohérents, idempotence (rejouer deux fois
  une opération donne le même résultat ?), reprise après interruption.

## 2. Gestion des erreurs
- Aucune erreur avalée sans raison documentée ; aucune exception générique qui masque la cause.
- Messages d'erreur utiles (quoi, où, quoi faire) sans fuite d'informations sensibles.
- Nettoyage garanti (`finally`, `defer`, `with`, RAII) ; état cohérent après échec partiel.
- Nouvelles tentatives bornées, avec délai croissant ; pas de boucle infinie sur erreur permanente.

## 3. Ressources
- Fichiers, sockets, verrous, transactions, processus, abonnements : libérés sur tous
  les chemins, y compris erreur et annulation.
- Délais d'attente sur tout appel externe ; annulation propagée.
- Mémoire : caches avec éviction, flux plutôt que chargement complet, fuites par
  références circulaires ou écouteurs jamais retirés.

## 4. Concurrence
- Quel état est partagé ? Qui y accède, avec quelle synchronisation ?
- Ordre des verrous cohérent (interblocage), pas d'appel inconnu sous verrou.
- Opérations « lire puis écrire » non atomiques ; compteurs sans atomicité.
- Tâches orphelines ; annulation ; ordre non garanti des résultats.
- Les tests de concurrence se répètent et utilisent des outils (sanitizers, détecteurs de
  courses) : un test qui passe une fois ne prouve rien.

## 5. API et contrats
- Préconditions et postconditions documentées et vérifiées ; compatibilité ascendante
  des formats (fichiers, JSON, bases) ; versionnement.
- Pas de valeurs magiques ; constantes nommées ; configuration externalisée.

## 6. Qualité des tests
- Chaque test a une assertion qui peut réellement échouer ; pas de test qui ne fait que
  « ne pas planter ».
- Cas d'échec et cas limites testés, pas seulement le chemin heureux.
- Tests indépendants, déterministes (pas d'horloge, de réseau ou d'aléatoire non maîtrisés),
  sans `sleep` pour attendre.
- Idée de contrôle : « si je casse volontairement le code, un test rougit-il ? »
- Fonctions critiques : tests sur vecteurs connus, tests de propriétés (`hypothesis`,
  `fast-check`, `SwiftCheck`), tests différentiels contre une implémentation de référence.

## 7. Lisibilité et maintenance (sévérité FAIBLE, jamais corrigées sans demande)
- Noms, fonctions trop longues, duplication, commentaires qui mentent, code mort,
  `TODO` anciens.

## 7 bis. Performance (mesurer d'abord)
- Aucune optimisation sans mesure : profiler (Instruments, `sample`, `py-spy`, DevTools),
  benchmark avant/après avec la variance, un seul changement à la fois.
- Chercher d'abord la complexité algorithmique (boucle imbriquée, `contains` sur tableau,
  requête dans une boucle, chargement complet en mémoire) avant la micro-optimisation.
- Garder un test de non-régression de performance sur le chemin critique (seuil large).

## 8. Outils par langage (utiliser ceux déjà configurés dans le projet en priorité)

| Langage | Build / tests | Analyse statique / types | Dynamique |
|---|---|---|---|
| Swift | `swift build`, `swift test`, `xcodebuild test` | SwiftLint, `-warnings-as-errors` | `--sanitize=thread/address/undefined`, couverture |
| Python | `pytest` | `ruff`, `mypy`/`pyright`, `bandit` | `pytest --cov`, `hypothesis` |
| JavaScript/TypeScript | `npm test` | `eslint`, `tsc --noEmit` | couverture (`c8`/`nyc`), `fast-check` |
| Rust | `cargo test` | `cargo clippy`, `cargo audit` | `miri`, `cargo fuzz` |
| Go | `go test ./...` | `go vet`, `staticcheck`, `gosec` | `go test -race`, fuzzing natif |
| C / C++ | `ctest`, `make test` | `clang-tidy`, `cppcheck`, `-Wall -Wextra` | ASan/UBSan/TSan, `leaks` |
| Java / Kotlin | `mvn test`, `gradle test` | SpotBugs, `detekt`, Error Prone | JaCoCo, jqwik |
| Shell | — | `shellcheck` | `set -euo pipefail` |

Règle : si un outil n'est pas installé, ne pas l'installer sans accord ; le noter dans
« Non vérifié ».
