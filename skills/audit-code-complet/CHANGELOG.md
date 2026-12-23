# Journal des versions

## v5.1.0 — la signature des concepts, des idées libres, des constructions prouvées
Issue de l'audit de la 5.0.1 par un juge indépendant (un HAUT, huit MOYEN) et des décisions de l'utilisateur.
- **Mesure sémantique (HAUT)** : sur une carte entièrement remplie, `--semantic-map` ne donnait jamais de piste et taisait ce que
  le projet fait sans que l'utilisateur l'ait dit. Chaque concept est maintenant comparé par sa **signature** (ses relations
  avec tous les autres) ; questions classées par ce que leur réponse peut révéler ; concept écarté compté une seule fois.
- **Sens du lien** : la relation voulue et la relation constatée sont écrites en une phrase et montrées côte à côte.
- **Fiabilité de la lecture** : plusieurs lectures (`présent/absent`), désaccord affiché, concept piège (`!Nom`).
- Un manque prouvé donne NON ATTEINT même si une autre relation est inconnue (avant : NON MESURÉ).
- **Idées libres**, par décision de l'utilisateur : plus de quota, surprises permises et signalées, idées nées d'une autre idée.
  Seule borne : le nombre de passes d'idées fixé au cadrage (3 par défaut en mode C), qu'aucun arrêt ne supprime. Les garde-fous (prédiction écrite avant, vérification par une lecture
  vierge) portent sur ce qu'on affirme et construit.
- **Boucle** : comprendre avant de juger ; arrêt NON JUGÉ quand il n'y a pas de juge ou d'autre modèle ; un FAIBLE ne relance
  plus de tour ; le mandat « Compléter » exclut les importances supposées ; validation par question ouverte.
- Une lecture manquante compte comme inconnue, jamais comme un accord ; deux graphies d'un même concept sont refusées.
- Les cartes de la 5.0 (cinq colonnes) restent lisibles, « importance supposée » comprise.
- Tests : 206 contrôles d'intégration (200 avant), 73 contrôles embarqués (53 avant).

## v5.0.1 — une question posée arrête le travail
- **Défaut (MOYEN)**, vu par l'utilisateur au premier vrai dialogue (Scan-ClamAV) : après ses questions, l'agent continuait
  dès qu'une tâche de fond se terminait, ou reposait les questions, sans attendre la réponse. Aucune règle ne l'interdisait.
- Règle ajoutée au cadrage (étape 1, point 5) et rappelée dans la dimension sémantique et l'arrêt ATTENTE.
- `audit-helper` : seul le numéro de version change.

## v5.0.0 — construire avec l'utilisateur : dimension sémantique, boucle d'amélioration, juge indépendant
- **Mode C** (facultatif) : juger, décider, corriger, améliorer, construire, jusqu'à un arrêt défini (TERMINÉ, ATTENTE,
  RÉGRESSION, PLATEAU, BUDGET). Détail dans `references/boucle-amelioration.md`.
- **Six dimensions** : sémantique, qualité, fiabilité, robustesse, performance, durabilité ; critère fixé au cadrage, état
  prouvé, jamais une note.
- **Sémantique** : ce qui manque à l'idée de l'utilisateur, et non plus seulement ce qui est faux. Dialogue (restitution,
  trois questions au plus), carte des concepts, trois idées au plus, construction de la plus petite version, validation par
  l'utilisateur seul. Mandat d'autonomie à trois niveaux.
- **`--semantic-map`** : compare la carte de l'utilisateur au projet (manques, surplus, pistes, relations indécises).
- **« Et ensuite ? »** : tout audit se termine par un échange sur la suite, séparé des défauts.
- **Juge indépendant** : le verdict vient d'un contexte vierge, sans le raisonnement de l'auditeur ; passe finale par un
  autre modèle. En mode B, contre-lecture proposée après un défaut CRITIQUE ou HAUT.
