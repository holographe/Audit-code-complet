# audit-code-complet

Skill d'audit de code complet et correction itérative pour agents IA (Claude Code, Vibe).
Version déposée : **5.1.0** — macOS uniquement. Licence MIT.

Nouveautés 5.1.0 : signature des concepts, idées libres, constructions prouvées (détail dans [`CHANGELOG.md`](skills/audit-code-complet/CHANGELOG.md)).

- Skill : [`skills/audit-code-complet/SKILL.md`](skills/audit-code-complet/SKILL.md)
- Lisez-moi et installation : [`skills/audit-code-complet/LISEZMOI.md`](skills/audit-code-complet/LISEZMOI.md)
- Historique : [`skills/audit-code-complet/CHANGELOG.md`](skills/audit-code-complet/CHANGELOG.md)
- Outils : `skills/audit-code-complet/scripts/` (audit-helper.swift, test-integration.sh)
- Banc de défauts plantés : `skills/audit-code-complet/bench/`
- Archive téléchargeable : [`audit-code-complet-5.1.0.zip`](audit-code-complet-5.1.0.zip) (aussi en release v5.1.0)

Installable directement via : `npx skills add holographe/audit-code-complet`

## Installation rapide

```sh
git clone https://github.com/holographe/audit-code-complet.git
cd audit-code-complet
# Claude Code
rm -rf ~/.claude/skills/audit-code-complet && mkdir -p ~/.claude/skills && cp -R skills/audit-code-complet ~/.claude/skills/
# Vibe
rm -rf ~/.vibe/skills/audit-code-complet && mkdir -p ~/.vibe/skills && cp -R skills/audit-code-complet ~/.vibe/skills/
```
