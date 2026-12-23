# audit-code-complet 5.1.0 — macOS

Skill d'audit de code pour Claude Code et Vibe : état de départ, revue, preuve de chaque défaut, correction avec accord,
rapport avec niveau de confiance, idées pour la suite, et sur demande une boucle d'amélioration jugée de façon indépendante et construite avec vous. Le déroulé complet est dans `SKILL.md`, l'historique dans `CHANGELOG.md`.

**Il faut** : macOS, `git`, et pour les projets Swift la chaîne Swift (Xcode ou outils en ligne de commande).
`swiftlint` est facultatif.

## Installer

Depuis le dossier qui contient `audit-code-complet/` (le dossier existant est remplacé) :

```sh
# Claude Code
rm -rf ~/.claude/skills/audit-code-complet && mkdir -p ~/.claude/skills && cp -R audit-code-complet ~/.claude/skills/
# Vibe
rm -rf ~/.vibe/skills/audit-code-complet && mkdir -p ~/.vibe/skills && cp -R audit-code-complet ~/.vibe/skills/
```

Ouvrir ensuite une nouvelle session. Le dossier contient son historique git (`git log`) à condition d'être copié en
entier, `.git` compris (`cp -R` le fait). Une copie faite sans `.git` (archive, synchronisation) fonctionne mais n'a
pas d'historique : il reste dans le dépôt d'origine. Vérifier l'installation avec `audit-helper --version` après compilation.

## Vérifier

```sh
cd ~/.claude/skills/audit-code-complet
H="$(dirname "$(dirname "$(xcrun --find swiftc)")")/lib/swift/host"
swiftc -O scripts/audit-helper.swift -o /tmp/audit-helper -I "$H" -L "$H" -lSwiftSyntax -lSwiftParser -Xlinker -rpath -Xlinker "$H"
/tmp/audit-helper --selftest scripts/selftest-fixtures   # attendu : RÉSULTAT : OK (ajouter --no-syntax pour le mode regex)
scripts/test-integration.sh /tmp/audit-helper            # attendu : tout réussi
rm /tmp/audit-helper
```

Sans les options qui suivent `-o /tmp/audit-helper`, l'analyse se fait par expressions régulières.

## Banc de défauts plantés

`bench/projet/` est un petit paquet Swift qui compile et contient des défauts volontaires et des leurres (du code
correct qui ressemble à un défaut). `bench/reponses.tsv` en donne la liste : **l'auditeur ne doit pas la lire**.

Pour mesurer le skill :

1. Copier `bench/projet/` seul dans un dossier neuf, loin du skill.
2. Dans ce dossier, demander : « audite ce projet avec audit-code-complet, mode audit seul, rapport dans rapport.md ».
3. Noter : `audit-helper --score <skill>/bench/reponses.tsv rapport.md`

Une note qui baisse d'une version à l'autre est une régression. Les « citations hors banc » sont à relire. Ne pas noter
ainsi la sortie du script seul : ses constats voisins la gonfleraient ; `test-integration.sh` vérifie à la place qu'il
signale la bonne règle sur la bonne ligne.
