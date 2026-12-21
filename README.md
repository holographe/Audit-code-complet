# audit-code-complet

Skill d'audit de code complet et correction itérative pour agents IA (Claude Code, Vibe).
Version déposée : **4.1.1** — macOS uniquement. Licence MIT.

- Skill : [`audit-code-complet/SKILL.md`](audit-code-complet/SKILL.md)
- Lisez-moi et installation : [`audit-code-complet/LISEZMOI.md`](audit-code-complet/LISEZMOI.md)
- Historique : [`audit-code-complet/CHANGELOG.md`](audit-code-complet/CHANGELOG.md)
- Outils : `audit-code-complet/scripts/` (audit-helper.swift, test-integration.sh)
- Banc de défauts plantés : `audit-code-complet/bench/`
- Archive téléchargeable : [`audit-code-complet-4.1.1.zip`](audit-code-complet-4.1.1.zip)

## Installation rapide

```sh
git clone https://github.com/holographe/audit-code-complet.git
# Claude Code
rm -rf ~/.claude/skills/audit-code-complet && mkdir -p ~/.claude/skills && cp -R audit-code-complet/audit-code-complet ~/.claude/skills/
# Vibe
rm -rf ~/.vibe/skills/audit-code-complet && mkdir -p ~/.vibe/skills && cp -R audit-code-complet/audit-code-complet ~/.vibe/skills/
```
