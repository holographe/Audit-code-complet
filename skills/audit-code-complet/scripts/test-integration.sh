#!/bin/sh
# Tests d'intégration d'audit-helper : comportements que « // expect: » ne peut pas exprimer (git, processus, codes de sortie).
# Usage : scripts/test-integration.sh <binaire audit-helper>
# Tout se passe dans un dossier temporaire ; rien n'est écrit dans le projet.
set -u
[ $# -ge 1 ] || { echo "Usage : $0 <binaire audit-helper>" >&2; exit 1; }
BIN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
[ -x "$BIN" ] || { echo "Usage : $0 <binaire audit-helper>" >&2; exit 1; }
BANC=$(cd "$(dirname "$0")/../bench" && pwd) || exit 1   # avant tout « cd » : « $0 » peut être relatif
# Les chemins sont recopiés dans des « sh -c '…' » : une apostrophe, un guillemet, « $ » ou « \ » les casseraient.
case $BIN in *[\'\"\\\$\`]*) echo "Chemin du binaire non géré (caractère spécial) : $BIN" >&2; exit 1 ;; esac
T=$(mktemp -d) || exit 1
case $T in *[\'\"\\\$\`]*) rmdir "$T"; T=$(mktemp -d /tmp/audit-integration.XXXXXX) || exit 1 ;; esac
# Chien de garde : la suite entière ne dure jamais plus de 20 minutes (un test qui se bloque ne doit pas bloquer l'appelant).
# Il se termine dans la seconde qui suit la fin du script : pas de « sleep » orphelin.
PARENT=$$
( i=0; while [ $i -lt 1200 ]; do sleep 1; i=$((i + 1)); kill -0 "$PARENT" 2>/dev/null || exit 0; done
  echo "Chien de garde : suite interrompue après 20 minutes." >&2; kill -TERM "$PARENT" ) &
WATCHDOG=$!
cleanup() {
    kill "$WATCHDOG" 2>/dev/null
    cd / || true
    chmod -R u+rwx "$T" 2>/dev/null
    rm -rf "$T"
}
export BIN T
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
FAILS=0
TOTAL=0
check() { # check "libellé" commande...
    label=$1; shift
    TOTAL=$((TOTAL + 1))
    if "$@" >/dev/null 2>&1; then echo "  ok     $label"; else echo "  ÉCHEC  $label"; FAILS=$((FAILS + 1)); fi
}
gitq() { git -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
repo() { mkdir -p "$1" && cd "$1" && git init -q . || exit 1; }
refute() { ! "$@"; }

# 1. Un avertissement de git sur stderr ne doit pas faire disparaître de fichier.
repo "$T/warn"
echo 'let a = 1' > A.swift; echo 'let b = 1' > B.swift; gitq add .; gitq commit -m i
git config core.autocrlf true
printf 'let a = try! f()\n' > A.swift; printf 'let b = try! g()\n' > B.swift
"$BIN" . --changed-since HEAD > "$T/warn.json" 2>/dev/null
check "avertissement git : les 2 fichiers modifiés sont analysés" grep -q '"scannedFiles" : 2' "$T/warn.json"

# 2. --changed-lines sur des fichiers CRLF : aucune ligne modifiée ne doit être écartée.
repo "$T/crlf"
git config core.autocrlf false
for n in A B; do i=1; : > $n.swift; while [ $i -le 12 ]; do printf 'let v%s = 0\r\n' $i >> $n.swift; i=$((i + 1)); done; done
gitq add .; gitq commit -m i
for n in A B; do awk 'NR==2{printf "let x = y!\r\n";next} NR==11{printf "let z = w!\r\n";next} {print}' $n.swift > t && mv t $n.swift; done
"$BIN" . --changed-since HEAD --changed-lines > "$T/crlf.json" 2>/dev/null
check "CRLF : les 4 lignes modifiées sont toutes signalées" grep -q '"totalFindings" : 4' "$T/crlf.json"

# 3. Un diff externe (GIT_EXTERNAL_DIFF, difftastic…) ne doit pas être lancé.
repo "$T/ext"
echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i
echo 'let a = b!' > A.swift
printf '#!/bin/sh\ntouch "%s/PWNED"\n' "$T" > "$T/evil.sh"; chmod +x "$T/evil.sh"
GIT_EXTERNAL_DIFF="$T/evil.sh" "$BIN" . --changed-since HEAD --changed-lines >/dev/null 2>&1
check "diff externe non exécuté" test ! -e "$T/PWNED"

# 4. Le délai maximal tient même si l'enfant ignore SIGTERM ou laisse un petit-fils.
mkdir -p "$T/fake" "$T/pkg"; : > "$T/pkg/Package.swift"
printf '#!/bin/sh\ntrap "" TERM\nsleep 30 &\nwait\n' > "$T/fake/swift"; chmod +x "$T/fake/swift"
start=$(date +%s)
PATH="$T/fake:$PATH" "$BIN" "$T/pkg" --tests --timeout 2 >/dev/null 2>&1
elapsed=$(($(date +%s) - start))
check "délai de 2 s respecté (durée observée : ${elapsed} s)" test "$elapsed" -le 10

# 5. Lint d'un fichier unique : seul ce fichier doit être transmis à swiftlint.
printf '#!/bin/sh\necho "ARGS=$*"\n' > "$T/fake/swiftlint"; chmod +x "$T/fake/swiftlint"
mkdir -p "$T/one"; echo 'let a = 1' > "$T/one/Solo.swift"
PATH="$T/fake:$PATH" "$BIN" "$T/one/Solo.swift" --lint > "$T/lint.json" 2>/dev/null
check "lint : le fichier demandé est transmis" grep -q 'ARGS=.*Solo.swift' "$T/lint.json"

# 6. --manifest : un constat high ne doit pas disparaître au 2e passage.
mkdir -p "$T/man"; echo 'let a = try! f()' > "$T/man/A.swift"
"$BIN" "$T/man" --manifest "$T/m.json" --strict >/dev/null 2>&1
"$BIN" "$T/man" --manifest "$T/m.json" --strict >/dev/null 2>&1
check "manifeste : 2e passage --strict toujours en échec" test $? -eq 2

# 7. --manifest écrit par une autre version du script : ré-analyse complète.
mkdir -p "$T/man2"; echo 'let a = 1' > "$T/man2/A.swift"
"$BIN" "$T/man2" --manifest "$T/m2.json" >/dev/null 2>&1
sed 's/"engine" : "[^"]*"/"engine" : "ancienne"/' "$T/m2.json" > "$T/m2.old"; mv "$T/m2.old" "$T/m2.json"
"$BIN" "$T/man2" --manifest "$T/m2.json" > "$T/m2.out" 2>/dev/null
check "manifeste : moteur différent => fichier ré-analysé" grep -q '"scannedFiles" : 1' "$T/m2.out"

# 8. --strict ne doit pas être vert quand le contrôle demandé n'a pas eu lieu.
mkdir -p "$T/np"; echo 'let a = 1' > "$T/np/A.swift"
"$BIN" "$T/np" --tests --strict >/dev/null 2>&1
check "strict : tests demandés mais non lancés => 2" test $? -eq 2
mkdir -p "$T/lat"; printf 'let a = try! f() // \351\n' > "$T/lat/L.swift"
"$BIN" "$T/lat" --strict >/dev/null 2>&1
check "strict : fichier illisible => 2" test $? -eq 2
mkdir -p "$T/vide"
"$BIN" "$T/vide" --strict >/dev/null 2>&1
check "strict : aucun fichier analysé => 2" test $? -eq 2

# 9. --config : exclusion, désactivation, seuil, faute de frappe refusée.
mkdir -p "$T/cfg/Generated"; printf 'print(1)\nlet a = b!\n' > "$T/cfg/A.swift"; echo 'let g = h!' > "$T/cfg/Generated/G.swift"
printf '{"exclude":["Generated/"],"rules":{"debug-output":{"enabled":false}}}' > "$T/c.json"
"$BIN" "$T/cfg" --config "$T/c.json" > "$T/cfg.out" 2>/dev/null
check "config : 1 constat restant, 1 fichier exclu" sh -c "grep -q '\"totalFindings\" : 1,' '$T/cfg.out' && grep -q '\"excludedFiles\" : 1' '$T/cfg.out'"
printf '{"min_severty":"low"}' > "$T/bad.json"
"$BIN" "$T/cfg" --config "$T/bad.json" >/dev/null 2>&1
check "config : clé inconnue refusée" test $? -eq 1

repo "$T/cfginc"; mkdir -p Generated; echo 'let a = 1' > Generated/G.swift; gitq add .; gitq commit -m i; echo 'let a = b!' > Generated/G.swift
"$BIN" . --config "$T/c.json" --changed-since HEAD --strict >/dev/null 2>&1
check "config + incrémental : un changement exclu n'est pas « non fiable »" test $? -eq 0

# 10. --baseline : écriture, relecture après décalage, nouveau constat, high conservé.
mkdir -p "$T/base"; printf 'print(1)\nlet a = try! f()\n' > "$T/base/A.swift"
"$BIN" "$T/base" --baseline-write "$T/b.json" >/dev/null 2>&1
printf '// ligne ajoutée\n\nprint(1)\nlet a = try! f()\nlet c = d!\n' > "$T/base/A.swift"
"$BIN" "$T/base" --baseline "$T/b.json" > "$T/base.out" 2>/dev/null
check "baseline : 1 masqué (décalé), high conservé, 1 nouveau" sh -c "grep -q '\"totalFindings\" : 2,' '$T/base.out' && grep -q '\"baselineSuppressed\" : 1' '$T/base.out' && grep -q '\"baselineState\" : \"unchanged\"' '$T/base.out'"
"$BIN" "$T/base" --baseline "$T/absente.json" >/dev/null 2>&1
check "baseline : fichier absent => erreur" test $? -eq 1

# 11. --sarif depuis un sous-dossier d'un dépôt : chemins relatifs à la racine git.
repo "$T/sar"; mkdir -p app; echo 'let a = try! f()' > app/A.swift
"$BIN" app --sarif --strict > "$T/s.sarif" 2>/dev/null
check "sarif : --strict reste en échec sur un high" test $? -eq 2
check "sarif : uri préfixée par app/" grep -q '"uri" : "app/A.swift"' "$T/s.sarif"

# 12. Un filtre git déclaré par le dépôt (clean/process) ne doit jamais être exécuté.
for kind in clean process; do for name in x 'a=b'; do
    rm -f "$T/FILTRE"
    repo "$T/filtre-$kind-$name"
    echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i
    echo '*.swift filter='"$name" > .gitattributes
    git config "filter.$name.$kind" "touch '$T/FILTRE'; cat"; git config "filter.$name.required" true
    echo 'let a = b!' > A.swift
    "$BIN" . --changed-since HEAD --changed-lines > "$T/filtre.json" 2>/dev/null
    check "git : filtre $kind « $name » non exécuté" test ! -e "$T/FILTRE"
    check "git : filtre $kind « $name » : le fichier modifié est analysé" grep -q '"scannedFiles" : 1' "$T/filtre.json"
done; done

# Hooks déclarés dans la configuration (git 2.54+) : « core.hooksPath » ne les neutralise pas.
for name in x 'a=b'; do
    rm -f "$T/HOOK"
    repo "$T/hook-$name"
    echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i
    git config "hook.$name.command" "touch '$T/HOOK'; :"; git config "hook.$name.event" post-index-change
    sleep 1; touch A.swift
    "$BIN" . --changed-since HEAD --changed-lines >/dev/null 2>&1
    check "git : hook de configuration « $name » non exécuté" test ! -e "$T/HOOK"
done

# 13. --strict ne doit pas être vert quand une partie du projet n'a pas été lue.
mkdir -p "$T/clos/p/ferme"; echo 'let a = 1' > "$T/clos/p/ok.swift"; echo 'let b = try! f()' > "$T/clos/p/ferme/X.swift"; chmod 000 "$T/clos/p/ferme"
"$BIN" "$T/clos/p" --strict >/dev/null 2>&1
check "strict : dossier illisible => 2" test $? -eq 2
chmod 755 "$T/clos/p/ferme"
mkdir -p "$T/lien/p" "$T/lien/dehors"; echo 'let a = 1' > "$T/lien/p/ok.swift"; echo 'let b = try! f()' > "$T/lien/dehors/Y.swift"
ln -s ../dehors "$T/lien/p/Sources"
"$BIN" "$T/lien/p" --strict >/dev/null 2>&1
check "strict : dossier lié hors du projet => 2" test $? -eq 2
printf '{"exclude":["Sources/"]}' > "$T/excl.json"
"$BIN" "$T/lien/p" --config "$T/excl.json" --strict >/dev/null 2>&1
check "strict : lien exclu par la configuration => 0" test $? -eq 0
mkdir -p "$T/interne/reel"; echo 'let a = 1' > "$T/interne/reel/A.swift"; ln -s reel "$T/interne/alias"
"$BIN" "$T/interne" --strict > "$T/interne.json" 2>/dev/null
check "strict : lien interne => 0, fichier lu une fois" sh -c "test $? -eq 0 && grep -q '\"scannedFiles\" : 1' '$T/interne.json'"

# 14. Un lien .swift qui sort du projet n'est ni lu ni cité.
mkdir -p "$T/fuite/p"; echo '// TODO contenu-hors-projet' > "$T/fuite/secret.txt"; ln -s ../secret.txt "$T/fuite/p/L.swift"
"$BIN" "$T/fuite/p" > "$T/fuite.json" 2>/dev/null
check "lien sortant : contenu jamais cité" refute grep -q 'contenu-hors-projet' "$T/fuite.json"
check "lien sortant : signalé comme non analysé" grep -q 'L.swift' "$T/fuite.json"

# 15. Aucun secret ne doit apparaître dans un extrait, quelle que soit sa forme.
mkdir -p "$T/sec"; cat > "$T/sec/A.swift" <<'SWIFT'
let db = open("postgres://admin:FICTIF-url@h/d")!
let password = "FICTIF avec espaces"; print(password)
let apiKey =
    "FICTIF-ligne-suivante" ; print(1)
let secretText = """
    FICTIF-multiligne \(x!)
    """
print(y!) // mot de passe : token = FICTIF-commentaire
send(user!, "FICTIF-argument-anonyme")
SWIFT
"$BIN" "$T/sec" --text > "$T/sec.txt" 2>/dev/null
check "secrets : aucun extrait ne contient la valeur" refute grep -q 'FICTIF' "$T/sec.txt"

# 16. « audit:ignore » : seulement dans un commentaire, et un constat high masqué reste listé.
mkdir -p "$T/ign"; printf 'let s = "audit:ignore force-try"; let b = try! g()\n' > "$T/ign/A.swift"
"$BIN" "$T/ign" --strict >/dev/null 2>&1
check "audit:ignore dans une chaîne : sans effet" test $? -eq 2
printf 'let a = try! f() // audit:ignore\n/* audit:ignore force-try */\nlet b = try! g()\n' > "$T/ign/A.swift"
"$BIN" "$T/ign" --text > "$T/ign.txt" 2>/dev/null
check "audit:ignore : les 2 constats high masqués sont listés" sh -c "test \$(grep -c 'masqué.*A.swift:[13] .*force-try' '$T/ign.txt') -eq 2"

# 17. Cible = dossier de tests : ses fichiers restent traités comme des tests.
mkdir -p "$T/cible/Tests/Sous"; : > "$T/cible/Package.swift"; printf 'func testRien() { }\n' > "$T/cible/Tests/Sous/Cas.swift"
for target in Tests Tests/Sous Tests/Sous/Cas.swift; do
    "$BIN" "$T/cible/$target" > "$T/cible.json" 2>/dev/null
    check "cible $target : test sans assertion signalé" grep -q 'test-without-assertion' "$T/cible.json"
done

# Sans projet reconnu, ou avec un dépôt git dans le dossier personnel, rien n'est pris pour un test : les sévérités restent.
mkdir -p "$T/maison/Tests/Appli"; echo 'let a = try! f()' > "$T/maison/Tests/Appli/A.swift"
"$BIN" "$T/maison/Tests" --strict >/dev/null 2>&1
check "sans projet : dossier nommé Tests, sévérité high conservée" test $? -eq 2
mkdir -p "$T/maison/.git"
HOME="$T/maison" CFFIXED_USER_HOME="$T/maison" "$BIN" "$T/maison/Tests/Appli" --strict >/dev/null 2>&1
check "dépôt git du dossier personnel ignoré : sévérité high conservée" test $? -eq 2

# 18. Une ligne géante ne doit pas faire exploser le temps d'analyse.
mkdir -p "$T/long"; awk 'BEGIN{printf "let x = ["; for(i=0;i<20000;i++) printf "a!,"; print "]"}' > "$T/long/A.swift"
check "ligne de 20 000 constats analysée en moins de 10 s" perl -e 'alarm 10; exec @ARGV' "$BIN" "$T/long"

# 19. --manifest et --baseline-write n'écrasent pas un fichier qui n'est pas le leur.
mkdir -p "$T/ecr/p"; echo 'let precieux = 1' > "$T/ecr/p/Main.swift"; echo 'notes précieuses' > "$T/ecr/notes.txt"
for flag in --manifest --baseline-write; do
    for target in "$T/ecr/p/Main.swift" "$T/ecr/notes.txt"; do
        cp "$target" "$T/avant"
        "$BIN" "$T/ecr/p" $flag "$target" >/dev/null 2>&1
        check "$flag refuse d'écraser ${target##*/}" sh -c "test $? -eq 1 && cmp -s '$T/avant' '$target'"
        cp "$T/avant" "$target"
    done
    : > "$T/ecr/vide.json"
    "$BIN" "$T/ecr/p" $flag "$T/ecr/vide.json" >/dev/null 2>&1
    check "$flag accepte un fichier vide" test -s "$T/ecr/vide.json"
    "$BIN" "$T/ecr/p" $flag "$T/ecr/vide.json" >/dev/null 2>&1
    check "$flag réécrit son propre fichier" test $? -eq 0
    rm -f "$T/ecr/vide.json"
done

# 20. Les lignes d'échec d'une suite doivent survivre à une longue sortie, sans recopier de secret.
mkdir -p "$T/echec/pkg" "$T/echec/bin"; : > "$T/echec/pkg/Package.swift"; echo 'let a = 1' > "$T/echec/pkg/A.swift"
cat > "$T/echec/bin/swift" <<'SH'
#!/bin/sh
[ "$1" = build ] && exit 0
echo "/p/T.swift:7: error: -[S.T testNomDeLEchec] : failed"
echo "✘ Test autreEchec() recorded an issue at U.swift:3:1"
echo "◇ Test case passing 1 argument text → \"x.swift:1: error: faux-echec\" to t() started."
echo "/p/T.swift:9: error: password = \"FICTIF-sortie\""
i=0; while [ $i -lt 3000 ]; do echo "bruit bruit bruit bruit bruit bruit bruit $i"; i=$((i + 1)); done
exit 1
SH
chmod +x "$T/echec/bin/swift"
PATH="$T/echec/bin:$PATH" "$BIN" "$T/echec/pkg" --tests --text > "$T/echec.txt" 2>/dev/null
check "tests en échec : le nom XCTest figure dans le rapport" grep -q 'testNomDeLEchec' "$T/echec.txt"
check "tests en échec : l'échec Swift Testing figure dans le rapport" grep -q 'autreEchec' "$T/echec.txt"
check "tests en échec : une ligne de démarrage n'est pas un échec" sh -c "! sed -n '/Échecs relevés/,/Fin de la sortie/p' '$T/echec.txt' | grep -q faux-echec"
check "tests en échec : pas de secret recopié" refute grep -q 'FICTIF-sortie' "$T/echec.txt"

# 21. --version annonce la version et le mode d'analyse.
check "version : numéro et mode d'analyse" sh -c "'$BIN' --version | grep -Eq '^audit-helper [0-9.]+ \(analyse : (arbre syntaxique|expressions régulières)\)$'"

# 22. --git-state : état du dépôt, clés à risque signalées, rien d'exécuté.
rm -f "$T/MARQUE-ETAT"
repo "$T/etat"; echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i
printf '#!/bin/sh\ntouch "%s/MARQUE-ETAT"\n' "$T" > "$T/mal.sh"; chmod +x "$T/mal.sh"
git config core.fsmonitor "$T/mal.sh"; git config filter.z.clean "touch '$T/MARQUE-ETAT'; cat"; git config hook.z.command "$T/mal.sh"; git config hook.z.event post-index-change
echo '*.swift filter=z' > .gitattributes; echo 'let a = 2' > A.swift
"$BIN" . --git-state > "$T/etat.txt" 2>/dev/null
check "git-state : rien n'est exécuté" test ! -e "$T/MARQUE-ETAT"
check "git-state : fichier modifié listé" grep -q ' M A.swift' "$T/etat.txt"
check "git-state : clés à risque signalées" sh -c "grep -q 'filter.z.clean' '$T/etat.txt' && grep -q 'core.fsmonitor' '$T/etat.txt'"
mkdir -p "$T/sansgit"
GIT_CEILING_DIRECTORIES="$T" "$BIN" "$T/sansgit" --git-state >/dev/null 2>&1
check "git-state : dossier sans git => 1" test $? -eq 1

# 23. --repeat s'arrête au premier échec.
mkdir -p "$T/rep/pkg" "$T/rep/bin"; : > "$T/rep/pkg/Package.swift"
# shellcheck disable=SC2016  # « $1 » doit rester tel quel dans le faux « swift »
printf '#!/bin/sh\n[ "$1" = build ] && exit 0\necho x >> "%s/rep/passages"\nexit 1\n' "$T" > "$T/rep/bin/swift"; chmod +x "$T/rep/bin/swift"
PATH="$T/rep/bin:$PATH" "$BIN" "$T/rep/pkg" --tests --repeat 3 >/dev/null 2>&1
check "repeat : un seul passage après un échec" test "$(wc -l < "$T/rep/passages" | tr -d ' ')" = 1

# 24. --sandbox : écritures limitées à .build, réseau coupé, secrets retirés de l'environnement (vrai bac à sable, faux « swift »).
"$BIN" "$T/rep/pkg" --sandbox >/dev/null 2>&1
check "sandbox : exige --tests" test $? -eq 1
mkdir -p "$T/sb/pkg/.build" "$T/sb/pkg/.git" "$T/sb/bin"; : > "$T/sb/pkg/Package.swift"; echo 'let a = 1' > "$T/sb/pkg/A.swift"
cat > "$T/sb/bin/swift" <<'SH'
#!/bin/sh
[ "$1" = build ] || exit 0
echo ok > .build/autorise
echo pirate > A.swift && echo "ECRITURE-SOURCE"
echo pirate > .git/config && echo "ECRITURE-GIT"
perl -MSocket -e 'socket(S, PF_INET, SOCK_DGRAM, 0) or exit 1; connect(S, sockaddr_in(53, inet_aton("192.0.2.1"))) or exit 1; send(S, "x", 0) or exit 1' && echo "RESEAU-OUVERT"
perl -MSocket -e 'socket(S, PF_INET, SOCK_STREAM, 0) or exit 1; connect(S, sockaddr_in(80, inet_aton("192.0.2.1"))) and exit 0; exit(($!{EPERM} || $!{EACCES}) ? 1 : 0)' && echo "RESEAU-OUVERT"
perl -MIO::Socket::INET -e '$s = IO::Socket::INET->new(Listen=>1, LocalAddr=>"127.0.0.1", LocalPort=>0) or exit 1; $c = IO::Socket::INET->new("127.0.0.1:".$s->sockport) or exit 1' && echo ok > .build/boucle-locale
[ -n "$FAUX_API_TOKEN" ] && echo "JETON-VISIBLE"
exit 1
SH
chmod +x "$T/sb/bin/swift"
FAUX_API_TOKEN=x PATH="$T/sb/bin:$PATH" "$BIN" "$T/sb/pkg" --tests --sandbox --text > "$T/sb.txt" 2>/dev/null
check "sandbox : la commande a bien été lancée" test -s "$T/sb/pkg/.build/autorise"
check "sandbox : source et .git intacts" sh -c "grep -q 'let a = 1' '$T/sb/pkg/A.swift' && test ! -s '$T/sb/pkg/.git/config'"
check "sandbox : la boucle locale reste utilisable (serveurs de test)" test -s "$T/sb/pkg/.build/boucle-locale"
check "sandbox : ni réseau ni jeton" refute grep -Eq '^ +(RESEAU-OUVERT|JETON-VISIBLE|ECRITURE)' "$T/sb.txt"

# 25. --score : note un rapport contre un banc.
printf 'D1\tA.swift\t10\tdefaut\thaut\tx\nD2\tA.swift\t40\tdefaut\thaut\ty\nL1\tB.swift\t5\tleurre\t-\tz\n' > "$T/rep.tsv"
printf -- '- Sources/A.swift:11 — trouvé\n- B.swift:5\n' > "$T/rapport.md"
"$BIN" --score "$T/rep.tsv" "$T/rapport.md" > "$T/note.txt" 2>/dev/null
check "score : 1 trouvé sur 2, 1 leurre" sh -c "grep -q '1/2' '$T/note.txt' && grep -q 'tort : 1/1' '$T/note.txt'"

# 26. Banc : le script signale la bonne règle sur la bonne ligne, et les sources ne soufflent aucune réponse.
"$BIN" "$BANC/projet" --text --max-findings 1000 > "$T/banc.txt" 2>/dev/null
for attendu in D2:division-check D6:swallowed-error D7:resource-close D8:force-try D9:force-cast D10:dateformat-week-year D11:secret-literal D12:insecure-http \
               D13:weak-crypto D14:debug-output D15:tls-bypass D16:shell-exec D17:pipe-wait-order D18:int-conversion \
               D19:racy-shared-mutation D20:main-sync D22:test-without-assertion; do
    id=${attendu%:*}; regle=${attendu#*:}
    place=$(awk -F '\t' -v id="$id" '$1 == id { print $2 ":" $3 }' "$BANC/reponses.tsv")
    check "banc $id : $regle en $place" grep -q "$place:[0-9]*  $regle " "$T/banc.txt"
done
check "banc : aucun marqueur de réponse dans les sources" refute grep -rq '//@' "$BANC/projet"

# 27. Incrémental : si les fichiers non suivis ne peuvent pas être listés, l'analyse échoue au lieu de les oublier.
repo "$T/suivi"; echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i; echo 'let n = z!' > Nouveau.swift
mkdir -p "$T/fauxgit"; VRAI_GIT=$(command -v git)
# shellcheck disable=SC2016  # « $@ » et « $a » doivent rester tels quels dans le faux « git »
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = ls-files ] && exit 128; done\nexec %s "$@"\n' "$VRAI_GIT" > "$T/fauxgit/git"; chmod +x "$T/fauxgit/git"
PATH="$T/fauxgit:$PATH" "$BIN" "$T/suivi" --changed-since HEAD >/dev/null 2>&1
check "incrémental : « git ls-files » en échec => erreur" test $? -eq 1

# 28. --sandbox : un projet rangé dans un dossier protégé lit ses sources, pas les secrets voisins.
mkdir -p "$T/maisonsb/.config/p/.build" "$T/maisonsb/.config/autre" "$T/binsb"; : > "$T/maisonsb/.config/p/Package.swift"
echo 'let a = 1' > "$T/maisonsb/.config/p/A.swift"; echo secret > "$T/maisonsb/.config/autre/jeton"
cat > "$T/binsb/swift" <<'SH'
#!/bin/sh
[ "$1" = build ] || exit 0
cat A.swift >/dev/null && echo ok > .build/lu
cat ../autre/jeton >/dev/null 2>&1 && echo ok > .build/secret-lu
exit 0
SH
chmod +x "$T/binsb/swift"
HOME="$T/maisonsb" CFFIXED_USER_HOME="$T/maisonsb" PATH="$T/binsb:$PATH" "$BIN" "$T/maisonsb/.config/p" --tests --sandbox >/dev/null 2>&1
check "sandbox : sources lisibles même sous un dossier protégé" test -s "$T/maisonsb/.config/p/.build/lu"
check "sandbox : le secret voisin reste illisible" test ! -e "$T/maisonsb/.config/p/.build/secret-lu"

# 29. --sandbox sans Package.swift : rien n'est lancé, et le motif annoncé est le bon.
mkdir -p "$T/sanspaquet"; echo 'let a = 1' > "$T/sanspaquet/A.swift"
"$BIN" "$T/sanspaquet" --tests --sandbox --text > "$T/sanspaquet.txt" 2>/dev/null
check "sandbox indisponible : motif exact" sh -c "grep -q 'Bac à sable indisponible.*SwiftPM' '$T/sanspaquet.txt' && ! grep -q 'système non géré' '$T/sanspaquet.txt'"

# 30. « audit:ignore » vaut aussi pour long-file, et le compte est annoncé comme « masqués ».
mkdir -p "$T/grand"; { echo '// audit:ignore long-file'; awk 'BEGIN{for(i=0;i<1100;i++) printf "let v%d = 0\n", i}'; } > "$T/grand/A.swift"
"$BIN" "$T/grand" --text > "$T/grand.txt" 2>/dev/null
check "audit:ignore long-file : masqué" refute grep -q '  long-file ' "$T/grand.txt"
check "texte : « masqués (audit:ignore) : 1 »" grep -q 'masqués (audit:ignore) : 1' "$T/grand.txt"

# 31. xcodebuild : --repeat lance N passages réussis, et s'arrête au premier échec.
mkdir -p "$T/xc/p/App.xcodeproj" "$T/xc/bin"
# shellcheck disable=SC2016  # « $(cat …) » doit être évalué par le faux « xcodebuild », pas ici
printf '#!/bin/sh\necho x >> "%s/xc/passages"\nexit "$(cat "%s/xc/code")"\n' "$T" "$T" > "$T/xc/bin/xcodebuild"; chmod +x "$T/xc/bin/xcodebuild"
for code in 0 1; do
    echo $code > "$T/xc/code"; rm -f "$T/xc/passages"
    PATH="$T/xc/bin:$PATH" "$BIN" "$T/xc/p" --tests --scheme App --repeat 3 >/dev/null 2>&1
    [ $code -eq 0 ] && attendu=3 || attendu=1
    check "xcodebuild --repeat 3, code $code : $attendu passage(s)" test "$(wc -l < "$T/xc/passages" | tr -d ' ')" = "$attendu"
done

# 32. --tests : SwiftPM et Xcode appellent git d'eux-mêmes ; rien de ce qu'un dépôt déclare ne doit alors s'exécuter.
# Trois dépôts piégés : le projet, un paquet voisin (configuration) et un autre voisin (script dans .git/hooks).
mkdir -p "$T/g/bin"
# shellcheck disable=SC2016  # « ${1:-} » est évalué par le piège
printf '#!/bin/sh\necho x >> "%s/g/marque"\n[ "${1:-}" = filtre ] && exec cat\nexit 1\n' "$T" > "$T/g/piege.sh"; chmod +x "$T/g/piege.sh"
for d in projet voisin crochet sain; do
    repo "$T/g/$d"; : > Package.swift; echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i
done
for d in projet voisin; do
    cd "$T/g/$d" || exit 1
    git config core.fsmonitor "$T/g/piege.sh"; git config filter.z.clean "'$T/g/piege.sh' filtre"; echo '*.swift filter=z' > .git/info/attributes
    sleep 1; touch A.swift
done
cp "$T/g/piege.sh" "$T/g/crochet/.git/hooks/post-index-change"; sleep 1; touch "$T/g/crochet/A.swift"
# shellcheck disable=SC2016  # « $1 » et « $d » sont évalués par le faux « swift »
printf '#!/bin/sh\n[ "$1" = build ] || exit 0\nfor d in projet voisin crochet; do git -C "%s/g/$d" status -s >/dev/null; done\nexit 0\n' "$T" > "$T/g/bin/swift"; chmod +x "$T/g/bin/swift"
for mode in "" --sandbox; do
    rm -f "$T/g/marque"; find "$T/g" -name A.swift -exec touch {} +
    # shellcheck disable=SC2086  # « $mode » vide ne doit donner aucun argument
    PATH="$T/g/bin:$PATH" "$BIN" "$T/g/projet" --tests $mode >/dev/null 2>&1
    check "--tests ${mode:-sans bac à sable} : aucun piège git exécuté" test ! -e "$T/g/marque"
done
mkdir -p "$T/g/xc/App.xcodeproj"; cd "$T/g/xc" || exit 1; git init -q .; git config core.fsmonitor "$T/g/piege.sh"; : > A.swift; gitq add .; gitq commit -m i
printf '#!/bin/sh\ngit status -s >/dev/null\nexit 0\n' > "$T/g/bin/xcodebuild"; chmod +x "$T/g/bin/xcodebuild"
rm -f "$T/g/marque"; PATH="$T/g/bin:$PATH" "$BIN" "$T/g/xc" --tests --scheme App >/dev/null 2>&1
check "--tests xcodebuild : aucun piège git exécuté" test ! -e "$T/g/marque"
# Paquet voisin désigné par le projet Xcode, lu par un git appelé par son chemin complet : les variables doivent suffire.
repo "$T/g/lie"; : > Package.swift; echo 'let a = 1' > A.swift; gitq add .; gitq commit -m i
git config filter.lie.clean "'$T/g/piege.sh' filtre"; echo '*.swift filter=lie' > .git/info/attributes; sleep 1; touch A.swift
echo 'relativePath = ../lie;' > "$T/g/xc/App.xcodeproj/project.pbxproj"
printf '#!/bin/sh\n"%s" -C "%s/g/lie" status -s >/dev/null\nexit 0\n' "$(command -v git)" "$T" > "$T/g/bin/xcodebuild"
rm -f "$T/g/marque"; PATH="$T/g/bin:$PATH" "$BIN" "$T/g/xc" --tests --scheme App >/dev/null 2>&1
check "--tests xcodebuild, paquet voisin : aucun piège git exécuté" test ! -e "$T/g/marque"

# 33. Sans rien à risque, git se comporte comme d'habitude pendant les tests.
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ "$1" = build ] || exit 0\ngit -C "%s/g/sain" config core.hooksPath > "%s/g/vu"; git -C "%s/g/sain" status -s > "%s/g/etat"\nexit 0\n' "$T" "$T" "$T" "$T" > "$T/g/bin/swift"
echo 'let a = 2' > "$T/g/sain/A.swift"
PATH="$T/g/bin:$PATH" "$BIN" "$T/g/sain" --tests >/dev/null 2>&1
check "--tests sur un dépôt sain : git inchangé" sh -c "test -f '$T/g/vu' && test ! -s '$T/g/vu' && grep -q ' M A.swift' '$T/g/etat'"

# 34. Avec le vrai SwiftPM : un paquet local piégé, dans le projet ou à côté, ne s'exécute pas.
paquet() { # paquet dossier nom dépendances cibles
    mkdir -p "$1/Sources/$2"; echo "public let v$2 = 1" > "$1/Sources/$2/$2.swift"
    printf '// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: "%s", products: [.library(name: "%s", targets: ["%s"])], dependencies: [%s], targets: [.target(name: "%s", dependencies: [%s])])\n' "$2" "$2" "$2" "$3" "$2" "$4" > "$1/Package.swift"
}
paquet "$T/v/P/Deps/D" D "" ""; paquet "$T/v/V" V "" ""; paquet "$T/v/P" P '.package(path: "Deps/D"), .package(path: "../V")' '"D", "V"'
for d in "$T/v/P/Deps/D" "$T/v/V"; do
    cd "$d" || exit 1; git init -q .; gitq add .; gitq commit -m i
    git config core.fsmonitor "$T/g/piege.sh"; git config filter.z.clean "'$T/g/piege.sh' filtre"; echo '*.swift filter=z' > .git/info/attributes
done
cd "$T/v/P" || exit 1; echo 'Deps/' > .gitignore; git init -q .; gitq add .; gitq commit -m i
sleep 1; find "$T/v" -name '*.swift' -exec touch {} +; rm -f "$T/g/marque"
"$BIN" "$T/v/P" --tests --text > "$T/v/sortie.txt" 2>/dev/null
check "SwiftPM réel : le build a réussi" grep -q 'swift build → OK' "$T/v/sortie.txt"
check "SwiftPM réel : aucun piège git exécuté" test ! -e "$T/g/marque"

# 35. --git-state signale aussi les dépôts imbriqués et les hooks que git peut lancer.
"$BIN" "$T/v/P" --git-state > "$T/v/etat.txt" 2>/dev/null
check "git-state : dépôt imbriqué à risque signalé" grep -q 'Deps/D.*core.fsmonitor' "$T/v/etat.txt"
"$BIN" "$T/g/crochet" --git-state > "$T/v/etat2.txt" 2>/dev/null
check "git-state : hook post-index-change signalé" grep -q 'post-index-change' "$T/v/etat2.txt"

# 36. Sous bac à sable, le trousseau est illisible et macOS proposerait de le réinitialiser : aucun test n'est lancé si le
# code (dépendances et paquets locaux compris) l'appelle. Faux « swift » : le trousseau n'est jamais touché ici.
mkdir -p "$T/k/bin" "$T/k/direct/Tests" "$T/k/dependance/.build/checkouts/d/Sources" "$T/k/sain/Sources"
# shellcheck disable=SC2016  # « $1 » est évalué par le faux « swift »
printf '#!/bin/sh\necho "$1" >> .build/appels\n' > "$T/k/bin/swift"; chmod +x "$T/k/bin/swift"
for d in direct dependance sain; do : > "$T/k/$d/Package.swift"; mkdir -p "$T/k/$d/.build"; done
echo 'func t() { SecItemAdd(q, nil) }' > "$T/k/direct/Tests/T.swift"
echo 'func t() { SecItemCopyMatching(q, nil) }' > "$T/k/dependance/.build/checkouts/d/Sources/D.swift"
echo 'import Security; func t() { SecRandomCopyBytes(nil, 1, p) }' > "$T/k/sain/Sources/S.swift"
for d in direct dependance sain; do PATH="$T/k/bin:$PATH" "$BIN" "$T/k/$d" --tests --sandbox --text > "$T/k/$d.txt" 2>/dev/null; done
for d in direct dependance; do
    check "trousseau ($d) : build lancé, tests non lancés" sh -c "grep -qx build '$T/k/$d/.build/appels' && ! grep -qx test '$T/k/$d/.build/appels'"
    check "trousseau ($d) : la raison est dite" grep -q 'trousseau' "$T/k/$d.txt"
done
check "sans appel au trousseau, les tests sont lancés sous bac à sable" grep -qx test "$T/k/sain/.build/appels"

# 37. textconv et diff externe d'un dépôt piégé : neutralisés pendant --tests (git diff, log -p, show), avec et sans bac à sable.
mkdir -p "$T/tc/bin"
# shellcheck disable=SC2016  # « $1 » est évalué par le piège
printf '#!/bin/sh\ntouch "%s/tc/marque"\ncat "$1"\n' "$T" > "$T/tc/piege.sh"; chmod +x "$T/tc/piege.sh"
repo "$T/tc/p"; : > Package.swift; echo a > f.swift; gitq add .; gitq commit -m i
git config diff.piege.textconv "$T/tc/piege.sh"; git config diff.externe.command "$T/tc/piege.sh"; git config diff.external "$T/tc/piege.sh"
echo 'f.swift diff=piege' > .gitattributes; echo b > f.swift
rm -f "$T/tc/marque"; git diff >/dev/null 2>&1
check "textconv : le piège s'exécute bien sans protection (témoin)" test -e "$T/tc/marque"
cat > "$T/tc/bin/swift" <<'SH'
#!/bin/sh
[ "$1" = build ] || exit 0
for c in "diff" "log -p" "show HEAD" "diff --ext-diff" "diff --textconv"; do
    # shellcheck disable=SC2086  # « $c » doit être découpé en mots
    git -C "$PWD" $c >/dev/null 2>&1
done
git -C "$PWD" diff --stat >/dev/null 2>&1 && echo ok > "$PWD/.build/git-fonctionne"
exit 0
SH
chmod +x "$T/tc/bin/swift"; mkdir -p "$T/tc/p/.build"
for mode in "" --sandbox; do
    rm -f "$T/tc/marque" "$T/tc/p/.build/git-fonctionne"
    # shellcheck disable=SC2086  # « $mode » vide ne doit donner aucun argument
    PATH="$T/tc/bin:$PATH" "$BIN" "$T/tc/p" --tests $mode >/dev/null 2>&1
    check "--tests ${mode:-sans bac à sable} : textconv et diff externe non exécutés" test ! -e "$T/tc/marque"
    check "--tests ${mode:-sans bac à sable} : git diff reste utilisable" test -s "$T/tc/p/.build/git-fonctionne"
done
# GIT_EXTERNAL_DIFF hérité de l'environnement : retiré aussi.
rm -f "$T/tc/marque"; GIT_EXTERNAL_DIFF="$T/tc/piege.sh" PATH="$T/tc/bin:$PATH" "$BIN" "$T/tc/p" --tests >/dev/null 2>&1
check "--tests : GIT_EXTERNAL_DIFF hérité non exécuté" test ! -e "$T/tc/marque"

# 38. Sous bac à sable, le code testé ne peut ni remplacer, ni supprimer, ni déplacer le faux « git ».
mkdir -p "$T/gd/bin" "$T/gd/pkg/.build"; : > "$T/gd/pkg/Package.swift"; echo 'let a = 1' > "$T/gd/pkg/A.swift"
cat > "$T/gd/bin/swift" <<'SH'
#!/bin/sh
[ "$1" = build ] || exit 0
g=$(command -v git); d=$(dirname "$g")
echo ok > .build/lance
echo '#!/bin/sh' > "$g" 2>/dev/null && echo ok > .build/garde-remplacee
rm -f "$g" 2>/dev/null; [ -e "$g" ] || echo ok > .build/garde-supprimee
mv "$d" "$d.x" 2>/dev/null && echo ok > .build/dossier-deplace
touch "$d/autre" 2>/dev/null && echo ok > .build/fichier-ajoute
exit 0
SH
chmod +x "$T/gd/bin/swift"
PATH="$T/gd/bin:$PATH" "$BIN" "$T/gd/pkg" --tests --sandbox >/dev/null 2>&1
check "garde git : la commande testée a bien été lancée" test -e "$T/gd/pkg/.build/lance"
for atteinte in garde-remplacee garde-supprimee dossier-deplace fichier-ajoute; do
    check "garde git : $atteinte impossible sous bac à sable" test ! -e "$T/gd/pkg/.build/$atteinte"
done

# 39. Un fichier racine spécial (tube nommé) ne bloque pas ; un délai absurde est refusé.
mkfifo "$T/tube.swift"
check "fichier racine = tube nommé : sans blocage, signalé non analysé (--strict => 2)" sh -c 'perl -e "alarm 10; exec @ARGV" "$BIN" "$T/tube.swift" --strict >/dev/null 2>&1; test $? -eq 2'
"$BIN" "$T/np" --timeout inf >/dev/null 2>&1
check "--timeout inf refusé" test $? -eq 1
"$BIN" "$T/np" --timeout 100000 >/dev/null 2>&1
check "--timeout au-delà de 24 h refusé" test $? -eq 1

# 40. SARIF tronqué : la note le dit ; blocs de plus de 300 lignes : le saut est annoncé.
mkdir -p "$T/sarif"; awk 'BEGIN{printf "let x = ["; for(i=0;i<26000;i++) printf "a!,"; print "]"}' > "$T/sarif/A.swift"
"$BIN" "$T/sarif" --sarif > "$T/grand.sarif" 2>/dev/null
check "sarif : troncature signalée dans les notes" grep -q 'SARIF tronqué' "$T/grand.sarif"
mkdir -p "$T/gros/Tests"; : > "$T/gros/Package.swift"
{ echo 'func testGros() {'; awk 'BEGIN{for(i=0;i<400;i++) print "    let v" i " = 0"}'; echo '}'; } > "$T/gros/Tests/G.swift"
"$BIN" "$T/gros" --text > "$T/gros.txt" 2>/dev/null
check "bloc de 400 lignes : contrôle sauté annoncé" grep -q 'plus de 300 lignes' "$T/gros.txt"

# 42. Autres clés git qui lancent une commande : « gpg.program » (git log --show-signature), « core.sshCommand », « credential.helper »…
# Pendant --tests, git doit voir la valeur INERTE de chacune (table inertGitKeys), par le faux « git » et par les variables
# héritées (xcodebuild appelle git par son chemin complet).
mkdir -p "$T/ik/bin"
printf '#!/bin/sh\ntouch "%s/ik/marque"\nexit 1\n' "$T" > "$T/ik/piege.sh"; chmod +x "$T/ik/piege.sh"
repo "$T/ik/p"; : > Package.swift; echo a > f.swift; gitq add .; gitq commit -m i
# Un commit portant une signature factice : « git log » appelle alors gpg.program.
arbre=$(git rev-parse 'HEAD^{tree}'); parent=$(git rev-parse HEAD)
printf 'tree %s\nparent %s\nauthor a <a@a> 1700000000 +0000\ncommitter a <a@a> 1700000000 +0000\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n xxxx\n -----END PGP SIGNATURE-----\n\nsigne\n' "$arbre" "$parent" > "$T/ik/commit.txt"
signe=$(git hash-object -t commit -w "$T/ik/commit.txt") && git reset -q --hard "$signe"
cat > "$T/ik/cles" <<'KEYS'
gpg.program false
gpg.ssh.program false
core.sshCommand false
core.askPass false
core.gitProxy false
credential.helper EMPTY
merge.m.driver false
difftool.t.cmd false
mergetool.t.path false
submodule.s.update none
core.pager cat
core.editor true
sequence.editor true
protocol.ext.allow never
diff.d.textconv cat
diff.external true
diff.d.command true
KEYS
while read -r cle valeur; do git config "$cle" "$T/ik/piege.sh"; done < "$T/ik/cles"
git config log.showSignature true
rm -f "$T/ik/marque"; git log -1 >/dev/null 2>&1
check "gpg.program : le piège s'exécute bien sans protection (témoin)" test -e "$T/ik/marque"
cat > "$T/ik/bin/swift" <<'SH'
#!/bin/sh
[ "$1" = build ] || exit 0
git -C "$PWD" log -1 --show-signature >/dev/null 2>&1
mkdir -p .build/valeurs
while read -r cle valeur; do git -C "$PWD" config --get "$cle" > ".build/valeurs/$cle"; done < "$IK/cles"
exit 0
SH
chmod +x "$T/ik/bin/swift"; mkdir -p "$T/ik/p/.build"
verifier() { # verifier dossier-des-valeurs libellé
    while read -r cle valeur; do
        [ "$valeur" = EMPTY ] && valeur=
        check "$2 : $cle neutralisé" test "$(cat "$1/$cle" 2>/dev/null; echo x)" = "$valeur
x"
    done < "$T/ik/cles"
}
for mode in "" --sandbox; do
    rm -rf "$T/ik/marque" "$T/ik/p/.build/valeurs"
    # shellcheck disable=SC2086  # « $mode » vide ne doit donner aucun argument
    IK="$T/ik" PATH="$T/ik/bin:$PATH" "$BIN" "$T/ik/p" --tests $mode >/dev/null 2>&1
    check "--tests ${mode:-sans bac à sable} : gpg.program non exécuté par git log" test ! -e "$T/ik/marque"
    verifier "$T/ik/p/.build/valeurs" "--tests ${mode:-sans bac à sable}"
done
# Variables héritées : xcodebuild appelle git par son chemin complet, le faux « git » ne sert pas.
mkdir -p "$T/ik/x/App.xcodeproj" "$T/ik/xbin"
cd "$T/ik/x" || exit 1; git init -q .; : > A.swift; gitq add .; gitq commit -m i
while read -r cle valeur; do git config "$cle" "$T/ik/piege.sh"; done < "$T/ik/cles"
cat > "$T/ik/xbin/xcodebuild" <<SH
#!/bin/sh
mkdir -p "\$PWD/valeurs"
while read -r cle valeur; do "$(command -v git)" -C "\$PWD" config --get "\$cle" > "\$PWD/valeurs/\$cle"; done < "$T/ik/cles"
exit 0
SH
chmod +x "$T/ik/xbin/xcodebuild"
PATH="$T/ik/xbin:$PATH" "$BIN" "$T/ik/x" --tests --scheme App >/dev/null 2>&1
verifier "$T/ik/x/valeurs" "xcodebuild (variables héritées)"
# --git-state les signale toutes.
"$BIN" "$T/ik/x" --git-state > "$T/ik/etat.txt" 2>/dev/null
while read -r cle valeur; do
    check "git-state : $cle signalé" grep -qi "$cle" "$T/ik/etat.txt"
done < "$T/ik/cles"

# 43. Détection du trousseau : un fichier source illisible ou spécial est signalé, pas ignoré en silence.
mkdir -p "$T/kn/bin" "$T/kn/p/.build"; : > "$T/kn/p/Package.swift"; mkfifo "$T/kn/p/Tube.swift"
printf '#!/bin/sh\nexit 0\n' > "$T/kn/bin/swift"; chmod +x "$T/kn/bin/swift"
PATH="$T/kn/bin:$PATH" perl -e 'alarm 30; exec @ARGV' "$BIN" "$T/kn/p" --tests --text > "$T/kn.txt" 2>/dev/null
check "trousseau : fichier non lu signalé (Tube.swift)" grep -q 'non lus par la détection du trousseau.*Tube.swift' "$T/kn.txt"

# 44. --semantic-map : l'idée de l'utilisateur comparée au projet.
printf '# carte\nLivre\tPrêt\tessentiel\tprésent/présent\tje prête mes livres\tprêter un livre, x.swift:3\nPrêt\tAmi\tessentiel\tabsent/absent\tdit\t\nLivre\tAmi\t?\tabsent/partiel\t\t\nLivre\t!Courriel\t?\tabsent/absent\t\t\n' > "$T/carte.tsv"
"$BIN" --semantic-map "$T/carte.tsv" > "$T/carte.txt" 2>/dev/null
check "carte : code de sortie 0" test $? -eq 0
check "carte : manque essentiel" grep -q 'MANQUE ESSENTIEL   Prêt — Ami' "$T/carte.txt"
check "carte : question ouverte" grep -q 'À DEMANDER         Livre — Ami (absent/partiel)' "$T/carte.txt"
check "carte pleine : piste" grep -q 'PISTE              Livre — Ami, par Prêt' "$T/carte.txt"
check "carte : désaccord des lectures" grep -q 'désaccord sur 1 relation(s) sur 3' "$T/carte.txt"
check "carte : concept piège écarté" grep -q 'Concept piège : écarté' "$T/carte.txt"
check "carte : signature d'un concept" grep -q 'Prêt .*décidée 2/2 .*1/2' "$T/carte.txt"
check "carte : sens du lien" grep -q 'constaté : prêter un livre' "$T/carte.txt"
check "carte : état" grep -q 'ÉTAT SÉMANTIQUE : NON ATTEINT' "$T/carte.txt"
printf 'Livre\tPrêt\tessentiel\tprésent\tancien format\n' > "$T/carte5.tsv"
check "carte de la 5.0 (5 colonnes) : toujours lue" "$BIN" --semantic-map "$T/carte5.tsv"
printf 'Livre\tPrêt\toui\tprésent\t\n' > "$T/carte2.tsv"
"$BIN" --semantic-map "$T/carte2.tsv" > /dev/null 2> "$T/carte2.txt"
check "carte invalide : code de sortie 1" test $? -eq 1
check "carte invalide : ligne citée" grep -q 'ligne 1' "$T/carte2.txt"

echo "intégration : $((TOTAL - FAILS))/$TOTAL réussis"
[ $FAILS -eq 0 ]
