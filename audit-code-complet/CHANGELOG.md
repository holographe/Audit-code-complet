# Journal des versions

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