- Règle stricte : ne jamais assouplir un test ou un critère pour obtenir du vert. Le banc s'enrichit des défauts manqués.
- Tests : 200 contrôles d'intégration (194 avant), 53 contrôles embarqués (48 avant).
- **Écartés du document d'origine, par choix** : note composite sur 10 (non mesurable, une moyenne cache un échec) ;
  « gravité ≥ 8 = HAUT » (la gravité ne baisse pas en corrigeant : la boucle ne finirait jamais) ; test de McNemar (aucun
  résultat significatif sous 6 cas changés) ; ECE et seuils de service en ligne (P95 ≤ 200 ms) ; 50 cas synthétiques.

## v4.2.1 — suite de l'audit de la 4.2.0 : toutes les clés git qui lancent une commande
- **Sécurité (MOYEN)** : un dépôt piégé pouvait faire exécuter du code par `git log --show-signature`, `git verify-commit`
  (`gpg.program`, `gpg.*.program`) ; preuve exécutée avant correction. Même famille, neutralisée par précaution :
  `core.sshCommand`, `core.askPass`, `core.gitProxy`, `credential.helper`, `core.pager`/`pager.*`, `core.editor`,
  `sequence.editor`, `merge.*.driver`, `difftool.*.cmd`/`mergetool.*.cmd`, `submodule.*.update`, `protocol.ext.allow`.
- Une **table unique** (`inertGitKeys` : motif, forme `case` du shell, valeur inerte) sert à la détection (`--git-state`),
  aux variables héritées par `xcodebuild` et au faux « git » : plus de trois listes à tenir d'accord.
- La détection du trousseau signale les fichiers source qu'elle n'a pas pu lire (illisibles, spéciaux, plus de 8 Mo).
- Tests : 194 contrôles d'intégration (122 avant), dont une vérification par clé, par le faux « git », par les
  variables héritées et par `--git-state` ; 59 d'entre eux échouent sur la 4.2.0. Auto-test : 48 contrôles.

## v4.2.0 — audit du skill par lui-même (4.1.1), tous les défauts corrigés
Chaque correctif de sécurité a un test d'intégration qui échoue sur la 4.1.1 et passe sur la 4.2.0.
- **Sécurité (HAUT)** : pendant `--tests`, un `diff.*.textconv`, un `diff.*.command` ou un `diff.external` déclarés par
  un dépôt s'exécutaient quand SwiftPM, Xcode ou un script appelaient `git diff`, `log -p` ou `show`. Le faux « git »
  remplace ces commandes par des commandes inertes (une valeur vide ferait échouer git), ajoute `--no-ext-diff
  --no-textconv` aux sous-commandes qui produisent des diffs, et retire `GIT_EXTERNAL_DIFF` de l'environnement.
- **Sécurité** : sous `--sandbox`, le faux « git » se trouvait dans un dossier inscriptible par le code testé, qui
  pouvait le remplacer. Il est maintenant dans son propre dossier, interdit en écriture par le profil.
- `ps` (arrêt d'un processus après le délai) a un délai de 3 s : un `ps` bloqué ne retient plus l'outil.
- La détection du trousseau et un fichier racine ne lisent plus un tube nommé ou un fichier spécial (ils bloquaient).
- Un secret passé en argument d'une commande n'est plus recopié dans le rapport (l'argument est remplacé en entier).
- Le flux d'erreurs d'une commande est attendu aussi après le délai ; `--timeout` est borné à 24 h.
- Notes ajoutées au rapport : SARIF tronqué à 25 000 constats ; blocs de plus de 300 lignes dont les contrôles
  `test-without-assertion` et `racy-shared-mutation` sont sautés.
- `--score` reconnaît les noms de fichiers à accents et à points.
- Auto-test : cohérence de la table du préfiltre, tube nommé, `descendants()`, bloc trop long, secret en argument.
- `test-integration.sh` : `set -u`, nettoyage et interruption propres, chien de garde de 20 minutes, chemins spéciaux
  refusés ; 16 contrôles de plus (122).
- Documentation : options `--strict`, `--timeout`, `--scheme`, `--max-findings`, `--score` dans `SKILL.md` ; règle
  « haut » alignée sur la grille (aucun MOYEN ouvert) ; `YYYY` dans la checklist Swift ; `.build/` ignoré ; installation
  sans `.git` expliquée.
- **Défaut annoncé puis réfuté** : l'audit de la 4.1.1 jugeait `a!=b` faussement signalé comme déballage forcé. Le
  compilateur lit bien `a! = b` (« cannot assign through '!' »), et la fixture `fixture-lexer.swift` le vérifie : rien
  à corriger, la 4.0.0 avait raison.
- Non modifiés, par choix : un lien de dossier interne n'est pas parcouru (ses fichiers sont lus par leur vrai chemin,
  test 13) ; un fichier vide existant reste réécrit par `--manifest` et `--baseline-write` (test 19, rien n'est détruit).

## v4.1.1 — git appelé par les outils de build
- **Sécurité** : `--tests` exécutait les filtres, le `fsmonitor` et les hooks d'un dépôt piégé, parce que SwiftPM et
  Xcode appellent git d'eux-mêmes. Ils sont neutralisés pendant les tests, avec ou sans `--sandbox`, pour le projet,
  les dépôts qu'il contient et ses paquets locaux.
- `--git-state` signale aussi les dépôts imbriqués ou liés à risque et le hook `post-index-change`.
- **Sécurité** : sous `--sandbox`, les tests d'un code appelant le trousseau faisaient proposer par macOS de le
  réinitialiser (perte des mots de passe). Ils ne sont plus lancés, et le script le dit.
- `SKILL.md` : accord explicite avant tout test qui touche au trousseau.
- `SKILL.md` : sur un tel dépôt, pas de `swift build`, `swift test` ni `xcodebuild` directs.

## v4.1.0 — macOS uniquement, audit du skill par lui-même
- Retrait du code et des instructions propres à d'autres systèmes.
- **Sécurité** : l'étape 5 ne fait plus lancer `git diff` sur un dépôt qui déclare des filtres.
- **Défauts corrigés** : fichiers neufs oubliés sans avertissement si `git ls-files` échouait ; sous `--sandbox`, un
  projet rangé dans un dossier protégé ne lisait pas ses sources ; `test-integration.sh` lancé par un chemin relatif
  ratait les contrôles du banc ; `audit:ignore` sans effet sur `long-file` ; `--selftest --no-syntax` partiel ;
  messages et libellés.
- Code en double réuni ; un seul `LISEZMOI.md` ; checklists avec des outils macOS.

## v4.0.0 — profondeur, bac à sable, mesure
- **Arbre syntaxique** facultatif (SwiftSyntax de la chaîne Swift) pour `force-unwrap`, `force-try`, `force-cast` et
  `empty-catch` ; les regex restent en repli. Sur 2 672 constats de code réel, les deux modes concordent.
- **Défaut corrigé** : `a!=b` et `a!==b` sont des déballages forcés, ignorés jusqu'en 3.3.
- **Défaut corrigé** : les noms de secrets français (`cleApi`, `motDePasse`, `mdp`, `jeton`) n'étaient pas reconnus.
- `--git-state` : état git sans rien exécuter de ce que le dépôt déclare.
- `--sandbox` : tests avec réseau coupé ; sous macOS, écritures limitées et secrets illisibles.
- `--repeat` s'arrête au premier échec ; `--version` ; `--no-syntax`.
- `bench/` : 22 défauts plantés et 7 leurres, note avec `--score` ; contrôle strict dans l'intégration.
- Gabarit de rapport et grille de confiance écrits à un seul endroit ; « En clair » en tête ; avis de l'utilisateur
  noté dans le journal. Un seul skill pour Claude Code et Vibe.
- Windows : lancement des processus, arrêt et chemins adaptés, **jamais compilé sur Windows**.

## v3.3.0 — audit du skill par lui-même
Chaque défaut du script a d'abord un test qui échoue sur la 3.2.0 (`test-integration.sh`, fixtures).
- **Sécurité** : les filtres git (`clean`, `smudge`, `process`) et les hooks de configuration (git 2.54+) d'un dépôt
  audité pouvaient s'exécuter ; ils sont désactivés, comme les protocoles distants et le parcours des sous-modules.
- **Sécurité** : `allowed-tools` n'autorise plus `Bash`, `Write` ni `Edit` sans demande de permission.
- Les extraits ne recopient plus le contenu des chaînes, sauf pour les règles qui portent dessus ; les lignes à nom
  sensible ou à URL avec mot de passe sont masquées.
- Liens hors du périmètre et dossiers illisibles : listés (`skippedPaths`), `--strict` renvoie 2.
- `audit:ignore` : uniquement dans un commentaire ; les constats `high` masqués sont listés (`suppressedHigh`).
- Règles et lecture du code : regex nues `/…/`, `!!`, `Type<T>!`, division après `!`, shebang ignoré, cible située
  dans le dossier `Tests/` d'un projet.
- Build ou tests en échec : les lignes d'erreur sont relevées dans toute la sortie (`failureLines`), pas seulement à
  la fin ; les secrets y sont masqués.
- Une ligne à des milliers de constats ne prend plus un temps quadratique.
- `--manifest` et `--baseline-write` refusent d'écraser un autre fichier.
- SKILL.md : précautions git, journal d'état fiable, tests après le cadrage, compilation hors du skill.

**Changements de comportement** : davantage de demandes de permission ; `--strict` plus sévère ; extraits moins
détaillés ; les anciens manifestes provoquent une passe complète, et des constats d'une ancienne référence peuvent
réapparaître comme nouveaux sur les lignes désormais masquées.

## v3.2.0 — fiabilité, configuration, référence, SARIF
Correctifs (chacun reproduit sur la 3.1c1.1 avant d'être corrigé) :
- Chaînes brutes `#"…"#` : un `/*` à l'intérieur rendait le reste du fichier invisible. Le code des interpolations `\(…)` est maintenant analysé.
- Une ligne contenant un secret est masquée dans tous les constats, pas seulement dans `secret-literal` / `known-token`.
- git : stderr séparé de la liste des fichiers ; diff des fichiers CRLF ; diff externe, textconv, hooks et fsmonitor neutralisés.
- `--timeout` réellement appliqué (enfant et descendants, SIGTERM puis SIGKILL).
- `--manifest` : un fichier avec un constat `high` est ré-analysé ; une autre version ou configuration invalide le manifeste.
- `--lint` sur un fichier unique analysait le dossier courant.
- Règles : `catch` vide sur plusieurs lignes, secrets annotés ou en dictionnaire, jetons en commentaire et nouveaux formats,
  `ddMMYYYY`, `try` recherché comme mot entier, `http://localhost.<domaine>`, dossiers `checkouts` analysés.
- Colonnes exactes après un commentaire `/* */` ou un caractère hors BMP ; tri déterministe.

Ajouts : `--config`, `--baseline`, `--baseline-write`, `--sarif` ; champs JSON facultatifs `contentHash`, `baselineState`,
`baselineSuppressed`, `baselineStale`, `excludedFiles`, `filteredByConfig`, `allowedByConfig` ; `scripts/test-integration.sh`.

**Changements de comportement** :
- `--strict` renvoie aussi 2 si les tests ou le lint demandés n'ont pas été lancés, si un fichier est illisible ou si aucun fichier n'est analysé.
- Davantage de constats qu'en 3.1 sur un même code (zones auparavant invisibles) ; les anciens manifestes provoquent une passe complète.

Performance : préfiltre littéral par règle ; 113 000 lignes en 1,19 s contre 2,23 s en 3.1c1.1 (mesure sur une machine à 1 cœur), sortie identique avec et sans préfiltre.

## v3.1c1.1 — liens symboliques (correctif)
- Bug : sous macOS, `--changed-since` n'analysait aucun fichier quand le chemin passait par un lien symbolique (`/var` → `/private/var`,
  par exemple sous `mktemp -d`) : les chemins relatifs ne correspondaient jamais à la liste de git.
- Correctif : la racine ET chaque fichier passent par la même normalisation (`realpath` du dossier parent, nom de fichier conservé) ;
  git est lancé depuis la racine canonique.
- Garde-fou : si `--changed-since` n'analyse aucun fichier, une note et un message sur stderr le disent ; si git signale des `.swift`
  modifiés qu'on n'a pas retrouvés, l'analyse est déclarée NON FIABLE et `--strict` renvoie 2.
- Auto-test : 4 contrôles avec de vrais liens symboliques créés à la volée (ligne « contrôles embarqués … chemins »).

## v3.1c1 — le filtre par ligne ne cache plus les constats high
- Mesuré sur un vrai dépôt : 3 constats high (`force-try`) sur des lignes inchangées de fichiers modifiés étaient écartés.
  Désormais ils sont conservés, marqués `outsideChangedLines`, et comptés ; seuls les constats non critiques sont écartés,
  résumés (`filteredBySeverity`) et listés à part (`filteredFindings`, 50 au plus).
- Décision isolée dans `lineFilterVerdict` ; 9 cas contrôlés par l'auto-test (ligne « contrôles embarqués »).
- SKILL.md : `long-file` et « index + répertoire de travail » documentés ; les constats high sont mentionnés.
- Banc : le notateur attribue chaque citation à l'élément le plus proche, classe les citations (affirmée / réfutée / neutre) selon
  les titres « Faux positifs écartés »… et signale les vrais défauts réfutés à tort ; `--explain` pour relire ; `compare-conditions.py`,
  `compare-line-filter.py`, `test-line-filter.sh` (test d'intégration avec git) et `PROTOCOLE-SANS-SKILL.md`
  (outils de banc d'essai, non distribués avec le skill).

## v3.1b — incrémental par ligne et sévérité variable
- `--changed-lines` (avec `--changed-since`) : filtre les constats sur les lignes ajoutées ou modifiées
  (`git diff --unified=0`) ; parseur testé par l'auto-test (nombre de lignes de chaque bloc suivi, chemins avec espaces,
  fichiers supprimés ou nouveaux) ; limites documentées dans le SKILL.md ; contrôles multi-lignes exemptés.
- `test-without-assertion` : toujours émis ; sévérité **low** si le nom déclare un test de survie
  (`Survives`, `NeverCrash`, `DoesNotCrash`…) sans promettre autre chose, sinon **medium**. Pas de liste d'exceptions.
- Auto-test : les annotations acceptent une sévérité (`// expect: id:low`) ; 44 attentes.

## v3.1a — règles
- `test-without-assertion` : analyse par fonction (corps du test jusqu'à son accolade fermante), pas par fichier ;
  gère `@Test`/`#expect`, les tests `throws` qui n'attendent que l'absence d'erreur et les helpers `assert*/verify*/expect*/check*`.
- `racy-shared-mutation` : uniquement dans une fermeture réellement concurrente (`concurrentPerform`,
  `DispatchQueue.global().async`, `Task.detached`, `addTask`), hors noms locaux et hors code protégé par verrou ;
  ne s'applique plus à tout `x += 1` d'un fichier concurrent.
- Fixtures d'auto-test déplacées dans `scripts/selftest-fixtures/` (source de vérité unique) : 42 attentes.
- SKILL.md : auto-test après compilation du script ; ces deux constats sont des pistes.

## v3 — socle de mesure
- `--selftest`, `--changed-since`, `--manifest`, règles `division-check`, `int-conversion`, `path-concat`,
  `dateformat-week-year`, `sleep-call`, contrôle `pipe-wait-order` ; journal `AUDIT-STATE.md` ; banc d'essai (27 défauts, 5 leurres).

## v2.1 — validée sur Mac (6/6 défauts plantés détectés et corrigés)
